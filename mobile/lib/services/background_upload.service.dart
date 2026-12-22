import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/foundation.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/constants.dart';
import 'package:immich_mobile/domain/models/asset/asset_metadata.model.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart';
import 'package:immich_mobile/domain/models/asset/device_asset_files.model.dart';
import 'package:immich_mobile/domain/models/backup/backup_candidate.model.dart';
import 'package:immich_mobile/domain/models/backup/private_upload_failures.model.dart';
import 'package:immich_mobile/domain/models/backup/upload_byte_budget.model.dart';
import 'package:immich_mobile/domain/models/backup/upload_claims.model.dart';
import 'package:immich_mobile/domain/models/backup/upload_network_policy.model.dart';
import 'package:immich_mobile/domain/models/backup/upload_visibility.model.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/asset.service.dart';
import 'package:immich_mobile/domain/services/server_hold.service.dart';
import 'package:immich_mobile/domain/services/upload_failure_report.service.dart';
import 'package:immich_mobile/domain/services/visibility_reconcile.service.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/extensions/network_capability_extensions.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/infrastructure/repositories/backup.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/device_asset_file.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/local_asset.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/storage.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/upload_temp_file.repository.dart';
import 'package:immich_mobile/providers/api.provider.dart';
import 'package:immich_mobile/providers/backup/backup_check_in.provider.dart';
import 'package:immich_mobile/providers/backup/upload_claims.provider.dart';
import 'package:immich_mobile/providers/infrastructure/asset.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';
import 'package:immich_mobile/providers/infrastructure/storage.provider.dart';
import 'package:immich_mobile/repositories/asset_media.repository.dart';
import 'package:immich_mobile/repositories/upload.repository.dart';
import 'package:immich_mobile/services/api.service.dart';
import 'package:immich_mobile/utils/debug_print.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

part 'background_upload.service.freezed.dart';

final backgroundUploadServiceProvider = Provider((ref) {
  final db = ref.watch(driftProvider);
  final service = BackgroundUploadService(
    ref.watch(uploadRepositoryProvider),
    ref.watch(storageRepositoryProvider),
    db.localAssetRepository,
    db.backupRepository,
    ref.watch(assetMediaRepositoryProvider),
    ref.watch(assetServiceProvider),
    visibilityReconcile: ref.watch(visibilityReconcileServiceProvider),
    serverHold: ref.watch(serverHoldServiceProvider),
    deviceAssetFiles: ref.watch(deviceAssetFileRepositoryProvider),
    failureReports: ref.watch(uploadFailureReportServiceProvider),
    claims: ref.watch(uploadClaimsProvider),
    freeSpace: ref.watch(backgroundWorkerFgServiceProvider).freeTempBytes,
    hasWiFi: () async => (await ref.read(connectivityApiProvider).getCapabilities()).isUnmetered,
    tempFiles: ref.watch(uploadTempFileRepositoryProvider),
    onTimelineUpload: ref.watch(backupCheckInServiceProvider).recordTimelineUpload,
    isServerReachable: ref.watch(apiServiceProvider).isServerReachable,
  );

  ref.onDispose(service.dispose);
  return service;
});

@Freezed(fromJson: false, toJson: false)
abstract class UploadTaskMetadata with _$UploadTaskMetadata {
  const UploadTaskMetadata._();

  const factory UploadTaskMetadata({
    required String localAssetId,
    required bool isLivePhotos,
    required String livePhotoVideoId,
    String? checksum,
    @Default(UploadVisibility.timeline) UploadVisibility uploadVisibility,
    @Default(false) bool addsMotion,
    @Default(false) bool motionRefused,
  }) = _UploadTaskMetadata;

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'localAssetId': localAssetId,
      'isLivePhotos': isLivePhotos,
      'livePhotoVideoId': livePhotoVideoId,
      'checksum': checksum,
      'uploadVisibility': uploadVisibility.name,
      'addsMotion': addsMotion,
      'motionRefused': motionRefused,
    };
  }

  factory UploadTaskMetadata.fromMap(Map<String, dynamic> map) {
    return UploadTaskMetadata(
      localAssetId: map['localAssetId'] as String,
      isLivePhotos: map['isLivePhotos'] as bool,
      livePhotoVideoId: map['livePhotoVideoId'] as String,
      checksum: map['checksum'] as String?,
      uploadVisibility: UploadVisibility.values.asNameMap()[map['uploadVisibility']] ?? UploadVisibility.timeline,
      addsMotion: map['addsMotion'] as bool? ?? false,
      motionRefused: map['motionRefused'] as bool? ?? false,
    );
  }

  bool get isVisibleUpload => uploadVisibility.isVisible && !addsMotion;

  factory UploadTaskMetadata.fromJson(String source) =>
      UploadTaskMetadata.fromMap(json.decode(source) as Map<String, dynamic>);

  String toJson() => json.encode(toMap());
}

class BackgroundUploadService {
  BackgroundUploadService(
    this._uploadRepository,
    this._storageRepository,
    this._localAssetRepository,
    this._backupRepository,
    this._assetMediaRepository,
    this._assetService, {
    this._visibilityReconcile,
    this._serverHold,
    this._deviceAssetFiles,
    this._failureReports,
    this._failureReportDelay = const Duration(seconds: 5),
    UploadClaims? claims,
    Future<int> Function(String path)? fileSize,
    this._freeSpace,
    this._hasWiFi,
    UploadTempFileRepository? tempFiles,
    this._onTimelineUpload,
    this._isServerReachable,
  }) : _tempFiles = tempFiles ?? UploadTempFileRepository(),
       _claims = claims ?? UploadClaims(),
       _fileSize = fileSize ?? _fileLength {
    _uploadRepository.onUploadStatus = _onUploadCallback;
    _uploadRepository.onTaskProgress = _onTaskProgressCallback;
  }

  final UploadRepository _uploadRepository;
  final StorageRepository _storageRepository;
  final LocalAssetRepository _localAssetRepository;
  final BackupRepository _backupRepository;
  final AssetMediaRepository _assetMediaRepository;
  final AssetService _assetService;
  final VisibilityReconcileService? _visibilityReconcile;
  final ServerHoldService? _serverHold;
  final DeviceAssetFileRepository? _deviceAssetFiles;
  final UploadFailureReportService? _failureReports;
  final Duration _failureReportDelay;
  final UploadClaims _claims;
  final UploadTempFileRepository _tempFiles;
  final Future<int> Function(String path) _fileSize;
  final Future<int?> Function()? _freeSpace;
  final Future<bool> Function()? _hasWiFi;
  final Future<void> Function()? _onTimelineUpload;
  final Future<bool> Function()? _isServerReachable;
  static const _enqueueChunkSize = 10;
  final Logger _logger = Logger('BackgroundUploadService');

  final StreamController<TaskStatusUpdate> _taskStatusController = StreamController<TaskStatusUpdate>.broadcast();
  final StreamController<TaskProgressUpdate> _taskProgressController = StreamController<TaskProgressUpdate>.broadcast();

  Stream<TaskStatusUpdate> get taskStatusStream => _taskStatusController.stream;
  // ignore: unused-code
  Stream<TaskProgressUpdate> get taskProgressStream => _taskProgressController.stream;

  bool shouldAbortQueuingTasks = false;

  static const maxAttemptsPerRun = 2;
  static const settleAfterQuiet = Duration(minutes: 2);
  static const _failuresBeforeServerCheck = 3;

  final PrivateUploadFailures _privateFailures = PrivateUploadFailures();
  final Set<String> _pendingPrivateTasks = {};
  final Map<String, int> _failedAttempts = {};
  final Set<String> _skippedForRun = {};
  int _failuresInARow = 0;
  bool _serverGone = false;
  final Set<String> _outstanding = {};
  final List<Completer<void>> _settleWaiters = [];
  Timer? _failureReportTimer;
  Timer? _quietTimer;
  String? _handOffUserId;
  int _handOffCeiling = UploadByteBudget.handOffCeiling;
  _VisibleProgress? _visibleProgress;
  Future<void>? _topUp;
  bool _topUpAgain = false;

  static Future<int> _fileLength(String path) async {
    try {
      return await File(path).length();
    } catch (_) {
      return 0;
    }
  }

  void _onTaskProgressCallback(TaskProgressUpdate update) {
    _restartQuietTimer();
    if (!_taskProgressController.isClosed) {
      _taskProgressController.add(update);
    }
  }

  void _onUploadCallback(TaskStatusUpdate update) {
    _restartQuietTimer();
    if (!_taskStatusController.isClosed) {
      _taskStatusController.add(update);
    }
    unawaited(_handleTaskStatusUpdate(update));
  }

  void dispose() {
    _handOffUserId = null;
    _failureReportTimer?.cancel();
    _completeSettleWaiters();
    unawaited(_taskStatusController.close());
    unawaited(_taskProgressController.close());
  }

  Future<List<bool>> enqueueTasks(List<UploadTask> tasks) {
    return _uploadRepository.enqueueBackgroundAll(tasks);
  }

  Future<List<Task>> getActiveTasks(String group) {
    return _uploadRepository.getActiveTasks(group);
  }

  Future<void> startHandOff(
    String userId, {
    int byteCeiling = UploadByteBudget.handOffCeiling,
    void Function(int completed, int total)? onVisibleProgress,
  }) {
    _handOffUserId = userId;
    _handOffCeiling = byteCeiling;
    _visibleProgress = onVisibleProgress == null ? null : _VisibleProgress(onVisibleProgress);
    _failedAttempts.clear();
    _skippedForRun.clear();
    _failuresInARow = 0;
    _serverGone = false;
    return _requestTopUp();
  }

  Future<void> topUpHandOff() => _requestTopUp();

  void stopHandOff() {
    _handOffUserId = null;
  }

  Future<void> whenSettled() {
    if (_isSettled) {
      return Future.value();
    }
    final waiter = Completer<void>();
    _settleWaiters.add(waiter);
    _restartQuietTimer();
    return waiter.future;
  }

  bool get _isSettled => _topUp == null && _outstanding.isEmpty;

  void _checkSettled() {
    if (_isSettled) {
      _completeSettleWaiters();
    }
  }

  void _completeSettleWaiters() {
    _quietTimer?.cancel();
    final waiters = List.of(_settleWaiters);
    _settleWaiters.clear();
    for (final waiter in waiters) {
      if (!waiter.isCompleted) {
        waiter.complete();
      }
    }
  }

  void _restartQuietTimer() {
    if (_settleWaiters.isEmpty) {
      return;
    }
    _quietTimer?.cancel();
    _quietTimer = Timer(settleAfterQuiet, () {
      _logger.info("No upload progress for ${settleAfterQuiet.inSeconds}s, treating the run as settled");
      _completeSettleWaiters();
    });
  }

  Future<void> _requestTopUp() {
    if (_handOffUserId == null || _serverGone) {
      _checkSettled();
      return Future.value();
    }
    final running = _topUp;
    if (running != null) {
      _topUpAgain = true;
      return running;
    }
    final topUp = _runTopUps().whenComplete(() {
      _topUp = null;
      _checkSettled();
    });
    _topUp = topUp;
    return topUp;
  }

  Future<void> _runTopUps() async {
    do {
      _topUpAgain = false;
      final userId = _handOffUserId;
      if (userId == null) {
        return;
      }
      try {
        await uploadBackupCandidates(
          userId,
          byteCeiling: _handOffCeiling,
          keepExporting: () => _handOffUserId == userId && !_serverGone,
        );
      } catch (error, stackTrace) {
        _logger.warning("Could not top up the background upload queue", error, stackTrace);
      }
    } while (_topUpAgain && !_serverGone);
  }

  Future<void> uploadBackupCandidates(
    String userId, {
    int byteCeiling = UploadByteBudget.processingCeiling,
    void Function(int completed, int total)? onVisibleProgress,
    bool Function()? keepExporting,
  }) async {
    shouldAbortQueuingTasks = false;
    if (onVisibleProgress != null) {
      _visibleProgress = _VisibleProgress(onVisibleProgress);
    }
    final queued = await _queuedTasks();
    await _cleanUpTemporaryFiles(queued);
    _claims.syncHandedOff(queued.map((task) => task.taskId));
    final queuedMetadata = [for (final task in queued) _metadataOf(task)];
    _outstanding.addAll(queued.map(_taskKey));
    _visibleProgress?.expect([
      for (final metadata in queuedMetadata)
        if (metadata != null && metadata.isVisibleUpload) metadata.localAssetId,
    ]);

    final onWiFi = await _onWiFi();
    final load = _QueueLoad(onWiFi: onWiFi);
    for (final task in queued) {
      load.add(await _tmpCost(task), requiresWiFi: task.requiresWiFi);
    }
    final budget = UploadByteBudget.within(byteCeiling, freeBytes: await _freeBytes());
    if (!budget.wantsMore(load.ahead(requiresWiFi: false))) {
      _logger.info("Background upload queue holds $load of ${budget.limit} bytes, not topping up");
      _visibleProgress?.report();
      return;
    }

    await _serverHold?.recheckDaily(userId);
    await _visibilityReconcile?.reconcileSafely(userId);

    final candidates = [
      for (final candidate in [
        ...await _backupRepository.getCandidates(userId),
        ...await _backupRepository.getMissingMotionCandidates(userId),
      ])
        if (!_claims.isHandedOff(candidate.asset.id) &&
            !_claims.isAnswered(candidate.asset.id, candidate.asset.checksum))
          candidate,
    ]..sort(BackupCandidate.compareUploadOrder);
    _visibleProgress?.expect([
      for (final candidate in candidates)
        if (candidate.uploadVisibility.isVisible && !candidate.addsMotion) candidate.asset.id,
    ]);
    _visibleProgress?.report();
    if (candidates.isEmpty) {
      _logger.info("No new backup candidates found, finishing background upload");
      return;
    }

    _logger.info("Found ${candidates.length} backup candidates for background tasks");

    final order = _UploadOrderGate(onWiFi: onWiFi);
    for (final (index, task) in queued.indexed) {
      order.queued(
        queuedMetadata[index]?.uploadVisibility ?? UploadVisibility.timeline,
        requiresWiFi: task.requiresWiFi,
      );
    }
    var exportUnknownSizes = true;
    final pending = <UploadTask>[];
    for (final BackupCandidate(:asset, :uploadVisibility, :addsMotion) in candidates) {
      final requiresWiFi = UploadNetworkPolicy.requiresWiFi(asset);
      if (shouldAbortQueuingTasks || !(keepExporting?.call() ?? true)) {
        break;
      }
      if (order.holdsBack(uploadVisibility)) {
        _logger.info("Holding ${uploadVisibility.name} uploads back until earlier ones finish");
        break;
      }
      if (_skippedForRun.contains(asset.id)) {
        continue;
      }
      final knownBytes = await _knownUploadBytes(asset);
      if (knownBytes == null && !exportUnknownSizes) {
        continue;
      }
      if (!_claims.claimHandOff(asset.id)) {
        continue;
      }
      if (knownBytes != null) {
        final fit = _fit(budget, load.ahead(requiresWiFi: requiresWiFi), UploadByteBudget.tmpCost(knownBytes));
        if (fit != _Fit.now) {
          _claims.releaseHandOff(asset.id);
          _refuse(asset.id, uploadVisibility, fit, order, requiresWiFi: requiresWiFi);
          continue;
        }
      }
      final task = await _prepareUploadTask(asset, uploadVisibility, addsMotion: addsMotion);
      if (task == null) {
        _claims.releaseHandOff(asset.id);
        _skippedForRun.add(asset.id);
        _privateFailures.add(asset.id, uploadVisibility, UploadFailureReason.assetNotFound);
        continue;
      }
      final cost = await _tmpCost(task);
      final fit = _fit(budget, load.ahead(requiresWiFi: requiresWiFi), cost);
      if (fit != _Fit.now) {
        _claims.releaseHandOff(asset.id);
        await _discardExport(task);
        _refuse(asset.id, uploadVisibility, fit, order, requiresWiFi: requiresWiFi);
        if (knownBytes == null && fit == _Fit.later) {
          exportUnknownSizes = false;
        }
        continue;
      }
      load.add(cost, requiresWiFi: requiresWiFi);
      pending.add(task);
      order.queued(uploadVisibility, requiresWiFi: requiresWiFi);
      if (pending.length >= _enqueueChunkSize) {
        await _enqueuePending(pending);
      }
    }
    await _enqueuePending(pending);
    _reportPrivateFailuresWhenDrained();
  }

  Future<UploadTask?> _prepareUploadTask(
    LocalAsset asset,
    UploadVisibility uploadVisibility, {
    required bool addsMotion,
  }) async {
    try {
      return await getUploadTask(
        asset,
        priority: uploadVisibility.priority,
        uploadVisibility: uploadVisibility,
        addsMotion: addsMotion,
      );
    } catch (error, stackTrace) {
      _logger.warning("Could not prepare ${asset.id} for the background queue", error, stackTrace);
      return null;
    }
  }

  void _refuse(
    String assetId,
    UploadVisibility visibility,
    _Fit fit,
    _UploadOrderGate order, {
    required bool requiresWiFi,
  }) {
    if (fit == _Fit.never) {
      _logger.info("Skipping $assetId for this run, it can never fit the temporary space");
      _skippedForRun.add(assetId);
      _privateFailures.add(assetId, visibility, UploadFailureReason.noFreeSpace);
      return;
    }
    order.queued(visibility, requiresWiFi: requiresWiFi);
  }

  _Fit _fit(UploadByteBudget budget, int queuedCost, int cost) {
    if (budget.admits(queuedCost, cost)) {
      return _Fit.now;
    }
    return budget.admits(0, cost) ? _Fit.later : _Fit.never;
  }

  Future<int?> _knownUploadBytes(LocalAsset asset) async {
    if (!CurrentPlatform.isIOS) {
      return null;
    }
    try {
      return await _deviceAssetFiles?.getUploadSize(asset.id);
    } catch (error) {
      _logger.warning("Could not read the size of ${asset.id}", error);
      return null;
    }
  }

  Future<void> _cleanUpTemporaryFiles(List<Task> queued) async {
    if (!CurrentPlatform.isIOS) {
      if (queued.isEmpty && _handOffUserId == null) {
        await _storageRepository.clearCache();
      }
      return;
    }
    try {
      final keepPaths = {for (final task in queued) await task.filePath()};
      await _tempFiles.sweepStaleExports(keepPaths: keepPaths);
    } catch (error) {
      _logger.warning("Could not sweep stale upload exports", error);
    }
  }

  Future<List<Task>> _queuedTasks() async => [
    ...await _uploadRepository.getActiveTasks(kBackupGroup),
    ...await _uploadRepository.getActiveTasks(kBackupLivePhotoGroup),
  ];

  static String _taskKey(Task task) => '${task.group}/${task.taskId}';

  Future<int> _tmpCost(Task task) async => UploadByteBudget.tmpCost(await _fileSize(await task.filePath()));

  Future<int?> _freeBytes() async {
    try {
      return await _freeSpace?.call();
    } catch (error) {
      _logger.warning("Could not read free space", error);
      return null;
    }
  }

  Future<bool> _onWiFi() async {
    try {
      return await _hasWiFi?.call() ?? true;
    } catch (error) {
      _logger.warning("Could not read the network type", error);
      return true;
    }
  }

  Future<void> _enqueuePending(List<UploadTask> pending) async {
    if (pending.isEmpty) {
      return;
    }
    final tasks = List.of(pending);
    pending.clear();
    if (shouldAbortQueuingTasks) {
      for (final task in tasks) {
        _claims.releaseHandOff(task.taskId);
        await _discardExport(task);
      }
      return;
    }
    _logger.info("Enqueuing ${tasks.length} background upload tasks");
    final enqueued = await enqueueTasks(tasks);
    for (final (index, task) in tasks.indexed) {
      if (index < enqueued.length && enqueued[index]) {
        _outstanding.add(_taskKey(task));
        continue;
      }
      _claims.releaseHandOff(task.taskId);
      _recordFailedAttempt(task.taskId, permanent: false);
      await _discardExport(task);
    }
    _trackPrivateTasks(tasks, enqueued);
  }

  void _recordFailedAttempt(String assetId, {required bool permanent}) {
    final attempts = _failedAttempts.update(assetId, (count) => count + 1, ifAbsent: () => 1);
    if (permanent || attempts >= maxAttemptsPerRun) {
      _skippedForRun.add(assetId);
    }
  }

  static bool _isPermanentFailure(TaskStatusUpdate update) => switch (update.exception) {
    TaskHttpException(:final httpResponseCode) =>
      httpResponseCode >= 400 && httpResponseCode < 500 && httpResponseCode != 408 && httpResponseCode != 429,
    TaskFileSystemException() => true,
    _ => update.status == TaskStatus.notFound,
  };

  static bool _isRefused(TaskStatusUpdate update) => switch (update.exception) {
    TaskHttpException(:final httpResponseCode, :final description) =>
      UploadRepository.fileRefusedStatuses.contains(httpResponseCode) &&
          !description.contains(UploadRepository.quotaExceeded),
    _ => false,
  };

  static bool _isRefusedMotion(TaskStatusUpdate update) =>
      (_metadataOf(update.task)?.isLivePhotos ?? false) && _isRefused(update);

  Future<void> _discardExport(Task task) async {
    if (!CurrentPlatform.isIOS) {
      return;
    }
    try {
      await _tempFiles.discard(await task.filePath());
    } catch (error) {
      _logger.warning("Could not discard the export for ${task.taskId}", error);
    }
  }

  void _trackPrivateTasks(List<UploadTask> tasks, List<bool> enqueued) {
    for (final (index, task) in tasks.indexed) {
      final visibility = _privateVisibility(task);
      if (visibility == null) {
        continue;
      }
      if (index < enqueued.length && enqueued[index]) {
        _pendingPrivateTasks.add(task.taskId);
      } else {
        _privateFailures.add(task.taskId, visibility, UploadFailureReason.failed);
      }
    }
  }

  static UploadTaskMetadata? _metadataOf(Task task) {
    if (task.metaData.isEmpty) {
      return null;
    }
    try {
      return UploadTaskMetadata.fromJson(task.metaData);
    } catch (_) {
      return null;
    }
  }

  UploadVisibility? _privateVisibility(Task task) {
    final visibility = _metadataOf(task)?.uploadVisibility;
    return visibility == null || visibility == UploadVisibility.timeline ? null : visibility;
  }

  void _recordPrivateOutcome(TaskStatusUpdate update) {
    final visibility = _privateVisibility(update.task);
    if (visibility == null || !update.status.isFinalState) {
      return;
    }
    final taskId = update.task.taskId;
    switch (update.status) {
      case TaskStatus.complete when _metadataOf(update.task)?.motionRefused ?? false:
        _privateFailures.add(taskId, visibility, UploadFailureReason.motionRefused);
      case TaskStatus.complete:
        _privateFailures.succeed(taskId);
      case TaskStatus.failed || TaskStatus.notFound:
        _privateFailures.add(taskId, visibility, _taskFailureReason(update));
      default:
        break;
    }
    _pendingPrivateTasks.remove(taskId);
    _reportPrivateFailuresWhenDrained();
  }

  UploadFailureReason _taskFailureReason(TaskStatusUpdate update) => switch (update.exception) {
    _ when _isRefusedMotion(update) => UploadFailureReason.motionRefused,
    TaskConnectionException() => UploadFailureReason.network,
    TaskHttpException(httpResponseCode: 413) => UploadFailureReason.tooLarge,
    TaskHttpException() => UploadFailureReason.server,
    TaskFileSystemException() => UploadFailureReason.assetNotFound,
    _ => update.status == TaskStatus.notFound ? UploadFailureReason.server : UploadFailureReason.failed,
  };

  void _reportPrivateFailuresWhenDrained() {
    final failureReports = _failureReports;
    if (failureReports == null || _pendingPrivateTasks.isNotEmpty || _privateFailures.isEmpty) {
      return;
    }
    _failureReportTimer?.cancel();
    _failureReportTimer = Timer(_failureReportDelay, () {
      if (_pendingPrivateTasks.isEmpty) {
        unawaited(failureReports.report(_privateFailures));
      }
    });
  }

  Future<int> cancel() async {
    shouldAbortQueuingTasks = true;
    _handOffUserId = null;
    _claims.clear();
    _pendingPrivateTasks.clear();
    _outstanding.clear();
    _reportPrivateFailuresWhenDrained();

    final queued = CurrentPlatform.isIOS ? await _queuedTasks() : const <Task>[];
    if (!CurrentPlatform.isIOS) {
      await _storageRepository.clearCache();
    }
    await _uploadRepository.reset(kBackupGroup);
    await _uploadRepository.deleteDatabaseRecords(kBackupGroup);
    await _uploadRepository.reset(kBackupLivePhotoGroup);
    await _uploadRepository.deleteDatabaseRecords(kBackupLivePhotoGroup);
    for (final task in queued) {
      await _discardExport(task);
    }
    _checkSettled();

    final activeTasks = await _uploadRepository.getActiveTasks(kBackupGroup);
    return activeTasks.length;
  }

  Future<void> resume() {
    return _uploadRepository.start();
  }

  Future<void> _handleTaskStatusUpdate(TaskStatusUpdate update) async {
    _recordPrivateOutcome(update);
    if (!update.status.isFinalState) {
      return;
    }
    final task = update.task;
    final isComplete = update.status == TaskStatus.complete;
    final metadata = _metadataOf(task);
    final isLivePhotoMotion = metadata?.isLivePhotos ?? false;
    if (isComplete) {
      if (metadata != null && metadata.isVisibleUpload && !metadata.isLivePhotos) {
        _visibleProgress?.complete(metadata.localAssetId);
        unawaited(_onTimelineUpload?.call());
      }
      unawaited(_stackEditedAsset(update));
    }
    await _discardExport(task);
    final givesUpMotion = (metadata?.addsMotion ?? false) && _isRefusedMotion(update);
    final continues = !givesUpMotion && (isComplete || _isRefusedMotion(update)) && await _continueLivePhoto(update);
    if (!continues) {
      _claims.releaseHandOff(task.taskId);
      if (givesUpMotion || (!isLivePhotoMotion && (isComplete || _isRefused(update)))) {
        _claims.markAnswered(task.taskId, metadata?.checksum);
      } else {
        _recordFailedAttempt(task.taskId, permanent: _isPermanentFailure(update));
      }
    }
    await _stopWhenServerIsGone(update);
    _outstanding.remove(_taskKey(task));
    unawaited(_requestTopUp());
  }

  Future<void> _stopWhenServerIsGone(TaskStatusUpdate update) async {
    final exception = update.exception;
    final statusCode = exception is TaskHttpException ? exception.httpResponseCode : null;
    if (statusCode == HttpStatus.unauthorized) {
      _logger.warning("The server rejected the login, ending this run");
      _serverGone = true;
      return;
    }
    if (update.status == TaskStatus.complete || (statusCode != null && statusCode < HttpStatus.internalServerError)) {
      _failuresInARow = 0;
      return;
    }
    if (statusCode == null && exception is! TaskConnectionException) {
      return;
    }
    _failuresInARow++;
    if (_failuresInARow < _failuresBeforeServerCheck) {
      return;
    }
    _failuresInARow = 0;
    if (!(await _isServerReachable?.call() ?? true)) {
      _logger.warning("The server cannot be reached, ending this run");
      _serverGone = true;
    }
  }

  Future<bool> _continueLivePhoto(TaskStatusUpdate update) async {
    final metadata = _metadataOf(update.task);
    if (metadata == null || !metadata.isLivePhotos) {
      return false;
    }
    try {
      final motionId = update.status == TaskStatus.complete
          ? (jsonDecode(update.responseBody!) as Map<String, dynamic>)['id'] as String
          : null;
      final localAsset = await _localAssetRepository.getById(metadata.localAssetId);
      if (localAsset == null) {
        return false;
      }

      final uploadTask = await getLivePhotoUploadTask(
        localAsset,
        motionId,
        uploadVisibility: metadata.uploadVisibility,
        addsMotion: metadata.addsMotion,
      );

      if (uploadTask == null) {
        _failLivePhotoStill(metadata, UploadFailureReason.assetNotFound);
        return false;
      }

      final enqueued = (await enqueueTasks([uploadTask])).firstOrNull ?? false;
      _trackPrivateTasks([uploadTask], [enqueued]);
      if (enqueued) {
        _outstanding.add(_taskKey(uploadTask));
      } else {
        await _discardExport(uploadTask);
      }
      return enqueued;
    } catch (error, stackTrace) {
      _logger.warning("Could not queue the still of live photo ${metadata.localAssetId}", error, stackTrace);
      _failLivePhotoStill(metadata, UploadFailureReason.failed);
      return false;
    }
  }

  void _failLivePhotoStill(UploadTaskMetadata metadata, UploadFailureReason reason) {
    if (metadata.uploadVisibility == UploadVisibility.timeline) {
      return;
    }
    _privateFailures.add(metadata.localAssetId, metadata.uploadVisibility, reason);
    _pendingPrivateTasks.remove(metadata.localAssetId);
    _reportPrivateFailuresWhenDrained();
  }

  Future<void> _stackEditedAsset(TaskStatusUpdate update) async {
    try {
      if (update.task.metaData.isEmpty || update.responseBody == null || update.responseBody!.isEmpty) {
        return;
      }

      final metadata = UploadTaskMetadata.fromJson(update.task.metaData);
      if (metadata.isLivePhotos || metadata.addsMotion) {
        return;
      }

      await _assetService.stackEditedUpload(
        metadata.localAssetId,
        jsonDecode(update.responseBody!)['id'] as String,
        metadata.checksum,
      );
    } catch (error, stackTrace) {
      dPrint(() => "Error stacking edited asset upload: $error $stackTrace");
    }
  }

  @visibleForTesting
  Future<UploadTask?> getUploadTask(
    LocalAsset asset, {
    String group = kBackupGroup,
    int? priority,
    UploadVisibility uploadVisibility = UploadVisibility.timeline,
    bool addsMotion = false,
  }) async {
    final source = await _resolveSource(asset, uploadVisibility);
    if (source == null) {
      _logger.warning("Asset entity not found for ${asset.id} - ${asset.name}");
      return null;
    }
    var (:isLivePhoto, :exportedFiles) = source;

    File? file;

    if (exportedFiles == null) {
      file = isLivePhoto
          ? await _storageRepository.getMotionFileForAsset(asset)
          : await _storageRepository.getFileForAsset(asset.id);
      if (file == null && isLivePhoto && CurrentPlatform.isIOS) {
        exportedFiles = await _deviceAssetFiles?.getFiles(asset.id);
        isLivePhoto = exportedFiles?.isLivePhoto ?? isLivePhoto;
      }
    }
    if (addsMotion && !isLivePhoto) {
      _logger.warning("The server has no video for ${asset.id} and neither has the phone");
      return null;
    }
    file ??= isLivePhoto ? exportedFiles?.motionFile : exportedFiles?.file;

    if (file == null) {
      _logger.warning("Failed to get file for asset ${asset.id} - ${asset.name}");
      return null;
    }

    final fileName = await _assetMediaRepository.getOriginalFilename(asset.id) ?? asset.name;
    final extension = p.extension(file.path).isNotEmpty ? p.extension(file.path) : p.extension(asset.name);
    final originalFileName = p.setExtension(fileName, extension);
    if (await _backupRepository.markIfUnsupported(asset.id, extension)) {
      _logger.info("Skipping ${asset.id}, the server does not accept $originalFileName");
      return null;
    }

    final String metadata = UploadTaskMetadata(
      localAssetId: asset.id,
      isLivePhotos: isLivePhoto,
      livePhotoVideoId: '',
      checksum: asset.checksum,
      uploadVisibility: uploadVisibility,
      addsMotion: addsMotion,
    ).toJson();

    final requiresWiFi = UploadNetworkPolicy.requiresWiFi(asset);

    return buildUploadTask(
      file,
      createdAt: asset.createdAt,
      modifiedAt: asset.updatedAt,
      originalFileName: originalFileName,
      taskId: asset.id,
      metadata: metadata,
      group: group,
      priority: priority,
      isFavorite: asset.isFavorite,
      requiresWiFi: requiresWiFi,
      fields: isLivePhoto ? {'visibility': uploadVisibility.motionPartVisibility.name} : uploadVisibility.uploadFields,
      cloudId: isLivePhoto ? null : asset.cloudId,
      adjustmentTime: isLivePhoto ? null : asset.adjustmentTime?.toIso8601String(),
      latitude: isLivePhoto ? null : asset.latitude?.toString(),
      longitude: isLivePhoto ? null : asset.longitude?.toString(),
      metadataItems: uploadVisibility.uploadMetadata,
    );
  }

  @visibleForTesting
  Future<UploadTask?> getLivePhotoUploadTask(
    LocalAsset asset,
    String? livePhotoVideoId, {
    UploadVisibility uploadVisibility = UploadVisibility.timeline,
    bool addsMotion = false,
  }) async {
    final source = await _resolveSource(asset, uploadVisibility);
    if (source == null) {
      return null;
    }

    final file = source.exportedFiles?.file ?? await _storageRepository.getFileForAsset(asset.id);
    if (file == null) {
      return null;
    }

    final fields = {'livePhotoVideoId': ?livePhotoVideoId, ...uploadVisibility.uploadFields};

    final requiresWiFi = UploadNetworkPolicy.requiresWiFi(asset);
    final originalFileName = await _assetMediaRepository.getOriginalFilename(asset.id) ?? asset.name;

    return buildUploadTask(
      file,
      createdAt: asset.createdAt,
      modifiedAt: asset.updatedAt,
      originalFileName: originalFileName,
      taskId: asset.id,
      metadata: UploadTaskMetadata(
        localAssetId: asset.id,
        isLivePhotos: false,
        livePhotoVideoId: livePhotoVideoId ?? '',
        checksum: asset.checksum,
        uploadVisibility: uploadVisibility,
        addsMotion: addsMotion,
        motionRefused: livePhotoVideoId == null,
      ).toJson(),
      fields: fields,
      group: kBackupLivePhotoGroup,
      priority: 0,
      isFavorite: asset.isFavorite,
      requiresWiFi: requiresWiFi,
      cloudId: asset.cloudId,
      adjustmentTime: asset.adjustmentTime?.toIso8601String(),
      latitude: asset.latitude?.toString(),
      longitude: asset.longitude?.toString(),
      metadataItems: uploadVisibility.uploadMetadata,
    );
  }

  Future<({bool isLivePhoto, DeviceAssetFiles? exportedFiles})?> _resolveSource(
    LocalAsset asset,
    UploadVisibility uploadVisibility,
  ) async {
    final nativeFiles = CurrentPlatform.isIOS && uploadVisibility.needsNativeFiles;
    final entity = nativeFiles ? null : await _storageRepository.getAssetEntityForAsset(asset);
    if (entity != null) {
      return (isLivePhoto: entity.isLivePhoto, exportedFiles: null);
    }
    if (!CurrentPlatform.isIOS) {
      return null;
    }
    final exportedFiles = await _deviceAssetFiles?.getFiles(asset.id);
    if (exportedFiles == null) {
      return null;
    }
    return (isLivePhoto: exportedFiles.isLivePhoto, exportedFiles: exportedFiles);
  }

  Future<UploadTask> buildUploadTask(
    File file, {
    required String group,
    required DateTime createdAt,
    required DateTime modifiedAt,
    Map<String, String>? fields,
    String? originalFileName,
    String? taskId,
    String? metadata,
    int? priority,
    bool? isFavorite,
    bool requiresWiFi = true,
    String? cloudId,
    String? adjustmentTime,
    String? latitude,
    String? longitude,
    List<RemoteAssetMetadataItem> metadataItems = const [],
  }) async {
    final serverEndpoint = Store.get(StoreKey.serverEndpoint);
    final url = Uri.parse('$serverEndpoint/assets').toString();
    final headers = ApiService.getRequestHeaders();
    final (baseDirectory, directory, filename) = await Task.split(filePath: file.path);
    final fieldsMap = {
      'filename': originalFileName ?? filename,
      'fileCreatedAt': createdAt.toUtc().toIso8601String(),
      'fileModifiedAt': modifiedAt.toUtc().toIso8601String(),
      'isFavorite': isFavorite?.toString() ?? 'false',
      'duration': '0',
      ...?fields,
      ...uploadMetadataField([
        if (CurrentPlatform.isIOS && cloudId != null)
          RemoteAssetMetadataItem(
            key: RemoteAssetMetadataKey.mobileApp,
            value: RemoteAssetMobileAppMetadata(
              cloudId: cloudId,
              createdAt: createdAt.toIso8601String(),
              adjustmentTime: adjustmentTime,
              latitude: latitude,
              longitude: longitude,
            ),
          ),
        ...metadataItems,
      ]),
    };

    return UploadTask(
      taskId: taskId,
      displayName: originalFileName ?? filename,
      httpRequestMethod: 'POST',
      url: url,
      headers: headers,
      filename: filename,
      fields: fieldsMap,
      baseDirectory: baseDirectory,
      directory: directory,
      fileField: 'assetData',
      metaData: metadata ?? '',
      group: group,
      requiresWiFi: requiresWiFi,
      priority: priority ?? 5,
      updates: Updates.statusAndProgress,
      retries: 3,
    );
  }
}

enum _Fit { now, later, never }

class _QueueLoad {
  _QueueLoad({required this.onWiFi});

  final bool onWiFi;
  int _moving = 0;
  int _waitingForWiFi = 0;

  void add(int cost, {required bool requiresWiFi}) {
    if (requiresWiFi && !onWiFi) {
      _waitingForWiFi += cost;
    } else {
      _moving += cost;
    }
  }

  int ahead({required bool requiresWiFi}) => requiresWiFi ? _moving + _waitingForWiFi : _moving;

  @override
  String toString() => '$_moving moving and $_waitingForWiFi waiting for Wi-Fi';
}

class _UploadOrderGate {
  _UploadOrderGate({required this.onWiFi});

  final bool onWiFi;
  final Set<UploadVisibility> _outstanding = {};

  void queued(UploadVisibility visibility, {required bool requiresWiFi}) {
    if (requiresWiFi && !onWiFi) {
      return;
    }
    _outstanding.add(visibility);
  }

  bool holdsBack(UploadVisibility visibility) => _outstanding.any((earlier) => earlier.rank < visibility.rank);
}

class _VisibleProgress {
  _VisibleProgress(this._onProgress);

  final void Function(int completed, int total) _onProgress;
  final Set<String> _expected = {};
  final Set<String> _completed = {};
  (int, int)? _lastReported;

  void expect(Iterable<String> assetIds) => _expected.addAll(assetIds);

  void complete(String assetId) {
    if (_expected.contains(assetId) && _completed.add(assetId)) {
      report();
    }
  }

  void report() {
    final current = (_completed.length, _expected.length);
    if (current == _lastReported) {
      return;
    }
    _lastReported = current;
    _onProgress(current.$1, current.$2);
  }
}
