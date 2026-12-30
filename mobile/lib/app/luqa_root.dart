import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:luqa/app/luqa_app.dart';
import 'package:luqa/app/theme_mode_controller.dart';

/// Called once an account has been signed out of, to drop everything the app
/// was holding in memory for it. Does nothing unless [LuqaRoot] is mounted.
final forgetAccountProvider = Provider<VoidCallback>((ref) => () {});

/// Owns the provider scope, and replaces it whenever somebody signs out.
///
/// The database files every row under its user, but a controller does not: it
/// lives for as long as the scope does, and whatever it had loaded would be the
/// first thing the next person to sign in saw. Starting a new scope is the one
/// way to be rid of all of it that a future controller cannot forget to join.
class LuqaRoot extends StatefulWidget {
  const LuqaRoot({
    this.initialThemeMode = ThemeMode.system,
    this.overrides = const [],
    super.key,
  });

  final ThemeMode initialThemeMode;

  /// For tests, which stand in for the network and the keystore.
  final List<Override> overrides;

  @override
  State<LuqaRoot> createState() => _LuqaRootState();
}

class _LuqaRootState extends State<LuqaRoot> {
  late ThemeMode _themeMode = widget.initialThemeMode;
  int _account = 0;

  void _forgetAccount(ThemeMode themeMode) {
    if (!mounted) return;
    setState(() {
      // The appearance belongs to the phone, not to whoever was signed in.
      _themeMode = themeMode;
      _account++;
    });
  }

  @override
  Widget build(BuildContext context) => ProviderScope(
    key: ValueKey(_account),
    overrides: [
      initialThemeModeProvider.overrideWithValue(_themeMode),
      forgetAccountProvider.overrideWith(
        (ref) =>
            () => _forgetAccount(ref.read(themeModeProvider)),
      ),
      ...widget.overrides,
    ],
    child: const LuqaApp(),
  );
}
