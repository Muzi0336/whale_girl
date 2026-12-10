import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whale_launcher/app/launcher_theme.dart';
import 'package:whale_launcher/data/config/launcher_ui_config.dart';
import 'package:whale_launcher/ui/tokens/launcher_tokens.dart';
import 'package:whale_launcher/ui/widgets/launcher_widgets.dart';

Widget themed(Widget child) => LauncherTheme(
    colors: LauncherColors.dark(),
    config: const LauncherUiConfig(),
    child: MaterialApp(home: Scaffold(body: child)));

void main() {
  for (final width in [260.0, 390.0, 600.0, 880.0, 1240.0]) {
    testWidgets('header right edge and overflow actions at $width',
        (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var clicked = false;
      await tester.pumpWidget(themed(Align(
          alignment: Alignment.topLeft,
          child: PageHeader(title: '插件市场', actions: [
            LauncherButton('安装',
                kind: LauncherButtonKind.primary, onPressed: () {}),
            LauncherButton('重新读取当前配置', onPressed: () => clicked = true),
            LauncherButton('刷新', onPressed: () {}),
          ]))));
      final menu = find.byType(PopupMenuButton<int>);
      final last = menu.evaluate().isNotEmpty
          ? menu
          : find.widgetWithText(LauncherButton, '刷新');
      expect(tester.getBottomRight(last).dx, closeTo(width, 1));
      expect(tester.getTopLeft(last).dy, lessThan(40));
      if (menu.evaluate().isNotEmpty) {
        await tester.tap(menu);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('重新读取当前配置').last);
      await tester.pumpAndSettle();
      expect(clicked, true);
      expect(tester.takeException(), isNull);
    });
  }

  for (final confirm in [true, false]) {
    testWidgets(
        'forced dialog explicit ${confirm ? 'confirm' : 'cancel'} works',
        (tester) async {
      bool? result;
      await tester.pumpWidget(themed(Builder(
          builder: (context) => LauncherButton('打开', onPressed: () async {
                result = await showAppDialog(context,
                    title: '确认操作', body: '内容', confirm: '执行', cancel: '返回');
              }))));
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.text('确认操作'), findsOneWidget);
      await tester.tap(find.text(confirm ? '执行' : '返回'));
      await tester.pumpAndSettle();
      expect(result, confirm);
      expect(find.text('确认操作'), findsNothing);
    });
  }

  testWidgets('edits during a save are serialized and failed saves stay dirty',
      (tester) async {
    final key = GlobalKey<AutoSaveFormState>();
    final first = Completer<void>();
    var calls = 0;
    var fail = false;
    await tester.pumpWidget(themed(AutoSaveForm(
        key: key,
        save: () async {
          calls++;
          if (calls == 1) await first.future;
          if (fail) throw StateError('disk full');
        },
        child: const SizedBox())));
    key.currentState!.changed(immediate: true);
    await tester.pump(const Duration(milliseconds: 1));
    key.currentState!.changed();
    first.complete();
    await tester.pump(const Duration(milliseconds: 1));
    expect(calls, 2);
    expect(key.currentState!.hasPendingChanges, false);
    fail = true;
    key.currentState!.changed(immediate: true);
    await tester.pump(const Duration(milliseconds: 1));
    expect(key.currentState!.hasPendingChanges, true);
    fail = false;
    await key.currentState!.flush();
    expect(key.currentState!.hasPendingChanges, false);
    expect(calls, 4);
  });
  testWidgets('failed autosave is visible and retry saves latest values',
      (tester) async {
    final key = GlobalKey<AutoSaveFormState>();
    var fail = true;
    var calls = 0;
    await tester.pumpWidget(themed(AutoSaveForm(
        key: key,
        save: () async {
          calls++;
          if (fail) throw StateError('disk full');
        },
        child: const Text('表单'))));
    key.currentState!.changed();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.textContaining('尚未保存'), findsOneWidget);
    expect(await AutoSaveForm.flushAll(), false);
    fail = false;
    await tester.tap(find.text('重试保存'));
    await tester.pump();
    expect(find.textContaining('尚未保存'), findsNothing);
    expect(key.currentState!.hasPendingChanges, false);
    expect(calls, 3);
    expect(await AutoSaveForm.flushAll(), true);
  });
}
