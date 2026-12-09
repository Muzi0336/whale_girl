'use strict';

const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');

const root = path.resolve(__dirname, '..');
const read = (rel) => fs.readFileSync(path.join(root, rel), 'utf8').replace(/\r\n/g, '\n');
const forbiddenUserPath = ['', 'home', 'admin1'].join('/');

test('Windows 与 Linux 使用平台前缀 tag', () => {
  assert.match(read('.github/workflows/installer.yml'), /tags:\s*\n\s*- 'windows-v\*'/);
  assert.match(read('.github/workflows/linux-installer.yml'), /tags:\s*\n\s*- 'linux-v\*'/);
  assert.match(read('.github/workflows/linux-installer.yml'), /\bgobject-introspection\b/);
  assert.match(read('.github/workflows/linux-installer.yml'), /timeout --kill-after=2s 10s env APPIMAGE_EXTRACT_AND_RUN=1/);
  assert.match(read('.github/workflows/release-all.yml'), /options:\s*\n\s*- all\s*\n\s*- windows\s*\n\s*- linux/);
});

test('Linux 包版本与 CHANGELOG 最新条目对齐', () => {
  const pkg = JSON.parse(read('linux/package.json'));
  const changelog = read('docs/CHANGELOG-LINUX.md');
  assert.equal(pkg.version, '0.2.0');
  assert.match(changelog, /^## 0\.2\.0$/m);
  assert.match(changelog, /^## 0\.1\.0\n\n> 未单独发布，随 0\.2\.0 发布$/m);
  const versions = [...changelog.matchAll(/^## ([^\n]+)$/gm)].map((match) => match[1]);
  assert.equal(versions[0], pkg.version);
});

test('Linux 构建脚本覆盖 deb、AppImage 和当前产物校验值', () => {
  const script = read('linux/scripts/build-package.sh');
  assert.match(script, /dpkg-deb --root-owner-group --build/);
  assert.match(script, /appimage_deploy_executables\(\)/);
  assert.ok(script.includes('"$appdir/opt/whale-girl/runtime/node"'));
  assert.ok(script.includes('"$appdir/opt/whale-girl/whale-girl-launcher"'));
  assert.ok(script.includes('"$appdir/usr/bin/python3"'));
  assert.ok(script.includes('"$appdir/usr/bin/xprop"'));
  assert.ok(script.includes('deploy_args+=(--executable "$executable")'));
  assert.match(script, /DEPLOY_GTK_VERSION=4 APPIMAGE_EXTRACT_AND_RUN=1 "\$linuxdeploy" "\$\{deploy_args\[@\]\}"/);
  assert.match(script, /appimagetool.*--runtime-file/s);
  assert.match(script, /WhaleGirl-\$\{VER\}-x86_64\.AppImage/);
  assert.match(script, /SHA256SUMS-linux\.txt/);
  assert.match(script, /cc\.zyyc\.whalegirl\.linux\.metainfo\.xml/);
  assert.match(script, /appdir\/usr\/bin\/python3/);
  assert.match(script, /PYTHONHOME=/);
  assert.match(script, /GITHUB_ACTIONS/);
  assert.match(script, /OUT="\$ARTIFACTS"/);
  assert.match(script, /installer\/linux\/tools/);
});

test('debug linuxdeploy executable helper 行为验证真实 AppDir 路径', { skip: process.platform !== 'linux' }, (t) => {
  fs.mkdirSync(path.join(root, 'artifacts/linux'), { recursive: true });
  const fixture = fs.mkdtempSync(path.join(root, 'artifacts/linux/test-debug-'));
  t.after(() => fs.rmSync(fixture, { recursive: true, force: true }));
  const files = [
    'opt/whale-girl/runtime/node',
    'opt/whale-girl/whale-girl-launcher',
    'usr/bin/python3',
    'usr/bin/xprop',
  ];
  for (const rel of files) {
    const file = path.join(fixture, rel);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, '');
    fs.chmodSync(file, 0o755);
  }
  const output = execFileSync('bash', [
    path.join(root, 'linux/scripts/build-package.sh'),
    '--debug-linuxdeploy-executables',
    fixture,
  ], { cwd: root, encoding: 'utf8' });
  assert.deepEqual(output.trim().split('\n'), files.map((rel) => path.join(fixture, rel)));
});

test('AppImage 工具校验在 build_appimage 前从 tools 目录执行', () => {
  const script = read('linux/scripts/build-package.sh');
  const readme = read('installer/linux/README.md');
  assert.ok(readme.includes('(cd installer/linux/tools && sha256sum -c CHECKSUMS.sha256)'));
  assert.ok(script.includes('cd "$TOOLS"'));
  assert.ok(script.includes('sha256sum -c CHECKSUMS.sha256'));
  assert.ok(script.indexOf('verify_appimage_tools') < script.indexOf('build_appimage\n'));
  for (const tool of [
    'linuxdeploy-x86_64.AppImage',
    'linuxdeploy-plugin-gtk',
    'appimagetool-x86_64.AppImage',
    'runtime-x86_64',
  ]) {
    assert.ok(script.includes(tool), tool);
  }
});

test('feature parity 按真实代码状态精确分类', () => {
  const parity = JSON.parse(read('linux/feature-parity.json'));
  const byId = new Map(parity.features.map((feature) => [feature.id, feature]));
  assert.equal(parity.statusDefinitions.implemented.length > 0, true);
  assert.equal(parity.statusDefinitions['backend-only'].length > 0, true);
  assert.equal(parity.statusDefinitions['not-implemented'].length > 0, true);
  assert.equal(parity.statusDefinitions['certification-required'].length > 0, true);
  for (const id of ['plugins', 'stickers', 'moments', 'voice', 'reminders', 'account-switch']) {
    assert.equal(byId.get(id).linux, 'backend-only', id);
  }
  for (const id of ['mention-send', 'image-send', 'sticker-send', 'voice-send', 'contacts-sync']) {
    assert.equal(byId.get(id).linux, 'not-implemented', id);
  }
  for (const id of ['text-send', 'message-receive']) {
    assert.equal(byId.get(id).linux, 'certification-required', id);
  }
  for (const id of ['status', 'start-stop', 'model-settings', 'persona', 'diagnostics', 'settings']) {
    assert.equal(byId.get(id).linux, 'implemented', id);
  }
  assert.equal(byId.get('text-send').linux, 'certification-required');
  assert.equal(byId.get('mention-send').linux, 'not-implemented');
  assert.notEqual(byId.get('text-send').linux, 'implemented');
  assert.notEqual(byId.get('mention-send').linux, 'implemented');
  assert.match(read('docs/CHANGELOG-LINUX.md'), /配置\/后端准备.*端到端完成/s);
});

test('Linux staging 固定在唯一 build-* 目录且不删除工作区', () => {
  const script = read('linux/scripts/build-package.sh');
  assert.match(script, /ARTIFACTS="\$ROOT\/artifacts\/linux"/);
  assert.match(script, /RUN_ID=.*GITHUB_RUN_ID/);
  assert.match(script, /mktemp -d "\$ARTIFACTS\/build-\$\{VER\}-\$\{RUN_ID\}\.XXXXXX"/);
  assert.doesNotMatch(script, /TMPDIR:-\/tmp/);
  assert.doesNotMatch(script, /mktemp\s+-d\s+["']?\/tmp/);
  assert.match(script, /TMPDIR="\$BUILD_TMP"/);
  assert.match(script, /Linux package workspace retained/);
  assert.doesNotMatch(script, /export\s+HOME=/);
  assert.doesNotMatch(script, /\brm\s+-rf\b/);
  assert.doesNotMatch(script, /safe_remove_build_dir|cleanup\(\)/);
  if (process.platform === 'linux') {
    const mode = fs.statSync(path.join(root, 'linux/scripts/build-package.sh')).mode & 0o777;
    assert.equal(mode, 0o755);
  }
});

test('本地发布默认 download，支持 --out 且不覆盖其他安装包', () => {
  const script = read('linux/scripts/build-package.sh');
  assert.ok(script.includes('OUT="$ROOT/download"'));
  assert.match(script, /--out\) OUT=\$\{2:\?missing output\}/);
  assert.equal(script.includes(forbiddenUserPath), false);
  assert.equal(read('docs/CHANGELOG-LINUX.md').includes(forbiddenUserPath), false);
  assert.equal(read('installer/linux/README.md').includes(forbiddenUserPath), false);
  assert.match(script, /refusing to overwrite existing package/);
  assert.match(script, /if \[\[ -e "\$OUT\/\$name" \]\]/);
  assert.match(script, /if \[\[ -e "\$target" \]\]/);
  assert.match(script, /cp --no-clobber -- "\$package" "\$target"/);
  assert.doesNotMatch(script, /rm -f "\$OUT\/SHA256SUMS-linux\.txt"/);
});

test('Rust launcher 静态接入使用确认后的 manifest、bin 和 target', () => {
  const script = read('linux/scripts/build-package.sh');
  assert.match(script, /CARGO_BIN="\$\{CARGO:-\$ROOT\/\.tools\/rust\/cargo\/bin\/cargo\}"/);
  assert.match(script, /RUSTUP_HOME_DIR="\$\{RUSTUP_HOME:-\$ROOT\/\.tools\/rust\/rustup\}"/);
  assert.match(script, /CARGO_HOME_DIR="\$\{CARGO_HOME:-\$ROOT\/\.tools\/rust\/cargo\}"/);
  assert.match(script, /RUST_MANIFEST="\$ROOT\/linux\/rust\/Cargo\.toml"/);
  assert.match(script, /RUST_BIN_NAME=whale-girl-launcher/);
  assert.match(script, /RUST_TARGET_DIR="\$RUN_ROOT\/rust-target"/);
  assert.match(script, /\[\[ "\$RUST_TARGET_DIR" == \/\* && "\$RUST_TARGET_DIR" == "\$RUN_ROOT\/rust-target" \]\]/);
  assert.ok(script.includes('cd "$ROOT/linux/rust"'));
  assert.ok(script.includes('"$CARGO_BIN" build --release --bin "$RUST_BIN_NAME"'));
  assert.doesNotMatch(script, /--manifest-path/);
  assert.ok(script.includes('CARGO_TARGET_DIR="$RUST_TARGET_DIR"'));
  assert.ok(script.includes('cp "$RUST_BINARY" "$APP/whale-girl-launcher"'));
  assert.ok(script.includes('exec "$WHALE_APP_ROOT/whale-girl-launcher" "$@"'));
  assert.doesNotMatch(script, /\bcurl\b|\bwget\b|git clone/);
});

test('SHA256 只增量维护本次当前版本产物并核对源/目标', () => {
  const script = read('linux/scripts/build-package.sh');
  assert.match(script, /SUMS_NEXT="\$RUN_ROOT\/SHA256SUMS-linux\.txt"/);
  assert.match(script, /while IFS= read -r line/);
  assert.match(script, /case "\$line" in/);
  assert.match(script, /SOURCE_SHA\["\$base"\]=.*sha256sum/);
  assert.match(script, /TARGET_SHA\["\$base"\]=.*sha256sum/);
  assert.match(script, /sha256 mismatch after publish/);
  assert.match(script, /sha256sum -- "\$base"/);
  assert.doesNotMatch(script, /sha256sum \*\.deb \*\.AppImage/);
});

test('Linux 包保留运行资源、安装 feature-parity 且不伪造认证', () => {
  const script = read('linux/scripts/build-package.sh');
  assert.match(script, /cp -a "\$ROOT\/bridge_linux" "\$APP\/"/);
  assert.match(script, /mkdir -p "\$APP\/linux\/scripts"/);
  assert.ok(script.includes('cp "$ROOT/linux/scripts/plugin-manager.js" "$APP/linux/scripts/plugin-manager.js"'));
  assert.doesNotMatch(script, /cp[^\n]*"\$ROOT\/linux\/scripts"\s/);
  assert.doesNotMatch(script, /check-bridge-certification/);
  assert.match(script, /linux\/feature-parity\.json/);
  assert.match(script, /linux\/scripts\/plugin-manager\.js/);
  assert.match(script, /"\$ROOT\/linux\/README\.md"/);
  assert.match(script, /assets config docs/);
  assert.match(script, /certification file must not be packaged/);
  assert.doesNotMatch(script, /cp[^\n]*bridge-certification\.json/);
});

test('deb Depends 明示 bridge 与 Rust GTK 依赖', () => {
  const script = read('linux/scripts/build-package.sh');
  for (const dependency of [
    'python3 (>= 3.12)',
    'python3-gi',
    'python3-cryptography',
    'gir1.2-atspi-2.0',
    'gir1.2-gtk-3.0',
    'x11-utils',
    'libatspi2.0-0t64',
    'libgtk-3-0t64',
    'libgtk-4-1',
  ]) {
    assert.ok(script.includes(dependency), dependency);
  }
});

test('AppImage Python 依赖只复制 gi/cryptography/xprop，不复制开发机 site-packages', () => {
  const script = read('linux/scripts/build-package.sh');
  assert.match(script, /dist_packages=\/usr\/lib\/python3\/dist-packages/);
  assert.ok(script.includes('cp -a "$dist_packages/gi"'));
  assert.ok(script.includes('cp -a "$dist_packages/cryptography"'));
  assert.ok(script.includes('cp "$dist_packages"/_cffi_backend*.so'));
  assert.ok(script.includes('cp /usr/bin/xprop'));
  assert.doesNotMatch(script, /site\.getsitepackages/);
  assert.doesNotMatch(script, /\/usr\/local\/lib\/python/);
});

test('AppImage 显式部署 ELF、库和 typelib 依赖', () => {
  const script = read('linux/scripts/build-package.sh');
  assert.match(script, /pkg-config or pkgconf is required/);
  assert.match(script, /gobject-introspection-1\.0/);
  assert.match(script, /dynload_dir="\$appdir\/usr\/lib\/python\$\{python_version\}\/lib-dynload"/);
  assert.match(script, /dynload_args=\(--appdir "\$appdir" "--deploy-deps-only=\$dynload_dir"\)/);
  assert.match(script, /find "\$dynload_dir" -maxdepth 1 -type f -name '\*\.so' -print -quit/);
  assert.match(script, /_rust\.abi3\.so/);
  assert.match(script, /libgtk-4\.so\.1/);
  assert.match(script, /libgio-2\.0\.so\.0/);
  assert.match(script, /libgobject-2\.0\.so\.0/);
  assert.match(script, /libglib-2\.0\.so\.0/);
  assert.match(script, /libgtk-3\.so\.0/);
  assert.match(script, /libgdk-3\.so\.0/);
  assert.match(script, /libatspi\.so\.0/);
  for (const typelib of ['Gtk-3.0.typelib', 'Gdk-3.0.typelib', 'GdkX11-3.0.typelib', 'Atspi-2.0.typelib']) {
    assert.ok(script.includes(typelib), typelib);
  }
  assert.match(script, /--library "\$gi_lib" --library "\$rust_lib"/);
  assert.match(script, /--library "\$libgtk4" --library "\$libgio" --library "\$libgobject" --library "\$libglib"/);
  assert.match(script, /--library "\$libgtk3" --library "\$libgdk3" --library "\$libatspi"/);
  assert.match(script, /dist-packages\/cryptography" \\\n\s+-type f -name '\*\.pyc' -delete/);
  assert.match(script, /dist-packages\/cryptography" \\\n\s+-depth -type d -name __pycache__ -empty -delete/);
});

test('AppRun 固定包内 Python 环境且不继承调用者 PYTHONPATH', () => {
  const script = read('linux/scripts/build-package.sh');
  assert.ok(script.includes('export PYTHONHOME="\\$HERE/usr"'));
  assert.ok(script.includes('export PYTHONPATH="\\$WHALE_APP_ROOT:\\$WHALE_APP_ROOT/linux:\\$HERE/usr/lib/python3/dist-packages"'));
  assert.ok(script.includes('export PYTHONNOUSERSITE=1'));
  assert.ok(script.includes('export GI_TYPELIB_PATH="\\$HERE/usr/lib/girepository-1.0\\${GI_TYPELIB_PATH:+:\\$GI_TYPELIB_PATH}"'));
  assert.doesNotMatch(script, /PYTHONPATH="[^"]*\$\{PYTHONPATH/);
});

test('烟测解包到 build-* 并检查 Rust launcher、入口和关键资源', () => {
  const script = read('linux/scripts/build-package.sh');
  assert.match(script, /smoke_deb\(\)/);
  assert.match(script, /dpkg-deb -x "\$package" "\$smoke_root"/);
  assert.match(script, /--appimage-extract/);
  assert.match(script, /whale-girl-launcher/);
  assert.ok(script.includes('grep -Fq \'exec "$WHALE_APP_ROOT/whale-girl-launcher" "$@"\' "$entry"'));
  assert.match(script, /linux\/feature-parity\.json/);
  assert.match(script, /linux\/whale_gtk/);
  assert.match(script, /bridge_linux/);
  assert.doesNotMatch(script, /dpkg -i/);
  assert.doesNotMatch(script, /apt-get install/);
  assert.match(script, /env -i PATH=/);
  assert.match(script, /PYTHONNOUSERSITE=1/);
  assert.match(script, /import bridge_linux\.atspi/);
  assert.match(script, /sys\.prefix/);
  assert.match(script, /site-packages/);
  assert.match(script, /\/usr\/local/);
  assert.match(script, /ldd \/usr\/bin\/xprop/);
  assert.match(script, /ldd "\$package_root\/usr\/bin\/xprop"/);
  assert.doesNotMatch(script, /xprop -version/);
  assert.match(script, /verify_appimage_gtk_hook/);
  assert.ok(script.includes("grep -Eq 'source[[:space:]]+.*apprun-hooks.*linuxdeploy-plugin-gtk\\.sh'"));
  assert.match(script, /XDG_DATA_DIRS GSETTINGS_SCHEMA_DIR GTK_PATH GDK_PIXBUF/);
  assert.match(script, /PROJECT_GUI_SMOKE_ROOT="\$ROOT\/\.tools\/gui-smoke"/);
  assert.match(script, /candidate="\$\{WHALE_XVFB_RUN:-\}"/);
  assert.ok(script.includes('candidate="$PROJECT_GUI_SMOKE_ROOT/bin/xvfb-run"'));
  assert.ok(script.includes('command -v xvfb-run'));
  assert.match(script, /"\$xvfb_run" -a timeout --kill-after=2s 8s/);
  assert.match(script, /PATH="\$\{tool_path:\+\$tool_path:\}\/usr\/bin:\/bin"/);
  assert.match(script, /PATH="\$package_root\/usr\/bin\$\{tool_path:\+:\$tool_path\}:\/usr\/bin:\/bin"/);
  assert.match(script, /WHALE_KERNEL_PORT=18788/);
  assert.match(script, /Gtk-CRITICAL/);
  assert.match(script, /LD_DEBUG=libs/);
  assert.match(script, /run_deb_gui_smoke/);
  assert.match(script, /run_appimage_gui_smoke/);
  assert.match(script, /calling init: \$package_root\/usr\/lib\/\$lib" "\$stdout_log" "\$stderr_log"/);
});

test('plugin-manager 包内隔离 install/list/uninstall smoke 契约', () => {
  const script = read('linux/scripts/build-package.sh');
  assert.match(script, /run_plugin_manager_smoke\(\)/);
  assert.match(script, /plugin-manager-\$label/);
  assert.match(script, /createPluginManager\(\{ env: process\.env \}\)/);
  assert.match(script, /operation: 'install'/);
  assert.match(script, /operation: 'list'/);
  assert.match(script, /operation: 'uninstall'/);
  assert.match(script, /package-smoke/);
  assert.match(script, /expected_prefix="\$package_root\/usr"/);
  assert.match(script, /"\$python_cmd" -I -B -/);
  assert.match(script, /zipfile\.__file__/);
  assert.match(script, /run_plugin_manager_smoke "deb".*\/usr\/bin\/python3/);
  assert.match(script, /run_plugin_manager_smoke "appimage".*"\$package_root\/usr\/bin\/python3"/);
  assert.match(script, /tests directory leaked into package/);
  assert.match(script, /cache or bytecode leaked into package/);
});

test('打包只从 .tools 调 Cargo，不复制工具链或 rust target', () => {
  const script = read('linux/scripts/build-package.sh');
  assert.match(script, /CARGO_BIN="\$\{CARGO:-\$ROOT\/\.tools\/rust\/cargo\/bin\/cargo\}"/);
  assert.doesNotMatch(script, /cp[^\n]*\.tools/);
  assert.doesNotMatch(script, /cp[^\n]*rust-target/);
  assert.match(script, /-name \.tools -o -name rust-target/);
});

test('Linux service 版本 sed 准确匹配 Environment= 行', () => {
  const script = read('linux/scripts/build-package.sh');
  const pkg = JSON.parse(read('linux/package.json'));
  const service = read('linux/whale-girl.service');
  assert.ok(script.includes('s/^Environment=WHALE_PACKAGE_VERSION=.*/Environment=WHALE_PACKAGE_VERSION=$VER/'));
  assert.match(service, new RegExp(`^Environment=WHALE_PACKAGE_VERSION=${pkg.version.replaceAll('.', '\\.')}$`, 'm'));
});

test('Linux service 启动 headless supervisor 且不固定 XDG 覆盖', () => {
  const service = read('linux/whale-girl.service');
  assert.match(service, /^Type=simple$/m);
  assert.match(service, /^Environment=WHALE_PACKAGE_VERSION=/m);
  assert.match(service, /^WorkingDirectory=\/opt\/whale-girl$/m);
  assert.match(service, /^ExecStart=\/opt\/whale-girl\/whale-girl-launcher --service$/m);
  assert.match(service, /^KillMode=mixed$/m);
  assert.match(service, /^TimeoutStopSec=20$/m);
  assert.match(service, /^PassEnvironment=WHALE_CONFIG_HOME WHALE_DATA_HOME WHALE_PACKAGE_VERSION$/m);
  assert.match(service, /^Restart=on-failure$/m);
  assert.match(service, /^RestartSec=2$/m);
  assert.match(service, /^WantedBy=default\.target$/m);
  assert.doesNotMatch(service, /graphical-session\.target/);
  assert.doesNotMatch(service, /WHALE_CONFIG_HOME=/);
  assert.doesNotMatch(service, /WHALE_DATA_HOME=/);
  assert.match(read('linux/whale-girl.desktop'), /Exec=whale-girl/);
});

test('Linux Stable 认证绑定微信版本和当前提交', () => {
  const gate = read('linux/scripts/check-bridge-certification.js');
  assert.match(gate, /wechatVersion/);
  assert.match(gate, /git', \['rev-parse', 'HEAD'\]/);
});
