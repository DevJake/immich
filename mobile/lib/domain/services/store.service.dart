import 'dart:async';

import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/infrastructure/repositories/store.repository.dart';

class StoreService {
  final StoreRepository _storeRepository;

  final Map<int, Object?> _cache = {};
  StreamSubscription<List<StoreDto>>? _storeUpdateSubscription;

  StoreService._({required StoreRepository isarStoreRepository}) : _storeRepository = isarStoreRepository;

  static StoreService? _instance;
  static StoreService get I {
    if (_instance == null) {
      throw UnsupportedError("StoreService not initialized. Call init() first");
    }
    return _instance!;
  }

  static Future<StoreService> init({required StoreRepository storeRepository, bool listenUpdates = true}) async {
    _instance ??= await create(storeRepository: storeRepository, listenUpdates: listenUpdates);
    return _instance!;
  }

  static Future<StoreService> create({required StoreRepository storeRepository, bool listenUpdates = true}) async {
    final instance = StoreService._(isarStoreRepository: storeRepository);
    await instance.populateCache();
    if (listenUpdates) {
      instance._storeUpdateSubscription = instance._listenForChange();
    }
    return instance;
  }

  Future<void> populateCache() async {
    final storeValues = await _storeRepository.getAll();
    for (StoreDto storeValue in storeValues) {
      _cache[storeValue.key.id] = storeValue.value;
    }
  }

  StreamSubscription<List<StoreDto>> _listenForChange() => _storeRepository.watchAll().listen((events) {
    _cache.clear();
    for (final event in events) {
      _cache[event.key.id] = event.value;
    }
  });

  Future<void> dispose() async {
    await _storeUpdateSubscription?.cancel();
    _storeUpdateSubscription = null;
    _cache.clear();
    if (identical(_instance, this)) {
      _instance = null;
    }
  }

  T? tryGet<T>(StoreKey<T> key) => _cache[key.id] as T?;

  T get<T>(StoreKey<T> key, [T? defaultValue]) {
    final value = tryGet(key) ?? defaultValue;
    if (value == null) {
      throw StoreKeyNotFoundException(key);
    }
    return value;
  }

  Future<void> put<U extends StoreKey<T>, T>(U key, T value) async {
    if (_cache[key.id] == value) {
      return;
    }
    await _storeRepository.upsert(key, value);
    _cache[key.id] = value;
  }

  Stream<T?> watch<T>(StoreKey<T> key) => _storeRepository.watch(key);

  Future<void> delete<T>(StoreKey<T> key) async {
    await _storeRepository.deleteValue(key);
    _cache.remove(key.id);
  }

  Future<void> clear() async {
    await _storeRepository.deleteAll();
    _cache.clear();
  }
}

class StoreKeyNotFoundException implements Exception {
  final StoreKey key;
  const StoreKeyNotFoundException(this.key);

  @override
  String toString() => "Key - <${key.name}> not available in Store";
}
