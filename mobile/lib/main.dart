import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:luqa/app/luqa_root.dart';
import 'package:luqa/app/theme_mode_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  // The launch screen stays up for this, so the first frame is already in the
  // right theme.
  runApp(LuqaRoot(initialThemeMode: await ThemeModeStore.read()));
}
