import 'dart:io';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

final uploadTempFileRepositoryProvider = Provider((_) => UploadTempFileRepository());

class UploadTempFileRepository {
  UploadTempFileRepository({Directory? exportRoot})
    : _exportRoot = exportRoot ?? Directory(p.join(Directory.systemTemp.path, exportFolderName));

  static const exportFolderName = 'immich-asset-files';
  static const staleExportAge = Duration(hours: 6);

  final Directory _exportRoot;
  final Logger _log = Logger('UploadTempFileRepository');

  static String? exportFolderOf(String path) {
    final parts = p.split(path);
    final root = parts.lastIndexOf(exportFolderName);
    if (root < 0 || root + 2 >= parts.length) {
      return null;
    }
    return p.joinAll(parts.take(root + 2));
  }

  Future<void> discard(String path) async {
    try {
      final exportFolder = exportFolderOf(path);
      if (exportFolder != null) {
        final directory = Directory(exportFolder);
        if (directory.existsSync()) {
          await directory.delete(recursive: true);
        }
        return;
      }
      final file = File(path);
      if (file.existsSync()) {
        await file.delete();
      }
    } catch (error) {
      _log.warning("Could not discard the upload file $path", error);
    }
  }

  Future<int> sweepStaleExports({required Set<String> keepPaths, Duration olderThan = staleExportAge}) async {
    if (!_exportRoot.existsSync()) {
      return 0;
    }
    final kept = {for (final path in keepPaths) exportFolderOf(path)}.nonNulls.map(p.basename).toSet();
    final cutoff = DateTime.now().subtract(olderThan);
    var swept = 0;
    await for (final entry in _exportRoot.list(followLinks: false)) {
      if (entry is! Directory || kept.contains(p.basename(entry.path))) {
        continue;
      }
      try {
        if (await _modifiedSince(entry, cutoff)) {
          continue;
        }
        await entry.delete(recursive: true);
        swept++;
      } catch (error) {
        _log.warning("Could not sweep the stale export ${entry.path}", error);
      }
    }
    if (swept > 0) {
      _log.info("Swept $swept stale upload exports");
    }
    return swept;
  }

  Future<bool> _modifiedSince(Directory directory, DateTime cutoff) async {
    await for (final entry in directory.list(recursive: true, followLinks: false)) {
      if (entry is File && entry.lastModifiedSync().isAfter(cutoff)) {
        return true;
      }
    }
    return false;
  }
}
