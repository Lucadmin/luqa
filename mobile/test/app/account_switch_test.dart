import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:luqa/app/luqa_app.dart';
import 'package:luqa/app/luqa_root.dart';
import 'package:luqa/app/router.dart';
import 'package:luqa/app/theme_mode_controller.dart';
import 'package:luqa/core/network/luqa_api_client.dart';
import 'package:luqa/core/sync/outbox.dart';
import 'package:luqa/features/auth/application/auth_controller.dart';
import 'package:luqa/features/auth/data/secure_credential_store.dart';
import 'package:luqa/features/auth/presentation/sign_in_screen.dart';
import 'package:luqa/features/gym/data/gym_providers.dart';
import 'package:luqa/features/habits/data/habits_providers.dart';
import 'package:luqa/features/health/application/health_sync_controller.dart';
import 'package:luqa/features/health/data/health_connect_reader.dart';
import 'package:luqa/features/money/data/money_providers.dart';
import 'package:luqa/features/people/data/people_providers.dart';
import 'package:luqa/features/today/application/timeline_controller.dart';
import 'package:luqa/features/today/data/today_providers.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../helpers/fake_gym_repository.dart';
import '../helpers/fake_habits_repository.dart';
import '../helpers/fake_health.dart';
import '../helpers/fake_money_repository.dart';
import '../helpers/fake_people_repository.dart';
import '../helpers/fake_timeline_repository.dart';

/// The real root, router and API client, from one account to the next.
void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    luqaRouter.go('/');
  });
  tearDown(() => SharedPreferencesAsyncPlatform.instance = null);

  testWidgets('the stored appearance is on the very first frame', (
    tester,
  ) async {
    await ThemeModeStore.write(ThemeMode.dark);

    await tester.pumpWidget(
      LuqaRoot(
        initialThemeMode: await ThemeModeStore.read(),
        overrides: _overrides(_Keystore(), _Server()),
      ),
    );

    expect(_themeMode(tester), ThemeMode.dark);
    await tester.pumpAndSettle();
  });

  testWidgets('a chosen appearance is there for the next launch', (
    tester,
  ) async {
    await tester.pumpWidget(
      LuqaRoot(overrides: _overrides(_Keystore(), _Server())),
    );
    await tester.pumpAndSettle();

    _container(tester).read(themeModeProvider.notifier).select(ThemeMode.light);
    await tester.pumpAndSettle();

    expect(await ThemeModeStore.read(), ThemeMode.light);
  });

  testWidgets('the next account starts from nothing the last one left behind', (
    tester,
  ) async {
    final keystore = _Keystore();
    final health = InMemoryHealthSyncStore();
    await tester.pumpWidget(
      LuqaRoot(overrides: _overrides(keystore, _Server(), health: health)),
    );
    await tester.pumpAndSettle();
    await _signIn(tester, 'first@example.com');

    final first = _container(tester);
    first.read(themeModeProvider.notifier).select(ThemeMode.dark);
    await health.setLastSyncedAt(DateTime.utc(2026, 8, 27));
    luqaRouter.go('/settings');
    await tester.pumpAndSettle();

    // Signing out takes a round trip, during which the account is still in
    // the keystore and the app must not be rebuilt from it.
    final signingOut = first.read(authControllerProvider.notifier).signOut();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));
    await signingOut;
    await tester.pumpAndSettle();

    expect(find.byType(SignInScreen), findsOneWidget);
    expect(keystore.session, isNull);
    expect(_container(tester), isNot(same(first)));
    expect(_themeMode(tester), ThemeMode.dark);
    expect(await health.lastSyncedAt(), isNull);

    await _signIn(tester, 'second@example.com');

    expect(
      _container(tester).read(authControllerProvider).value?.user?.email,
      'second@example.com',
    );
    expect(luqaRouter.state.uri.path, '/');
  });

  testWidgets('a session the server ends also leaves nothing behind', (
    tester,
  ) async {
    final keystore = _Keystore();
    final server = _Server();
    await tester.pumpWidget(LuqaRoot(overrides: _overrides(keystore, server)));
    await tester.pumpAndSettle();
    await _signIn(tester, 'first@example.com');
    final first = _container(tester);
    luqaRouter.go('/settings');
    await tester.pumpAndSettle();

    server.revoked = true;
    await expectLater(
      first.read(luqaApiProvider).listCategories(),
      throwsA(isA<SessionExpiredException>()),
    );
    await tester.pumpAndSettle();

    expect(find.byType(SignInScreen), findsOneWidget);
    expect(_container(tester), isNot(same(first)));
    expect(luqaRouter.state.uri.path, '/');
  });
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(LuqaApp)));

ThemeMode? _themeMode(WidgetTester tester) =>
    tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode;

Future<void> _signIn(WidgetTester tester, String email) async {
  await _container(tester)
      .read(authControllerProvider.notifier)
      .signIn(email: email, password: 'secret-password');
  await tester.pumpAndSettle();
}

List<Override> _overrides(
  _Keystore keystore,
  _Server server, {
  InMemoryHealthSyncStore? health,
}) {
  final now = DateTime(2026, 8, 27, 15);
  return [
    secureCredentialStoreProvider.overrideWithValue(keystore),
    httpClientProvider.overrideWithValue(MockClient(server.answer)),
    healthReaderProvider.overrideWithValue(
      FakeHealthReader(available: HealthAvailability.unsupportedPlatform),
    ),
    healthSyncStoreProvider.overrideWithValue(
      health ?? InMemoryHealthSyncStore(),
    ),
    outboxProvider.overrideWithValue(const NullOutbox()),
    discardLogProvider.overrideWithValue(const NullDiscardLog()),
    timelineLocalStoreProvider.overrideWithValue(null),
    gymOutboxProvider.overrideWithValue(const NullOutbox()),
    gymDiscardLogProvider.overrideWithValue(const NullDiscardLog()),
    gymLocalStoreProvider.overrideWithValue(null),
    moneyOutboxProvider.overrideWithValue(const NullOutbox()),
    moneyDiscardLogProvider.overrideWithValue(const NullDiscardLog()),
    moneyLocalStoreProvider.overrideWithValue(null),
    habitsOutboxProvider.overrideWithValue(const NullOutbox()),
    habitsDiscardLogProvider.overrideWithValue(const NullDiscardLog()),
    habitsLocalStoreProvider.overrideWithValue(null),
    habitsRepositoryProvider.overrideWithValue(
      FakeHabitsRepository.sample(now: now),
    ),
    gymRepositoryProvider.overrideWithValue(FakeGymRepository.sample()),
    moneyRepositoryProvider.overrideWithValue(FakeMoneyRepository.sample()),
    peopleRepositoryProvider.overrideWithValue(fakePeopleRepository(now: now)),
    currentTimeProvider.overrideWithValue(now),
    todayRepositoryProvider.overrideWithValue(
      FakeTimelineRepository(today: now),
    ),
  ];
}

class _Server {
  bool revoked = false;

  Future<http.Response> answer(http.Request request) async {
    if (revoked) {
      return http.Response('{"error":{"code":"unauthorized"}}', 401);
    }
    if (request.url.path != '/api/v1/auth/session') {
      return http.Response('', 204);
    }
    if (request.method == 'DELETE') {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      return http.Response('', 204);
    }
    final email = (jsonDecode(request.body) as Map)['email'] as String;
    final now = DateTime.now().toUtc();
    return http.Response(
      jsonEncode({
        'user': {'id': email, 'email': email, 'name': 'Somebody'},
        'accessToken': 'access',
        'accessExpiresAt': now
            .add(const Duration(minutes: 15))
            .toIso8601String(),
        'refreshToken': 'luqa_rt_1.${'x' * 43}',
        'refreshExpiresAt': now.add(const Duration(days: 30)).toIso8601String(),
      }),
      201,
      headers: {'content-type': 'application/json'},
    );
  }
}

class _Keystore implements SecureCredentialStore {
  StoredMobileSession? session;

  @override
  Future<StoredMobileSession?> readSession() async => session;

  @override
  Future<void> writeSession(StoredMobileSession value) async => session = value;

  @override
  Future<void> clearSession() async => session = null;

  @override
  Future<String> getOrCreateDeviceId() async => 'install_test';
}
