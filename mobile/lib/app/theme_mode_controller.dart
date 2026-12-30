import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

final themeModeProvider = NotifierProvider<ThemeModeController, ThemeMode>(
  ThemeModeController.new,
);

/// What the last launch left behind.
///
/// Read in `main` before the first frame and handed in from there. Reading it
/// from the controller instead would draw one frame in the system's theme and
/// then switch, which on a dark phone set to Light is a flash at every start.
final initialThemeModeProvider = Provider<ThemeMode>((ref) => ThemeMode.system);

class ThemeModeController extends Notifier<ThemeMode> {
  @override
  ThemeMode build() => ref.watch(initialThemeModeProvider);

  void select(ThemeMode mode) {
    state = mode;
    unawaited(ThemeModeStore.write(mode));
  }
}

/// Where the choice is kept between launches.
///
/// Neither direction may fail loudly: an appearance that cannot be read or
/// written is worth less than an app that starts.
abstract final class ThemeModeStore {
  static const _key = 'luqa.appearance.v1.themeMode';

  static Future<ThemeMode> read() async {
    try {
      final stored = await SharedPreferencesAsync().getString(_key);
      return ThemeMode.values.asNameMap()[stored] ?? ThemeMode.system;
    } on Object {
      return ThemeMode.system;
    }
  }

  static Future<void> write(ThemeMode mode) async {
    try {
      await SharedPreferencesAsync().setString(_key, mode.name);
    } on Object {
      // It still holds for as long as the app is open.
    }
  }
}
