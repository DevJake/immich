import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/server/activity.dart';
import 'package:immich_mobile/data/server/errors.dart';
import 'package:immich_mobile/data/store/util/cache.dart';
import 'package:immich_mobile/models/activities/activity.model.dart';
import 'package:logging/logging.dart';

final _log = Logger("ActivityStore");

typedef ActivityScope = (String albumId, String? assetId);

extension type const ActivityStore._(Provider<ActivityMutations> _provider) implements Provider<ActivityMutations> {
  static final ActivityStore instance = ActivityStore._(Provider((ref) => ActivityMutations._(ref)));

  CacheListQuery<Activity, ActivityScope> list(String albumId, {String? assetId}) => _cache.family((albumId, assetId));
}

final _cache = _ActivityCache();

class _ActivityCache extends StoreCache<Activity, ActivityScope> {
  @override
  Future<List<Activity>> fetch(Ref ref, ActivityScope scope) async {
    try {
      return await ref.watch(activityApiRepositoryProvider).getAll(scope.$1, assetId: scope.$2);
    } catch (error, stack) {
      _log.severe("Failed to get all activities for album ${scope.$1}", error, stack);
      return const [];
    }
  }

  @override
  Object identity(Activity item) => item.id;

  @override
  bool shouldContain(ActivityScope scope, Activity item) =>
      scope.$1 == item.albumId && (scope.$2 == null || scope.$2 == item.assetId);
}

class ActivityMutations extends CachedStoreMutations<Activity, ActivityScope> {
  ActivityMutations._(Ref ref) : super(ref, _cache);

  Future<Activity> addComment(String albumId, String comment, {String? assetId}) async {
    try {
      final activity = await read(
        activityApiRepositoryProvider,
      ).create(albumId, ActivityType.comment, assetId: assetId, comment: comment);
      cacheUpsert(activity);
      return activity;
    } catch (error, stack) {
      _log.severe("Failed to create comment for album $albumId", error, stack);
      rethrow;
    }
  }

  Future<Activity> addLike(String albumId, {String? assetId}) async {
    try {
      final activity = await read(activityApiRepositoryProvider).create(albumId, ActivityType.like, assetId: assetId);
      cacheUpsert(activity);
      return activity;
    } catch (error, stack) {
      _log.severe("Failed to create like for album $albumId", error, stack);
      rethrow;
    }
  }

  Future<void> remove(Activity activity) async {
    try {
      await read(activityApiRepositoryProvider).delete(activity.id);
    } on NoResponseDtoError {
    } catch (error, stack) {
      _log.severe("Failed to delete activity", error, stack);
      rethrow;
    }

    cacheRemove(activity.id);
  }
}
