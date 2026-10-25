/// <reference types="node" />
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { zipSync, strToU8 } from 'fflate';

import { listCbzPages, orderPageEntries } from '../src/lib/cbz';
import { imageSize } from '../src/lib/imageSize';
import { naturalCompare } from '../src/lib/naturalSort';
import { bufferSource, readZipEntry, readZipDirectory } from '../src/lib/zip';

test('naturalCompare orders numbers numerically', () => {
  const names = ['page10.jpg', 'page2.jpg', 'page1.jpg', 'Page3.jpg', 'page02.jpg', 'cover.jpg'];
  const sorted = [...names].sort(naturalCompare);
  assert.deepEqual(sorted, ['cover.jpg', 'page1.jpg', 'page2.jpg', 'page02.jpg', 'Page3.jpg', 'page10.jpg']);
});

test('naturalCompare handles folders and very long numbers', () => {
  const names = ['Ch 10/001.png', 'Ch 9/010.png', 'Ch 9/002.png', 'Ch 1/1.png'];
  assert.deepEqual([...names].sort(naturalCompare), ['Ch 1/1.png', 'Ch 9/002.png', 'Ch 9/010.png', 'Ch 10/001.png']);
  assert.ok(naturalCompare('a99999999999999999999.jpg', 'a100000000000000000000.jpg') < 0);
});

function fakePng(w: number, h: number): Uint8Array {
  const b = new Uint8Array(33);
  b.set([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52]);
  const dv = new DataView(b.buffer);
  dv.setUint32(16, w);
  dv.setUint32(20, h);
  return b;
}

function fakeJpeg(w: number, h: number): Uint8Array {
  // SOI, APP0 (len 16), SOF0 (len 17) ...
  const b = new Uint8Array(2 + 18 + 19 + 2);
  const dv = new DataView(b.buffer);
  b.set([0xff, 0xd8], 0);
  b.set([0xff, 0xe0], 2);
  dv.setUint16(4, 16);
  b.set([0xff, 0xc0], 20);
  dv.setUint16(22, 17);
  b[24] = 8;
  dv.setUint16(25, h);
  dv.setUint16(27, w);
  b.set([0xff, 0xd9], 39);
  return b;
}

test('imageSize reads PNG and JPEG headers', () => {
  assert.deepEqual(imageSize(fakePng(800, 1200)), { width: 800, height: 1200 });
  assert.deepEqual(imageSize(fakeJpeg(720, 5000)), { width: 720, height: 5000 });
  assert.equal(imageSize(strToU8('definitely not an image, just text')), null);
});

function buildCbz(level: 0 | 6): Uint8Array {
  return zipSync(
    {
      'My Comic/page10.png': [fakePng(10, 10), { level }],
      'My Comic/page2.png': [fakePng(2, 2), { level }],
      'My Comic/page1.jpg': [fakeJpeg(1, 1), { level }],
      'My Comic/ComicInfo.xml': [strToU8('<ComicInfo/>'), { level }],
      '__MACOSX/My Comic/._page1.jpg': [strToU8('junk'), { level }],
      'My Comic/.hidden.png': [fakePng(5, 5), { level }],
    },
  );
}

for (const level of [0, 6] as const) {
  test(`CBZ pages are filtered and naturally ordered (level ${level})`, async () => {
    const src = bufferSource(buildCbz(level));
    const pages = await listCbzPages(src);
    assert.deepEqual(pages.map((p) => p.name), ['My Comic/page1.jpg', 'My Comic/page2.png', 'My Comic/page10.png']);
    const first = await readZipEntry(src, pages[0]);
    assert.deepEqual(imageSize(first), { width: 1, height: 1 });
    const last = await readZipEntry(src, pages[2]);
    assert.deepEqual(imageSize(last), { width: 10, height: 10 });
  });
}

test('archive with no images is rejected', async () => {
  const zip = zipSync({ 'readme.txt': strToU8('hello') });
  await assert.rejects(listCbzPages(bufferSource(zip)), /No images/);
});

test('non-zip data is rejected', async () => {
  await assert.rejects(readZipDirectory(bufferSource(new Uint8Array(100))), /Not a ZIP/);
});

test('orderPageEntries keeps sub-folder chapter order', () => {
  const mk = (name: string) => ({ name, method: 0, flags: 0, compressedSize: 0, uncompressedSize: 0, localHeaderOffset: 0 });
  const out = orderPageEntries(['v/Ch 10/1.jpg', 'v/Ch 2/1.jpg', 'v/Ch 2/', 'v/Ch 1/12.webp', 'v/Ch 1/3.webp'].map(mk));
  assert.deepEqual(out.map((e) => e.name), ['v/Ch 1/3.webp', 'v/Ch 1/12.webp', 'v/Ch 2/1.jpg', 'v/Ch 10/1.jpg']);
});
