import assert from 'node:assert/strict';
import test from 'node:test';

import { handleRequest, shanghaiDay, shiftDay } from '../src/index.js';

function createMockD1() {
  const seen = new Set();
  const daily = new Map();

  return {
    seen,
    daily,
    prepare(sql) {
      let bound = [];
      const stmt = {
        bind(...args) {
          bound = args;
          return stmt;
        },
        async run() {
          if (sql.includes('INSERT OR IGNORE INTO dau_seen')) {
            const [day, tokenHash] = bound;
            const key = `${day}:${tokenHash}`;
            if (seen.has(key)) {
              return { meta: { changes: 0 } };
            }
            seen.add(key);
            return { meta: { changes: 1 } };
          }
          if (sql.includes('INSERT INTO dau_daily')) {
            const [day, updatedAt] = bound;
            const prev = daily.get(day);
            daily.set(day, {
              day,
              active_count: (prev?.active_count ?? 0) + 1,
              updated_at: updatedAt,
            });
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
            return { meta: { changes: removed } };
          }
          throw new Error(`Unexpected SQL run: ${sql}`);
        },
        async all() {
          if (sql.includes('SELECT day, active_count, updated_at FROM dau_daily')) {
            const [limit] = bound;
            const results = Array.from(daily.values())
              .sort((a, b) => b.day.localeCompare(a.day))
              .slice(0, limit);
            return { results };
          }
          throw new Error(`Unexpected SQL all: ${sql}`);
        },
      };
      return stmt;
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

test('POST /api/v1/dau deduplicates same token within day and counts distinct tokens', async () => {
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

test('GET /api/v1/dau/summary requires Bearer admin token and returns counts', async () => {
  const DB = createMockD1();
  const env = { DB, TELEMETRY_ADMIN_TOKEN: 'secret-admin-token' };

  await handleRequest(
    new Request('https://telemetry.fhfanshu.xyz/api/v1/dau', {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'X-App-Client': 'jxu-campushub',
      },
      body: JSON.stringify({ day: '2026-12-05', dailyToken: TOKEN_A }),
    }),
    env,
    FIXED_NOW,
  );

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
  assert.equal(body.todayCount, 1);
  assert.equal(body.days.length, 1);
  assert.equal(shiftDay('2026-12-01', -1), '2026-11-30');
});
