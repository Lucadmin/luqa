import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:luqa/app/luqa_root.dart';
import 'package:luqa/app/router.dart';
import 'package:luqa/core/sync/outbox_auto_sync.dart';
import 'package:luqa/app/theme_mode_controller.dart';
import 'package:luqa/design_system/luqa_theme.dart';
import 'package:luqa/features/auth/application/auth_controller.dart';
import 'package:luqa/features/auth/presentation/auth_bootstrap_screen.dart';
import 'package:luqa/features/auth/presentation/sign_in_screen.dart';
import 'package:luqa/features/health/application/health_sync_controller.dart';
import 'package:luqa/features/health/presentation/health_auto_sync.dart';

class LuqaApp extends ConsumerWidget {
  const LuqaApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);
    final authentication = ref.watch(authControllerProvider);
    final session = authentication.value;

    ref.listen(authControllerProvider, (previous, next) {
      final wasSignedIn = previous?.value?.isAuthenticated ?? false;
      final isSignedIn = next.value?.isAuthenticated ?? false;
      if (!wasSignedIn || isSignedIn) return;
      // The router outlives the account. Left alone it would open the next
      // session on the screen this one ended on: Settings, or one of the last
      // user's people.
      luqaRouter.go('/');
      // How far the phone's health data has been sent is that account's own.
      // Kept, the next one would never be sent the history before it.
      unawaited(ref.read(healthSyncStoreProvider).clear().catchError((_) {}));
      ref.read(forgetAccountProvider)();
    });

    if (session?.isAuthenticated == true) {
      return OutboxAutoSync(
        child: HealthAutoSync(
          child: MaterialApp.router(
            title: 'Luqa',
            debugShowCheckedModeBanner: false,
            theme: LuqaTheme.light,
            darkTheme: LuqaTheme.dark,
            themeMode: themeMode,
            routerConfig: luqaRouter,
          ),
        ),
      );
    }

    return MaterialApp(
      title: 'Luqa',
      debugShowCheckedModeBanner: false,
      theme: LuqaTheme.light,
      darkTheme: LuqaTheme.dark,
      themeMode: themeMode,
      home: authentication.isLoading && session == null
          ? const AuthBootstrapScreen()
          : const SignInScreen(),
    );
  }
}
