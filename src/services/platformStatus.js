'use strict';

const fs = require('node:fs');
const path = require('node:path');

const LINUX_WECHAT_VERSION = '4.1.13.29';

function readCertification(root) {
  const file = path.join(root, 'linux', 'bridge-certification.json');
  try {
    const value = JSON.parse(fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, ''));
    if (value && value.certified === true && value.wechatVersion === LINUX_WECHAT_VERSION) return value;
  } catch {
    // Missing or malformed certification means Linux bridge stays disabled.
  }
  return null;
}

function wechatBridgeStatus(runtime, env = process.env) {
  if (process.platform === 'win32') {
    return {
      backend: 'windows-uia',
      supported: true,
      clientVersion: null,
      reason: '',
    };
  }
  if (process.platform !== 'linux') {
    return {
      backend: 'unsupported',
      supported: false,
      clientVersion: null,
      reason: '当前系统不支持微信桥接',
    };
  }
  const cert = readCertification(runtime.config.root);
  const forced = env.WHALE_LINUX_BRIDGE_READY === '1';
  return {
    backend: 'linux-atspi',
    supported: Boolean(cert || forced),
    clientVersion: String(env.WHALE_WECHAT_CLIENT_VERSION || cert?.wechatVersion || LINUX_WECHAT_VERSION),
    reason: cert || forced ? '' : `Linux 微信桥尚未通过 ${LINUX_WECHAT_VERSION} 认证门禁`,
  };
}

module.exports = { LINUX_WECHAT_VERSION, wechatBridgeStatus };
