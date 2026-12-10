import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whale_launcher/app/launcher_controller.dart';
import 'package:whale_launcher/data/api/launcher_api.dart';
import 'package:whale_launcher/main.dart';
import 'package:whale_launcher/platform/launcher_platform.dart';

void main() {
  testWidgets('persona fits inside the shell at 390 px', (tester) async {
    FlutterErrorDetails? details;
    final previousOnError = FlutterError.onError;
    FlutterError.onError = (value) {
      details = value;
      previousOnError?.call(value);
    };
    addTearDown(() => FlutterError.onError = previousOnError);
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = LauncherAppController(
      platform: LauncherPlatform(Directory.systemTemp.path),
      api: LauncherApi(
        client: MockClient((request) async => http.Response(
              jsonEncode(<String, dynamic>{
                'ok': true,
                'config': <String, dynamic>{},
                'items': <dynamic>[],
                'emotions': <dynamic>[],
                'presets': <dynamic>[],
                'persona': <String, dynamic>{},
                'accounts': <dynamic>[],
              }),
              200,
              headers: const <String, String>{
                'content-type': 'application/json; charset=utf-8',
              },
            )),
      ),
    );
    addTearDown(controller.dispose);
    controller.selectPage(LauncherPage.persona);
    await tester.pumpWidget(LauncherApp(controller: controller));
    await tester.pump(const Duration(milliseconds: 300));
    final exception = tester.takeException();
    if (exception is FlutterError) {
      debugPrint(exception.toStringDeep());
      debugPrint(details?.toString());
    }
    expect(exception, isNull);
  });
}
