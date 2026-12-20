import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/server/tag.dart';
import 'package:immich_mobile/data/store/util/cache.dart';
import 'package:immich_mobile/domain/models/tag.model.dart';
import 'package:immich_mobile/providers/infrastructure/asset.provider.dart';
import 'package:logging/logging.dart';

final _log = Logger("TagStore");

extension type const TagStore._(Provider<TagMutations> _provider) implements Provider<TagMutations> {
  static final TagStore instance = TagStore._(Provider((ref) => TagMutations._(ref)));

  AutoDisposeFutureProvider<List<Tag>> all() => _allProvider;

  AutoDisposeFutureProviderFamily<List<Tag>, String> get forAsset => _forAssetProvider;
}

final _allProvider = FutureProvider.autoDispose<List<Tag>>((ref) async {
  try {
    return await ref.watch(tagApiRepositoryProvider).getAll();
  } catch (error, stack) {
    _log.severe("Failed to get all tags", error, stack);
    return const [];
  }
});

final _forAssetProvider = FutureProvider.autoDispose.family<List<Tag>, String>(
  (ref, assetId) => ref.watch(assetServiceProvider).getTags(assetId),
);

class TagMutations extends StoreMutations {
  const TagMutations._(super.ref);

  Future<List<Tag>> upsert(List<String> values) async {
    try {
      return await read(tagApiRepositoryProvider).upsert(values);
    } catch (error, stack) {
      _log.severe("Failed to upsert tags", error, stack);
      rethrow;
    }
  }

  Future<int> applyToAssets(List<String> assetIds, List<String> tagIds) async {
    try {
      return await read(tagApiRepositoryProvider).bulkTagAssets(assetIds, tagIds);
    } catch (error, stack) {
      _log.severe("Failed to tag assets", error, stack);
      rethrow;
    }
  }

  Future<int> removeFromAssets(String tagId, List<String> assetIds) async {
    try {
      return await read(tagApiRepositoryProvider).untagAssets(tagId, assetIds);
    } catch (error, stack) {
      _log.severe("Failed to untag assets", error, stack);
      rethrow;
    }
  }
}
