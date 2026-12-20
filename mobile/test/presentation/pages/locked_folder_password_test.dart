import 'dart:async';
import 'dart:io';

import 'package:auto_route/auto_route.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/constants/constants.dart';
import 'package:immich_mobile/constants/locales.dart';
import 'package:immich_mobile/domain/models/auth/session_auth_status.model.dart';
import 'package:immich_mobile/domain/models/backup/locked_folder_unlock.dart';
import 'package:immich_mobile/generated/codegen_loader.g.dart';
import 'package:immich_mobile/models/auth/biometric_status.model.dart';
import 'package:immich_mobile/pages/library/locked/pin_auth.page.dart';
import 'package:immich_mobile/presentation/widgets/locked_folder/password_unlock_form.widget.dart';
import 'package:immich_mobile/providers/api.provider.dart';
import 'package:immich_mobile/providers/auth.provider.dart';
import 'package:immich_mobile/providers/infrastructure/user.provider.dart';
import 'package:immich_mobile/providers/local_auth.provider.dart';
import 'package:immich_mobile/providers/locked_folder.provider.dart';
import 'package:immich_mobile/routing/locked_guard.dart';
import 'package:immich_mobile/routing/router.dart';
import 'package:immich_mobile/services/auth.service.dart';
import 'package:immich_mobile/services/background_upload.service.dart';
import 'package:immich_mobile/services/foreground_upload.service.dart';
import 'package:immich_mobile/services/local_auth.service.dart';
import 'package:immich_mobile/services/secure_storage.service.dart';
import 'package:immich_mobile/services/widget.service.dart';
import 'package:immich_mobile/utils/fallback_localizations.dart';
import 'package:immich_mobile/widgets/forms/pin_registration_form.dart';
import 'package:immich_mobile/widgets/forms/pin_verification_form.dart';
import 'package:mocktail/mocktail.dart';
import 'package:openapi/api.dart';

import '../../infrastructure/repository.mock.dart';
import '../../service.mocks.dart';
import '../../widget_tester_extensions.dart';

class _MockLocalAuthService extends Mock implements LocalAuthService {}

class _MockNavigationResolver extends Mock implements NavigationResolver {}

class _MockStackRouter extends Mock implements StackRouter {}

const _password = 'correct horse battery staple';
const _passwordField = Key('locked_folder_password');

extension on WidgetTester {
  Future<void> pumpPageWithBlinkingCursor(Widget page, List<Override> overrides) async {
    await pumpWidget(
      EasyLocalization(
        supportedLocales: locales.values.toList(),
        path: translationsPath,
        startLocale: locales.values.first,
        fallbackLocale: locales.values.first,
        saveLocale: false,
        useFallbackTranslations: true,
        assetLoader: const CodegenLoader(),
        child: ProviderScope(
          overrides: overrides,
          child: Builder(
            builder: (context) => MaterialApp(
              localizationsDelegates: [...context.localizationDelegates, ...fallbackLocalizationDelegates],
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              home: Material(child: page),
            ),
          ),
        ),
      ),
    );
    for (var frame = 0; frame < 10; frame++) {
      await pump(const Duration(milliseconds: 50));
    }
  }
}

void main() {
  late MockSessionAuthApiRepository authApiRepository;
  late MockSecureStorageService secureStorage;
  late _MockLocalAuthService localAuth;
  late _MockNavigationResolver resolver;
  late _MockStackRouter router;
  late Map<String, String> storedSecrets;
  late LockedGuard guard;

  setUpAll(() {
    registerFallbackValue(const LockedFolderPin('000000'));
    registerFallbackValue(PinAuthRoute());
  });

  setUp(() {
    authApiRepository = MockSessionAuthApiRepository();
    secureStorage = MockSecureStorageService();
    localAuth = _MockLocalAuthService();
    resolver = _MockNavigationResolver();
    router = _MockStackRouter();
    storedSecrets = {};

    when(() => secureStorage.read(any())).thenAnswer((call) async => storedSecrets[call.positionalArguments[0]]);
    when(() => secureStorage.write(any(), any())).thenAnswer((call) async {
      storedSecrets[call.positionalArguments[0] as String] = call.positionalArguments[1] as String;
    });
    when(() => secureStorage.delete(any())).thenAnswer((call) async {
      storedSecrets.remove(call.positionalArguments[0]);
    });
    when(
      () => localAuth.getStatus(),
    ).thenAnswer((_) async => const BiometricStatus(availableBiometrics: [], canAuthenticate: true));
    when(() => router.push<Object?>(any())).thenAnswer((_) async => null);
    when(() => authApiRepository.unlockSession(any())).thenAnswer((_) async => true);
    when(() => router.replace<Object?>(any(), onFailure: any(named: 'onFailure'))).thenAnswer((_) async => null);

    guard = LockedGuard(MockApiService(), secureStorage, localAuth, authApiRepository: authApiRepository);
  });

  void givenAuthStatus({required bool hasPassword, required bool hasPinCode}) {
    when(
      () => authApiRepository.getAuthStatus(),
    ).thenAnswer((_) async => SessionAuthStatus(hasPassword: hasPassword, hasPinCode: hasPinCode, isElevated: false));
  }

  List<bool?> pushedPinRoutes() => verify(
    () => router.push<Object?>(captureAny()),
  ).captured.cast<PinAuthRoute>().map((route) => route.args?.createPinCode).toList();

  List<LockedFolderSecret> sentSecrets() =>
      verify(() => authApiRepository.unlockSession(captureAny())).captured.cast<LockedFolderSecret>();

  List<Override> pageOverrides() => [
    sessionAuthApiRepositoryProvider.overrideWithValue(authApiRepository),
    localAuthServiceProvider.overrideWithValue(localAuth),
    secureStorageServiceProvider.overrideWithValue(secureStorage),
  ];

  Future<void> submitPassword(WidgetTester tester, String password) async {
    await tester.enterText(find.byKey(_passwordField), password);
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
  }

  testWidgets('locked: an account with a password unlocks with the password and never sees PIN setup', (tester) async {
    givenAuthStatus(hasPassword: true, hasPinCode: false);

    await guard.onNavigation(resolver, router);

    expect(pushedPinRoutes(), [false]);
    verifyNever(() => resolver.next(any()));

    await tester.pumpConsumerWidget(const PinAuthPage(), overrides: pageOverrides());

    expect(find.byType(PasswordUnlockForm), findsOneWidget);
    expect(find.byType(PinRegistrationForm), findsNothing);
    expect(find.byType(PinVerificationForm), findsNothing);

    String? unlockedWith;
    await tester.pumpConsumerWidget(
      PasswordUnlockForm(onSuccess: (password) => unlockedWith = password),
      overrides: pageOverrides(),
    );
    await submitPassword(tester, _password);

    final sent = sentSecrets();
    expect(sent, hasLength(1));
    expect((sent.single as LockedFolderPassword).password, _password);
    expect(unlockedWith, _password);
  });

  testWidgets('locked: a wrong password is refused and the stored secret is deleted', (tester) async {
    givenAuthStatus(hasPassword: true, hasPinCode: false);
    storedSecrets[kSecuredLockedFolderSecret] = 'an old password';
    when(() => localAuth.authenticate()).thenAnswer((_) async => true);
    when(() => authApiRepository.unlockSession(any())).thenAnswer((_) async => false);

    await guard.onNavigation(resolver, router);

    expect(storedSecrets, isNot(contains(kSecuredLockedFolderSecret)));
    verifyNever(() => resolver.next(true));
    expect(pushedPinRoutes(), [false]);

    var succeeded = false;
    await tester.pumpConsumerWidget(PasswordUnlockForm(onSuccess: (_) => succeeded = true), overrides: pageOverrides());
    await submitPassword(tester, 'not the password');

    expect(succeeded, isFalse);
    expect(find.text('Wrong password'), findsOneWidget);
    expect(find.byKey(_passwordField), findsOneWidget);
  });

  testWidgets('locked: after a password unlock Face ID can be enabled and unlocks next time', (tester) async {
    givenAuthStatus(hasPassword: true, hasPinCode: false);
    when(() => localAuth.authenticate(any())).thenAnswer((_) async => true);
    when(() => localAuth.authenticate()).thenAnswer((_) async => true);
    await tester.pumpConsumerWidget(const SizedBox.shrink());
    final context = tester.element(find.byType(SizedBox));

    final registered = await LocalAuthNotifier(localAuth, secureStorage).registerBiometric(context, _password);

    expect(registered, isTrue);
    expect(storedSecrets, {kSecuredLockedFolderSecret: _password});

    await guard.onNavigation(resolver, router);

    final sent = sentSecrets();
    expect(sent, hasLength(1));
    expect((sent.single as LockedFolderPassword).password, _password);
    verify(() => resolver.next(true)).called(1);
    verifyNever(() => router.push<Object?>(any()));
  });

  test('locked: the stored password is deleted on logout', () async {
    storedSecrets[kSecuredLockedFolderSecret] = _password;
    storedSecrets[kLegacySecuredPinCode] = '123456';
    final authService = MockAuthService();
    final widgetService = MockWidgetService();
    final backgroundUpload = MockBackgroundUploadService();
    final foregroundUpload = MockForegroundUploadService();
    when(() => authService.logout()).thenAnswer((_) async {});
    when(() => widgetService.clearCredentials()).thenAnswer((_) async {});
    when(() => backgroundUpload.cancel()).thenAnswer((_) async => 0);
    final container = ProviderContainer(
      overrides: [
        authServiceProvider.overrideWithValue(authService),
        apiServiceProvider.overrideWithValue(MockApiService()),
        userServiceProvider.overrideWithValue(MockUserService()),
        secureStorageServiceProvider.overrideWithValue(secureStorage),
        widgetServiceProvider.overrideWithValue(widgetService),
        backgroundUploadServiceProvider.overrideWithValue(backgroundUpload),
        foregroundUploadServiceProvider.overrideWithValue(foregroundUpload),
      ],
    );
    addTearDown(container.dispose);

    await container.read(authProvider.notifier).logout();

    expect(storedSecrets, isEmpty);
    verify(() => authService.logout()).called(1);
  });

  testWidgets('locked: an account with no password keeps the PIN flow', (tester) async {
    givenAuthStatus(hasPassword: false, hasPinCode: false);

    await guard.onNavigation(resolver, router);

    expect(pushedPinRoutes(), [true, false]);

    givenAuthStatus(hasPassword: false, hasPinCode: true);
    storedSecrets[kLegacySecuredPinCode] = '123456';
    when(() => localAuth.authenticate()).thenAnswer((_) async => true);

    await guard.onNavigation(resolver, router);

    final sent = sentSecrets();
    expect(sent, hasLength(1));
    expect((sent.single as LockedFolderPin).pin, '123456');
    verify(() => resolver.next(true)).called(1);
    expect(storedSecrets, {kSecuredLockedFolderSecret: '123456'});

    await tester.pumpPageWithBlinkingCursor(const PinAuthPage(), pageOverrides());

    expect(find.byType(PinVerificationForm), findsOneWidget);
    expect(find.byType(PasswordUnlockForm), findsNothing);
  });

  ApiException networkFailure() =>
      ApiException.withInner(400, 'Socket operation failed', const SocketException('offline'), StackTrace.empty);

  Widget routed(Widget page) => StackRouterScope(controller: router, stateHash: 0, child: page);

  testWidgets('locked: when the auth status cannot be fetched a retryable error shows, never PIN setup', (
    tester,
  ) async {
    when(() => authApiRepository.getAuthStatus()).thenThrow(networkFailure());

    await guard.onNavigation(resolver, router);

    expect(pushedPinRoutes(), [false]);
    verifyNever(() => resolver.next(true));

    await tester.pumpConsumerWidget(routed(const PinAuthPage()), overrides: pageOverrides());
    await tester.pumpAndSettle();

    expect(find.text('Retry'), findsOneWidget);
    expect(find.byType(PinRegistrationForm), findsNothing);
    expect(find.byType(PinVerificationForm), findsNothing);
    expect(find.byType(PasswordUnlockForm), findsNothing);

    givenAuthStatus(hasPassword: true, hasPinCode: false);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(find.byType(PasswordUnlockForm), findsOneWidget);
    expect(find.byType(PinRegistrationForm), findsNothing);
  });

  testWidgets('locked: a network failure keeps the stored secret and is not reported as a wrong password', (
    tester,
  ) async {
    givenAuthStatus(hasPassword: true, hasPinCode: false);
    storedSecrets[kSecuredLockedFolderSecret] = _password;
    when(() => localAuth.authenticate()).thenAnswer((_) async => true);
    when(() => authApiRepository.unlockSession(any())).thenThrow(networkFailure());

    await guard.onNavigation(resolver, router);

    expect(storedSecrets[kSecuredLockedFolderSecret], _password);
    verify(() => resolver.next(false)).called(1);
    verifyNever(() => router.push<Object?>(any()));

    var succeeded = false;
    await tester.pumpConsumerWidget(PasswordUnlockForm(onSuccess: (_) => succeeded = true), overrides: pageOverrides());
    await submitPassword(tester, _password);

    expect(succeeded, isFalse);
    expect(find.text('Wrong password'), findsNothing);
    expect(find.text('Error - Something went wrong'), findsOneWidget);
    expect(find.byKey(_passwordField), findsOneWidget);
  });

  testWidgets('locked: after the first password unlock Face ID is offered automatically, once', (tester) async {
    givenAuthStatus(hasPassword: true, hasPinCode: false);
    when(() => localAuth.authenticate(any())).thenAnswer((_) async => true);

    await tester.pumpConsumerWidget(routed(const PinAuthPage()), overrides: pageOverrides());
    await tester.pumpAndSettle();
    await submitPassword(tester, _password);

    verify(() => localAuth.authenticate(any())).called(1);
    expect(storedSecrets[kSecuredLockedFolderSecret], _password);
    verify(() => router.replace<Object?>(const LockedFolderRoute(), onFailure: any(named: 'onFailure'))).called(1);

    storedSecrets.remove(kSecuredLockedFolderSecret);
    await tester.pumpConsumerWidget(routed(const PinAuthPage()), overrides: pageOverrides());
    await tester.pumpAndSettle();
    await submitPassword(tester, _password);

    verifyNever(() => localAuth.authenticate(any()));
    expect(storedSecrets, isNot(contains(kSecuredLockedFolderSecret)));
    verify(() => router.replace<Object?>(const LockedFolderRoute(), onFailure: any(named: 'onFailure'))).called(1);
  });
  Widget pageThatCloses(ValueNotifier<bool> lockedFolderOpen) => ValueListenableBuilder<bool>(
    valueListenable: lockedFolderOpen,
    builder: (_, isOpen, _) => isOpen ? const Scaffold(body: Text('locked folder open')) : routed(const PinAuthPage()),
  );

  Future<ValueNotifier<bool>> unlockWithPasswordAndClosePage(WidgetTester tester) async {
    givenAuthStatus(hasPassword: true, hasPinCode: false);
    final lockedFolderOpen = ValueNotifier(false);
    addTearDown(lockedFolderOpen.dispose);
    when(() => router.replace<Object?>(any(), onFailure: any(named: 'onFailure'))).thenAnswer((_) async {
      lockedFolderOpen.value = true;
      return null;
    });
    await tester.pumpConsumerWidget(pageThatCloses(lockedFolderOpen), overrides: pageOverrides());
    await tester.pumpAndSettle();
    await submitPassword(tester, _password);
    return lockedFolderOpen;
  }

  void expectLockedFolderOpened() {
    verify(() => router.replace<Object?>(const LockedFolderRoute(), onFailure: any(named: 'onFailure'))).called(1);
    expect(find.text('locked folder open'), findsOneWidget);
    expect(find.byType(PasswordUnlockForm), findsNothing);
  }

  testWidgets('locked: a correct password opens the locked folder while the Face ID offer is still pending', (
    tester,
  ) async {
    final biometricPrompt = Completer<bool>();
    when(() => localAuth.authenticate(any())).thenAnswer((_) => biometricPrompt.future);

    await unlockWithPasswordAndClosePage(tester);

    expectLockedFolderOpened();
    verify(() => localAuth.authenticate(any())).called(1);
    expect(storedSecrets, isNot(contains(kSecuredLockedFolderSecret)));
  });

  for (final (outcome, prompt) in <(String, Future<bool> Function())>[
    ('declined', () async => false),
    ('failed', () async => throw PlatformException(code: 'LockedOut')),
    ('thrown', () async => throw StateError('keychain unavailable')),
  ]) {
    testWidgets('locked: a $outcome Face ID offer still leaves the user in the locked folder', (tester) async {
      when(() => localAuth.authenticate(any())).thenAnswer((_) => prompt());

      await unlockWithPasswordAndClosePage(tester);
      await tester.pumpAndSettle();

      expectLockedFolderOpened();
      expect(storedSecrets, isNot(contains(kSecuredLockedFolderSecret)));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('locked: a Face ID offer that cannot be claimed still leaves the user in the locked folder', (
    tester,
  ) async {
    when(() => secureStorage.read(kLockedFolderBiometricOffered)).thenThrow(StateError('keychain unavailable'));

    await unlockWithPasswordAndClosePage(tester);
    await tester.pumpAndSettle();

    expectLockedFolderOpened();
    verifyNever(() => localAuth.authenticate(any()));
    expect(tester.takeException(), isNull);
  });

  testWidgets('locked: an accepted Face ID offer stores the password after the locked folder has opened', (
    tester,
  ) async {
    final biometricPrompt = Completer<bool>();
    when(() => localAuth.authenticate(any())).thenAnswer((_) => biometricPrompt.future);

    await unlockWithPasswordAndClosePage(tester);
    expectLockedFolderOpened();

    biometricPrompt.complete(true);
    await tester.pumpAndSettle();

    expect(storedSecrets[kSecuredLockedFolderSecret], _password);
    expect(find.text('Biometric authentication enabled'), findsOneWidget);
    expect(find.text('locked folder open'), findsOneWidget);
    verifyNever(() => router.replace<Object?>(any(), onFailure: any(named: 'onFailure')));
  });
}
