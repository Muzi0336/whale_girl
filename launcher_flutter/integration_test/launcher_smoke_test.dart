import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:whale_launcher/app/launcher_controller.dart';
import 'package:whale_launcher/data/api/launcher_api.dart';
import 'package:whale_launcher/main.dart';
import 'package:whale_launcher/platform/launcher_platform.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('launcher shell and navigation render', (tester) async {
    final directory = await Directory.systemTemp.createTemp(
      'whale-launcher-integration-',
    );
    final client = MockClient((request) async {
      return Response(
        '{"ok":true,"nodeUp":false,"nodeReady":false,"port":8787}',
        200,
        headers: const <String, String>{
          'content-type': 'application/json; charset=utf-8',
        },
      );
    });
    final controller = LauncherAppController(
      platform: LauncherPlatform(directory.path),
      api: LauncherApi(client: client),
    );
    addTearDown(() async {
      controller.dispose();
      await directory.delete(recursive: true);
    });

    await tester.pumpWidget(LauncherApp(controller: controller));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('鲸鲸'), findsOneWidget);
    expect(find.text('状态'), findsWidgets);
    expect(find.text('插件市场'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
  });
}
