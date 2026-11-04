const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const manifest = require('../package.json');

test('every command has its own bundled 512px RGBA PNG tile', () => {
  const names = [manifest.icon, ...manifest.commands.map((command) => command.icon)];
  assert.equal(new Set(names).size, manifest.commands.length + 1);
  for (const name of names) {
    assert.ok(name && !name.includes('/'));
    const png = fs.readFileSync(path.join(__dirname, '../assets', name));
    assert.equal(png.subarray(0, 8).toString('hex'), '89504e470d0a1a0a');
    assert.equal(png.readUInt32BE(16), 512);
    assert.equal(png.readUInt32BE(20), 512);
    assert.equal(png[25], 6);
  }
});
