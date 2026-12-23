import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/models/user_models.dart';
import 'providers.dart';
import 'router.dart';
import 'theme.dart';

class LiteJmScrollBehavior extends MaterialScrollBehavior {
  const LiteJmScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      };
}

class LiteJmApp extends ConsumerStatefulWidget {
  const LiteJmApp({super.key});

  @override
  ConsumerState<LiteJmApp> createState() => _LiteJmAppState();
}

class _LiteJmAppState extends ConsumerState<LiteJmApp>
    with WidgetsBindingObserver {
  late final GoRouter _router;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _router = createAppRouter();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(networkCoordinatorProvider).checkAndApply(force: true));
      if (ref.read(settingsProvider).autoCheckUpdate) {
        ref.read(updateProvider.notifier).checkForUpdates(silent: true);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(ref.read(networkCoordinatorProvider).checkAndApply(force: true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final themePref = ref.watch(
      settingsProvider.select((s) => s.themePreference),
    );
    final accentOverride = ref.watch(
      updateProvider.select((s) => s.hotConfig.uiOverrides.parsedAccentColor),
    );

    final themeMode = switch (themePref) {
      AppThemePreference.dark => ThemeMode.dark,
      AppThemePreference.light => ThemeMode.light,
      AppThemePreference.system => ThemeMode.system,
    };

    final activeLightTheme = themePref == AppThemePreference.dark
        ? LiteJmTheme.dark(accentOverride: accentOverride)
        : LiteJmTheme.light(accentOverride: accentOverride);
    final activeDarkTheme = themePref == AppThemePreference.light
        ? LiteJmTheme.light(accentOverride: accentOverride)
        : LiteJmTheme.dark(accentOverride: accentOverride);

    return MaterialApp.router(
      title: 'LiteJM',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const LiteJmScrollBehavior(),
      theme: activeLightTheme,
      darkTheme: activeDarkTheme,
      themeMode: themeMode,
      routerConfig: _router,
    );
  }
}
