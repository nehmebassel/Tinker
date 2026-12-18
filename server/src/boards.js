// Shared board helpers (2026-12-18): a short in-process cache of board reads, competition ranking,
// and hiding of demo ("test") players.
//
// Cache: boards are read far more often than they change. Each read is kept for
// server.board_cache_seconds (admin console; 0 = off) and dropped as soon as a write lands on that board
// in this process (bust). Other instances catch up within the same few seconds.

const cache = new Map();  // key -> { at, value }
export async function cached(key, seconds, fn) {
  if (seconds > 0) {
    const c = cache.get(key);
    if (c && Date.now() - c.at < seconds * 1000) return c.value;
  }
  const value = await fn();
  if (seconds > 0) {
    cache.set(key, { at: Date.now(), value });
    if (cache.size > 2000) cache.delete(cache.keys().next().value);
  }
  return value;
}
export function bust(prefix) {
  for (const k of cache.keys()) if (k.startsWith(prefix)) cache.delete(k);
}

// Competition ranking ("1, 1, 3"): a row's rank is 1 + the number of rows strictly better. `same(a, b)`
// says two entries tie. Rows are already in board order.
export function ranked(entries, same) {
  const out = [];
  entries.forEach((e, i) => {
    const prev = out[i - 1];
    out.push({ e, rank: prev && same(prev.e, e) ? prev.rank : i + 1 });
  });
  return out;
}

// Reads `size` visible rows: when demo players are hidden, reads a few more and drops them, so a board
// still shows `size` real players. `query(limit)` returns docs in board order.
export async function visibleTop(query, size, hideTest) {
  if (!hideTest) return (await query(size)).map((d) => d.data());
  const docs = await query(size + 50);
  return docs.map((d) => d.data()).filter((e) => !e.test).slice(0, size);
}
