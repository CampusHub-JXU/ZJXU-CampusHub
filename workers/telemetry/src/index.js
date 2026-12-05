/**
 * CampusHub 匿名活跃统计 Worker (DAU)
 *
 * 接口：
 *   GET  /health              健康检查
 *   POST /api/v1/dau          匿名按天去重活跃计数（Asia/Shanghai）
 *   GET  /api/v1/dau/summary  管理员汇总查询（需 Bearer TELEMETRY_ADMIN_TOKEN）
 *
 * 隐私边界：
 *   - 仅保存按日轮换匿名令牌的 SHA-256 哈希用于当日去重（14 天后清理），
 *     不采集也不持久化 IP、User-Agent、学号、账号或硬件标识。
 */

const APP_CLIENT_HEADER = 'jxu-campushub';
const MAX_BODY_BYTES = 4 * 1024;
const RETENTION_DAYS = 14;
const DAY_PATTERN = /^\d{4}-\d{2}-\d{2}$/;
const TOKEN_PATTERN = /^[0-9a-f]{64}$/;

const JSON_HEADERS = {
  'Content-Type': 'application/json; charset=utf-8',
  'Cache-Control': 'no-store',
  'X-Content-Type-Options': 'nosniff',
};

function json(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      ...JSON_HEADERS,
      'Access-Control-Allow-Origin': '*',
    },
  });
}

function handleOptions() {
  return new Response(null, {
    status: 204,
    headers: {
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Methods': 'POST, GET, OPTIONS',
      'Access-Control-Allow-Headers': 'Content-Type, X-App-Client, Authorization',
      'Access-Control-Max-Age': '86400',
    },
  });
}

/** 将 UTC 时间转为 Asia/Shanghai（固定 UTC+8）的 YYYY-MM-DD。 */
export function shanghaiDay(now = new Date()) {
  const shifted = new Date(now.getTime() + 8 * 3600 * 1000);
  return shifted.toISOString().slice(0, 10);
}

/** 增减 YYYY-MM-DD 天数（用于 ±1 天容错及 14 天清理窗口）。 */
export function shiftDay(day, deltaDays) {
  const [y, m, d] = day.split('-').map(Number);
  const utc = Date.UTC(y, m - 1, d + deltaDays);
  return new Date(utc).toISOString().slice(0, 10);
}

export async function sha256Hex(text) {
  const digest = await crypto.subtle.digest(
    'SHA-256',
    new TextEncoder().encode(text),
  );
  return Array.from(new Uint8Array(digest), (b) =>
    b.toString(16).padStart(2, '0'),
  ).join('');
}

function timingSafeEqualString(a, b) {
  const enc = new TextEncoder();
  const ba = enc.encode(a);
  const bb = enc.encode(b);
  if (ba.length !== bb.length) return false;
  let diff = 0;
  for (let i = 0; i < ba.length; i += 1) {
    diff |= ba[i] ^ bb[i];
  }
  return diff === 0;
}

async function readJsonLimited(request) {
  const length = request.headers.get('Content-Length');
  if (length && (!/^\d+$/.test(length) || Number(length) > MAX_BODY_BYTES)) {
    return { errorStatus: 413, errorMessage: 'Payload too large' };
  }
  const reader = request.body?.getReader();
  if (!reader) return { errorStatus: 400, errorMessage: 'Empty body' };
  const chunks = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > MAX_BODY_BYTES) {
        await reader.cancel();
        return { errorStatus: 413, errorMessage: 'Payload too large' };
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.length;
  }
  try {
    const data = JSON.parse(new TextDecoder().decode(bytes));
    if (!data || typeof data !== 'object' || Array.isArray(data)) {
      return { errorStatus: 400, errorMessage: 'Invalid JSON object' };
    }
    return { data };
  } catch {
    return { errorStatus: 400, errorMessage: 'Malformed JSON' };
  }
}

async function handleDauPost(request, env, now) {
  if (request.headers.get('X-App-Client') !== APP_CLIENT_HEADER) {
    return json({ ok: false, error: 'Unauthorized client' }, 403);
  }
  if (!env.DB) {
    return json({ ok: false, error: 'Telemetry storage unavailable' }, 503);
  }

  const parsed = await readJsonLimited(request);
  if (parsed.errorStatus) {
    return json({ ok: false, error: parsed.errorMessage }, parsed.errorStatus);
  }

  const { day, dailyToken } = parsed.data;
  if (typeof day !== 'string' || !DAY_PATTERN.test(day)) {
    return json({ ok: false, error: 'Invalid day' }, 400);
  }
  if (typeof dailyToken !== 'string' || !TOKEN_PATTERN.test(dailyToken)) {
    return json({ ok: false, error: 'Invalid dailyToken' }, 400);
  }

  const today = shanghaiDay(now);
  const minDay = shiftDay(today, -1);
  const maxDay = shiftDay(today, 1);
  if (day < minDay || day > maxDay) {
    return json({ ok: false, error: 'Day out of window' }, 400);
  }

  const tokenHash = await sha256Hex(`${day}:${dailyToken}`);
  const insertResult = await env.DB.prepare(
    'INSERT OR IGNORE INTO dau_seen (day, token_hash) VALUES (?1, ?2)',
  )
    .bind(day, tokenHash)
    .run();

  const counted = (insertResult?.meta?.changes ?? 0) > 0;
  if (counted) {
    const updatedAt = now.toISOString();
    await env.DB.prepare(
      `INSERT INTO dau_daily (day, active_count, updated_at)
       VALUES (?1, 1, ?2)
       ON CONFLICT(day) DO UPDATE SET
         active_count = dau_daily.active_count + 1,
         updated_at = excluded.updated_at`,
    )
      .bind(day, updatedAt)
      .run();
  }

  // 短期去重明细按保留窗口清理，不留存长期明细。
  const cutoffDay = shiftDay(today, -RETENTION_DAYS);
  try {
    await env.DB.prepare('DELETE FROM dau_seen WHERE day < ?1')
      .bind(cutoffDay)
      .run();
  } catch {
    // 清理失败不影响本次上报结果
  }

  return json({ ok: true, counted, day });
}

async function handleSummaryGet(request, env, url, now) {
  const expectedToken = env.TELEMETRY_ADMIN_TOKEN?.trim();
  if (!expectedToken) {
    return json({ ok: false, error: 'Admin token not configured' }, 503);
  }
  const authHeader = request.headers.get('Authorization') ?? '';
  const match = /^Bearer\s+(.+)$/i.exec(authHeader);
  if (!match || !timingSafeEqualString(match[1].trim(), expectedToken)) {
    return json({ ok: false, error: 'Unauthorized' }, 401);
  }
  if (!env.DB) {
    return json({ ok: false, error: 'Telemetry storage unavailable' }, 503);
  }

  const rawDays = Number.parseInt(url.searchParams.get('days') ?? '30', 10);
  const daysLimit = Number.isFinite(rawDays)
    ? Math.max(1, Math.min(90, rawDays))
    : 30;

  const today = shanghaiDay(now);
  const queryResult = await env.DB.prepare(
    'SELECT day, active_count, updated_at FROM dau_daily ORDER BY day DESC LIMIT ?1',
  )
    .bind(daysLimit)
    .all();

  const rows = Array.isArray(queryResult?.results) ? queryResult.results : [];
  const todayRow = rows.find((row) => row.day === today);

  return json({
    ok: true,
    today,
    todayCount: todayRow?.active_count ?? 0,
    days: rows,
  });
}

export async function handleRequest(request, env, now = new Date()) {
  if (request.method === 'OPTIONS') {
    return handleOptions();
  }

  const url = new URL(request.url);
  if (request.method === 'GET' && url.pathname === '/health') {
    return json({ ok: true });
  }
  if (request.method === 'POST' && url.pathname === '/api/v1/dau') {
    return handleDauPost(request, env, now);
  }
  if (request.method === 'GET' && url.pathname === '/api/v1/dau/summary') {
    return handleSummaryGet(request, env, url, now);
  }
  return json({ ok: false, error: 'Not found' }, 404);
}

export default {
  fetch(request, env) {
    return handleRequest(request, env);
  },
};
