import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

typedef CacheListQuery<TData, TScope> =
    AutoDisposeFamilyAsyncNotifierProvider<CacheNotifier<TData, TScope>, List<TData>, TScope>;

abstract class StoreCache<TData, TScope> {
  @protected
  Future<List<TData>> fetch(Ref ref, TScope scope);

  @protected
  Object identity(TData item);

  @protected
  bool shouldContain(TScope scope, TData item);

  late final family = AsyncNotifierProvider.autoDispose.family<CacheNotifier<TData, TScope>, List<TData>, TScope>(
    () => CacheNotifier._(this),
  );

  final Map<TScope, int> _liveScopes = {};

  void _addScope(TScope scope) {
    _liveScopes.update(scope, (count) => count + 1, ifAbsent: () => 1);
  }

  void _removeScope(TScope scope) {
    final count = _liveScopes[scope] ?? 0;
    if (count <= 1) {
      _liveScopes.remove(scope);
    } else {
      _liveScopes[scope] = count - 1;
    }
  }

  void _upsert(Ref ref, TData item) {
    final id = identity(item);
    _patchLive(
      ref,
      (scope, list) => shouldContain(scope, item) ? list._upsertWhere((i) => identity(i) == id, item) : list,
    );
  }

  void _remove(Ref ref, Object id) {
    _patchLive(ref, (scope, list) => list._without((i) => identity(i) == id));
  }

  void _patchLive(Ref ref, List<TData> Function(TScope scope, List<TData> current) transform) {
    for (final scope in [..._liveScopes.keys]) {
      if (ref.exists(family(scope))) {
        ref.read(family(scope).notifier)._patch((current) => transform(scope, current));
      }
    }
  }
}

class CacheNotifier<T, Arg> extends AutoDisposeFamilyAsyncNotifier<List<T>, Arg> {
  final StoreCache<T, Arg> _cache;

  CacheNotifier._(this._cache);

  @override
  Future<List<T>> build(Arg arg) {
    _cache._addScope(arg);
    ref.onDispose(() => _cache._removeScope(arg));

    return _cache.fetch(ref, arg);
  }

  void _patch(List<T> Function(List<T> current) transform) {
    final current = state.valueOrNull;
    if (current == null) {
      return;
    }

    final result = transform(current);
    if (!identical(result, current)) {
      state = AsyncData(result);
    }
  }
}

abstract class StoreMutations {
  final Ref _ref;

  const StoreMutations(this._ref);

  @protected
  T read<T>(ProviderListenable<T> provider) => _ref.read(provider);

  @protected
  void invalidate(ProviderOrFamily provider) => _ref.invalidate(provider);
}

abstract class CachedStoreMutations<T, Arg> extends StoreMutations {
  final StoreCache<T, Arg> _cache;

  const CachedStoreMutations(super.ref, this._cache);

  @protected
  void cacheUpsert(T item) => _cache._upsert(_ref, item);

  @protected
  void cacheRemove(Object id) => _cache._remove(_ref, id);
}

extension _ListEdits<T> on List<T> {
  List<T> _upsertWhere(bool Function(T item) matcher, T item) {
    final index = indexWhere(matcher);

    if (index == -1) {
      return [...this, item];
    } else if (this[index] != item) {
      final list = [...this];
      list[index] = item;
      return list;
    } else {
      return this;
    }
  }

  List<T> _without(bool Function(T item) matcher) {
    final result = where((item) => !matcher(item)).toList();
    return result.length == length ? this : result;
  }
}
