/**
 * Natural ("human") ordering for file names, so that
 * page2.jpg < page10.jpg and "Vol 1/Ch 9" < "Vol 1/Ch 10".
 *
 * Pure function, no platform dependencies (unit tested in Node).
 */

const CHUNK_RE = /(\d+)/;

function splitChunks(s: string): string[] {
  // "page10b.jpg" -> ["page", "10", "b.jpg"]
  return s.split(CHUNK_RE).filter((c) => c.length > 0);
}

function isDigits(s: string): boolean {
  return s.length > 0 && s.charCodeAt(0) >= 48 && s.charCodeAt(0) <= 57;
}

function compareNumericStrings(a: string, b: string): number {
  // Compare arbitrarily long digit strings without overflow.
  const ta = a.replace(/^0+(?=\d)/, '');
  const tb = b.replace(/^0+(?=\d)/, '');
  if (ta.length !== tb.length) return ta.length - tb.length;
  if (ta < tb) return -1;
  if (ta > tb) return 1;
  return 0;
}

export function naturalCompare(a: string, b: string): number {
  const ca = splitChunks(a.toLowerCase());
  const cb = splitChunks(b.toLowerCase());
  const n = Math.min(ca.length, cb.length);
  for (let i = 0; i < n; i++) {
    const x = ca[i];
    const y = cb[i];
    if (x === y) continue;
    const xd = isDigits(x);
    const yd = isDigits(y);
    if (xd && yd) {
      const c = compareNumericStrings(x, y);
      if (c !== 0) return c;
      // Same value, different zero padding: shorter padding first.
      if (x.length !== y.length) return x.length - y.length;
      continue;
    }
    if (xd !== yd) return xd ? -1 : 1; // numbers sort before letters
    return x < y ? -1 : 1;
  }
  if (ca.length !== cb.length) return ca.length - cb.length;
  // Fully equal ignoring case: fall back to raw comparison for stability.
  return a < b ? -1 : a > b ? 1 : 0;
}

export function naturalSort<T>(items: readonly T[], key: (item: T) => string): T[] {
  return [...items].sort((p, q) => naturalCompare(key(p), key(q)));
}
