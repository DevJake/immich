import 'dart:convert';

import 'package:http/http.dart' as http;

class E2eConfig {
  static const server = String.fromEnvironment('E2E_SERVER');
  static const email = String.fromEnvironment('E2E_USER_EMAIL');
  static const password = String.fromEnvironment('E2E_USER_PASSWORD');
  static const adminEmail = String.fromEnvironment('E2E_ADMIN_EMAIL');
  static const adminPassword = String.fromEnvironment('E2E_ADMIN_PASSWORD');
  static const _planB64 = String.fromEnvironment('E2E_SEED_PLAN_B64');
  static const _reportB64 = String.fromEnvironment('E2E_SEED_REPORT_B64');

  static bool get isConfigured =>
      server.isNotEmpty && email.isNotEmpty && password.isNotEmpty && adminEmail.isNotEmpty && adminPassword.isNotEmpty;

  static Map<String, dynamic> _decode(String b64) =>
      b64.isEmpty ? const {} : jsonDecode(utf8.decode(base64Decode(b64))) as Map<String, dynamic>;

  static Map<String, dynamic> get plan => _decode(_planB64);

  static Map<String, dynamic> get report => _decode(_reportB64);

  static final Map<String, String> fileByChecksum = {
    for (final photo in (plan['photos'] as List?) ?? const [])
      if (photo['checksum'] != null) photo['checksum'] as String: photo['file'] as String,
  };
}

class SeedExpectations {
  final Set<String> allFiles;
  final Set<String> lockedFiles;
  final Set<String> safetyNetFiles;
  final Set<String> burstRepresentativeFiles;
  final Map<String, Set<String>> albums;

  const SeedExpectations({
    required this.allFiles,
    required this.lockedFiles,
    required this.safetyNetFiles,
    required this.burstRepresentativeFiles,
    required this.albums,
  });

  Set<String> get timelineFiles => allFiles.difference(lockedFiles).difference(safetyNetFiles);

  static const _userPickedBurstFrame = 2;

  factory SeedExpectations.fromSeed(Map<String, dynamic> plan, Map<String, dynamic> report) {
    final allFiles = {for (final photo in plan['photos'] as List) photo['file'] as String};
    final lockedFiles = {for (final file in plan['hide'] as List) file as String};
    final seeded = [
      for (final asset in report['assets'] as List)
        if (allFiles.contains(asset['file'])) asset as Map<String, dynamic>,
    ];
    final burstFrames = seeded.where((asset) => asset['burstIdentifier'] != null);
    final safetyNetFiles = {
      for (final asset in burstFrames)
        if (asset['representsBurst'] != true && ((asset['burstSelection'] as int) & _userPickedBurstFrame) == 0)
          asset['file'] as String,
    };
    final burstRepresentativeFiles = {
      for (final asset in burstFrames)
        if (asset['representsBurst'] == true) asset['file'] as String,
    };
    final excluded = lockedFiles.union(safetyNetFiles);
    final albums = {
      for (final album in plan['albums'] as List)
        album['name'] as String: {
          for (final file in album['files'] as List)
            if (!excluded.contains(file)) file as String,
        },
    };
    return SeedExpectations(
      allFiles: allFiles,
      lockedFiles: lockedFiles,
      safetyNetFiles: safetyNetFiles,
      burstRepresentativeFiles: burstRepresentativeFiles,
      albums: albums,
    );
  }
}

class ServerAsset {
  final String id;
  final String originalFileName;
  final String checksum;
  final String visibility;
  final DateTime createdAt;

  const ServerAsset(this.id, this.originalFileName, this.checksum, this.visibility, this.createdAt);

  factory ServerAsset.fromJson(Map<String, dynamic> json) => ServerAsset(
    json['id'] as String,
    json['originalFileName'] as String,
    json['checksum'] as String,
    json['visibility'] as String,
    DateTime.parse(json['createdAt'] as String),
  );

  String get file => E2eConfig.fileByChecksum[checksum] ?? originalFileName;

  @override
  String toString() => '$file as $originalFileName($visibility, uploaded ${createdAt.toIso8601String()})';
}

class E2eServer {
  final Uri base;
  final String token;
  final http.Client _client;

  E2eServer._(this.base, this.token, this._client);

  static Future<E2eServer> login({String? token, String? email, String? password}) async {
    final client = http.Client();
    final base = Uri.parse(E2eConfig.server);
    if (token != null) {
      return E2eServer._(base, token, client);
    }
    final response = await client.post(
      base.resolve('/api/auth/login'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'email': email ?? E2eConfig.email, 'password': password ?? E2eConfig.password}),
    );
    if (response.statusCode != 201) {
      throw StateError('e2e login failed with ${response.statusCode}: ${response.body}');
    }
    final accessToken = (jsonDecode(response.body) as Map<String, dynamic>)['accessToken'] as String;
    return E2eServer._(base, accessToken, client);
  }

  static Future<E2eServer> adminViewingAsUser() async {
    final admin = await login(email: E2eConfig.adminEmail, password: E2eConfig.adminPassword);
    try {
      final users = await admin.get('/admin/users') as List;
      final user = users.singleWhere((user) => user['email'] == E2eConfig.email) as Map<String, dynamic>;
      final response = await admin._client.post(
        admin.base.resolve('/api/admin/users/${user['id']}/view-as'),
        headers: admin._headers,
      );
      final viewAsToken = RegExp(r'immich_access_token=([^;,\s]+)').firstMatch(response.headers['set-cookie'] ?? '');
      if (response.statusCode != 200 || viewAsToken == null) {
        throw StateError('admin view-as failed with ${response.statusCode}: ${response.body}');
      }
      return await login(token: viewAsToken.group(1));
    } finally {
      admin.close();
    }
  }

  void close() => _client.close();

  Map<String, String> get _headers => {'Content-Type': 'application/json', 'Authorization': 'Bearer $token'};

  Future<dynamic> _json(Future<http.Response> request, int expected) async {
    final response = await request;
    if (response.statusCode != expected) {
      throw StateError(
        '${response.request?.method} ${response.request?.url} answered ${response.statusCode}: ${response.body}',
      );
    }
    return response.body.isEmpty ? null : jsonDecode(response.body);
  }

  Future<dynamic> get(String path) => _json(_client.get(base.resolve('/api$path'), headers: _headers), 200);

  Future<dynamic> post(String path, Object body, {int expected = 200}) =>
      _json(_client.post(base.resolve('/api$path'), headers: _headers, body: jsonEncode(body)), expected);

  Future<void> unlockWithPassword() => post('/auth/session/unlock', {'password': E2eConfig.password}, expected: 204);

  Future<Map<String, dynamic>> authStatus() async => await get('/auth/status') as Map<String, dynamic>;

  Future<List<ServerAsset>> assets({String? visibility, String? albumId}) async {
    final body =
        await post('/search/metadata', {
              'size': 1000,
              'visibility': ?visibility,
              if (albumId != null) 'albumIds': [albumId],
            })
            as Map<String, dynamic>;
    final items = (body['assets'] as Map<String, dynamic>)['items'] as List;
    return [for (final item in items) ServerAsset.fromJson(item as Map<String, dynamic>)];
  }

  Future<List<ServerAsset>> assetsInEveryVisibility() async {
    return [
      for (final visibility in const ['timeline', 'archive', 'hidden', 'locked'])
        ...await assets(visibility: visibility),
    ];
  }

  Future<Set<String>> lockedTimelineAssetIds() async {
    final buckets = await get('/timeline/buckets?visibility=locked') as List;
    final ids = <String>{};
    for (final bucket in buckets) {
      final timeBucket = Uri.encodeQueryComponent(bucket['timeBucket'] as String);
      final assets = await get('/timeline/bucket?visibility=locked&timeBucket=$timeBucket') as Map<String, dynamic>;
      ids.addAll((assets['id'] as List).cast<String>());
    }
    return ids;
  }

  Future<Map<String, String>> albumIdsByName() async {
    final albums = await get('/albums') as List;
    return {for (final album in albums) album['albumName'] as String: album['id'] as String};
  }

  Future<List<String>> albumIdsContaining(String assetId) async {
    final albums = await get('/albums?assetId=$assetId') as List;
    return [for (final album in albums) album['id'] as String];
  }
}

Future<T> eventually<T>(
  Future<T> Function() probe,
  bool Function(T value) isDone, {
  Duration timeout = const Duration(minutes: 10),
  Duration interval = const Duration(seconds: 3),
}) async {
  final deadline = DateTime.now().add(timeout);
  var value = await probe();
  while (!isDone(value) && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(interval);
    value = await probe();
  }
  return value;
}
