// Loads the built runtime (dist/lnreader-runtime.js) the way the app does and checks the contract the Swift side
// relies on: load/call answer JSON, every request goes through the bridge, and storage round-trips.
import { test, before, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { fileURLToPath } from 'node:url';

const here = (path) => fileURLToPath(new URL(path, import.meta.url));
const fixture = (name) => fs.readFileSync(here(`fixtures/${name}`), 'utf8');

/** Requests the plugin made, and the routes the fake app answers them from. */
let sent = [];
let routes = {};
let storageWrites = [];

const encode = (text, encoding = 'utf-8') =>
  Buffer.from(encoding === 'latin1' ? Buffer.from(text, 'latin1') : Buffer.from(text, 'utf8')).toString('base64');

before(async () => {
  globalThis.__lnrBridge = async (message) => {
    if (message.op === 'storage') {
      storageWrites.push(message);
      return {};
    }
    sent.push(message);
    const route = routes[`${message.method} ${message.url}`];
    if (!route) return { error: 'The Internet connection appears to be offline.' };
    return { status: 200, url: route.url || message.url, headers: [['Content-Type', route.type || 'text/html']], body: encode(route.body, route.encoding) };
  };
  await import(here('../dist/lnreader-runtime.js'));
});

beforeEach(() => {
  sent = [];
  routes = {};
  storageWrites = [];
});

const lnr = () => globalThis.__lnr;
const call = async (id, method, args) => JSON.parse(await lnr().call(id, method, args));
const tokenFor = (id) => `token-${id}`;
const load = (id, code, stored) => JSON.parse(lnr().load(id, code, stored ?? null, tokenFor(id)));
const bodyText = (message) => Buffer.from(message.body, 'base64').toString('utf8');
const header = (message, name) => Object.entries(message.headers).find(([key]) => key.toLowerCase() === name.toLowerCase())?.[1];

test('load describes the plugin, with its image headers and a user agent', () => {
  const reply = load('testsource', fixture('test-plugin.js'));
  assert.deepEqual(Object.keys(reply), ['ok']);
  assert.equal(reply.ok.id, 'testsource');
  assert.equal(reply.ok.name, 'Test Source');
  assert.equal(reply.ok.site, 'https://novels.test/');
  assert.equal(reply.ok.version, '1.2.3');
  assert.equal(reply.ok.hasParsePage, false);
  assert.equal(reply.ok.imageHeaders.Referer, 'https://novels.test/');
  assert.match(reply.ok.imageHeaders['User-Agent'], /Mozilla/);
  assert.equal(lnr().isLoaded('testsource'), true);
});

test('popular passes the default filter values and parses with cheerio', async () => {
  load('testsource', fixture('test-plugin.js'));
  routes['GET https://novels.test/list?page=2&order=views&latest=1'] = {
    body: '<div class="novel"><a href="novel/one"> One </a><img src="https://img.test/1.jpg"></div><div class="novel"><a href="novel/two">Two</a></div>',
  };
  const reply = await call('testsource', 'popular', { page: 2, latest: true });
  assert.deepEqual(reply.ok, [
    { name: 'One', path: 'novel/one', cover: 'https://img.test/1.jpg' },
    { name: 'Two', path: 'novel/two', cover: null },
  ]);
  assert.equal(sent.length, 1);
  assert.equal(sent[0].method, 'GET');
  assert.equal(sent[0].body, null);
  assert.match(header(sent[0], 'User-Agent'), /Mozilla/);
});

test('a FormData body arrives as multipart, with the referrer as a header', async () => {
  load('testsource', fixture('test-plugin.js'));
  routes['POST https://novels.test/search'] = { type: 'application/json', body: JSON.stringify({ results: [{ name: 'Found', path: 'novel/found' }] }) };
  const reply = await call('testsource', 'search', { term: 'dragon', page: 1 });
  assert.deepEqual(reply.ok, [{ name: 'Found', path: 'novel/found', cover: null }]);
  assert.match(header(sent[0], 'Content-Type'), /^multipart\/form-data; boundary=/);
  assert.match(bodyText(sent[0]), /name="q"\r\n\r\ndragon/);
  assert.equal(header(sent[0], 'Referer'), 'https://novels.test/');
});

test('novel details are normalized and storage writes go to the app', async () => {
  load('testsource', fixture('test-plugin.js'));
  routes['POST https://novels.test/novel'] = {
    body: '<h1>The Novel</h1><img class="cover" src="c.jpg"><span class="author">Ann</span><p class="summary">Long ago.</p>' +
      '<a class="chapter" href="c/1" data-n="1">Chapter 1</a><a class="chapter" href="c/2" data-n="2.5">Chapter 2.5</a>',
  };
  const reply = await call('testsource', 'novel', { path: 'novel/one' });
  assert.equal(reply.ok.name, 'The Novel');
  assert.equal(reply.ok.status, 'Ongoing');
  assert.equal(reply.ok.totalPages, null);
  assert.deepEqual(reply.ok.chapters, [
    { name: 'Chapter 1', path: 'c/1', chapterNumber: 1, releaseTime: '2024-01-01', page: null },
    { name: 'Chapter 2.5', path: 'c/2', chapterNumber: 2.5, releaseTime: '2024-01-02', page: null },
  ]);
  assert.equal(header(sent[0], 'Content-Type'), 'application/x-www-form-urlencoded;charset=UTF-8');
  assert.equal(bodyText(sent[0]), 'path=novel%2Fone');
  assert.equal(header(sent[0], 'X-Test'), '1');
  assert.equal(storageWrites.length, 1);
  // The app finds the plugin from its token; the message names no plugin the page could fake.
  assert.equal(storageWrites[0].token, tokenFor('testsource'));
  assert.equal(storageWrites[0].plugin, undefined);
  assert.equal(storageWrites[0].key, 'lastNovel');
  assert.equal(JSON.parse(storageWrites[0].value).value, 'novel/one');
});

test('stored values come back after a reload, and expired ones are dropped', async () => {
  const stored = JSON.stringify({
    lastNovel: { created: '2024-01-01T00:00:00Z', value: 'novel/kept' },
    old: { created: '2024-01-01T00:00:00Z', value: 'gone', expires: 1 },
  });
  load('testsource', fixture('test-plugin.js'), stored);
  assert.equal((await call('testsource', 'chapter', { path: 'stored' })).ok, 'novel/kept|undefined');
  // Reading the expired value deleted it, and the deletion was sent to the app.
  assert.deepEqual(storageWrites.map((w) => [w.key, w.value]), [['old', null]]);
});

test('fetchText decodes the encoding the plugin names', async () => {
  load('testsource', fixture('test-plugin.js'));
  routes['GET https://novels.test/c/1'] = { body: 'café', encoding: 'latin1' };
  const reply = await call('testsource', 'chapter', { path: 'c/1' });
  assert.equal(reply.ok, '<p>café</p>');
});

test('a network failure comes back as an error, not a throw', async () => {
  load('testsource', fixture('test-plugin.js'));
  const reply = await call('testsource', 'popular', { page: 1 });
  assert.deepEqual(Object.keys(reply), ['error']);
  assert.match(reply.error, /offline/);
});

test('unknown modules, non-plugins and unloaded sources are reported', async () => {
  assert.match(load('bad', 'require("left-pad"); exports.default = {};').error, /left-pad/);
  assert.match(load('bad', 'exports.default = { name: "nope" };').error, /isn't a novel source/);
  assert.match(load('bad', 'this is not javascript').error, /./);
  assert.equal(lnr().isLoaded('bad'), false);
  assert.equal((await call('missing', 'popular', {})).error, 'This source is not loaded.');
  lnr().forget('testsource');
  assert.equal(lnr().isLoaded('testsource'), false);
});

test('a real Madara plugin lists novels from its site through the bridge', async () => {
  const reply = load('boxnovel', fixture('boxnovel.js'));
  assert.equal(reply.ok.id, 'boxnovel');
  assert.equal(reply.ok.site, 'https://novelnice.com/');
  const page = '<html><head><title>Novels</title></head><body>' +
    '<div class="page-item-detail"><div class="post-title"><a href="https://novelnice.com/novel/sword-god/">Sword God</a></div><img data-src="https://novelnice.com/c/sword.jpg"></div>' +
    '<div class="page-item-detail"><div class="post-title"><a href="https://novelnice.com/novel/quiet-sea/">Quiet Sea</a></div><img src="https://novelnice.com/c/sea.jpg"></div>' +
    '</body></html>';
  routes['GET https://novelnice.com/page/1/?s=&post_type=wp-manga&m_orderby=views'] = { body: page };
  // Madara builds its query from the plugin's filters; answer whatever it asks for page 1.
  const original = globalThis.__lnrBridge;
  globalThis.__lnrBridge = async (message) => {
    if (message.op === 'fetch' && message.url.startsWith('https://novelnice.com/page/1/')) {
      sent.push(message);
      return { status: 200, url: message.url, headers: [['Content-Type', 'text/html']], body: encode(page) };
    }
    return original(message);
  };
  try {
    const popular = await call('boxnovel', 'popular', { page: 1 });
    assert.deepEqual(popular.ok, [
      { name: 'Sword God', path: 'novel/sword-god/', cover: 'https://novelnice.com/c/sword.jpg' },
      { name: 'Quiet Sea', path: 'novel/quiet-sea/', cover: 'https://novelnice.com/c/sea.jpg' },
    ]);
    assert.match(sent[0].url, /^https:\/\/novelnice\.com\/page\/1\/\?s=&post_type=wp-manga/);
    const resolved = await call('boxnovel', 'resolve', { path: 'novel/sword-god/', isNovel: true });
    assert.match(resolved.ok, /^https:\/\/novelnice\.com\/novel\/sword-god\/?$/);
  } finally {
    globalThis.__lnrBridge = original;
  }
});

test('an aborted request settles at once', async () => {
  const code = `
    var fetch_1 = require("@libs/fetch");
    exports.default = {
      id: "abort", name: "Abort", site: "https://a.test/", version: "1",
      popularNovels: async function () {
        var controller = new AbortController();
        var pending = (0, fetch_1.fetchApi)("https://a.test/slow", { signal: controller.signal });
        controller.abort();
        try { await pending; return [{ name: "not aborted", path: "x" }]; } catch (e) { return [{ name: e.name, path: "aborted" }]; }
      },
      parseNovel: async function () { return { chapters: [] }; },
      parseChapter: async function () { return ""; },
    };`;
  load('abort', code);
  const original = globalThis.__lnrBridge;
  globalThis.__lnrBridge = (message) => (message.op === 'fetch' ? new Promise(() => {}) : original(message));
  try {
    const reply = await call('abort', 'popular', { page: 1 });
    assert.deepEqual(reply.ok, [{ name: 'AbortError', path: 'aborted', cover: null }]);
  } finally {
    globalThis.__lnrBridge = original;
  }
});

test('every message carries the token of the plugin that made it', async () => {
  load('testsource', fixture('test-plugin.js'));
  load('other', fixture('test-plugin.js'));
  routes['GET https://novels.test/c/1'] = { body: 'x' };
  await call('testsource', 'chapter', { path: 'c/1' });
  await call('other', 'chapter', { path: 'c/1' });
  assert.deepEqual(sent.map((m) => m.token), [tokenFor('testsource'), tokenFor('other')]);
  // Plugin code cannot read its token: nothing the runtime hands it holds one.
  const probe = `exports.default = {
      id: "probe", name: "Probe", site: "https://p.test/", version: "1.0.0",
      popularNovels: async function () {
        var lib = require("@libs/fetch");
        var seen = JSON.stringify(Object.keys(lib)) + String(lib.fetchApi) + JSON.stringify(require("@libs/storage").storage);
        return [{ name: seen.indexOf("token-probe") === -1 ? "hidden" : "leaked", path: "x" }];
      },
      parseNovel: async function () { return { chapters: [] }; },
      parseChapter: async function () { return ""; },
    };`;
  load('probe', probe);
  assert.equal((await call('probe', 'popular', { page: 1 })).ok[0].name, 'hidden');
});
