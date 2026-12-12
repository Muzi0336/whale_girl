'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const read = (rel) => fs.readFileSync(path.join(root, rel), 'utf8');
const cmake = read('launcher_flutter/windows/CMakeLists.txt');
const mainCpp = read('launcher_flutter/windows/runner/main.cpp');
const runnerRc = read('launcher_flutter/windows/runner/Runner.rc');
const platform = read('launcher_flutter/lib/platform/launcher_platform.dart');
const voice = read('launcher_flutter/lib/platform/voice_host.dart');
const iss = read('installer/whale.iss');
const workflow = read('.github/workflows/installer.yml');
const buildScript = read('launcher_flutter/scripts/build-windows.ps1');

function section(text, name) {
  const start = text.indexOf(`[${name}]`);
  assert.ok(start >= 0, `missing [${name}]`);
  const rest = text.slice(start + name.length + 2);
  const end = rest.search(/\r?\n\[/);
  return end >= 0 ? rest.slice(0, end) : rest;
}

test('Flutter Windows entry keeps the WhaleLauncher.exe name', () => {
  assert.match(cmake, /^set\(BINARY_NAME "WhaleLauncher"\)$/m);
  assert.match(mainCpp, /window\.Create\(L"鲸鲸"/);
  assert.match(runnerRc, /VALUE "OriginalFilename", "WhaleLauncher\.exe"/);
  assert.match(runnerRc, /VALUE "ProductName", "鲸鲸"/);
  assert.match(runnerRc, /VALUE "CompanyName", "com\.whalegirl"/);
});

test('Flutter resources and voice adapter use launcher_runtime, not user data', () => {
  assert.match(cmake, /set\(INSTALL_BUNDLE_RUNTIME_DIR "\$\{CMAKE_INSTALL_PREFIX\}\/launcher_runtime"\)/);
  assert.match(cmake, /FLUTTER_ICU_DATA_FILE.*INSTALL_BUNDLE_RUNTIME_DIR/);
  assert.match(cmake, /FLUTTER_ASSET_DIR_NAME[\s\S]*INSTALL_BUNDLE_RUNTIME_DIR/);
  assert.match(cmake, /AOT_LIBRARY.*INSTALL_BUNDLE_RUNTIME_DIR/);
  assert.match(cmake, /INSTALL_BUNDLE_RUNTIME_DIR\}\/voice_host/);
  assert.match(mainCpp, /DartProject project\(L"launcher_runtime"\)/);
  assert.match(voice, /'launcher_runtime', 'voice_host'/);
  assert.doesNotMatch(cmake, /INSTALL_BUNDLE_DATA_DIR/);
});

test('installer packages the Flutter entry, DLLs and isolated runtime', () => {
  const files = section(iss, 'Files');
  assert.match(files, /launcher_flutter\\build\\windows\\x64\\runner\\Release\\WhaleLauncher\.exe/);
  assert.match(files, /Release\\\*\.dll"; DestDir: "\{app\}"/);
  assert.match(files, /Release\\launcher_runtime\\\*"; DestDir: "\{app\}\\launcher_runtime"/);
  assert.doesNotMatch(files, /launcher\\publish\\WhaleLauncher\.exe/);

  const del = section(iss, 'InstallDelete');
  assert.match(del, /Name: "\{app\}\\launcher_runtime"/);
  for (const stale of ['data\\flutter_assets', 'data\\icudtl.dat', 'data\\app.so']) {
    assert.ok(del.includes(stale), `old Flutter runtime is not cleaned: ${stale}`);
  }
  assert.doesNotMatch(del, /Name: "\{app\}\\data"/, 'must not delete the user data directory');
  assert.match(iss, /Type: filesandordirs; Name: "\{app\}\\data\\media-cache"/);
  assert.match(iss, /Type: filesandordirs; Name: "\{app\}\\launcher_runtime"/);
});

test('launcher resolves the installation root from the executable shortcut target', () => {
  assert.match(platform, /Platform\.resolvedExecutable/);
  assert.match(platform, /\.whale-installed\.json/);
  assert.match(platform, /'launcher_flutter'/);
});

test('installer CI builds and signs the Flutter executable before Inno', () => {
  const flutterBuild = workflow.indexOf('构建 Flutter 启动器');
  const signLauncher = workflow.indexOf('签启动器（SignPath）');
  const compile = workflow.indexOf('- name: 编译安装包');
  assert.ok(flutterBuild > 0 && flutterBuild < signLauncher && signLauncher < compile);
  assert.match(workflow, /subosito\/flutter-action@v2/);
  assert.match(workflow, /build-windows\.ps1 -Version \$env:version/);
  assert.match(workflow, /Copy-Item \.\\WhaleLauncher\.exe \(Join-Path \$release 'WhaleLauncher\.exe'\)/);
  for (const required of [
    'flutter_windows.dll',
    'launcher_runtime\\icudtl.dat',
    'launcher_runtime\\app.so',
    'launcher_runtime\\flutter_assets\\AssetManifest.bin',
    'launcher_runtime\\voice_host\\voice_host.exe'
  ]) {
    assert.ok(workflow.includes(required), `CI does not verify ${required}`);
  }
  assert.doesNotMatch(workflow, /dotnet publish launcher\/WhaleLauncher\.csproj/);
});

test('Windows build script injects the release version and validates the bundle', () => {
  assert.match(buildScript, /version: \$Version/);
  assert.match(buildScript, /build windows --release --no-tree-shake-icons/);
  assert.match(buildScript, /WhaleLauncher\.exe ProductVersion/);
  assert.match(buildScript, /launcher_runtime\\voice_host\\voice_host\.exe/);
  assert.match(buildScript, /finally/);
  assert.match(buildScript, /WriteAllText\(\$pubspec, \$original/);
});

test('Linux GTK packaging stays on its existing data bundle', () => {
  const linux = read('launcher_flutter/linux/CMakeLists.txt');
  assert.match(linux, /set\(INSTALL_BUNDLE_DATA_DIR "\$\{CMAKE_INSTALL_PREFIX\}\/data"\)/);
  assert.doesNotMatch(linux, /launcher_runtime/);
});
