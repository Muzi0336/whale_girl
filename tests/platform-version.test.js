'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const test = require('node:test');
const { resolvePlatform } = require('../scripts/platform-version');

function fixture() {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'whale-platform-version-'));
  fs.mkdirSync(path.join(root, 'linux'), { recursive: true });
  fs.writeFileSync(path.join(root, 'package.json'), JSON.stringify({ version: '4.2.2' }));
  fs.writeFileSync(path.join(root, 'linux', 'package.json'), JSON.stringify({ version: '0.1.0' }));
  return root;
}

test('平台版本各自读取自己的 package.json', () => {
  const root = fixture();
  assert.equal(resolvePlatform('windows', {}, root).version, '4.2.2');
  assert.equal(resolvePlatform('linux', {}, root).version, '0.1.0');
});

test('平台 tag 必须使用对应前缀且版本一致', () => {
  const root = fixture();
  assert.equal(resolvePlatform('windows', { tag: 'windows-v4.2.2' }, root).version, '4.2.2');
  assert.equal(resolvePlatform('linux', { tag: 'linux-v0.1.0' }, root).version, '0.1.0');
  assert.throws(() => resolvePlatform('linux', { tag: 'v0.1.0' }, root), /linux-v/);
  assert.throws(() => resolvePlatform('windows', { tag: 'linux-v4.2.2' }, root), /windows-v/);
  assert.throws(() => resolvePlatform('linux', { tag: 'linux-v9.9.9' }, root), /不一致/);
});
