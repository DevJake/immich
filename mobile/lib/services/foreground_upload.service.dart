import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/domain/models/asset/asset_metadata.model.dart';
import 'package:immich_mobile/domain/models/asset/base_asset.model.dart' hide AssetVisibility;
import 'package:immich_mobile/domain/models/backup/backup_candidate.model.dart';
import 'package:immich_mobile/domain/models/backup/private_upload_failures.model.dart';
import 'package:immich_mobile/domain/models/backup/upload_claims.model.dart';
import 'package:immich_mobile/domain/models/backup/upload_network_policy.model.dart';
import 'package:immich_mobile/domain/models/backup/upload_visibility.model.dart';
import 'package:immich_mobile/domain/services/asset.service.dart';
import 'package:immich_mobile/domain/services/server_hold.service.dart';
import 'package:immich_mobile/domain/services/upload_failure_report.service.dart';
import 'package:immich_mobile/domain/services/visibility_reconcile.service.dart';
import 'package:immich_mobile/extensions/network_capability_extensions.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/generated/translations.g.dart';
import 'package:immich_mobile/infrastructure/repositories/backup.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/device_asset_file.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/storage.repository.dart';
import 'package:immich_mobile/platform/connectivity_api.g.dart';
import 'package:immich_mobile/providers/api.provider.dart';
import 'package:immich_mobile/providers/backup/backup_check_in.provider.dart';
import 'package:immich_mobile/providers/backup/upload_claims.provider.dart';
import 'package:immich_mobile/providers/infrastructure/asset.provider.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/infrastructure/platform.provider.dart';
import 'package:immich_mobile/providers/infrastructure/storage.provider.dart';
import 'package:immich_mobile/repositories/asset_media.repository.dart';
import 'package:immich_mobile/repositories/upload.repository.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:photo_manager/photo_manager.dart' show PMProgressHandler;

class UploadCallbacks {
  final void Function(String id, String filename, int bytes, int totalBytes)? onProgress;
  final void Function(String localId, String remoteId)? onSuccess;
  final void Function(String id, String errorMessage)? onError;
  final void Function(String id, double progress)? onICloudProgress;
  final void Function(String id)? onMotionRefused;

  const UploadCallbacks({this.onProgress, this.onSuccess, this.onError, this.onICloudProgress, this.onMotionRefused});
}

final foregroundUploadServiceProvider = Provider((ref) {
  // ignore: dispose-provided-instances
  return ForegroundUploadService(
    ref.watch(uploadRepositoryProvider),
    ref.watch(storageRepositoryProvider),
    ref.watch(driftProvider).backupRepository,
    ref.watch(connectivityApiProvider),
    ref.watch(assetMediaRepositoryProvider),
    ref.watch(assetServiceProvider),
    visibilityReconcile: ref.watch(visibilityReconcileServiceProvider),
    serverHold: ref.watch(serverHoldServiceProvider),
    deviceAssetFiles: ref.watch(deviceAssetFileRepositoryProvider),
    failureReports: ref.watch(uploadFailureReportServiceProvider),
    claims: ref.watch(uploadClaimsProvider),
    onTimelineUpload: ref.watch(backupCheckInServiceProvider).recordTimelineUpload,
    isServerReachable: ref.watch(apiServiceProvider).isServerReachable,
  );
});

class ForegroundUploadService {
  ForegroundUploadService(
    this._uploadRepository,
    this._storageRepository,
    this._backupRepository,
    this._connectivityApi,
    this._assetMediaRepository,
    this._assetService, {
    this._visibilityReconcile,
    this._serverHold,
    this._deviceAssetFiles,
    this._failureReports,
    this._claims,
    this._onTimelineUpload,
    this._isServerReachable,
  });

  final UploadRepository _uploadRepository;
  final StorageRepository _storageRepository;
  final BackupRepository _backupRepository;
  final ConnectivityApi _connectivityApi;
  final AssetMediaRepository _assetMediaRepository;
  final AssetService _assetService;
  final VisibilityReconcileService? _visibilityReconcile;
  final ServerHoldService? _serverHold;
  final DeviceAssetFileRepository? _deviceAssetFiles;
  final UploadFailureReportService? _failureReports;
  final UploadClaims? _claims;
  final Future<void> Function()? _onTimelineUpload;
  final Future<bool> Function()? _isServerReachable;
  final Logger _logger = Logger('ForegroundUploadService');

  static const _quotaExceeded = UploadRepository.quotaExceeded;
  static const _failuresBeforeServerCheck = 3;

  int _failuresInARow = 0;

  bool shouldAbortUpload = false;

  Future<({int total, int remainder, int processing})> getBackupCounts(String userId) {
    return _backupRepository.getAllCounts(userId);
  }

  Future<List<LocalAsset>> getBackupCandidates(String userId, {bool onlyHashed = true}) async {
    final candidates = await _backupRepository.getCandidates(userId, onlyHashed: onlyHashed);
    return candidates.map((candidate) => candidate.asset).toList();
  }

  Future<void> uploadCandidates(
    String userId,
    Completer<void> cancelToken, {
    UploadCallbacks callbacks = const UploadCallbacks(),
    bool useSequentialUpload = false,
  }) async {
    await _serverHold?.recheckDaily(userId);
    await _visibilityReconcile?.reconcileSafely(userId);
    _claims?.resetInProcess();

    final candidates = [
      ...await _backupRepository.getCandidates(userId),
      ...await _backupRepository.getMissingMotionCandidates(userId),
    ]..sort(BackupCandidate.compareUploadOrder);
    if (candidates.isEmpty) {
      return;
    }

    final privateFailures = PrivateUploadFailures();
    if (useSequentialUpload) {
      await _uploadSequentially(
        items: candidates,
        cancelToken: cancelToken,
        callbacks: callbacks,
        privateFailures: privateFailures,
      );
    } else {
      await _executeWithWorkerPool<BackupCandidate>(
        items: candidates,
        cancelToken: cancelToken,
        processItem: (candidate) async {
          if (!await _mayUploadInProcess(candidate.asset)) {
            return;
          }
          await _uploadCandidate(candidate, cancelToken, callbacks, privateFailures);
        },
      );
    }
    await _failureReports?.report(privateFailures);
  }

  UploadCallbacks _recordingPrivateFailures(
    UploadCallbacks callbacks,
    UploadVisibility uploadVisibility,
    Completer<void> cancelToken,
    PrivateUploadFailures failures,
  ) {
    if (uploadVisibility == UploadVisibility.timeline) {
      return _recordingTimelineUploads(callbacks);
    }
    final t = StaticTranslations.instance;
    final assetNotFoundMessages = {
      t.asset_not_found_on_device_android,
      t.asset_not_found_on_device_ios,
      t.asset_not_found_on_icloud,
    };
    return UploadCallbacks(
      onProgress: callbacks.onProgress,
      onICloudProgress: callbacks.onICloudProgress,
      onSuccess: (localId, remoteId) {
        failures.succeed(localId);
        callbacks.onSuccess?.call(localId, remoteId);
      },
      onMotionRefused: (localId) => failures.add(localId, uploadVisibility, UploadFailureReason.motionRefused),
      onError: (localId, errorMessage) {
        if (!cancelToken.isCompleted) {
          final reason = UploadFailureReason.fromUploadError(
            errorMessage,
            assetNotFoundMessages: assetNotFoundMessages,
          );
          failures.add(localId, uploadVisibility, reason);
        }
        callbacks.onError?.call(localId, errorMessage);
      },
    );
  }

  UploadCallbacks _recordingTimelineUploads(UploadCallbacks callbacks) {
    final onTimelineUpload = _onTimelineUpload;
    if (onTimelineUpload == null) {
      return callbacks;
    }
    return UploadCallbacks(
      onProgress: callbacks.onProgress,
      onICloudProgress: callbacks.onICloudProgress,
      onError: callbacks.onError,
      onSuccess: (localId, remoteId) {
        unawaited(onTimelineUpload());
        callbacks.onSuccess?.call(localId, remoteId);
      },
    );
  }

  Future<void> _uploadSequentially({
    required List<BackupCandidate> items,
    required Completer<void> cancelToken,
    required UploadCallbacks callbacks,
    required PrivateUploadFailures privateFailures,
  }) async {
    await _clearCacheUnlessQueuedInBackground();
    shouldAbortUpload = false;

    for (final candidate in items) {
      if (shouldAbortUpload || cancelToken.isCompleted) {
        break;
      }

      if (!await _mayUploadInProcess(candidate.asset)) {
        continue;
      }

      await _uploadCandidate(candidate, cancelToken, callbacks, privateFailures);
    }
  }

  Future<void> _uploadCandidate(
    BackupCandidate candidate,
    Completer<void> cancelToken,
    UploadCallbacks callbacks,
    PrivateUploadFailures privateFailures,
  ) {
    final shown = candidate.addsMotion ? const UploadCallbacks() : callbacks;
    return uploadSingleAsset(
      candidate.asset,
      cancelToken,
      callbacks: _recordingPrivateFailures(shown, candidate.uploadVisibility, cancelToken, privateFailures),
      uploadVisibility: candidate.uploadVisibility,
      addsMotion: candidate.addsMotion,
    );
  }

  Future<void> uploadManual(
    List<LocalAsset> localAssets, {
    Completer<void>? cancelToken,
    UploadCallbacks callbacks = const UploadCallbacks(),
  }) async {
    if (localAssets.isEmpty) {
      return;
    }

    await _executeWithWorkerPool<LocalAsset>(
      items: localAssets,
      cancelToken: cancelToken,
      processItem: (asset) => uploadSingleAsset(asset, cancelToken, callbacks: callbacks),
    );
  }

  Future<void> uploadShareIntent(
    List<File> files, {
    Completer<void>? cancelToken,
    void Function(String fileId, int bytes, int totalBytes)? onProgress,
    void Function(String fileId, String remoteAssetId)? onSuccess,
    void Function(String fileId, String errorMessage)? onError,
  }) async {
    if (files.isEmpty) {
      return;
    }
    await _executeWithWorkerPool<File>(
      items: files,
      cancelToken: cancelToken,
      processItem: (file) async {
        final fileId = p.hash(file.path).toString();

        final result = await _uploadSingleFile(
          file,
          fileId: fileId,
          cancelToken: cancelToken,
          onProgress: (bytes, totalBytes) => onProgress?.call(fileId, bytes, totalBytes),
        );

        if (result.isSuccess) {
          onSuccess?.call(fileId, result.remoteAssetId!);
        } else if (!result.isCancelled && result.errorMessage != null) {
          _logger.warning("Error(${result.statusCode}) uploading $fileId", result.error ?? result.errorMessage);
          onError?.call(fileId, result.errorMessage!);
        }
      },
    );
  }

  void cancel() {
    shouldAbortUpload = true;
  }

  Future<void> _executeWithWorkerPool<T>({
    required List<T> items,
    required Completer<void>? cancelToken,
    required Future<void> Function(T item) processItem,
    int concurrentWorkers = 3,
  }) async {
    await _clearCacheUnlessQueuedInBackground();
    shouldAbortUpload = false;

    int currentIndex = 0;

    Future<void> worker() async {
      while (true) {
        if (shouldAbortUpload || (cancelToken != null && cancelToken.isCompleted)) {
          break;
        }

        final index = currentIndex;
        if (index >= items.length) {
          break;
        }
        currentIndex++;

        final item = items[index];

        await processItem(item);
      }
    }

    final workerFutures = <Future<void>>[];
    for (int i = 0; i < concurrentWorkers; i++) {
      workerFutures.add(worker());
    }

    await Future.wait(workerFutures);
  }

  @visibleForTesting
  Future<void> uploadSingleAsset(
    LocalAsset asset,
    Completer<void>? cancelToken, {
    required UploadCallbacks callbacks,
    UploadVisibility uploadVisibility = UploadVisibility.timeline,
    bool addsMotion = false,
  }) async {
    final t = StaticTranslations.instance;
    final assetNotFoundOnDevice = CurrentPlatform.isAndroid
        ? t.asset_not_found_on_device_android
        : t.asset_not_found_on_device_ios;
    File? file;
    File? livePhotoFile;

    try {
      final remoteId = addsMotion ? null : (await _assetService.getLocalAsset(asset.id))?.remoteId;
      if (remoteId != null) {
        await _handleUploadSuccess(asset, remoteId, callbacks);
        return;
      }

      final nativeFiles = CurrentPlatform.isIOS && uploadVisibility.needsNativeFiles;
      final entity = nativeFiles ? null : await _storageRepository.getAssetEntityForAsset(asset);
      final exportedFiles = entity == null && CurrentPlatform.isIOS
          ? await _deviceAssetFiles?.getFiles(asset.id)
          : null;
      if (entity == null && exportedFiles == null) {
        callbacks.onError?.call(asset.localId!, assetNotFoundOnDevice);
        return;
      }
      final isLivePhoto = exportedFiles?.isLivePhoto ?? entity!.isLivePhoto;
      final mayNeedMotionExport = CurrentPlatform.isIOS && isLivePhoto && exportedFiles == null;

      if (exportedFiles != null) {
        file = exportedFiles.file;
        livePhotoFile = exportedFiles.motionFile;
      } else if (CurrentPlatform.isIOS && !await _storageRepository.isAssetAvailableLocally(asset.id)) {
        _logger.info("Loading iCloud asset ${asset.id} - ${asset.name}");

        PMProgressHandler? progressHandler;
        StreamSubscription? progressSubscription;

        progressHandler = PMProgressHandler();
        progressSubscription = progressHandler.stream.listen((event) {
          callbacks.onICloudProgress?.call(asset.localId!, event.progress);
        });

        try {
          file = await _storageRepository.loadFileFromCloud(asset.id, progressHandler: progressHandler);
          if (isLivePhoto) {
            livePhotoFile = await _storageRepository.loadMotionFileFromCloud(
              asset.id,
              progressHandler: progressHandler,
            );
          }
        } finally {
          await progressSubscription.cancel();
        }
      } else {
        file = await _storageRepository.getFileForAsset(asset.id);
        if (file == null) {
          _logger.warning("Failed to get file ${asset.id} - ${asset.name}");
          callbacks.onError?.call(asset.localId!, assetNotFoundOnDevice);
          return;
        }

        if (isLivePhoto) {
          livePhotoFile = await _storageRepository.getMotionFileForAsset(asset);
          if (livePhotoFile == null && !mayNeedMotionExport) {
            _logger.warning("Failed to obtain motion part of the livePhoto - ${asset.name}");
            callbacks.onError?.call(asset.localId!, assetNotFoundOnDevice);
          }
        }
      }

      if (file == null) {
        _logger.warning("Failed to obtain file from iCloud for asset ${asset.id} - ${asset.name}");
        callbacks.onError?.call(asset.localId!, t.asset_not_found_on_icloud);
        return;
      }

      if (mayNeedMotionExport && livePhotoFile == null) {
        final completeFiles = await _deviceAssetFiles?.getFiles(asset.id);
        if (completeFiles == null) {
          _logger.warning("Keeping ${asset.id} back, its motion part cannot be read");
          callbacks.onError?.call(asset.localId!, assetNotFoundOnDevice);
          return;
        }
        await _deleteQuietly(file);
        file = completeFiles.file;
        livePhotoFile = completeFiles.motionFile;
      }

      if (addsMotion && livePhotoFile == null) {
        _logger.warning("The server has no video for ${asset.id} and neither has the phone");
        _claims?.markAnswered(asset.id, asset.checksum);
        callbacks.onError?.call(asset.localId!, assetNotFoundOnDevice);
        return;
      }

      final fileName = await _assetMediaRepository.getOriginalFilename(asset.id) ?? asset.name;
      final extension = p.extension(file.path).isNotEmpty ? p.extension(file.path) : p.extension(asset.name);
      final originalFileName = p.setExtension(fileName, extension);
      if (await _backupRepository.markIfUnsupported(asset.id, extension)) {
        _logger.info("Skipping ${asset.id}, the server does not accept $originalFileName");
        callbacks.onError?.call(asset.localId!, t.unsupported_file_type(file: originalFileName, type: extension));
        return;
      }

      final fields = {
        'fileCreatedAt': asset.createdAt.toUtc().toIso8601String(),
        'fileModifiedAt': asset.updatedAt.toUtc().toIso8601String(),
        'isFavorite': asset.isFavorite.toString(),
        'duration': (asset.durationMs ?? 0).toString(),
        ...uploadVisibility.uploadFields,
      };

      String? livePhotoVideoId;
      var motionRefused = false;
      if (isLivePhoto && livePhotoFile != null) {
        final livePhotoTitle = p.setExtension(originalFileName, p.extension(livePhotoFile.path));

        final onProgress = callbacks.onProgress;
        final livePhotoResult = await _uploadRepository.uploadFile(
          file: livePhotoFile,
          originalFileName: livePhotoTitle,
          fields: {
            ...fields,
            'visibility': uploadVisibility.motionPartVisibility.name,
            ...uploadMetadataField(uploadVisibility.uploadMetadata),
          },
          cancelToken: cancelToken,
          onProgress: onProgress != null
              ? (bytes, totalBytes) => onProgress(asset.localId!, livePhotoTitle, bytes, totalBytes)
              : null,
          logContext: 'livePhotoVideo[${asset.localId}]',
        );

        if (livePhotoResult.isSuccess && livePhotoResult.remoteAssetId != null) {
          livePhotoVideoId = livePhotoResult.remoteAssetId;
        } else if (!_refusesFile(livePhotoResult)) {
          await _reportFailedUpload(asset, livePhotoTitle, livePhotoResult, callbacks);
          return;
        } else {
          motionRefused = true;
          _logger.severe("Error(${livePhotoResult.statusCode}), the server refused the video of ${asset.id}");
          if (addsMotion) {
            _claims?.markAnswered(asset.id, asset.checksum);
            callbacks.onMotionRefused?.call(asset.localId!);
            return;
          }
        }
      }

      if (livePhotoVideoId != null) {
        fields['livePhotoVideoId'] = livePhotoVideoId;
      }

      fields.addAll(
        uploadMetadataField([
          if (CurrentPlatform.isIOS && asset.cloudId != null)
            RemoteAssetMetadataItem(
              key: RemoteAssetMetadataKey.mobileApp,
              value: RemoteAssetMobileAppMetadata(
                cloudId: asset.cloudId,
                createdAt: asset.createdAt.toIso8601String(),
                adjustmentTime: asset.adjustmentTime?.toIso8601String(),
                latitude: asset.latitude?.toString(),
                longitude: asset.longitude?.toString(),
              ),
            ),
          ...uploadVisibility.uploadMetadata,
        ]),
      );

      final onProgress = callbacks.onProgress;
      final result = await _uploadRepository.uploadFile(
        file: file,
        originalFileName: originalFileName,
        fields: fields,
        cancelToken: cancelToken,
        onProgress: onProgress != null
            ? (bytes, totalBytes) => onProgress(asset.localId!, originalFileName, bytes, totalBytes)
            : null,
        logContext: 'asset[${asset.localId}]',
      );

      if (result.isSuccess && result.remoteAssetId != null) {
        _failuresInARow = 0;
        _claims?.markAnswered(asset.id, asset.checksum);
        if (addsMotion) {
          callbacks.onSuccess?.call(asset.localId!, result.remoteAssetId!);
        } else {
          await _handleUploadSuccess(asset, result.remoteAssetId!, callbacks);
        }
        if (motionRefused) {
          callbacks.onMotionRefused?.call(asset.localId!);
        }
      } else {
        if (_refusesFile(result)) {
          _claims?.markAnswered(asset.id, asset.checksum);
        }
        await _reportFailedUpload(asset, originalFileName, result, callbacks);
      }
    } catch (error, stackTrace) {
      _logger.severe(() => "Error backup asset: $error", stackTrace);
      callbacks.onError?.call(asset.localId!, error.toString());
    } finally {
      if (Platform.isIOS) {
        try {
          await file?.delete();
          await livePhotoFile?.delete();
        } catch (error, stackTrace) {
          _logger.severe(() => "ERROR deleting file: $error", stackTrace);
        }
      }
    }
  }

  static bool _refusesFile(UploadResult result) =>
      UploadRepository.fileRefusedStatuses.contains(result.statusCode) && result.errorMessage != _quotaExceeded;

  Future<void> _stopWhenServerIsGone(UploadResult result) async {
    final statusCode = result.statusCode;
    if (statusCode == HttpStatus.unauthorized) {
      _logger.warning("The server rejected the login, ending this pass");
      shouldAbortUpload = true;
      return;
    }
    if (statusCode != null && statusCode < HttpStatus.internalServerError) {
      _failuresInARow = 0;
      return;
    }
    _failuresInARow++;
    if (_failuresInARow < _failuresBeforeServerCheck) {
      return;
    }
    _failuresInARow = 0;
    if (!(await _isServerReachable?.call() ?? true)) {
      _logger.warning("The server cannot be reached, ending this pass");
      shouldAbortUpload = true;
    }
  }

  Future<void> _reportFailedUpload(
    LocalAsset asset,
    String fileName,
    UploadResult result,
    UploadCallbacks callbacks,
  ) async {
    if (result.isCancelled) {
      shouldAbortUpload = true;
      return;
    }
    final errorMessage = result.errorMessage;
    if (errorMessage == null) {
      return;
    }
    _logger.severe(
      () => "Error(${result.statusCode}) uploading ${asset.localId} | $fileName | Created on ${asset.createdAt}",
      result.error ?? errorMessage,
    );
    callbacks.onError?.call(asset.localId!, errorMessage);
    if (errorMessage == _quotaExceeded) {
      shouldAbortUpload = true;
    }
    await _stopWhenServerIsGone(result);
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      await file.delete();
    } catch (error) {
      _logger.fine("Could not delete ${file.path}: $error");
    }
  }

  Future<void> _handleUploadSuccess(LocalAsset asset, String remoteId, UploadCallbacks callbacks) async {
    callbacks.onSuccess?.call(asset.localId!, remoteId);
    try {
      await _assetService.stackEditedUpload(asset.localId!, remoteId, asset.checksum);
    } catch (error) {
      _logger.warning("Failed to stack the upload of ${asset.localId}: $error");
    }
  }

  Future<UploadResult> _uploadSingleFile(
    File file, {
    required String fileId,
    required Completer<void>? cancelToken,
    void Function(int bytes, int totalBytes)? onProgress,
  }) async {
    try {
      // ignore: avoid_slow_async_io
      final stats = await file.stat();
      final fileCreatedAt = stats.changed;
      final fileModifiedAt = stats.modified;
      final filename = p.basename(file.path);

      final fields = {
        'fileCreatedAt': fileCreatedAt.toUtc().toIso8601String(),
        'fileModifiedAt': fileModifiedAt.toUtc().toIso8601String(),
        'isFavorite': 'false',
        'duration': '0',
      };

      return await _uploadRepository.uploadFile(
        file: file,
        originalFileName: filename,
        fields: fields,
        cancelToken: cancelToken,
        onProgress: onProgress,
        logContext: 'shareIntent[$fileId]',
      );
    } catch (e) {
      return UploadResult.error(errorMessage: e.toString());
    }
  }

  Future<bool> _mayUploadInProcess(LocalAsset asset) async {
    if (_claims?.isAnswered(asset.id, asset.checksum) ?? false) {
      return false;
    }
    if (UploadNetworkPolicy.requiresWiFi(asset) && !await _hasWifi()) {
      _logger.info("Skipping ${asset.id} until Wi-Fi is back");
      return false;
    }
    return _claims?.claimInProcess(asset.id) ?? true;
  }

  Future<bool> _hasWifi() async {
    final networkCapabilities = await _connectivityApi.getCapabilities();
    return networkCapabilities.isUnmetered;
  }

  Future<void> _clearCacheUnlessQueuedInBackground() async {
    if (CurrentPlatform.isIOS) {
      return;
    }
    await _storageRepository.clearCache();
  }
}
