import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/models/backup/locked_folder_unlock.dart';
import 'package:immich_mobile/infrastructure/repositories/session_auth_api.repository.dart';
import 'package:mocktail/mocktail.dart';
import 'package:openapi/api.dart';

class _MockAuthenticationApi extends Mock implements AuthenticationApi {}

void main() {
  late _MockAuthenticationApi api;
  late SessionAuthApiRepository sut;

  setUpAll(() => registerFallbackValue(SessionUnlockDto()));

  setUp(() {
    api = _MockAuthenticationApi();
    sut = SessionAuthApiRepository(api);
  });

  void unlockFailsWith(ApiException error) => when(() => api.unlockAuthSession(any())).thenThrow(error);

  test('locked: only a 400 or 401 wrong-password response counts as a refused secret', () async {
    when(() => api.unlockAuthSession(any())).thenAnswer((_) async {});
    expect(await sut.unlockSession(const LockedFolderPassword('secret')), isTrue);

    unlockFailsWith(ApiException(401, 'Invalid password'));
    expect(await sut.unlockSession(const LockedFolderPassword('wrong')), isFalse);

    unlockFailsWith(ApiException(400, 'Wrong PIN code'));
    expect(await sut.unlockSession(const LockedFolderPin('000000')), isFalse);

    unlockFailsWith(
      ApiException.withInner(400, 'Socket operation failed', const SocketException('offline'), StackTrace.empty),
    );
    await expectLater(sut.unlockSession(const LockedFolderPassword('secret')), throwsA(isA<ApiException>()));

    unlockFailsWith(ApiException(500, 'Internal server error'));
    await expectLater(sut.unlockSession(const LockedFolderPassword('secret')), throwsA(isA<ApiException>()));
  });

  test('locked: an auth status the server does not return is reported as unavailable', () async {
    when(() => api.getAuthStatus()).thenAnswer((_) async => null);
    await expectLater(sut.getAuthStatus(), throwsA(isA<LockedFolderStatusUnavailable>()));

    when(
      () => api.getAuthStatus(),
    ).thenAnswer((_) async => AuthStatusResponseDto(isElevated: false, password: true, pinCode: false));
    final status = await sut.getAuthStatus();
    expect((status.hasPassword, status.hasPinCode, status.isElevated), (true, false, false));
  });
}
