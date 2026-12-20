import 'package:flutter/foundation.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

part 'local_album.model.freezed.dart';

enum BackupSelection { selected, none, excluded }

enum LocalAlbumKind { user, smart, cloudShared, hidden }

@freezed
abstract class LocalAlbum with _$LocalAlbum {
  const factory LocalAlbum({
    required String id,
    required String name,
    required DateTime updatedAt,
    @Default(0) int assetCount,
    @Default(BackupSelection.selected) BackupSelection backupSelection,
    @Default(false) bool isIosSharedAlbum,
    @Default(LocalAlbumKind.user) LocalAlbumKind kind,
    String? linkedRemoteAlbumId,
  }) = _LocalAlbum;
}
