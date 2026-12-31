import assert from 'node:assert/strict';
import test from 'node:test';

import {
  handleRequest,
  resetAccessJwksCacheForTest,
  shanghaiDay,
  shiftDay,
} from '../src/index.js';

function createMockD1({ failOnDailyInsert = false, failOnRateTable = false } = {}) {
  const seen = new Set();
  const daily = new Map();
  const rate = new Map();

  function sumDayCount(day) {
    return daily.get(day)?.active_count ?? 0;
  }

  function makeStmt(sql) {
    let bound = [];
    const stmt = {
      sql,
      getBound: () => bound,
      bind(...args) {
        bound = args;
        return stmt;
      },
      async run(ctx = { lastChanges: 0 }) {
        if (sql.includes('CREATE TABLE IF NOT EXISTS dau_rate_bucket')) {
          if (failOnRateTable) {
            throw new Error('Simulated D1 failure creating dau_rate_bucket');
          }
          ctx.lastChanges = 0;
          return { meta: { changes: 0 } };
        }
        if (sql.includes('INSERT INTO dau_rate_bucket')) {
          const [windowStartMs, ipHash, updatedAt] = bound;
          const key = `${windowStartMs}:${ipHash}`;
          const prev = rate.get(key);
          rate.set(key, {
            window_start_ms: windowStartMs,
            ip_hash: ipHash,
            hits: (prev?.hits ?? 0) + 1,
            updated_at: updatedAt,
          });
          ctx.lastChanges = 1;
          return { meta: { changes: 1 } };
        }
        if (sql.includes('INSERT OR IGNORE INTO dau_seen')) {
          const [day, tokenHash, windowStartMs, ipHash, maxPerWindow, maxDailyInserts] = bound;
          const bucketHits = rate.get(`${windowStartMs}:${ipHash}`)?.hits ?? 0;
          if (bucketHits > maxPerWindow || sumDayCount(day) >= maxDailyInserts) {
            ctx.lastChanges = 0;
            return { meta: { changes: 0 } };
          }
          const key = `${day}:${tokenHash}`;
          if (seen.has(key)) {
            ctx.lastChanges = 0;
            return { meta: { changes: 0 } };
          }
          seen.add(key);
          ctx.lastChanges = 1;
          return { meta: { changes: 1 } };
        }
        if (sql.includes('INSERT INTO dau_daily')) {
          if (failOnDailyInsert) {
            throw new Error('Simulated D1 failure on dau_daily');
          }
          const [day, updatedAt] = bound;
          if (sql.includes('WHERE changes() > 0') && ctx.lastChanges <= 0) {
            return { meta: { changes: 0 } };
          }
          const prev = daily.get(day);
          daily.set(day, {
            day,
            active_count: (prev?.active_count ?? 0) + 1,
            updated_at: updatedAt,
          });
          ctx.lastChanges = 1;
          return { meta: { changes: 1 } };
        }
        if (sql.includes('DELETE FROM dau_seen WHERE day <')) {
          const [cutoff] = bound;
          let removed = 0;
          for (const key of Array.from(seen)) {
            const [day] = key.split(':');
            if (day < cutoff) {
              seen.delete(key);
              removed += 1;
            }
          }
          ctx.lastChanges = removed;
          return { meta: { changes: removed } };
        }
        if (sql.includes('DELETE FROM dau_rate_bucket')) {
          const [cutoffMs] = bound;
          let removed = 0;
          for (const [key, row] of Array.from(rate.entries())) {
            if (row.window_start_ms < cutoffMs) {
              rate.delete(key);
              removed += 1;
            }
          }
          ctx.lastChanges = removed;
          return { meta: { changes: removed } };
        }
        throw new Error(`Unexpected SQL run: ${sql}`);
      },
      async all() {
        if (sql.includes('AS window_hits')) {
          const [windowStartMs, ipHash, day] = bound;
          const hits = rate.get(`${windowStartMs}:${ipHash}`)?.hits ?? 0;
          return { results: [{ window_hits: hits, day_count: sumDayCount(day) }] };
        }
        if (sql.includes('WHERE day >= ?1 AND day <= ?2')) {
          const [from, to] = bound;
          const results = Array.from(daily.values())
            .filter((r) => r.day >= from && r.day <= to)
            .sort((a, b) => b.day.localeCompare(a.day));
          return { results };
        }
        if (sql.includes('WHERE day IN (?1, ?2)')) {
          const [d1, d2] = bound;
          const results = Array.from(daily.values()).filter(
            (r) => r.day === d1 || r.day === d2,
          );
          return { results };
        }
        if (sql.includes('ORDER BY active_count DESC')) {
          const results = Array.from(daily.values())
            .sort(
              (a, b) =>
                b.active_count - a.active_count || b.day.localeCompare(a.day),
            )
            .slice(0, 1);
          return { results };
        }
        if (sql.includes('AVG(active_count)')) {
          const vals = Array.from(daily.values());
          const total = vals.length;
          const sum = vals.reduce((acc, r) => acc + r.active_count, 0);
          return {
            results: [{ avg_count: total > 0 ? sum / total : null, total_days: total }],
          };
        }
        throw new Error(`Unexpected SQL all: ${sql}`);
      },
    };
    return stmt;
  }

  return {
    seen,
    daily,
    rate,
    prepare(sql) {
      return makeStmt(sql);
    },
    async batch(stmts) {
      const seenSnapshot = new Set(seen);
      const dailySnapshot = new Map(
        Array.from(daily.entries()).map(([k, v]) => [k, { ...v }]),
      );
      const rateSnapshot = new Map(
        Array.from(rate.entries()).map(([k, v]) => [k, { ...v }]),
      );
      const ctx = { lastChanges: 0 };
      const results = [];
      try {
        for (const stmt of stmts) {
          results.push(
            stmt.sql.trimStart().toUpperCase().startsWith('SELECT')
              ? await stmt.all()
              : await stmt.run(ctx),
          );
        }
        return results;
      } catch (err) {
        seen.clear();
        for (const item of seenSnapshot) seen.add(item);
        daily.clear();
        for (const [k, v] of dailySnapshot.entries()) daily.set(k, v);
        rate.clear();
        for (const [k, v] of rateSnapshot.entries()) rate.set(k, v);
        throw err;
      }
    },
  };
}

const TOKEN_A = 'a'.repeat(64);
const TOKEN_B = 'b'.repeat(64);
const FIXED_NOW = new Date('2026-12-05T14:00:00.000Z'); // 2026-12-05 22:00 UTC+8

test('GET /health returns ok', async () => {
  const res = await handleRequest(
    new Request('https://telemetry.fhfanshu.xyz/health'),
    {},
    FIXED_NOW,
  );
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { ok: true });
});

test('POST /api/v1/dau deduplicates same token within day and counts atomically via batch', async () => {
  const DB = createMockD1();
  const env = { DB };
  const day = shanghaiDay(FIXED_NOW);
  assert.equal(day, '2026-12-05');

  const post = (dailyToken) =>
    handleRequest(
      new Request('https://telemetry.fhfanshu.xyz/api/v1/dau', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'X-App-Client': 'jxu-campushub',
        },
        body: JSON.stringify({ day, dailyToken, appVersion: '1.2.0', platform: 'android' }),
      }),
      env,
      FIXED_NOW,
    );

  const r1 = await post(TOKEN_A);
  assert.equal(r1.status, 200);
  assert.deepEqual(await r1.json(), { ok: true, counted: true, day });

  const r2 = await post(TOKEN_A);
  assert.equal(r2.status, 200);
  assert.deepEqual(await r2.json(), { ok: true, counted: false, day });

  const r3 = await post(TOKEN_B);
  assert.equal(r3.status, 200);
  assert.deepEqual(await r3.json(), { ok: true, counted: true, day });

  assert.equal(DB.daily.get(day)?.active_count, 2);
});

test('POST /api/v1/dau rolls back dau_seen if dau_daily update fails in batch', async () => {
  const DB = createMockD1({ failOnDailyInsert: true });
  await assert.rejects(
    () =>
      handleRequest(
        new Request('https://telemetry.fhfanshu.xyz/api/v1/dau', {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            'X-App-Client': 'jxu-campushub',
          },
          body: JSON.stringify({ day: '2026-12-05', dailyToken: TOKEN_A }),
        }),
        { DB },
        FIXED_NOW,
      ),
    /Simulated D1 failure/,
  );
  // 事务回滚后 dau_seen 不得残留，后续重试仍能计入
  assert.equal(DB.seen.size, 0);
  assert.equal(DB.daily.size, 0);
});

test('POST /api/v1/dau rejects missing client header, invalid token, and out-of-window day', async () => {
  const DB = createMockD1();
  const env = { DB };

  const badHeader = await handleRequest(
    new Request('https://telemetry.fhfanshu.xyz/api/v1/dau', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ day: '2026-12-05', dailyToken: TOKEN_A }),
    }),
    env,
    FIXED_NOW,
  );
  assert.equal(badHeader.status, 403);

  const badToken = await handleRequest(
    new Request('https://telemetry.fhfanshu.xyz/api/v1/dau', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'X-App-Client': 'jxu-campushub',
      },
      body: JSON.stringify({ day: '2026-12-05', dailyToken: 'not-hex' }),
    }),
    env,
    FIXED_NOW,
  );
  assert.equal(badToken.status, 400);

  const oldDay = await handleRequest(
    new Request('https://telemetry.fhfanshu.xyz/api/v1/dau', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'X-App-Client': 'jxu-campushub',
      },
      body: JSON.stringify({ day: '2026-12-01', dailyToken: TOKEN_A }),
    }),
    env,
    FIXED_NOW,
  );
  assert.equal(oldDay.status, 400);
});

test('POST /api/v1/dau prunes seen records older than 14 days', async () => {
  const DB = createMockD1();
  DB.seen.add('2026-11-10:deadbeef');
  DB.seen.add('2026-12-04:cafebabe');

  const res = await handleRequest(
    new Request('https://telemetry.fhfanshu.xyz/api/v1/dau', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'X-App-Client': 'jxu-campushub',
      },
      body: JSON.stringify({ day: '2026-12-05', dailyToken: TOKEN_A }),
    }),
    { DB },
    FIXED_NOW,
  );
  assert.equal(res.status, 200);
  assert.equal(DB.seen.has('2026-11-10:deadbeef'), false);
  assert.equal(DB.seen.has('2026-12-04:cafebabe'), true);
});

test('GET /api/v1/dau/summary & export.csv enforce auth, compute KPIs, and filter ranges', async () => {
  const DB = createMockD1();
  DB.daily.set('2026-11-01', { day: '2026-11-01', active_count: 100, updated_at: '2026-11-01T15:00:00Z' });
  DB.daily.set('2026-12-04', { day: '2026-12-04', active_count: 10, updated_at: '2026-12-04T15:00:00Z' });
  DB.daily.set('2026-12-05', { day: '2026-12-05', active_count: 15, updated_at: '2026-12-05T14:00:00Z' });

  const env = { DB, TELEMETRY_ADMIN_TOKEN: 'secret-admin-token' };

  const unauth = await handleRequest(
    new Request('https://telemetry.fhfanshu.xyz/api/v1/dau/summary'),
    env,
    FIXED_NOW,
  );
  assert.equal(unauth.status, 401);

  const ok = await handleRequest(
    new Request('https://telemetry.fhfanshu.xyz/api/v1/dau/summary?days=7', {
      headers: { Authorization: 'Bearer secret-admin-token' },
    }),
    env,
    FIXED_NOW,
  );
  assert.equal(ok.status, 200);
  const body = await ok.json();
  assert.equal(body.ok, true);
  assert.equal(body.today, '2026-12-05');
  assert.equal(body.todayCount, 15);
  assert.equal(body.yesterday, '2026-12-04');
  assert.equal(body.yesterdayCount, 10);
  assert.equal(body.changeRate, 0.5);
  assert.deepEqual(body.peak, { day: '2026-11-01', count: 100 });
  assert.equal(body.average, 41.67);
  assert.equal(body.days.length, 2);

  const csvRes = await handleRequest(
    new Request(
      'https://telemetry.fhfanshu.xyz/api/v1/dau/export.csv?from=2026-12-01&to=2026-12-05',
      { headers: { Authorization: 'Bearer secret-admin-token' } },
    ),
    env,
    FIXED_NOW,
  );
  assert.equal(csvRes.status, 200);
  assert.match(csvRes.headers.get('Content-Type') ?? '', /text\/csv/);
  const csv = await csvRes.text();
  assert.match(csv, /^day,active_count,updated_at/);
  assert.match(csv, /"2026-12-05","15"/);
  assert.equal(shiftDay('2026-12-01', -1), '2026-11-30');
});

test('POST /api/v1/dau rate-limits per CF-Connecting-IP ignoring spoofed XFF and stores no plaintext IP', async () => {
  const DB = createMockD1();
  const env = { DB, DAU_RATE_MAX_PER_WINDOW: '5', TELEMETRY_RATE_SALT: 'pepper-1' };
  const day = shanghaiDay(FIXED_NOW);

  const post = (tokenChar, ip, xff) => {
    const headers = {
      'Content-Type': 'application/json',
      'X-App-Client': 'jxu-campushub',
      ...(ip ? { 'CF-Connecting-IP': ip } : {}),
      ...(xff ? { 'X-Forwarded-For': xff } : {}),
    };
    return handleRequest(
      new Request('https://telemetry.fhfanshu.xyz/api/v1/dau', {
        method: 'POST',
        headers,
        body: JSON.stringify({ day, dailyToken: tokenChar.repeat(64) }),
      }),
      env,
      FIXED_NOW,
    );
  };

  for (let i = 1; i <= 5; i += 1) {
    const res = await post(String(i), '203.0.113.10');
    assert.equal(res.status, 200);
  }
  // 伪造 XFF 不影响以 CF-Connecting-IP 为键的限流判定
  const blocked = await post('6', '203.0.113.10', '198.51.100.99');
  assert.equal(blocked.status, 429);
  assert.ok(Number(blocked.headers.get('Retry-After')) >= 1);
  assert.equal((await blocked.json()).error, 'Rate limit exceeded');

  // 不同来源 IP 不受牵连
  const otherIp = await post('7', '203.0.113.11');
  assert.equal(otherIp.status, 200);

  // 攻击 IP 只计入前 5 个（第 6 个被 429 拦截），另一个 IP 正常计入 1 个，总计 6
  assert.equal(DB.daily.get(day)?.active_count, 6);
  for (const row of DB.rate.values()) {
    assert.equal(JSON.stringify(row).includes('203.0.113.10'), false);
    assert.equal(JSON.stringify(row).includes('203.0.113.11'), false);
    assert.match(row.ip_hash, /^[0-9a-f]{64}$/);
  }
});

test('POST /api/v1/dau enforces daily insertion cap across distinct IPs', async () => {
  const DB = createMockD1();
  const env = { DB, DAU_MAX_DAILY_INSERTS: '2' };
  const day = shanghaiDay(FIXED_NOW);
  const tokens = ['a', 'b', 'c'];

  for (let i = 0; i < 2; i += 1) {
    const res = await handleRequest(
      new Request('https://telemetry.fhfanshu.xyz/api/v1/dau', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'X-App-Client': 'jxu-campushub',
          'CF-Connecting-IP': `203.0.113.${20 + i}`,
        },
        body: JSON.stringify({ day, dailyToken: tokens[i].repeat(64) }),
      }),
      env,
      FIXED_NOW,
    );
    assert.equal(res.status, 200);
  }

  const capped = await handleRequest(
    new Request('https://telemetry.fhfanshu.xyz/api/v1/dau', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'X-App-Client': 'jxu-campushub',
        'CF-Connecting-IP': '203.0.113.30',
      },
      body: JSON.stringify({ day, dailyToken: tokens[2].repeat(64) }),
    }),
    env,
    FIXED_NOW,
  );
  assert.equal(capped.status, 429);
  assert.equal((await capped.json()).error, 'Daily insertion cap reached');
  assert.ok(Number(capped.headers.get('Retry-After')) >= 1);
  assert.equal(DB.daily.get(day)?.active_count, 2);
});

test('POST /api/v1/dau fails closed when rate-limit storage cannot be prepared', async () => {
  const DB = createMockD1({ failOnRateTable: true });
  const res = await handleRequest(
    new Request('https://telemetry.fhfanshu.xyz/api/v1/dau', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'X-App-Client': 'jxu-campushub',
        'CF-Connecting-IP': '203.0.113.40',
      },
      body: JSON.stringify({ day: '2026-12-05', dailyToken: TOKEN_A }),
    }),
    { DB },
    FIXED_NOW,
  );
  assert.equal(res.status, 503);
  assert.equal((await res.json()).ok, false);
  assert.equal(DB.seen.size, 0);
  assert.equal(DB.daily.size, 0);
  assert.equal(DB.rate.size, 0);
});

test('POST /api/v1/dau rate-limit batch failure rolls back all writes (fail-closed)', async () => {
  const DB = createMockD1({ failOnDailyInsert: true });
  await assert.rejects(
    () =>
      handleRequest(
        new Request('https://telemetry.fhfanshu.xyz/api/v1/dau', {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            'X-App-Client': 'jxu-campushub',
            'CF-Connecting-IP': '203.0.113.50',
          },
          body: JSON.stringify({ day: '2026-12-05', dailyToken: TOKEN_A }),
        }),
        { DB },
        FIXED_NOW,
      ),
    /Simulated D1 failure/,
  );
  assert.equal(DB.seen.size, 0);
  assert.equal(DB.daily.size, 0);
  assert.equal(DB.rate.size, 0);
});

test('GET /dashboard serves responsive admin HTML without embedding admin token', async () => {
  const env = { TELEMETRY_ADMIN_TOKEN: 'super-secret-token-should-never-leak' };
  const res = await handleRequest(
    new Request('https://telemetry.fhfanshu.xyz/dashboard'),
    env,
    FIXED_NOW,
  );
  assert.equal(res.status, 200);
  assert.match(res.headers.get('Content-Type') ?? '', /text\/html/);
  assert.equal(res.headers.get('X-Frame-Options'), 'DENY');
  const html = await res.text();
  assert.equal(html.includes('super-secret-token-should-never-leak'), false);
  assert.equal(html.includes('/api/v1/dau/summary'), true);
  assert.equal(html.includes('/api/v1/dau/export.csv'), true);
});

test('Cloudflare Access JWT authenticates admin endpoints when configured', async () => {
  resetAccessJwksCacheForTest();
  const keyPair = await crypto.subtle.generateKey(
    {
      name: 'RSASSA-PKCS1-v1_5',
      modulusLength: 2048,
      publicExponent: new Uint8Array([1, 0, 1]),
      hash: 'SHA-256',
    },
    true,
    ['sign', 'verify'],
  );
  const publicJwk = await crypto.subtle.exportKey('jwk', keyPair.publicKey);
  publicJwk.kid = 'key-1';

  const toB64Url = (obj) =>
    Buffer.from(JSON.stringify(obj)).toString('base64url');
  const header = toB64Url({ alg: 'RS256', kid: 'key-1', typ: 'JWT' });
  const nowSec = Math.floor(FIXED_NOW.getTime() / 1000);
  const payload = toB64Url({
    iss: 'https://jxuc.cloudflareaccess.com',
    aud: ['aud-tag-123'],
    exp: nowSec + 300,
    nbf: nowSec - 10,
  });
  const sigBuf = await crypto.subtle.sign(
    'RSASSA-PKCS1-v1_5',
    keyPair.privateKey,
    new TextEncoder().encode(`${header}.${payload}`),
  );
  const jwt = `${header}.${payload}.${Buffer.from(sigBuf).toString('base64url')}`;

  const DB = createMockD1();
  const env = {
    DB,
    CF_ACCESS_TEAM_DOMAIN: 'jxuc.cloudflareaccess.com',
    CF_ACCESS_AUD: 'aud-tag-123',
  };

  const ok = await handleRequest(
    new Request('https://telemetry.fhfanshu.xyz/api/v1/dau/summary', {
      headers: { 'Cf-Access-Jwt-Assertion': jwt },
    }),
    env,
    FIXED_NOW,
    {
      jwksFetcher: async () =>
        new Response(JSON.stringify({ keys: [publicJwk] }), { status: 200 }),
    },
  );
  assert.equal(ok.status, 200);
});
