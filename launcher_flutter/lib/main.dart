import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import 'app/launcher_controller.dart';
import 'app/launcher_theme.dart';
import 'data/config/launcher_ui_config.dart';
import 'platform/launcher_platform.dart';
import 'ui/shell/launcher_shell.dart';
import 'ui/tokens/launcher_tokens.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final runningInTest = Platform.environment.containsKey('FLUTTER_TEST');
  if (!runningInTest &&
      (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    await windowManager.ensureInitialized();
    const options = WindowOptions(
      size: Size(LauncherTokens.windowWidth, LauncherTokens.windowHeight),
      minimumSize:
          Size(LauncherTokens.minWindowWidth, LauncherTokens.minWindowHeight),
      center: true,
      title: '鲸鲸',
      backgroundColor: Colors.transparent,
      skipTaskbar: false,
    );
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  }
  final root = await LauncherPlatform.findRoot();
  final platform = LauncherPlatform(root);
  final config = await LauncherUiConfigStore(platform.uiConfigPath).load();
  final controller = LauncherAppController(
    platform: platform,
    initialConfig: config,
  );
  await controller.initialize();
  runApp(LauncherApp(controller: controller));
}

class LauncherApp extends StatelessWidget {
  const LauncherApp({super.key, required this.controller});
  final LauncherAppController controller;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final colors = controller.config.isDark
            ? LauncherColors.dark()
            : LauncherColors.light();
        final merged = colors.copyWith(
          accent: launcherColorFromHex(
            controller.config.accentColor,
            fallback: colors.accent,
          ),
          text: launcherColorFromHex(
            controller.config.textColor,
            fallback: colors.text,
          ),
          backdropTint: launcherColorFromHex(
            controller.config.tintColor,
            fallback: colors.backdropTint.withValues(
              alpha: controller.config.backdropOpacity,
            ),
          ),
        );
        return LauncherTheme(
          colors: merged,
          config: controller.config,
          child: MaterialApp(
            title: '鲸鲸',
            debugShowCheckedModeBanner: false,
            theme: buildLauncherTheme(merged),
            home: LauncherShell(controller: controller),
          ),
        );
      },
    );
  }
}
