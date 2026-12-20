import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/infrastructure/repositories/upload_temp_file.repository.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory temp;
  late Directory exportRoot;
  late UploadTempFileRepository sut;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('upload-temp-files');
    exportRoot = Directory(p.join(temp.path, UploadTempFileRepository.exportFolderName));
    sut = UploadTempFileRepository(exportRoot: exportRoot);
  });

  tearDown(() => temp.delete(recursive: true));

  Future<File> export(String folder, String name, {Duration age = Duration.zero}) async {
    final file = File(p.join(exportRoot.path, folder, name));
    await file.create(recursive: true);
    await file.setLastModified(DateTime.now().subtract(age));
    return file;
  }

  test('temp files: discarding one file of a native export removes the whole export, still and motion', () async {
    final still = await export('a', 'IMG_0001.HEIC');
    final motion = await export('a', p.join('motion', 'IMG_0001.MOV'));
    final other = await export('b', 'IMG_0002.HEIC');

    await sut.discard(motion.path);

    expect(still.existsSync(), isFalse);
    expect(Directory(p.join(exportRoot.path, 'a')).existsSync(), isFalse);
    expect(other.existsSync(), isTrue);
  });

  test('temp files: discarding a file outside the export folder deletes only that file', () async {
    final file = File(p.join(temp.path, 'photo_manager', 'IMG_0003.JPG'));
    await file.create(recursive: true);
    final sibling = File(p.join(temp.path, 'photo_manager', 'IMG_0004.JPG'));
    await sibling.create(recursive: true);

    await sut.discard(file.path);

    expect(file.existsSync(), isFalse);
    expect(sibling.existsSync(), isTrue);
  });

  test('temp files: discarding a file that is already gone does not throw', () async {
    await expectLater(sut.discard(p.join(exportRoot.path, 'gone', 'IMG.HEIC')), completes);
  });

  test('temp files: stale exports no queued upload needs are swept, recent and queued ones are kept', () async {
    const stale = Duration(hours: 7);
    final queued = await export('queued', 'IMG_0005.HEIC', age: stale);
    await export('leftover', 'IMG_0006.HEIC', age: stale);
    final recent = await export('recent', 'IMG_0007.HEIC');

    final swept = await sut.sweepStaleExports(keepPaths: {queued.path});

    expect(swept, 1);
    expect(queued.existsSync(), isTrue);
    expect(recent.existsSync(), isTrue);
    expect(Directory(p.join(exportRoot.path, 'leftover')).existsSync(), isFalse);
  });

  test('temp files: sweeping with no export folder finds nothing', () async {
    expect(await sut.sweepStaleExports(keepPaths: const {}), 0);
  });
}
