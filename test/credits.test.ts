/// <reference types="node" />
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';

import { DEPENDENCIES, INSPIRATIONS } from '../src/lib/credits';

const root = join(__dirname, '..');
const readJson = (p: string) => JSON.parse(readFileSync(join(root, p), 'utf8'));

test('credits list every runtime dependency with its node_modules license', () => {
  const pkg = readJson('package.json');
  const declared = Object.keys(pkg.dependencies).sort();
  assert.deepEqual(DEPENDENCIES.map((d) => d.name).sort(), declared);
  for (const dep of DEPENDENCIES) {
    const installed = readJson(`node_modules/${dep.name}/package.json`);
    assert.equal(dep.license, installed.license, `${dep.name} license`);
    assert.match(dep.url, /^https:\/\//);
  }
});

test('inspiration credits name both projects under Apache-2.0', () => {
  assert.deepEqual(INSPIRATIONS.map((i) => i.name), ['Mihon', 'Komikku']);
  for (const i of INSPIRATIONS) {
    assert.equal(i.license, 'Apache-2.0');
    assert.match(i.url, /^https:\/\/github\.com\//);
  }
});

test('CREDITS.md and NOTICE exist and mention both projects', () => {
  for (const f of ['CREDITS.md', 'NOTICE']) {
    const text = readFileSync(join(root, f), 'utf8');
    assert.match(text, /Mihon/);
    assert.match(text, /Komikku/);
    assert.match(text, /Apache/);
  }
});
