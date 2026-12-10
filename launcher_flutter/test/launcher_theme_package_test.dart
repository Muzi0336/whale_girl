import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:whale_launcher/data/theme/launcher_theme_package.dart';
import 'package:whale_launcher/ui/tokens/launcher_tokens.dart';

void main() {
  test('parses a compatible level-0 theme package', () {
    final bytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode(<String, dynamic>{
          'schema': 1,
          'id': 'night-glass',
          'name': '夜玻璃',
          'author': 'test',
          'version': '1.2.0',
          'colors': <String, dynamic>{
            'accent': '#86ADFF',
            'background': '#080C12',
            'surface': '#0F151E',
            'text': '#F4F7FA',
            'muted': '#98A6B8',
            'border': '#243140',
            'field': '#141C27',
          },
          'font': <String, dynamic>{
            'family': 'Microsoft YaHei UI',
            'scale': 1.05,
          },
          'metrics': <String, dynamic>{
            'corner': 16,
            'spacing': 1.03,
          },
          'dialog': <String, dynamic>{
            'surface': '#131B26',
            'border': '#243140',
            'corner': 14,
          },
        }),
      ),
    );

    final package = LauncherThemePackage.parse(bytes);
    expect(package.id, 'night-glass');
    expect(package.name, '夜玻璃');
    expect(package.colors['accent'], const Color(0xFF86ADFF));
    expect(package.fontFamily, 'Microsoft YaHei UI');
    expect(package.fontScale, 1.05);
    expect(package.corner, 16);
    expect(package.spacing, 1.03);
    expect(package.dialogCorner, 14);

    final tokens = LauncherChromeTokens.fromPackage(package);
    expect(tokens.radius(LauncherTokens.radiusCard), 16);
    expect(tokens.dialogCornerBase, 14);

    final base = LauncherColors.dark();
    final applied = applyThemePackage(base, package);
    expect(applied.accent, package.colors['accent']);
    expect(applied.ok, base.ok);
    expect(applied.warn, base.warn);
    expect(applied.bad, base.bad);
  });

  test('rejects unknown theme fields', () {
    final bytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode(<String, dynamic>{
          'schema': 1,
          'id': 'bad-theme',
          'name': 'Bad',
          'colors': <String, dynamic>{'accent': '#FFFFFF'},
          'dangerous': true,
        }),
      ),
    );

    expect(
      () => LauncherThemePackage.parse(bytes),
      throwsA(isA<LauncherThemeException>()),
    );
  });

  test('rejects final palettes that fail contrast', () {
    expect(
      () => LauncherThemePackage.parse(
        Uint8List.fromList(
          utf8.encode(
            jsonEncode(<String, dynamic>{
              'schema': 1,
              'id': 'low-contrast',
              'name': 'Low',
              'colors': <String, dynamic>{
                'background': '#EEEEEE',
                'surface': '#FFFFFF',
                'text': '#DDDDDD',
              },
            }),
          ),
        ),
      ),
      throwsA(isA<LauncherThemeException>()),
    );
  });
}
