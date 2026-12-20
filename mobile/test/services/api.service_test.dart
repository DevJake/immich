import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';
import 'package:http/testing.dart';
import 'package:immich_mobile/infrastructure/repositories/network.repository.dart';
import 'package:immich_mobile/services/api.service.dart';
import 'package:openapi/api.dart';

void main() {
  List<Request> redirect(String from, String to) {
    final requests = <Request>[];
    NetworkRepository.client = MockClient((request) async {
      requests.add(request);
      final address = request.url.toString();
      if (address.startsWith(from)) {
        return Response('', 308, headers: {'location': address.replaceFirst(from, to)}, isRedirect: true);
      }
      return switch (request.url.path) {
        '/.well-known/immich' => Response('{"api":{"endpoint":"/api"}}', 200),
        '/api/server/ping' => Response('{"res":"pong"}', 200),
        _ => Response('', 404),
      };
    });
    return requests;
  }

  group('resolveEndpoint', () {
    test('Should use https when the server redirects http to https', () async {
      redirect('http://immich.test', 'https://immich.test');

      expect(await ApiService().resolveEndpoint('http://immich.test'), 'https://immich.test/api');
    });

    test('Should throw before sending anything to another server the address redirects to', () async {
      final requests = redirect('http://immich.test', 'https://other.test');

      await expectLater(
        ApiService().resolveEndpoint('http://immich.test'),
        throwsA(isA<ServerRedirectException>().having((e) => e.to.origin, 'to', 'https://other.test')),
      );
      expect(requests.single.followRedirects, isFalse);
    });
  });
  group('resolveEndpoint without well-known discovery', () {
    void serve({required Future<Response> Function() wellKnown, bool reachable = true}) {
      NetworkRepository.client = MockClient((request) async {
        return switch (request.url.path) {
          '/.well-known/immich' => wellKnown(),
          '/api/server/ping' when reachable => Response('{"res":"pong"}', 200),
          _ => Response('', 404),
        };
      });
    }

    test('Should use the verified /api endpoint when well-known discovery times out', () async {
      serve(wellKnown: () => Completer<Response>().future);

      expect(await ApiService().resolveEndpoint('http://127.0.0.1:2283'), 'http://127.0.0.1:2283/api');
    });

    test('Should use the verified /api endpoint when well-known discovery fails', () async {
      serve(wellKnown: () async => Response('', 404));

      expect(await ApiService().resolveEndpoint('http://127.0.0.1:2283'), 'http://127.0.0.1:2283/api');
    });

    test('Should use the endpoint well-known discovery returns', () async {
      serve(wellKnown: () async => Response('{"api":{"endpoint":"/api"}}', 200));

      expect(await ApiService().resolveEndpoint('http://immich.test'), 'http://immich.test/api');
    });

    test('Should keep a typed /api endpoint unchanged', () async {
      serve(wellKnown: () async => Response('', 404));

      expect(await ApiService().resolveEndpoint('http://immich.test/api'), 'http://immich.test/api');
    });

    test('Should report an unreachable server', () async {
      serve(wellKnown: () async => Response('', 404), reachable: false);

      await expectLater(
        ApiService().resolveEndpoint('http://immich.test'),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 503)),
      );
    });
  });
}
