'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const test = require('node:test');
const { wechatBridgeStatus, LINUX_WECHAT_VERSION } = require('../src/services/platformStatus');

function runtime(root) {
  return { config: { root } };
}

test('Linux 微信桥默认因认证缺失而关闭', () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'whale-bridge-status-'));
  if (process.platform !== 'linux') return;
  const status = wechatBridgeStatus(runtime(root), {});
  assert.equal(status.backend, 'linux-atspi');
  assert.equal(status.supported, false);
  assert.equal(status.clientVersion, LINUX_WECHAT_VERSION);
});

test('认证文件只接受目标微信版本', () => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'whale-bridge-cert-'));
  fs.mkdirSync(path.join(root, 'linux'));
  fs.writeFileSync(path.join(root, 'linux', 'bridge-certification.json'),
    JSON.stringify({ certified: true, wechatVersion: LINUX_WECHAT_VERSION }));
  if (process.platform !== 'linux') return;
  assert.equal(wechatBridgeStatus(runtime(root), {}).supported, true);
  fs.writeFileSync(path.join(root, 'linux', 'bridge-certification.json'),
    JSON.stringify({ certified: true, wechatVersion: '9.9.9' }));
  assert.equal(wechatBridgeStatus(runtime(root), {}).supported, false);
});
