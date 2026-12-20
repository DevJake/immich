import 'package:collection/collection.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/data/store/util/cache.dart';
import 'package:immich_mobile/domain/models/user_metadata.model.dart';
import 'package:immich_mobile/providers/infrastructure/db.provider.dart';
import 'package:immich_mobile/providers/user.provider.dart';

extension type const UserMetadataStore._(Provider<UserMetadataMutations> _provider)
    implements Provider<UserMetadataMutations> {
  static final UserMetadataStore instance = UserMetadataStore._(Provider((ref) => UserMetadataMutations._(ref)));

  StreamProvider<Preferences?> preferences() => _preferencesProvider;
}

final _preferencesProvider = StreamProvider<Preferences?>((ref) {
  final userId = ref.watch(currentUserProvider.select((user) => user?.id));
  if (userId == null) {
    return Stream.value(null);
  }

  final repository = driftProvider.select((db) => db.userMetadataRepository);
  return ref
      .watch(repository)
      .watchUserMetadata(userId)
      .map((metadataList) => metadataList.firstWhereOrNull((metadata) => metadata.preferences != null)?.preferences);
});

class UserMetadataMutations extends StoreMutations {
  const UserMetadataMutations._(super.ref);
}
