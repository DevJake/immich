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
import 'package:immich_mobile/domain/services/upload_failure_report.service.dart';
import 'package:immich_mobile/domain/services/visibility_reconcile.service.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/infrastructure/repositories/backup.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/device_asset_file.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/local_asset.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/storage.repository.dart';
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
    deviceAssetFiles: ref.watch(deviceAssetFileRepositoryProvider),
    failureReports: ref.watch(uploadFailureReportServiceProvider),
    claims: ref.watch(uploadClaimsProvider),
    freeSpace: ref.watch(backgroundWorkerFgServiceProvider).freeTempBytes,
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
  }) = _UploadTaskMetadata;

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'localAssetId': localAssetId,
      'isLivePhotos': isLivePhotos,
      'livePhotoVideoId': livePhotoVideoId,
      'checksum': checksum,
      'uploadVisibility': uploadVisibility.name,
    };
  }

  factory UploadTaskMetadata.fromMap(Map<String, dynamic> map) {
    return UploadTaskMetadata(
      localAssetId: map['localAssetId'] as String,
      isLivePhotos: map['isLivePhotos'] as bool,
      livePhotoVideoId: map['livePhotoVideoId'] as String,
      checksum: map['checksum'] as String?,
      uploadVisibility: UploadVisibility.values.asNameMap()[map['uploadVisibility']] ?? UploadVisibility.timeline,
    );
  }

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
    this._deviceAssetFiles,
    this._failureReports,
    this._failureReportDelay = const Duration(seconds: 5),
    UploadClaims? claims,
    Future<int> Function(String path)? fileSize,
    this._freeSpace,
  }) : _claims = claims ?? UploadClaims(),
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
  final DeviceAssetFileRepository? _deviceAssetFiles;
  final UploadFailureReportService? _failureReports;
  final Duration _failureReportDelay;
  final UploadClaims _claims;
  final Future<int> Function(String path) _fileSize;
  final Future<int?> Function()? _freeSpace;
  static const _enqueueChunkSize = 10;
  final Logger _logger = Logger('BackgroundUploadService');

  final StreamController<TaskStatusUpdate> _taskStatusController = StreamController<TaskStatusUpdate>.broadcast();
  final StreamController<TaskProgressUpdate> _taskProgressController = StreamController<TaskProgressUpdate>.broadcast();

  // ignore: unused-code
  Stream<TaskStatusUpdate> get taskStatusStream => _taskStatusController.stream;
  // ignore: unused-code
  Stream<TaskProgressUpdate> get taskProgressStream => _taskProgressController.stream;

  bool shouldAbortQueuingTasks = false;

  final PrivateUploadFailures _privateFailures = PrivateUploadFailures();
  final Set<String> _pendingPrivateTasks = {};
  Timer? _failureReportTimer;
  String? _handOffUserId;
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
    if (!_taskProgressController.isClosed) {
      _taskProgressController.add(update);
    }
  }

  void _onUploadCallback(TaskStatusUpdate update) {
    if (!_taskStatusController.isClosed) {
      _taskStatusController.add(update);
    }
    unawaited(_handleTaskStatusUpdate(update));
  }

  void dispose() {
    _failureReportTimer?.cancel();
    unawaited(_taskStatusController.close());
    unawaited(_taskProgressController.close());
  }

  Future<List<bool>> enqueueTasks(List<UploadTask> tasks) {
    return _uploadRepository.enqueueBackgroundAll(tasks);
  }

  Future<List<Task>> getActiveTasks(String group) {
    return _uploadRepository.getActiveTasks(group);
  }

  Future<void> startHandOff(String userId) {
    _handOffUserId = userId;
    return _requestTopUp();
  }

  void stopHandOff() {
    _handOffUserId = null;
  }

  Future<void> _requestTopUp() {
    if (_handOffUserId == null) {
      return Future.value();
    }
    final running = _topUp;
    if (running != null) {
      _topUpAgain = true;
      return running;
    }
    final topUp = _runTopUps().whenComplete(() => _topUp = null);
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
          byteCeiling: UploadByteBudget.handOffCeiling,
          keepExporting: () => _handOffUserId == userId,
        );
      } catch (error, stackTrace) {
        _logger.warning("Could not top up the background upload queue", error, stackTrace);
      }
    } while (_topUpAgain);
  }

  Future<void> uploadBackupCandidates(
    String userId, {
    int byteCeiling = UploadByteBudget.processingCeiling,
    void Function(int completed, int total)? onVisibleProgress,
    bool Function()? keepExporting,
  }) async {
    shouldAbortQueuingTasks = false;
    final queued = await _queuedTasks();
    if (queued.isEmpty && _handOffUserId == null) {
      await _storageRepository.clearCache();
    }
    _claims.syncHandedOff(queued.map((task) => task.taskId));

    var queuedCost = 0;
    for (final task in queued) {
      queuedCost += await _tmpCost(task);
    }
    final budget = UploadByteBudget.within(byteCeiling, freeBytes: await _freeBytes());
    if (!budget.wantsMore(queuedCost)) {
      _logger.info("Background upload queue holds $queuedCost of ${budget.limit} bytes, not topping up");
      return;
    }

    await _visibilityReconcile?.reconcileSafely(userId);

    final candidates = [
      for (final candidate in await _backupRepository.getCandidates(userId))
        if (!_claims.isHandedOff(candidate.asset.id)) candidate,
    ];
    if (candidates.isEmpty) {
      _logger.info("No new backup candidates found, finishing background upload");
      return;
    }

    _logger.info("Found ${candidates.length} backup candidates for background tasks");

    final visibleTotal = candidates.where((candidate) => candidate.uploadVisibility.isVisible).length;
    var visibleQueued = 0;
    onVisibleProgress?.call(0, visibleTotal);

    final pending = <UploadTask>[];
    for (final BackupCandidate(:asset, :uploadVisibility) in candidates) {
      if (shouldAbortQueuingTasks || !(keepExporting?.call() ?? true)) {
        break;
      }
      if (!_claims.claimHandOff(asset.id)) {
        continue;
      }
      final task = await getUploadTask(asset, priority: uploadVisibility.priority, uploadVisibility: uploadVisibility);
      if (task == null) {
        _claims.releaseHandOff(asset.id);
        _privateFailures.add(asset.id, uploadVisibility, UploadFailureReason.assetNotFound);
        continue;
      }
      final cost = await _tmpCost(task);
      if (!budget.admits(queuedCost, cost)) {
        _claims.releaseHandOff(asset.id);
        await _discardExport(task);
        break;
      }
      queuedCost += cost;
      pending.add(task);
      if (uploadVisibility.isVisible) {
        onVisibleProgress?.call(++visibleQueued, visibleTotal);
      }
      if (pending.length >= _enqueueChunkSize) {
        await _enqueuePending(pending);
      }
    }
    await _enqueuePending(pending);
    onVisibleProgress?.call(visibleTotal, visibleTotal);
    _reportPrivateFailuresWhenDrained();
  }

  Future<List<Task>> _queuedTasks() async => [
    ...await _uploadRepository.getActiveTasks(kBackupGroup),
    ...await _uploadRepository.getActiveTasks(kBackupLivePhotoGroup),
  ];

  Future<int> _tmpCost(Task task) async => UploadByteBudget.tmpCost(await _fileSize(await task.filePath()));

  Future<int?> _freeBytes() async {
    try {
      return await _freeSpace?.call();
    } catch (error) {
      _logger.warning("Could not read free space", error);
      return null;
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
      if (index >= enqueued.length || !enqueued[index]) {
        _claims.releaseHandOff(task.taskId);
      }
    }
    _trackPrivateTasks(tasks, enqueued);
  }

  Future<void> _discardExport(Task task) async {
    if (!CurrentPlatform.isIOS) {
      return;
    }
    try {
      await File(await task.filePath()).delete();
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

  UploadVisibility? _privateVisibility(Task task) {
    if (task.metaData.isEmpty) {
      return null;
    }
    try {
      final visibility = UploadTaskMetadata.fromJson(task.metaData).uploadVisibility;
      return visibility == UploadVisibility.timeline ? null : visibility;
    } catch (_) {
      return null;
    }
  }

  void _recordPrivateOutcome(TaskStatusUpdate update) {
    final visibility = _privateVisibility(update.task);
    if (visibility == null || !update.status.isFinalState) {
      return;
    }
    final taskId = update.task.taskId;
    switch (update.status) {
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
    _reportPrivateFailuresWhenDrained();

    await _storageRepository.clearCache();
    await _uploadRepository.reset(kBackupGroup);
    await _uploadRepository.deleteDatabaseRecords(kBackupGroup);
    await _uploadRepository.reset(kBackupLivePhotoGroup);
    await _uploadRepository.deleteDatabaseRecords(kBackupLivePhotoGroup);

    final activeTasks = await _uploadRepository.getActiveTasks(kBackupGroup);
    return activeTasks.length;
  }

  Future<void> resume() {
    return _uploadRepository.start();
  }

  Future<void> _handleTaskStatusUpdate(TaskStatusUpdate update) async {
    _recordPrivateOutcome(update);
    if (update.status.isFinalState) {
      if (update.status != TaskStatus.complete) {
        _claims.releaseHandOff(update.task.taskId);
      }
      unawaited(_requestTopUp());
    }
    switch (update.status) {
      case TaskStatus.complete:
        unawaited(_handleLivePhoto(update));
        unawaited(_stackEditedAsset(update));

        if (CurrentPlatform.isIOS) {
          try {
            final path = await update.task.filePath();
            await File(path).delete();
          } catch (e) {
            _logger.severe('Error deleting file path for iOS: $e');
          }
        }

      default:
        break;
    }
  }

  Future<void> _handleLivePhoto(TaskStatusUpdate update) async {
    try {
      if (update.task.metaData.isEmpty || update.task.metaData == '') {
        return;
      }

      final metadata = UploadTaskMetadata.fromJson(update.task.metaData);
      if (!metadata.isLivePhotos) {
        return;
      }

      if (update.responseBody == null || update.responseBody!.isEmpty) {
        return;
      }
      final response = jsonDecode(update.responseBody!);

      final localAsset = await _localAssetRepository.getById(metadata.localAssetId);
      if (localAsset == null) {
        return;
      }

      final uploadTask = await getLivePhotoUploadTask(
        localAsset,
        response['id'] as String,
        uploadVisibility: metadata.uploadVisibility,
      );

      if (uploadTask == null) {
        _failLivePhotoStill(metadata, UploadFailureReason.assetNotFound);
        return;
      }

      _trackPrivateTasks([uploadTask], await enqueueTasks([uploadTask]));
    } catch (error, stackTrace) {
      dPrint(() => "Error handling live photo upload task: $error $stackTrace");
      if (update.task.metaData.isNotEmpty) {
        _failLivePhotoStill(UploadTaskMetadata.fromJson(update.task.metaData), UploadFailureReason.failed);
      }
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
      if (metadata.isLivePhotos) {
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
  }) async {
    final source = await _resolveSource(asset, uploadVisibility);
    if (source == null) {
      _logger.warning("Asset entity not found for ${asset.id} - ${asset.name}");
      return null;
    }
    final (:isLivePhoto, :exportedFiles) = source;

    File? file;

    if (exportedFiles != null) {
      file = isLivePhoto ? exportedFiles.motionFile : exportedFiles.file;
    } else if (isLivePhoto) {
      file = await _storageRepository.getMotionFileForAsset(asset);
    } else {
      file = await _storageRepository.getFileForAsset(asset.id);
    }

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
    String livePhotoVideoId, {
    UploadVisibility uploadVisibility = UploadVisibility.timeline,
  }) async {
    final source = await _resolveSource(asset, uploadVisibility);
    if (source == null) {
      return null;
    }

    final file = source.exportedFiles?.file ?? await _storageRepository.getFileForAsset(asset.id);
    if (file == null) {
      return null;
    }

    final fields = {'livePhotoVideoId': livePhotoVideoId, ...uploadVisibility.uploadFields};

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
        livePhotoVideoId: livePhotoVideoId,
        checksum: asset.checksum,
        uploadVisibility: uploadVisibility,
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
