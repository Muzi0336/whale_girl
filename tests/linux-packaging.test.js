'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');

const root = path.resolve(__dirname, '..');
const read = (rel) => fs.readFileSync(path.join(root, rel), 'utf8');

test('Windows 与 Linux 使用平台前缀 tag', () => {
  assert.match(read('.github/workflows/installer.yml'), /tags:\s*\n\s*- 'windows-v\*'/);
  assert.match(read('.github/workflows/linux-installer.yml'), /tags:\s*\n\s*- 'linux-v\*'/);
  assert.match(read('.github/workflows/release-all.yml'), /options:\s*\n\s*- all\s*\n\s*- windows\s*\n\s*- linux/);
});

test('Linux 构建脚本覆盖 deb、AppImage 和校验值', () => {
  const script = read('linux/scripts/build-package.sh');
  assert.match(script, /dpkg-deb --root-owner-group --build/);
  assert.match(script, /DEPLOY_GTK_VERSION=4 APPIMAGE_EXTRACT_AND_RUN=1 "\$linuxdeploy" --appdir/);
  assert.match(script, /appimagetool.*--runtime-file/s);
  assert.match(script, /WhaleGirl-\$\{VER\}-x86_64\.AppImage/);
  assert.match(script, /SHA256SUMS-linux\.txt/);
  assert.match(script, /cc\.zyyc\.whalegirl\.linux\.metainfo\.xml/);
  assert.match(script, /appdir\/usr\/bin\/python3/);
  assert.match(script, /PYTHONHOME=/);
  assert.match(script, /GITHUB_ACTIONS/);
  assert.match(script, /OUT="\$ROOT\/download"/);
  assert.match(script, /OUT="\$ROOT\/artifacts\/linux"/);
  assert.match(script, /installer\/linux\/tools/);
});

test('Linux service 与桌面入口使用 XDG 目录', () => {
  const service = read('linux/whale-girl.service');
  assert.match(service, /WHALE_CONFIG_HOME=%h\/\.config\/whale-girl/);
  assert.match(service, /WHALE_DATA_HOME=%h\/\.local\/share\/whale-girl/);
  assert.match(read('linux/whale-girl.desktop'), /Exec=whale-girl/);
});

test('Linux Stable 认证绑定微信版本和当前提交', () => {
  const gate = read('linux/scripts/check-bridge-certification.js');
  assert.match(gate, /wechatVersion/);
  assert.match(gate, /git', \['rev-parse', 'HEAD'\]/);
});
