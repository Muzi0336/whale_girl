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

function readFeatureParity(root) {
  const file = path.join(root, 'linux', 'feature-parity.json');
  try {
    const value = JSON.parse(fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, ''));
    return Array.isArray(value.features) ? value.features : [];
  } catch {
    return [];
  }
}

function wechatBridgeStatus(runtime, env = process.env) {
  const features = readFeatureParity(runtime.config.root);
  const incomplete = features.filter((item) => item.required === true && item.linux !== 'implemented').map((item) => item.id);
  if (process.platform === 'win32') {
    return {
      backend: 'windows-uia',
      supported: true,
      clientVersion: null,
      reason: '',
      featureParity: { complete: incomplete.length === 0, incomplete },
    };
  }
  if (process.platform !== 'linux') {
    return {
      backend: 'unsupported',
      supported: false,
      clientVersion: null,
      reason: '当前系统不支持微信桥接',
      featureParity: { complete: false, incomplete },
    };
  }
  const cert = readCertification(runtime.config.root);
  const forced = env.WHALE_LINUX_BRIDGE_READY === '1';
  const ready = Boolean((cert || forced) && incomplete.length === 0);
  return {
    backend: 'linux-atspi',
    supported: ready,
    clientVersion: String(env.WHALE_WECHAT_CLIENT_VERSION || cert?.wechatVersion || LINUX_WECHAT_VERSION),
    reason: ready
      ? ''
      : cert || forced
        ? `功能一致性未完成：${incomplete.join(', ')}`
      : `Linux 微信桥尚未通过 ${LINUX_WECHAT_VERSION} 认证门禁`,
    featureParity: { complete: incomplete.length === 0, incomplete },
  };
}

module.exports = { LINUX_WECHAT_VERSION, wechatBridgeStatus };
