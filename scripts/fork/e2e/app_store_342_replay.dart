import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

const appStore342SyncRequestTypes = [
  'AuthUsersV2',
  'UsersV1',
  'AssetsV2',
  'AssetExifsV1',
  'AssetEditsV1',
  'AssetMetadataV1',
  'PartnersV1',
  'PartnerAssetsV2',
  'PartnerAssetExifsV1',
  'AlbumsV2',
  'AlbumUsersV1',
  'AlbumAssetsV2',
  'AlbumAssetExifsV1',
  'AlbumToAssetsV1',
  'MemoriesV2',
  'MemoryToAssetsV2',
  'StacksV1',
  'PartnerStacksV1',
  'UserMetadataV1',
  'PeopleV1',
  'AssetFacesV3',
  'AssetOcrV1',
];

const appStore342SyncEntityTypes = {
  'AuthUserV1',
  'AuthUserV2',
  'UserV1',
  'UserDeleteV1',
  'AssetV1',
  'AssetV2',
  'AssetDeleteV1',
  'AssetExifV1',
  'AssetEditV1',
  'AssetEditDeleteV1',
  'AssetMetadataV1',
  'AssetMetadataDeleteV1',
  'AssetOcrV1',
  'AssetOcrDeleteV1',
  'PartnerV1',
  'PartnerDeleteV1',
  'PartnerAssetV1',
  'PartnerAssetV2',
  'PartnerAssetBackfillV1',
  'PartnerAssetBackfillV2',
  'PartnerAssetDeleteV1',
  'PartnerAssetExifV1',
  'PartnerAssetExifBackfillV1',
  'PartnerStackBackfillV1',
  'PartnerStackDeleteV1',
  'PartnerStackV1',
  'AlbumV1',
  'AlbumV2',
  'AlbumDeleteV1',
  'AlbumUserV1',
  'AlbumUserBackfillV1',
  'AlbumUserDeleteV1',
  'AlbumAssetCreateV1',
  'AlbumAssetCreateV2',
  'AlbumAssetUpdateV1',
  'AlbumAssetUpdateV2',
  'AlbumAssetBackfillV1',
  'AlbumAssetBackfillV2',
  'AlbumAssetExifCreateV1',
  'AlbumAssetExifUpdateV1',
  'AlbumAssetExifBackfillV1',
  'AlbumToAssetV1',
  'AlbumToAssetDeleteV1',
  'AlbumToAssetBackfillV1',
  'MemoryV1',
  'MemoryV2',
  'MemoryDeleteV1',
  'MemoryToAssetV1',
  'MemoryToAssetV2',
  'MemoryToAssetDeleteV1',
  'StackV1',
  'StackDeleteV1',
  'PersonV1',
  'PersonDeleteV1',
  'AssetFaceV1',
  'AssetFaceV2',
  'AssetFaceV3',
  'AssetFaceDeleteV1',
  'UserMetadataV1',
  'UserMetadataDeleteV1',
  'SyncAckV1',
  'SyncResetV1',
  'SyncCompleteV1',
};

const appStore342AssetVisibilities = {'archive', 'timeline', 'hidden', 'locked'};

const appStore342AssetTypes = {'IMAGE', 'VIDEO', 'AUDIO', 'OTHER'};

const appStore342SyncAssetV2RequiredKeys = [
  'checksum',
  'createdAt',
  'deletedAt',
  'duration',
  'fileCreatedAt',
  'fileModifiedAt',
  'height',
  'id',
  'isEdited',
  'isFavorite',
  'libraryId',
  'livePhotoVideoId',
  'localDateTime',
  'originalFileName',
  'ownerId',
  'stackId',
  'thumbhash',
  'type',
  'visibility',
  'width',
];

const _tinyJpegBase64 =
    '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAoHBwgHBgoICAgLCgoLDhgQDg0NDh0VFhEYIx8lJCIfIiEmKzcvJik0KSEiMEExNDk7Pj4+JS5ESUM8'
    'SDc9Pjv/2wBDAQoLCw4NDhwQEBw7KCIoOzs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozs7Ozv/wAARCAABAAED'
    'ASIAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAH/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFQEBAQAAAAAAAAAAAAAAAAAAAwb/xAAUEQEA'
    'AAAAAAAAAAAAAAAAAAAA/9oADAMBAAIRAxEAPwCgDSb/2Q==';

class ReplayResponse {
  final String call;
  final int status;
  final Uint8List body;

  const ReplayResponse(this.call, this.status, this.body);

  String get text => utf8.decode(body, allowMalformed: true);
}

class ReplayReport {
  final List<String> calls = [];
  final List<String> failures = [];
  final Set<String> hiddenAssetIdsInStream = {};
  final Set<String> lockedAssetIdsInStream = {};

  bool get passed => failures.isEmpty;

  @override
  String toString() => [
    'App Store 3.4.2 replay: ${calls.length} calls, ${failures.length} failures',
    ...calls.map((call) => '  $call'),
    ...failures.map((failure) => 'FAILED: $failure'),
  ].join('\n');
}

class AppStore342Replay {
  final Uri server;
  final String email;
  final String password;
  final bool seedForkAssets;
  final Set<String> safetyNetAssetIds;
  final ReplayReport report = ReplayReport();
  final HttpClient _http = HttpClient();
  final Random _random = Random.secure();
  String? _token;

  AppStore342Replay({
    required this.server,
    required this.email,
    required this.password,
    this.seedForkAssets = false,
    Set<String> safetyNetAssetIds = const {},
  }) : safetyNetAssetIds = {...safetyNetAssetIds};

  Future<ReplayReport> run() async {
    try {
      await _replay();
    } catch (error, stack) {
      report.failures.add('replay aborted: $error\n$stack');
    } finally {
      _http.close(force: true);
    }
    return report;
  }

  Future<void> _replay() async {
    await _send('GET', '/.well-known/immich');
    _expectJson(await _send('GET', '/api/server/ping'), 200, (body) => body['res'] == 'pong');
    _expectJson(await _send('GET', '/api/server/version'), 200, (body) => (body['major'] as int) >= 3);
    _expectJson(await _send('GET', '/api/server/features'), 200, (body) => body['passwordLogin'] == true);
    _expectJson(await _send('GET', '/api/server/config'), 200, (body) => body is Map);

    final login = _expectJson(
      await _send(
        'POST',
        '/api/auth/login',
        json: {'email': email, 'password': password},
        headers: {'deviceModel': 'iPhone16,1', 'deviceType': 'iOS'},
      ),
      201,
      (body) => body['accessToken'] is String,
    );
    _token = login?['accessToken'] as String?;
    if (_token == null) {
      throw StateError('login failed, so the authenticated calls cannot run');
    }

    _expectJson(await _send('POST', '/api/auth/validateToken'), 200, (body) => body['authStatus'] == true);
    _expectJson(await _send('GET', '/api/users/me'), 200, (body) => body['email'] == email);
    _expectJson(await _send('GET', '/api/users/me/preferences'), 200, (body) => body is Map);
    _expectJson(await _send('GET', '/api/auth/status'), 200, (body) => body is Map);
    _expectJson(await _send('GET', '/api/server/storage'), 200, (body) => body is Map);
    _expectJson(await _send('GET', '/api/search/explore'), 200, (body) => body is List);
    _expectJson(await _send('GET', '/api/search/cities'), 200, (body) => body is List);

    if (seedForkAssets) {
      await _seedForkAssets();
    }

    if (safetyNetAssetIds.isEmpty) {
      report.failures.add('no safety-net asset is known for $email');
    }
    final foundByOwner = (await _assetIdsWithVisibility('hidden')).intersection(safetyNetAssetIds);
    if (foundByOwner.isNotEmpty) {
      report.failures.add('search shows $email their own safety-net assets, which only admins may see: $foundByOwner');
    }

    final firstSync = await _syncStream();
    for (final id in safetyNetAssetIds) {
      if (!report.hiddenAssetIdsInStream.contains(id)) {
        report.failures.add('hidden asset $id is missing from the sync stream or is not marked hidden');
      }
    }
    await _ack(firstSync);

    final upload = await _upload();
    final assetId = upload.$1;
    final bytes = upload.$2;
    if (assetId == null) {
      return;
    }

    final duplicate = _expectJson(
      await _uploadBytes(bytes, deviceAssetId: 'replay-${_hex(8)}'),
      200,
      (body) => body['status'] == 'duplicate' && body['id'] == assetId,
    );
    if (duplicate == null) {
      report.failures.add('re-uploading identical bytes was not reported as a duplicate of $assetId');
    }

    _expectStatus(
      await _send(
        'PUT',
        '/api/assets',
        json: {
          'ids': [assetId],
          'isFavorite': true,
        },
      ),
      204,
    );
    _expectJson(await _send('GET', '/api/assets/$assetId'), 200, (body) => body['isFavorite'] == true);

    _expectStatus(
      await _send(
        'DELETE',
        '/api/assets',
        json: {
          'ids': [assetId],
          'force': false,
        },
      ),
      204,
    );
    _expectJson(await _send('GET', '/api/assets/$assetId'), 200, (body) => body['isTrashed'] == true);
    _expectJson(
      await _send(
        'POST',
        '/api/trash/restore/assets',
        json: {
          'ids': [assetId],
        },
      ),
      200,
      (body) => true,
    );
    _expectJson(await _send('GET', '/api/assets/$assetId'), 200, (body) => body['isTrashed'] == false);

    final album = _expectJson(
      await _send('POST', '/api/albums', json: {'albumName': 'App Store 3.4.2 replay ${_hex(4)}'}),
      201,
      (body) => body['id'] is String,
    );
    final albumId = album?['id'] as String?;
    if (albumId != null) {
      _expectJson(
        await _send(
          'PUT',
          '/api/albums/$albumId/assets',
          json: {
            'ids': [assetId],
          },
        ),
        200,
        (body) => true,
      );
      _expectJson(
        await _send('GET', '/api/albums'),
        200,
        (body) => (body as List).any((album) => album['id'] == albumId),
      );
      _expectJson(await _send('GET', '/api/albums/$albumId'), 200, (body) => body['id'] == albumId);
    }

    final original = await _send('GET', '/api/assets/$assetId/original');
    _expectStatus(original, 200);
    if (original.status == 200 && !_sameBytes(original.body, bytes)) {
      report.failures.add('downloaded original of $assetId differs from the uploaded bytes');
    }
    await _send('GET', '/api/assets/$assetId/thumbnail?size=thumbnail');

    final secondSync = await _syncStream();
    final uploaded = secondSync.where((event) => event['type'] == 'AssetV2' && event['data']['id'] == assetId);
    if (uploaded.isEmpty) {
      report.failures.add('the uploaded asset $assetId did not arrive in the delta sync stream');
    } else if (uploaded.last['data']['isFavorite'] != true || uploaded.last['data']['visibility'] != 'timeline') {
      report.failures.add('the delta sync stream carries a stale favourite or visibility for $assetId');
    }
    await _ack(secondSync);
  }

  Future<void> _seedForkAssets() async {
    final hidden = await _uploadBytes(_uniqueJpeg(), deviceAssetId: 'fork-safety-net', visibility: 'hidden');
    final created = _expectJson(hidden, 201, (body) => body['status'] == 'created' && body['id'] is String);
    if (created != null) {
      safetyNetAssetIds.add(created['id'] as String);
    }
    final locked = await _uploadBytes(_uniqueJpeg(), deviceAssetId: 'fork-locked', visibility: 'locked');
    _expectJson(locked, 201, (body) => body['status'] == 'created');
  }

  Future<Set<String>> _assetIdsWithVisibility(String visibility) async {
    final body = _expectJson(
      await _send('POST', '/api/search/metadata', json: {'visibility': visibility, 'size': 1000}),
      200,
      (body) => body['assets']?['items'] is List,
    );
    final items = (body?['assets']?['items'] as List?) ?? const [];
    return {for (final item in items) item['id'] as String};
  }

  Future<List<Map<String, dynamic>>> _syncStream() async {
    final response = await _send(
      'POST',
      '/api/sync/stream',
      json: {'types': appStore342SyncRequestTypes},
      headers: {'Accept': 'application/jsonlines+json'},
    );
    _expectStatus(response, 200);
    final events = <Map<String, dynamic>>[];
    for (final line in const LineSplitter().convert(response.text)) {
      if (line.trim().isEmpty) {
        continue;
      }
      final Object? decoded;
      try {
        decoded = jsonDecode(line);
      } on FormatException catch (error) {
        report.failures.add('sync stream line is not JSON: $error');
        continue;
      }
      if (decoded is! Map<String, dynamic> || decoded['type'] is! String || decoded['ack'] is! String) {
        report.failures.add('sync stream line lacks type or ack: $line');
        continue;
      }
      final type = decoded['type'] as String;
      if (!appStore342SyncEntityTypes.contains(type)) {
        report.failures.add('sync stream sent $type, which the 3.4.2 client cannot parse');
      }
      if (type == 'AssetV2') {
        _checkAssetV2(decoded['data']);
      }
      events.add(decoded);
    }
    if (events.isEmpty || events.last['type'] != 'SyncCompleteV1') {
      report.failures.add('sync stream did not end with SyncCompleteV1');
    }
    report.calls.add('  sync stream: ${events.length} events');
    return events;
  }

  void _checkAssetV2(Object? data) {
    if (data is! Map<String, dynamic>) {
      report.failures.add('AssetV2 data is not an object');
      return;
    }
    final missing = appStore342SyncAssetV2RequiredKeys.where((key) => !data.containsKey(key)).toList();
    if (missing.isNotEmpty) {
      report.failures.add('AssetV2 ${data['id']} lacks keys 3.4.2 requires: $missing');
    }
    final visibility = data['visibility'];
    if (!appStore342AssetVisibilities.contains(visibility)) {
      report.failures.add('AssetV2 ${data['id']} has visibility $visibility, unknown to 3.4.2');
    }
    if (!appStore342AssetTypes.contains(data['type'])) {
      report.failures.add('AssetV2 ${data['id']} has type ${data['type']}, unknown to 3.4.2');
    }
    if (visibility == 'hidden') {
      report.hiddenAssetIdsInStream.add(data['id'] as String);
    }
    if (visibility == 'locked') {
      report.lockedAssetIdsInStream.add(data['id'] as String);
    }
  }

  Future<void> _ack(List<Map<String, dynamic>> events) async {
    final acks = <String, String>{};
    for (final event in events) {
      if (event['type'] != 'SyncCompleteV1') {
        acks[event['type'] as String] = event['ack'] as String;
      }
    }
    final complete = events.where((event) => event['type'] == 'SyncCompleteV1');
    if (complete.isNotEmpty) {
      acks['SyncCompleteV1'] = complete.last['ack'] as String;
    }
    if (acks.isNotEmpty) {
      _expectStatus(await _send('POST', '/api/sync/ack', json: {'acks': acks.values.toList()}), 204);
    }
  }

  Future<(String?, Uint8List)> _upload() async {
    final bytes = _uniqueJpeg();
    final body = _expectJson(
      await _uploadBytes(bytes, deviceAssetId: 'replay-${_hex(8)}'),
      201,
      (body) => body['status'] == 'created' && body['id'] is String,
    );
    return (body?['id'] as String?, bytes);
  }

  Future<ReplayResponse> _uploadBytes(Uint8List bytes, {required String deviceAssetId, String? visibility}) {
    final now = DateTime.now().toUtc().toIso8601String();
    final fields = {
      'deviceAssetId': deviceAssetId,
      'deviceId': 'app-store-342-replay',
      'fileCreatedAt': now,
      'fileModifiedAt': now,
      'isFavorite': 'false',
      'duration': '0',
      if (visibility != null) 'visibility': visibility,
    };
    final boundary = 'dart-http-boundary-${_hex(16)}';
    final builder = BytesBuilder();
    for (final MapEntry(:key, :value) in fields.entries) {
      builder.add(utf8.encode('--$boundary\r\ncontent-disposition: form-data; name="$key"\r\n\r\n$value\r\n'));
    }
    builder.add(
      utf8.encode(
        '--$boundary\r\ncontent-type: application/octet-stream\r\n'
        'content-disposition: form-data; name="assetData"; filename="$deviceAssetId.jpg"\r\n\r\n',
      ),
    );
    builder.add(bytes);
    builder.add(utf8.encode('\r\n--$boundary--\r\n'));
    return _send(
      'POST',
      '/api/assets',
      bytes: builder.takeBytes(),
      headers: {'Content-Type': 'multipart/form-data; boundary=$boundary'},
    );
  }

  Uint8List _uniqueJpeg() {
    final jpeg = base64Decode(_tinyJpegBase64);
    return Uint8List.fromList([...jpeg, ...utf8.encode(_hex(16))]);
  }

  String _hex(int bytes) => List.generate(bytes, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();

  bool _sameBytes(Uint8List a, Uint8List b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }

  Future<ReplayResponse> _send(
    String method,
    String path, {
    Object? json,
    Uint8List? bytes,
    Map<String, String> headers = const {},
  }) async {
    final call = '$method $path';
    final request = await _http.openUrl(method, server.resolve(path));
    request.followRedirects = false;
    request.headers.set('User-Agent', 'Immich_iOS_3.4.2');
    final token = _token;
    if (token != null) {
      request.headers.set(
        'Cookie',
        'immich_access_token=$token; immich_is_authenticated=true; immich_auth_type=password',
      );
    }
    headers.forEach(request.headers.set);
    if (json != null) {
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode(json)));
    } else if (bytes != null) {
      request.add(bytes);
    }
    final response = await request.close();
    final builder = BytesBuilder(copy: false);
    await response.forEach(builder.add);
    final result = ReplayResponse(call, response.statusCode, builder.takeBytes());
    report.calls.add('$call -> ${result.status}');
    if (result.status >= 500) {
      report.failures.add('$call answered ${result.status}: ${result.text}');
    }
    final type = response.headers.contentType;
    if (type != null && type.subType == 'json' && result.body.isNotEmpty) {
      try {
        jsonDecode(result.text);
      } on FormatException catch (error) {
        report.failures.add('$call returned an unparsable JSON body: $error');
      }
    }
    return result;
  }

  void _expectStatus(ReplayResponse response, int status) {
    if (response.status != status) {
      report.failures.add('${response.call} answered ${response.status}, expected $status: ${response.text}');
    }
  }

  dynamic _expectJson(ReplayResponse response, int status, bool Function(dynamic body) check) {
    _expectStatus(response, status);
    if (response.status != status) {
      return null;
    }
    final dynamic body;
    try {
      body = jsonDecode(response.text);
    } on FormatException catch (error) {
      report.failures.add('${response.call} returned an unparsable body: $error');
      return null;
    }
    var ok = false;
    try {
      ok = check(body);
    } catch (_) {
      ok = false;
    }
    if (!ok) {
      report.failures.add('${response.call} returned an unexpected body: ${response.text}');
      return null;
    }
    return body;
  }
}

Future<void> main(List<String> args) async {
  final env = Platform.environment;
  String required(String name) => env[name] ?? (throw ArgumentError('set $name'));
  final report = await AppStore342Replay(
    server: Uri.parse(required('E2E_SERVER')),
    email: required('E2E_REPLAY_EMAIL'),
    password: required('E2E_REPLAY_PASSWORD'),
    seedForkAssets: args.contains('--seed-fork-assets'),
  ).run();
  stdout.writeln(report);
  exitCode = report.passed ? 0 : 1;
}
