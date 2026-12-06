import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/config.dart';
import 'core/providers.dart';
import 'core/theme.dart';
import 'router.dart';

class CyberGraphApp extends ConsumerWidget {
  const CyberGraphApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final mode = switch (settings.themeMode) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    return MaterialApp.router(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      theme: CyberGraphTheme.light(),
      darkTheme: CyberGraphTheme.dark(),
      themeMode: mode,
      routerConfig: appRouter,
    );
  }
}
