import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, statSync } from 'node:fs';
import { dirname, extname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const pkg = JSON.parse(readFileSync(resolve(root, 'package.json'), 'utf8'));

test('manifest declares a packaged icon for DSH metadata readers', () => {
  assert.equal(typeof pkg.icon, 'string');
  assert.ok(pkg.icon.length > 0);
  assert.ok(!pkg.icon.startsWith('/') && !/^[A-Za-z]:/.test(pkg.icon));
  assert.ok(['.svg', '.png', '.jpg', '.jpeg', '.webp'].includes(extname(pkg.icon).toLowerCase()));
  const file = resolve(root, pkg.icon);
  assert.ok(file.startsWith(root + '\\') || file.startsWith(root + '/'));
  const stat = statSync(file);
  assert.ok(stat.isFile());
  assert.ok(stat.size > 0 && stat.size <= 256 * 1024);
  assert.ok(pkg.files.includes(pkg.icon.split(/[\\/]/)[0]));
});

test('manifest icon export and package.json export agree with the declared icon', () => {
  assert.equal(pkg.exports['./icon'], './' + pkg.icon.replaceAll('\\', '/'));
  assert.equal(pkg.exports['./package.json'], './package.json');
  assert.match(pkg.exports['./locale/*.json'], /^\.\/locale\/\*\.json$/);
});

test('client manifest loads the settings service used by the package detail page', () => {
  assert.ok(pkg.dsh.client.inject.includes('@deepseek-ai/dsh-client-ui-settings'));
});
