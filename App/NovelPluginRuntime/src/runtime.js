// Runs LNReader-format novel source plugins. The app loads this file into a hidden web view whose page may not
// reach the network itself (its content security policy blocks fetch, XHR and images). Every request a plugin
// makes goes through `bridge`, which the app answers with URLSession. The same file runs under Node in the tests,
// where `globalThis.__lnrBridge` stands in for the app.
//
// Plugins are CommonJS modules compiled by the lnreader-plugins repository. They `require` a fixed set of
// libraries, listed in `packages` below, the same set the LNReader app provides.

import { load } from 'cheerio';
import { Parser } from 'htmlparser2';
import dayjs from 'dayjs';
import { gcm } from '@noble/ciphers/aes.js';
import { utf8ToBytes, bytesToUtf8 } from '@noble/ciphers/utils.js';
import { parse as parseProto } from 'protobufjs';

const RUNTIME_VERSION = 1;

// The app's message handler, taken before any plugin runs so a plugin cannot swap it to read other plugins' messages.
const appHandler = globalThis.webkit && globalThis.webkit.messageHandlers && globalThis.webkit.messageHandlers.lnreader;
const postToApp = appHandler ? appHandler.postMessage.bind(appHandler) : null;

/**
 * Sends a message to the app and resolves with its reply. `token` is the one the app gave the plugin at load: the app
 * finds the plugin from it, so a plugin cannot fetch or store as another. Plugins never see their token.
 */
function bridge(token, message) {
  const sent = { ...message, token };
  if (typeof globalThis.__lnrBridge === 'function') return globalThis.__lnrBridge(sent);
  if (!postToApp) return Promise.reject(new Error('Reader is not connected.'));
  return postToApp(sent);
}

/** The user agent the app sends; it may replace this with its own before loading plugins. */
let userAgent =
  'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1';

// MARK: Bytes

function toBase64(bytes) {
  let binary = '';
  const chunk = 0x8000;
  for (let i = 0; i < bytes.length; i += chunk) {
    binary += String.fromCharCode.apply(null, bytes.subarray(i, i + chunk));
  }
  return btoa(binary);
}

function fromBase64(text) {
  if (!text) return new Uint8Array(0);
  const binary = atob(text);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

// MARK: fetch

const NULL_BODY = new Set([101, 103, 204, 205, 304]);

/** Headers as a plain object, whatever form the plugin passed them in. */
function headerObject(headers) {
  const out = {};
  if (!headers) return out;
  if (typeof headers.forEach === 'function' && !Array.isArray(headers)) {
    headers.forEach((value, key) => {
      out[key] = String(value);
    });
    return out;
  }
  const entries = Array.isArray(headers) ? headers : Object.entries(headers);
  for (const [key, value] of entries) {
    if (value !== undefined && value !== null) out[key] = String(value);
  }
  return out;
}

function hasHeader(headers, name) {
  const lower = name.toLowerCase();
  return Object.keys(headers).some((key) => key.toLowerCase() === lower);
}

/** Serializes any body `fetch` accepts (string, FormData, URLSearchParams, Blob, bytes) and its content type. */
async function encodeBody(body) {
  if (body === undefined || body === null) return { bytes: null, type: null };
  const request = new Request('https://body.invalid/', { method: 'POST', body });
  const bytes = new Uint8Array(await request.arrayBuffer());
  return { bytes, type: request.headers.get('content-type') };
}

function abortError(signal) {
  if (signal && signal.reason !== undefined) return signal.reason;
  return new DOMException('The operation was aborted.', 'AbortError');
}

/** `fetch`, answered by the app for the plugin holding `token`. Rejects with a TypeError on a network failure. */
async function appFetch(token, input, init = {}) {
  const url = typeof input === 'string' ? input : input && input.href ? input.href : input && input.url ? input.url : String(input);
  const method = String(init.method || 'GET').toUpperCase();
  const headers = headerObject(init.headers);
  let body = null;
  if (method !== 'GET' && method !== 'HEAD') {
    const encoded = await encodeBody(init.body);
    if (encoded.bytes) {
      body = toBase64(encoded.bytes);
      if (encoded.type && !hasHeader(headers, 'content-type')) headers['Content-Type'] = encoded.type;
    }
  }
  if (init.referrer && !hasHeader(headers, 'referer')) headers['Referer'] = String(init.referrer);
  const signal = init.signal;
  if (signal && signal.aborted) throw abortError(signal);
  const sent = bridge(token, { op: 'fetch', url, method, headers, body });
  // The app cannot be told to stop, but an aborted request settles at once, as the real fetch does.
  const reply = signal
    ? await new Promise((resolve, reject) => {
        const onAbort = () => reject(abortError(signal));
        signal.addEventListener('abort', onAbort, { once: true });
        sent.then(resolve, reject).finally(() => signal.removeEventListener('abort', onAbort));
      })
    : await sent;
  if (!reply || reply.error) throw new TypeError(reply && reply.error ? reply.error : 'Network request failed');
  const status = reply.status || 200;
  const bytes = fromBase64(reply.body);
  const response = new Response(NULL_BODY.has(status) ? null : bytes, {
    status: status < 200 || status > 599 ? 500 : status,
    statusText: reply.statusText || '',
    headers: reply.headers || [],
  });
  const finalURL = reply.url || url;
  Object.defineProperty(response, 'url', { value: finalURL });
  Object.defineProperty(response, 'redirected', { value: finalURL !== url });
  return response;
}

/** LNReader's request defaults: a browser-like set of headers, the plugin's own winning. */
function makeInit(init) {
  const defaults = {
    'Connection': 'keep-alive',
    'Accept': '*/*',
    'Accept-Language': '*',
    'Sec-Fetch-Mode': 'cors',
    'Accept-Encoding': 'gzip, deflate',
    'Cache-Control': 'max-age=0',
    'User-Agent': userAgent,
  };
  if (!init) return { headers: defaults };
  const merged = { ...init };
  if (init.headers && typeof init.headers.get === 'function') {
    const headers = headerObject(init.headers);
    if (!hasHeader(headers, 'user-agent')) headers['User-Agent'] = userAgent;
    merged.headers = headers;
  } else {
    merged.headers = { ...defaults, ...(init.headers || {}) };
  }
  return merged;
}

/** `@libs/fetch` for one plugin: every request it makes carries that plugin's token. */
function fetchLibrary(token) {
  return {
    fetchApi: (url, init) => appFetch(token, url, makeInit(init)),
    fetchText: (url, init, encoding) => fetchText(token, url, init, encoding),
    fetchProto: (protoInit, url, init) => fetchProto(token, protoInit, url, init),
  };
}

/** The body as text in `encoding` (any label TextDecoder knows), or '' on failure, as LNReader does. */
async function fetchText(token, url, init, encoding) {
  try {
    const response = await appFetch(token, url, makeInit(init));
    if (!response.ok) throw new Error(String(response.status));
    const bytes = await response.arrayBuffer();
    return new TextDecoder(encoding || 'utf-8').decode(bytes);
  } catch {
    return '';
  }
}

/** gRPC-web style protobuf request: a 5-byte frame header, then the message; the reply is framed the same way. */
async function fetchProto(token, protoInit, url, init) {
  const root = parseProto(protoInit.proto).root;
  const RequestMessage = root.lookupType(protoInit.requestType);
  if (RequestMessage.verify(protoInit.requestData)) throw new Error('Invalid Proto');
  const encoded = RequestMessage.encode(protoInit.requestData).finish();
  const frame = new Uint8Array(5 + encoded.length);
  const length = encoded.length;
  frame[1] = (length >>> 24) & 0xff;
  frame[2] = (length >>> 16) & 0xff;
  frame[3] = (length >>> 8) & 0xff;
  frame[4] = length & 0xff;
  frame.set(encoded, 5);
  const response = await appFetch(token, url, { method: 'POST', ...makeInit(init), body: frame });
  const payload = new Uint8Array(await response.arrayBuffer());
  const size = ((payload[1] << 24) | (payload[2] << 16) | (payload[3] << 8) | payload[4]) >>> 0;
  return root.lookupType(protoInit.responseType).decode(payload.slice(5, 5 + size));
}

// MARK: Storage

/** Per-plugin values, seeded by the app when the plugin loads; every change is sent back to be kept on disk. */
const stores = new Map();

function storeFor(pluginID) {
  if (!stores.has(pluginID)) stores.set(pluginID, {});
  return stores.get(pluginID);
}

/** Each loaded plugin's token, kept here where plugin code cannot reach it. */
const tokens = new Map();

function persist(pluginID, key, item) {
  // Fire and forget: the plugin's API is synchronous, and the in-memory copy already holds the value.
  const value = item === undefined ? null : JSON.stringify(item);
  Promise.resolve(bridge(tokens.get(pluginID), { op: 'storage', key, value })).catch(() => {});
}

class Storage {
  #id;
  constructor(pluginID) {
    this.#id = pluginID;
  }
  set(key, value, expires) {
    const item = { created: new Date().toISOString(), value, expires: expires instanceof Date ? expires.getTime() : expires };
    storeFor(this.#id)[key] = item;
    persist(this.#id, key, item);
  }
  get(key, raw) {
    const item = storeFor(this.#id)[key];
    if (!item) return undefined;
    if (item.expires && Date.now() > item.expires) {
      this.delete(key);
      return undefined;
    }
    return raw ? item : item.value;
  }
  delete(key) {
    delete storeFor(this.#id)[key];
    persist(this.#id, key, undefined);
  }
  clearAll() {
    for (const key of this.getAllKeys()) this.delete(key);
  }
  getAllKeys() {
    return Object.keys(storeFor(this.#id));
  }
}

/** LNReader fills these from its in-app browser. The app has none for plugins yet, so they read as empty. */
class WebStorage {
  get() {
    return undefined;
  }
}

// MARK: Libraries

const NovelStatus = {
  Unknown: 'Unknown',
  Ongoing: 'Ongoing',
  Completed: 'Completed',
  Licensed: 'Licensed',
  PublishingFinished: 'Publishing Finished',
  Cancelled: 'Cancelled',
  OnHiatus: 'On Hiatus',
  STUB: 'STUB',
  Inactive: 'Inactive',
};

const FilterTypes = {
  TextInput: 'Text',
  Picker: 'Picker',
  CheckboxGroup: 'Checkbox',
  Switch: 'Switch',
  ExcludableCheckboxGroup: 'XCheckbox',
};

const defaultCover = 'https://github.com/lnreader/lnreader-plugins/blob/master/public/static/coverNotAvailable.webp?raw=true';

function isUrlAbsolute(url) {
  if (!url) return false;
  if (url.indexOf('//') === 0) return true;
  if (url.indexOf('://') === -1) return false;
  if (url.indexOf('.') === -1) return false;
  if (url.indexOf('/') === -1) return false;
  if (url.indexOf(':') > url.indexOf('/')) return false;
  return url.indexOf('://') < url.indexOf('.');
}

const urlencode = {
  encode: (text) => encodeURIComponent(text),
  decode: (text) => decodeURIComponent(text),
};

const packages = {
  'htmlparser2': { Parser },
  'cheerio': { load },
  'dayjs': dayjs,
  'urlencode': urlencode,
  '@libs/novelStatus': { NovelStatus },
  '@libs/isAbsoluteUrl': { isUrlAbsolute },
  '@libs/filterInputs': { FilterTypes },
  '@libs/defaultCover': { defaultCover },
  '@libs/aes': { gcm },
  '@libs/utils': { utf8ToBytes, bytesToUtf8 },
  '@/types/constants': { NovelStatus, defaultCover },
};

// MARK: Plugins

const plugins = new Map();

function initPlugin(pluginID, code, token) {
  const fetchLib = fetchLibrary(token);
  const require = (name) => {
    if (name === '@libs/fetch') return fetchLib;
    if (name === '@libs/storage') {
      return { storage: new Storage(pluginID), localStorage: new WebStorage(), sessionStorage: new WebStorage() };
    }
    if (!(name in packages)) throw new Error(`This source needs "${name}", which Reader doesn't provide.`);
    return packages[name];
  };
  // eslint-disable-next-line no-new-func
  const factory = new Function('require', 'module', `const exports = module.exports = {};\n${code}\n;return exports.default;`);
  const plugin = factory(require, {});
  if (!plugin || typeof plugin.popularNovels !== 'function' || typeof plugin.parseNovel !== 'function' || typeof plugin.parseChapter !== 'function') {
    throw new Error("This file isn't a novel source.");
  }
  return plugin;
}

/** The filter values a plugin starts with: each filter's default, as LNReader passes them on first load. */
function defaultFilters(filters) {
  if (!filters || typeof filters !== 'object') return undefined;
  const values = {};
  for (const [key, filter] of Object.entries(filters)) {
    if (filter && typeof filter === 'object') values[key] = { type: filter.type, value: filter.value };
  }
  return values;
}

const text = (value) => (value === undefined || value === null ? null : String(value));
const number = (value) => {
  const n = typeof value === 'number' ? value : parseFloat(value);
  return Number.isFinite(n) ? n : null;
};

function novelItems(list) {
  if (!Array.isArray(list)) return [];
  return list
    .filter((item) => item && item.path !== undefined && item.path !== null)
    .map((item) => ({ name: text(item.name) || '', path: String(item.path), cover: text(item.cover) }));
}

function chapterItems(list) {
  if (!Array.isArray(list)) return [];
  return list
    .filter((item) => item && item.path !== undefined && item.path !== null)
    .map((item) => ({
      name: text(item.name) || '',
      path: String(item.path),
      chapterNumber: number(item.chapterNumber),
      releaseTime: text(item.releaseTime),
      page: text(item.page),
    }));
}

function describe(plugin) {
  const headers = plugin.imageRequestInit && plugin.imageRequestInit.headers ? headerObject(plugin.imageRequestInit.headers) : {};
  if (!hasHeader(headers, 'user-agent')) headers['User-Agent'] = userAgent;
  return {
    id: String(plugin.id),
    name: String(plugin.name || plugin.id),
    site: String(plugin.site || ''),
    version: String(plugin.version || ''),
    hasParsePage: typeof plugin.parsePage === 'function',
    imageHeaders: headers,
  };
}

/** Joins a plugin path onto its site, the way LNReader opens a novel or chapter in the browser. */
function resolve(plugin, path, isNovel) {
  if (typeof plugin.resolveUrl === 'function') return String(plugin.resolveUrl(path, isNovel));
  if (isUrlAbsolute(path)) return path;
  try {
    return new URL(path, plugin.site).href;
  } catch {
    return String(plugin.site || '') + path;
  }
}

async function run(plugin, method, args) {
  switch (method) {
    case 'popular':
      return novelItems(await plugin.popularNovels(args.page || 1, { showLatestNovels: !!args.latest, filters: defaultFilters(plugin.filters) }));
    case 'search':
      if (typeof plugin.searchNovels !== 'function') return [];
      return novelItems(await plugin.searchNovels(String(args.term || ''), args.page || 1));
    case 'novel': {
      const novel = await plugin.parseNovel(String(args.path));
      return {
        name: text(novel.name) || '',
        path: text(novel.path) || String(args.path),
        cover: text(novel.cover),
        author: text(novel.author),
        artist: text(novel.artist),
        summary: text(novel.summary),
        genres: text(novel.genres),
        status: text(novel.status),
        totalPages: number(novel.totalPages),
        chapters: chapterItems(novel.chapters),
      };
    }
    case 'page': {
      if (typeof plugin.parsePage !== 'function') return { chapters: [] };
      const page = await plugin.parsePage(String(args.path), String(args.page));
      return { chapters: chapterItems(page && page.chapters) };
    }
    case 'chapter':
      return text(await plugin.parseChapter(String(args.path))) || '';
    case 'resolve':
      return resolve(plugin, String(args.path), !!args.isNovel);
    default:
      throw new Error(`Unknown call ${method}`);
  }
}

const api = {
  version: RUNTIME_VERSION,

  setUserAgent(value) {
    if (value) userAgent = String(value);
  },

  /**
   * Loads `code` as plugin `pluginID` with its stored values and the token the app gave it; answers JSON
   * {ok: description} or {error}.
   */
  load(pluginID, code, storedJSON, token) {
    try {
      const stored = storedJSON ? JSON.parse(storedJSON) : {};
      stores.set(pluginID, stored && typeof stored === 'object' ? stored : {});
      tokens.set(pluginID, String(token || ''));
      const plugin = initPlugin(pluginID, code, tokens.get(pluginID));
      plugins.set(pluginID, plugin);
      return JSON.stringify({ ok: describe(plugin) });
    } catch (error) {
      plugins.delete(pluginID);
      tokens.delete(pluginID);
      return JSON.stringify({ error: error && error.message ? error.message : String(error) });
    }
  },

  isLoaded(pluginID) {
    return plugins.has(pluginID);
  },

  forget(pluginID) {
    plugins.delete(pluginID);
    stores.delete(pluginID);
    tokens.delete(pluginID);
  },

  /** Runs one plugin method; answers JSON {ok: value} or {error: message}. Never throws. */
  async call(pluginID, method, args) {
    const plugin = plugins.get(pluginID);
    if (!plugin) return JSON.stringify({ error: 'This source is not loaded.' });
    try {
      return JSON.stringify({ ok: await run(plugin, method, args || {}) });
    } catch (error) {
      return JSON.stringify({ error: error && error.message ? error.message : String(error) });
    }
  },
};

globalThis.__lnr = api;
