import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:luqa/app/app_config.dart';
import 'package:luqa/core/network/luqa_api_client.dart';
import 'package:luqa/core/network/network_failure.dart';
import 'package:luqa/features/auth/data/secure_credential_store.dart';
import 'package:luqa/features/auth/domain/auth_user.dart';
import 'package:luqa_api/api.dart' as api;

final secureCredentialStoreProvider = Provider<SecureCredentialStore>(
  (ref) => FlutterSecureCredentialStore(),
);

final httpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

/// Counts the sessions the server has ended.
///
/// The API client cannot invalidate [authControllerProvider] itself: that
/// provider depends on the client, which Riverpod refuses as a cycle. It says
/// so here instead, and the controller is watching.
final _expiredSessionsProvider = NotifierProvider<_ExpiredSessions, int>(
  _ExpiredSessions.new,
);

class _ExpiredSessions extends Notifier<int> {
  @override
  int build() => 0;

  void add() => state++;
}

final luqaApiProvider = Provider<LuqaApi>((ref) {
  return LuqaApiClient(
    baseUrl: AppConfig.apiBaseUrl,
    credentialStore: ref.watch(secureCredentialStoreProvider),
    httpClient: ref.watch(httpClientProvider),
    requireHttps: AppConfig.isProduction,
    onSessionExpired: () async {
      // A client outlives its scope for as long as a request is on the wire.
      if (ref.mounted) ref.read(_expiredSessionsProvider.notifier).add();
    },
  );
});

final authControllerProvider = AsyncNotifierProvider<AuthController, AuthState>(
  AuthController.new,
);

class AuthController extends AsyncNotifier<AuthState> {
  late LuqaApi _api;

  @override
  Future<AuthState> build() async {
    _api = ref.watch(luqaApiProvider);
    ref.watch(_expiredSessionsProvider);
    try {
      final session = await _api.restoreSession();
      return session == null
          ? const AuthState.signedOut()
          : AuthState.signedIn(session.user);
    } on Object {
      return const AuthState.signedOut();
    }
  }

  Future<void> signIn({required String email, required String password}) async {
    state = const AsyncLoading<AuthState>();
    try {
      final session = await _api.signIn(
        email: email,
        password: password,
        deviceName: 'Luqa on ${defaultTargetPlatform.name}',
      );
      state = AsyncData(AuthState.signedIn(session.user));
    } on Object catch (error, stackTrace) {
      state = AsyncError<AuthState>(_friendlyError(error), stackTrace);
    }
  }

  Future<void> signOut() async {
    state = const AsyncLoading<AuthState>();
    try {
      await _api.signOut();
    } on Object {
      // A keystore that will not let go of the session is no reason to keep
      // the user in it. The API client has already stopped using it.
    }
    state = const AsyncData(AuthState.signedOut());
  }

  Exception _friendlyError(Object error) {
    if (error is api.ApiException && error.innerException == null) {
      if (error.code == 401) {
        return const AuthUiException('The email or password is incorrect.');
      }
      if (error.code == 429) {
        return const AuthUiException(
          'Too many sign-in attempts. Wait a moment and try again.',
        );
      }
    }
    // Everything else shares the timeline's vocabulary, so a connection
    // problem reads the same wherever it surfaces.
    return AuthUiException(
      describeNetworkFailure(error, whileDoing: 'signing in'),
    );
  }
}

class AuthUiException implements Exception {
  const AuthUiException(this.message);

  final String message;

  @override
  String toString() => message;
}
