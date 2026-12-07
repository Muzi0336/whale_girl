'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');

const root = path.resolve(__dirname, '..', '..');
const expected = '4.1.13.29';
const file = path.join(root, 'linux', 'bridge-certification.json');
const parityFile = path.join(root, 'linux', 'feature-parity.json');
if (!fs.existsSync(file)) {
  console.error(`Linux bridge certification missing: ${path.relative(root, file)}`);
  process.exit(1);
}
let value;
try {
  value = JSON.parse(fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, ''));
} catch (error) {
  console.error(`Linux bridge certification is not valid JSON: ${error.message}`);
  process.exit(1);
}
if (value.certified !== true || value.wechatVersion !== expected) {
  console.error(`Linux bridge certification must target wechat ${expected} and certified=true`);
  process.exit(1);
}
if (!/^[0-9a-f]{40}$/.test(String(value.commit || ''))) {
  console.error('Linux bridge certification must include the verified 40-character commit');
  process.exit(1);
}
const head = execFileSync('git', ['rev-parse', 'HEAD'], { cwd: root, encoding: 'utf8' }).trim();
if (value.commit !== head) {
  console.error(`Linux bridge certification commit ${value.commit} does not match HEAD ${head}`);
  process.exit(1);
}
const parity = JSON.parse(fs.readFileSync(parityFile, 'utf8').replace(/^\uFEFF/, ''));
const incomplete = (parity.features || [])
  .filter((item) => item.required === true && item.linux !== 'implemented')
  .map((item) => item.id);
if (incomplete.length) {
  console.error(`Linux feature parity incomplete: ${incomplete.join(', ')}`);
  process.exit(1);
}
console.log(JSON.stringify({ ok: true, ...value }));
