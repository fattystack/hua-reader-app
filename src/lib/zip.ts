/**
 * Minimal random-access ZIP reader (enough for CBZ comic archives).
 *
 * Reads only the central directory up front, then inflates one entry at a
 * time, so a 300 MB archive never has to sit in memory at once.
 * Supports STORE (0) and DEFLATE (8), plus ZIP64 archives.
 * Pure TypeScript + fflate: works in Expo Go and in Node (unit tests).
 */
import { inflateSync, strFromU8 } from 'fflate';

/** Anything we can read byte ranges from (a file handle on device, a buffer in tests). */
export interface ByteSource {
  size: number;
  read(offset: number, length: number): Promise<Uint8Array>;
}

export interface ZipEntry {
  name: string;
  method: number;
  flags: number;
  compressedSize: number;
  uncompressedSize: number;
  localHeaderOffset: number;
}

export class ZipError extends Error {}

const SIG_EOCD = 0x06054b50;
const SIG_ZIP64_LOCATOR = 0x07064b50;
const SIG_ZIP64_EOCD = 0x06064b50;
const SIG_CENTRAL = 0x02014b50;
const SIG_LOCAL = 0x04034b50;

function view(b: Uint8Array): DataView {
  return new DataView(b.buffer, b.byteOffset, b.byteLength);
}

function u64(dv: DataView, off: number): number {
  const lo = dv.getUint32(off, true);
  const hi = dv.getUint32(off + 4, true);
  return hi * 0x100000000 + lo;
}

export function bufferSource(buf: Uint8Array): ByteSource {
  return {
    size: buf.byteLength,
    async read(offset, length) {
      return buf.subarray(offset, Math.min(offset + length, buf.byteLength));
    },
  };
}

export async function readZipDirectory(src: ByteSource): Promise<ZipEntry[]> {
  // End of central directory: 22 bytes + up to 65535 bytes of comment.
  const tailLen = Math.min(src.size, 22 + 0xffff);
  const tailStart = src.size - tailLen;
  const tail = await src.read(tailStart, tailLen);
  const tdv = view(tail);
  let eocd = -1;
  for (let i = tail.length - 22; i >= 0; i--) {
    if (tdv.getUint32(i, true) === SIG_EOCD) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) throw new ZipError('Not a ZIP/CBZ file (no central directory found).');

  let count = tdv.getUint16(eocd + 10, true);
  let cdSize = tdv.getUint32(eocd + 12, true);
  let cdOffset = tdv.getUint32(eocd + 16, true);

  if (count === 0xffff || cdSize === 0xffffffff || cdOffset === 0xffffffff) {
    // ZIP64: locator sits immediately before the EOCD record.
    const locPos = eocd - 20;
    if (locPos < 0 || tdv.getUint32(locPos, true) !== SIG_ZIP64_LOCATOR) {
      throw new ZipError('Broken ZIP64 archive.');
    }
    const z64Offset = u64(tdv, locPos + 8);
    const rec = view(await src.read(z64Offset, 56));
    if (rec.getUint32(0, true) !== SIG_ZIP64_EOCD) throw new ZipError('Broken ZIP64 record.');
    count = u64(rec, 32);
    cdSize = u64(rec, 40);
    cdOffset = u64(rec, 48);
  }

  const cd = await src.read(cdOffset, cdSize);
  const dv = view(cd);
  const entries: ZipEntry[] = [];
  let p = 0;
  for (let i = 0; i < count; i++) {
    if (p + 46 > cd.length || dv.getUint32(p, true) !== SIG_CENTRAL) {
      throw new ZipError('Corrupt central directory.');
    }
    const flags = dv.getUint16(p + 8, true);
    const method = dv.getUint16(p + 10, true);
    let compressedSize = dv.getUint32(p + 20, true);
    let uncompressedSize = dv.getUint32(p + 24, true);
    const nameLen = dv.getUint16(p + 28, true);
    const extraLen = dv.getUint16(p + 30, true);
    const commentLen = dv.getUint16(p + 32, true);
    let localHeaderOffset = dv.getUint32(p + 42, true);
    const nameBytes = cd.subarray(p + 46, p + 46 + nameLen);
    // Bit 11 = UTF-8 names; otherwise treat as Latin-1 (close enough to CP437 for file names).
    const utf8 = (flags & 0x0800) !== 0;
    let name: string;
    try {
      name = strFromU8(nameBytes, !utf8 && nameBytes.some((b) => b > 0x7f) ? true : false);
    } catch {
      name = strFromU8(nameBytes, true);
    }

    // ZIP64 extra field (0x0001) carries the real values for any 0xFFFFFFFF field.
    let e = p + 46 + nameLen;
    const eEnd = e + extraLen;
    while (e + 4 <= eEnd) {
      const id = dv.getUint16(e, true);
      const size = dv.getUint16(e + 2, true);
      if (id === 0x0001) {
        let q = e + 4;
        if (uncompressedSize === 0xffffffff) { uncompressedSize = u64(dv, q); q += 8; }
        if (compressedSize === 0xffffffff) { compressedSize = u64(dv, q); q += 8; }
        if (localHeaderOffset === 0xffffffff) { localHeaderOffset = u64(dv, q); q += 8; }
      }
      e += 4 + size;
    }

    entries.push({ name, method, flags, compressedSize, uncompressedSize, localHeaderOffset });
    p += 46 + nameLen + extraLen + commentLen;
  }
  return entries;
}

export async function readZipEntry(src: ByteSource, entry: ZipEntry): Promise<Uint8Array> {
  if (entry.flags & 0x0001) throw new ZipError('Encrypted archives are not supported.');
  const lh = view(await src.read(entry.localHeaderOffset, 30));
  if (lh.getUint32(0, true) !== SIG_LOCAL) throw new ZipError(`Corrupt entry: ${entry.name}`);
  const nameLen = lh.getUint16(26, true);
  const extraLen = lh.getUint16(28, true);
  const dataStart = entry.localHeaderOffset + 30 + nameLen + extraLen;
  const data = await src.read(dataStart, entry.compressedSize);
  if (entry.method === 0) return data;
  if (entry.method === 8) {
    return inflateSync(data, { out: new Uint8Array(entry.uncompressedSize) });
  }
  throw new ZipError(`Unsupported compression method ${entry.method} in ${entry.name}.`);
}
