import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

class LauncherDoc {
  const LauncherDoc(this.title, this.fileName);

  final String title;
  final String fileName;
}

class LauncherDocs {
  LauncherDocs(this.rootDirectory);

  final String rootDirectory;

  static const disclaimer = LauncherDoc('插件免责声明', '插件免责声明.md');
  static const all = <LauncherDoc>[
    LauncherDoc('插件文档（必看）', '插件市场规范.md'),
    disclaimer,
    LauncherDoc('插件作者入门', '插件作者入门.md'),
    LauncherDoc('插件下载指南', '插件下载指南.md'),
    LauncherDoc('插件安全检测', '插件安全检测.md'),
  ];

  String get directory => p.join(rootDirectory, 'docs');

  Future<LauncherDocContent> read(LauncherDoc doc) async {
    if (p.basename(doc.fileName) != doc.fileName) {
      throw const FormatException('文档文件名不合法');
    }
    final path = p.join(directory, doc.fileName);
    final file = File(path);
    if (!await file.exists()) {
      throw FileSystemException('找不到外置文档，请修复安装', path);
    }
    final bytes = await file.readAsBytes();
    if (bytes.length > 512 * 1024) {
      throw FileSystemException('文档超过 512 KiB 上限', path);
    }
    final text =
        utf8.decode(bytes).replaceFirst('\uFEFF', '').replaceAll('\r\n', '\n');
    if (text.trim().isEmpty) {
      throw FileSystemException('文档为空', path);
    }
    return LauncherDocContent(
      doc: doc,
      text: text,
      sha256Hex: sha256.convert(utf8.encode(text)).toString(),
    );
  }
}

class LauncherDocContent {
  const LauncherDocContent({
    required this.doc,
    required this.text,
    required this.sha256Hex,
  });

  final LauncherDoc doc;
  final String text;
  final String sha256Hex;
}
