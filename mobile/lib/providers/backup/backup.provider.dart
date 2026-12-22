import 'dart:async';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/foundation.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/constants.dart';
import 'package:immich_mobile/domain/models/album/local_album.model.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/backup/upload_byte_budget.model.dart';
import 'package:immich_mobile/domain/models/backup/upload_visibility.model.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/providers/backup/backup_check_in.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';
import 'package:immich_mobile/providers/user.provider.dart';
import 'package:immich_mobile/services/background_upload.service.dart';
import 'package:immich_mobile/services/foreground_upload.service.dart';
import 'package:immich_mobile/utils/upload_speed_calculator.dart';
import 'package:logging/logging.dart';

part 'backup.provider.freezed.dart';

@freezed
abstract class UploadStatus with _$UploadStatus {
  const factory UploadStatus({
    required String taskId,
    required String filename,
    required double progress,
    required int fileSize,
    required String networkSpeedAsString,
    bool? isFailed,
    String? error,
  }) = _UploadStatus;
}

enum BackupError { none, syncFailed }

@freezed
abstract class BackupState with _$BackupState {
  const BackupState._();

  const factory BackupState({
    required int totalCount,
    required int backupCount,
    required int remainderCount,
    required int processingCount,
    required bool isSyncing,
    @Default(BackupError.none) BackupError error,
    required Map<String, UploadStatus> uploadItems,
    @Default({}) Map<String, double> iCloudDownloadProgress,
  }) = _BackupState;

  int get errorCount => uploadItems.values.where((item) => item.isFailed == true).length;
}

final backupProvider = StateNotifierProvider<BackupNotifier, BackupState>((ref) {
  return BackupNotifier(
    ref.watch(foregroundUploadServiceProvider),
    ref.watch(backgroundUploadServiceProvider),
    UploadSpeedManager(),
    isPrivateUpload: ref.watch(driftProvider).backupRepository.isPrivateUpload,
    handedOffUploads: ref.watch(backgroundUploadServiceProvider).taskStatusStream,
    claimForegroundBackup: ref.watch(backgroundWorkerFgServiceProvider).claimForegroundBackup,
    releaseForegroundBackup: ref.watch(backgroundWorkerFgServiceProvider).releaseForegroundBackup,
    checkIn: ref.watch(backupCheckInServiceProvider).checkIn,
  );
});

class BackupNotifier extends StateNotifier<BackupState> {
  BackupNotifier(
    this._foregroundUploadService,
    this._backgroundUploadService,
    this._uploadSpeedManager, {
    required this._isPrivateUpload,
    Stream<TaskStatusUpdate>? handedOffUploads,
    this._claimForegroundBackup,
    this._releaseForegroundBackup,
    this._checkIn,
  }) : super(
         const BackupState(
           totalCount: 0,
           backupCount: 0,
           remainderCount: 0,
           processingCount: 0,
           isSyncing: false,
           uploadItems: {},
           error: BackupError.none,
         ),
       ) {
    _handedOffUploads = handedOffUploads?.listen(_handleHandedOffUpload);
  }

  static const ownershipRetryDelay = Duration(seconds: 15);
  static const hashedTopUpInterval = Duration(seconds: 30);

  final ForegroundUploadService _foregroundUploadService;
  final BackgroundUploadService _backgroundUploadService;
  final UploadSpeedManager _uploadSpeedManager;
  final Future<bool> Function(String localAssetId) _isPrivateUpload;
  final Future<bool> Function()? _claimForegroundBackup;
  final Future<void> Function()? _releaseForegroundBackup;
  final Future<void> Function(String userId)? _checkIn;
  StreamSubscription<TaskStatusUpdate>? _handedOffUploads;
  Timer? _ownershipRetry;
  Completer<void>? _cancelToken;
  Completer<void>? _runningPass;
  bool _passRequested = false;

  final _logger = Logger("BackupNotifier");
  final Map<String, Future<bool>> _privateUploads = {};

  Future<bool> _isPrivate(String localAssetId) {
    return _privateUploads[localAssetId] ??= _isPrivateUpload(localAssetId).then(
      (isPrivate) => _rememberPrivacy(localAssetId, isPrivate),
      onError: (Object error, StackTrace stackTrace) {
        _logger.warning("Treating $localAssetId as private: privacy lookup failed", error, stackTrace);
        return _rememberPrivacy(localAssetId, true);
      },
    );
  }

  bool _rememberPrivacy(String localAssetId, bool isPrivate) {
    _privateUploads[localAssetId] = SynchronousFuture(isPrivate);
    return isPrivate;
  }

  @override
  void dispose() {
    _ownershipRetry?.cancel();
    unawaited(_handedOffUploads?.cancel());
    super.dispose();
  }

  void _handleHandedOffUpload(TaskStatusUpdate update) {
    if (update.status != TaskStatus.complete || update.task.metaData.isEmpty) {
      return;
    }
    final UploadTaskMetadata metadata;
    try {
      metadata = UploadTaskMetadata.fromJson(update.task.metaData);
    } catch (_) {
      return;
    }
    if (!metadata.uploadVisibility.isVisible || metadata.isLivePhotos) {
      return;
    }
    _unlessPrivate(
      metadata.localAssetId,
      () => state = state.copyWith(backupCount: state.backupCount + 1, remainderCount: state.remainderCount - 1),
    );
  }

  Future<bool> _ownsBackup() async {
    final claim = _claimForegroundBackup;
    if (claim == null || !CurrentPlatform.isIOS) {
      return true;
    }
    try {
      return await claim();
    } catch (error) {
      _logger.warning("Could not check who owns the backup, backing up in the app", error);
      return true;
    }
  }

  void _unlessPrivate(String localAssetId, void Function() show) {
    unawaited(
      _isPrivate(localAssetId).then((isPrivate) {
        if (!isPrivate && mounted) {
          show();
        }
      }),
    );
  }

  void _removeUploadItem(String taskId) {
    if (!mounted) {
      _logger.warning("Skip _removeUploadItem: notifier disposed");
      return;
    }
    if (state.uploadItems.containsKey(taskId)) {
      final updatedItems = Map<String, UploadStatus>.from(state.uploadItems);
      updatedItems.remove(taskId);
      state = state.copyWith(uploadItems: updatedItems);
    }
  }

  Future<void> getBackupStatus(String userId) async {
    if (!mounted) {
      _logger.warning("Skip getBackupStatus (pre-call): notifier disposed");
      return;
    }
    final counts = await _foregroundUploadService.getBackupCounts(userId);
    if (!mounted) {
      _logger.warning("Skip getBackupStatus (post-call): notifier disposed");
      return;
    }

    state = state.copyWith(
      totalCount: counts.total,
      backupCount: counts.total - counts.remainder,
      remainderCount: counts.remainder,
      processingCount: counts.processing,
    );
  }

  void updateError(BackupError error) {
    if (!mounted) {
      _logger.warning("Skip updateError: notifier disposed");
      return;
    }
    state = state.copyWith(error: error);
  }

  void updateSyncing(bool isSyncing) {
    state = state.copyWith(isSyncing: isSyncing);
  }

  Future<void> startForegroundBackup(String userId) async {
    if (_cancelToken != null) {
      stopForegroundBackup(reason: "restarting the backup");
    }

    state = state.copyWith(error: BackupError.none);

    final cancelToken = Completer<void>();
    _cancelToken = cancelToken;
    _privateUploads.clear();

    if (!await _ownsBackup()) {
      _logger.info("A background backup run owns the backup, retrying in ${ownershipRetryDelay.inSeconds}s");
      if (identical(_cancelToken, cancelToken) && mounted) {
        _ownershipRetry = Timer(ownershipRetryDelay, () {
          if (identical(_cancelToken, cancelToken) && mounted) {
            _cancelToken = null;
            unawaited(startForegroundBackup(userId));
          }
        });
      }
      return;
    }
    if (!identical(_cancelToken, cancelToken)) {
      await _releaseOwnership();
      return;
    }

    await _runPass(userId, cancelToken);
  }

  Future<void> continueForegroundBackup(String userId) async {
    final cancelToken = _cancelToken;
    if (cancelToken == null) {
      return startForegroundBackup(userId);
    }
    if (identical(_runningPass, cancelToken)) {
      _passRequested = true;
      return;
    }
    if (_ownershipRetry?.isActive ?? false) {
      return;
    }
    await _runPass(userId, cancelToken);
  }

  Future<void> _runPass(String userId, Completer<void> cancelToken) async {
    _runningPass = cancelToken;
    try {
      do {
        _passRequested = false;
        await _uploadOnce(userId, cancelToken);
      } while (_passRequested && identical(_cancelToken, cancelToken) && mounted);
    } finally {
      if (identical(_runningPass, cancelToken)) {
        _runningPass = null;
      }
    }
  }

  Future<void> _uploadOnce(String userId, Completer<void> cancelToken) async {
    await getBackupStatus(userId);

    if (CurrentPlatform.isIOS) {
      unawaited(_backgroundUploadService.startHandOff(userId));
    }

    try {
      await _foregroundUploadService.uploadCandidates(
        userId,
        cancelToken,
        callbacks: UploadCallbacks(
          onProgress: _handleForegroundBackupProgress,
          onSuccess: _handleForegroundBackupSuccess,
          onError: _handleForegroundBackupError,
          onICloudProgress: _handleICloudProgress,
        ),
      );
    } finally {
      unawaited(_checkIn?.call(userId));
    }
  }

  void stopForegroundBackup({required String reason}) {
    if (_cancelToken != null) {
      _logger.info("Foreground backup cancelled: $reason");
    }
    _ownershipRetry?.cancel();
    _cancelToken?.complete();
    _cancelToken = null;
    _backgroundUploadService.stopHandOff();
    unawaited(_releaseOwnership());
    _uploadSpeedManager.clear();
    state = state.copyWith(uploadItems: {}, iCloudDownloadProgress: {});
  }

  Future<void> _releaseOwnership() async {
    final release = _releaseForegroundBackup;
    if (release == null || !CurrentPlatform.isIOS) {
      return;
    }
    try {
      await release();
    } catch (error) {
      _logger.warning("Could not hand the backup back to background runs", error);
    }
  }

  void _handleICloudProgress(String localAssetId, double progress) {
    _unlessPrivate(localAssetId, () => _showICloudProgress(localAssetId, progress));
  }

  void _showICloudProgress(String localAssetId, double progress) {
    state = state.copyWith(iCloudDownloadProgress: {...state.iCloudDownloadProgress, localAssetId: progress});

    if (progress >= 1.0) {
      Future.delayed(const Duration(milliseconds: 250), () {
        final updatedProgress = Map<String, double>.from(state.iCloudDownloadProgress);
        updatedProgress.remove(localAssetId);
        state = state.copyWith(iCloudDownloadProgress: updatedProgress);
      });
    }
  }

  void _handleForegroundBackupProgress(String localAssetId, String filename, int bytes, int totalBytes) {
    _unlessPrivate(localAssetId, () => _showForegroundBackupProgress(localAssetId, filename, bytes, totalBytes));
  }

  void _showForegroundBackupProgress(String localAssetId, String filename, int bytes, int totalBytes) {
    if (_cancelToken == null) {
      return;
    }

    final progress = totalBytes > 0 ? bytes / totalBytes : 0.0;
    final networkSpeedAsString = _uploadSpeedManager.updateProgress(localAssetId, bytes, totalBytes);
    final currentItem = state.uploadItems[localAssetId];
    if (currentItem != null) {
      state = state.copyWith(
        uploadItems: {
          ...state.uploadItems,
          localAssetId: currentItem.copyWith(
            filename: filename,
            progress: progress,
            fileSize: totalBytes,
            networkSpeedAsString: networkSpeedAsString,
          ),
        },
      );
    } else {
      state = state.copyWith(
        uploadItems: {
          ...state.uploadItems,
          localAssetId: UploadStatus(
            taskId: localAssetId,
            filename: filename,
            progress: progress,
            fileSize: totalBytes,
            networkSpeedAsString: networkSpeedAsString,
          ),
        },
      );
    }
  }

  void _handleForegroundBackupSuccess(String localAssetId, String remoteAssetId) {
    if (!mounted) {
      _logger.warning("Skip _handleForegroundBackupSuccess: notifier disposed");
      return;
    }
    _uploadSpeedManager.removeTask(localAssetId);
    _unlessPrivate(localAssetId, () => _showForegroundBackupSuccess(localAssetId));
  }

  void _showForegroundBackupSuccess(String localAssetId) {
    state = state.copyWith(backupCount: state.backupCount + 1, remainderCount: state.remainderCount - 1);

    Future.delayed(const Duration(milliseconds: 1000), () {
      _removeUploadItem(localAssetId);
    });
  }

  void _handleForegroundBackupError(String localAssetId, String errorMessage) {
    _uploadSpeedManager.removeTask(localAssetId);
    _unlessPrivate(localAssetId, () => _showForegroundBackupError(localAssetId, errorMessage));
  }

  void _showForegroundBackupError(String localAssetId, String errorMessage) {
    final currentItem = state.uploadItems[localAssetId];
    if (currentItem != null) {
      state = state.copyWith(
        uploadItems: {
          ...state.uploadItems,
          localAssetId: currentItem.copyWith(isFailed: true, error: errorMessage),
        },
      );
    } else {
      state = state.copyWith(
        uploadItems: {
          ...state.uploadItems,
          localAssetId: UploadStatus(
            taskId: localAssetId,
            filename: 'Unknown',
            progress: 0,
            fileSize: 0,
            networkSpeedAsString: '',
            isFailed: true,
            error: errorMessage,
          ),
        },
      );
    }
  }

  Future<void> startBackupWithURLSession(
    String userId,
    Future<bool> remoteSync, {
    int byteCeiling = UploadByteBudget.processingCeiling,
    Future<void>? hashing,
    void Function(int completed, int total)? onVisibleProgress,
    Future<void>? until,
  }) async {
    if (!mounted) {
      _logger.warning("Skip handleBackupResume (pre-call): notifier disposed");
      return;
    }
    _logger.info("Start background backup sequence");
    state = state.copyWith(error: BackupError.none);
    final tasks = await _backgroundUploadService.getActiveTasks(kBackupGroup);
    if (!mounted) {
      _logger.warning("Skip handleBackupResume (post-call): notifier disposed");
      return;
    }
    _logger.info("Found ${tasks.length} pending tasks");

    if (tasks.isNotEmpty) {
      _logger.info("Resuming upload ${tasks.length} assets");
      await _backgroundUploadService.resume();
    }

    if (!await remoteSync) {
      _logger.warning("Remote sync did not complete successfully, skipping new upload");
      return;
    }
    await _backgroundUploadService.startHandOff(userId, byteCeiling: byteCeiling, onVisibleProgress: onVisibleProgress);
    if (hashing != null) {
      await _handOffWhile(hashing, until: until);
    }
    if (until != null) {
      await Future.any([_backgroundUploadService.whenSettled(), until]);
    }
  }

  Future<void> _handOffWhile(Future<void> hashing, {Future<void>? until}) async {
    var isHashing = true;
    var isStopped = false;
    final ended = Future.any([
      hashing.catchError((_) {}).whenComplete(() => isHashing = false),
      if (until != null) until.whenComplete(() => isStopped = true),
    ]);
    while (isHashing && !isStopped) {
      final pause = Completer<void>();
      final timer = Timer(hashedTopUpInterval, pause.complete);
      await Future.any([ended, pause.future]);
      timer.cancel();
      if (!isStopped) {
        await _backgroundUploadService.topUpHandOff();
      }
    }
  }
}

final backupCandidateProvider = FutureProvider.autoDispose<List<LocalAsset>>((ref) async {
  final user = ref.watch(currentUserProvider);
  if (user == null) {
    return [];
  }

  final candidates = await ref.read(driftProvider).backupRepository.getCandidates(user.id, onlyHashed: false);
  return [
    for (final candidate in candidates)
      if (candidate.uploadVisibility == UploadVisibility.timeline) candidate.asset,
  ];
});

final candidateBackupAlbumInfoProvider = FutureProvider.autoDispose.family<List<LocalAlbum>, String>((ref, assetId) {
  return ref
      .read(driftProvider)
      .localAssetRepository
      .getSourceAlbums(assetId, backupSelection: BackupSelection.selected);
});
