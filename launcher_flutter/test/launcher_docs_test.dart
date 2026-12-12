import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:whale_launcher/platform/launcher_docs.dart';

void main() {
  test('loads launcher documents from the external docs folder', () async {
    final root = await Directory.systemTemp.createTemp('whale-docs-');
    addTearDown(() => root.delete(recursive: true));
    final docs = Directory(p.join(root.path, 'docs'));
    await docs.create();
    final file = File(p.join(docs.path, LauncherDocs.disclaimer.fileName));
    await file.writeAsString('# 免责声明\n\n外置正文。');

    final content = await LauncherDocs(root.path).read(LauncherDocs.disclaimer);

    expect(content.text, startsWith('# 免责声明'));
    expect(content.sha256Hex, hasLength(64));
    expect(content.sha256Hex, matches(RegExp(r'^[a-f0-9]{64}$')));
  });

  test('missing external documents fail clearly', () async {
    final root = await Directory.systemTemp.createTemp('whale-docs-missing-');
    addTearDown(() => root.delete(recursive: true));

    expect(
      () => LauncherDocs(root.path).read(LauncherDocs.disclaimer),
      throwsA(isA<FileSystemException>()),
    );
  });
}
