import { renderDashboardHtml } from './dashboard.js';

/**
 * CampusHub 匿名活跃统计 Worker (DAU)
 *
 * 接口：
 *   GET  /health               健康检查
 *   GET  /dashboard            管理员可视化面板（由 Access / Bearer Token 保护接口）
 *   POST /api/v1/dau           匿名按天去重活跃计数（Asia/Shanghai，D1 batch 原子事务）
 *   GET  /api/v1/dau/summary   管理员汇总查询（支持 days / from+to）
 *   GET  /api/v1/dau/export.csv 管理员 CSV 导出（支持 days / from+to）
 *
 * 隐私边界：
 *   - 仅保存按日轮换匿名令牌的 SHA-256 哈希用于当日去重（14 天后清理），
 *     不持久化明文 IP、User-Agent、学号、账号或硬件标识；
 *   - 防刷限流表只保存按日加盐哈希后的 IP 摘要与窗口计数，48 小时内自动清理。
 */

const APP_CLIENT_HEADER = 'jxu-campushub';
const MAX_BODY_BYTES = 4 * 1024;
const RETENTION_DAYS = 14;
const RATE_WINDOW_MS = 10 * 60 * 1000;
const RATE_RETENTION_MS = 48 * 3600 * 1000;
const DEFAULT_RATE_MAX_PER_WINDOW = 120;
const DEFAULT_MAX_DAILY_INSERTS = 100000;
const MAX_RANGE_DAYS = 366;
const DAY_PATTERN = /^\d{4}-\d{2}-\d{2}$/;
const TOKEN_PATTERN = /^[0-9a-f]{64}$/;
const JWKS_CACHE_TTL_MS = 10 * 60 * 1000;

const JSON_HEADERS = {
  'Content-Type': 'application/json; charset=utf-8',
  'Cache-Control': 'no-store',
  'X-Content-Type-Options': 'nosniff',
};

const DASHBOARD_CSP = [
  "default-src 'none'",
  "script-src 'unsafe-inline'",
  "style-src 'unsafe-inline'",
  "connect-src 'self'",
  "img-src 'self' data:",
  "base-uri 'none'",
  "form-action 'none'",
  "frame-ancestors 'none'",
].join('; ');

let jwksCache = { url: '', expiresAt: 0, keys: [] };

function json(data, status = 200, extraHeaders = {}) {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      ...JSON_HEADERS,
      'Access-Control-Allow-Origin': '*',
      ...extraHeaders,
    },
  });
}

let rateTableCache = new WeakMap();

function resetRateTableCacheForTest() {
  rateTableCache = new WeakMap();
}

async function ensureRateLimitTable(db) {
  let promise = rateTableCache.get(db);
  if (!promise) {
    promise = Promise.resolve(
      db
        .prepare(
          `CREATE TABLE IF NOT EXISTS dau_rate_bucket (
             window_start_ms INTEGER NOT NULL,
             ip_hash TEXT NOT NULL,
             hits INTEGER NOT NULL DEFAULT 0,
             updated_at TEXT NOT NULL,
             PRIMARY KEY (window_start_ms, ip_hash)
           )`,
        )
        .run(),
    ).catch((err) => {
      rateTableCache.delete(db);
      throw err;
    });
    rateTableCache.set(db, promise);
  }
  await promise;
}

function positiveIntEnv(value, fallback) {
  const parsed = Number(value);
  return Number.isInteger(parsed) && parsed > 0 ? parsed : fallback;
}

/** 距下一个 Asia/Shanghai 自然日零点的秒数（用于日上限 Retry-After）。 */
function secondsToNextShanghaiMidnight(now) {
  const nextDay = shiftDay(shanghaiDay(now), 1);
  const [y, m, d] = nextDay.split('-').map(Number);
  const nextMidnightUtcMs = Date.UTC(y, m - 1, d) - 8 * 3600 * 1000;
  return Math.max(1, Math.ceil((nextMidnightUtcMs - now.getTime()) / 1000));
}

function handleOptions() {
  return new Response(null, {
    status: 204,
    headers: {
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Methods': 'POST, GET, OPTIONS',
      'Access-Control-Allow-Headers':
        'Content-Type, X-App-Client, Authorization, Cf-Access-Jwt-Assertion',
      'Access-Control-Max-Age': '86400',
    },
  });
}

/** 将 UTC 时间转为 Asia/Shanghai（固定 UTC+8）的 YYYY-MM-DD。 */
export function shanghaiDay(now = new Date()) {
  const shifted = new Date(now.getTime() + 8 * 3600 * 1000);
  return shifted.toISOString().slice(0, 10);
}

/** 增减 YYYY-MM-DD 天数（用于 ±1 天容错、区间计算及 14 天清理窗口）。 */
export function shiftDay(day, deltaDays) {
  const [y, m, d] = day.split('-').map(Number);
  const utc = Date.UTC(y, m - 1, d + deltaDays);
  return new Date(utc).toISOString().slice(0, 10);
}

function daysBetweenInclusive(from, to) {
  const [fy, fm, fd] = from.split('-').map(Number);
  const [ty, tm, td] = to.split('-').map(Number);
  const diffMs = Date.UTC(ty, tm - 1, td) - Date.UTC(fy, fm - 1, fd);
  return Math.floor(diffMs / 86400000) + 1;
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

async function timingSafeEqualString(a, b) {
  const [da, db] = await Promise.all([sha256Hex(a), sha256Hex(b)]);
  let diff = 0;
  for (let i = 0; i < da.length; i += 1) {
    diff |= da.charCodeAt(i) ^ db.charCodeAt(i);
  }
  return diff === 0;
}

function base64UrlToBytes(input) {
  const padded = input
    .replace(/-/g, '+')
    .replace(/_/g, '/')
    .padEnd(Math.ceil(input.length / 4) * 4, '=');
  const binary = atob(padded);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

async function fetchAccessKeys(teamDomain, nowMs, jwksFetcher) {
  const url = `https://${teamDomain}/cdn-cgi/access/certs`;
  if (jwksCache.url === url && nowMs < jwksCache.expiresAt && jwksCache.keys.length > 0) {
    return jwksCache.keys;
  }
  const fetcher = jwksFetcher ?? fetch;
  const resp = await fetcher(url);
  if (!resp.ok) {
    throw new Error(`Access certs fetch failed: ${resp.status}`);
  }
  const body = await resp.json();
  const keys = Array.isArray(body?.keys) ? body.keys : [];
  jwksCache = { url, expiresAt: nowMs + JWKS_CACHE_TTL_MS, keys };
  return keys;
}

async function verifyCloudflareAccessJwt(jwt, env, now, jwksFetcher) {
  const teamDomain = env.CF_ACCESS_TEAM_DOMAIN?.trim();
  const aud = env.CF_ACCESS_AUD?.trim();
  if (!teamDomain || !aud || !jwt) return false;

  const parts = jwt.split('.');
  if (parts.length !== 3) return false;
  try {
    const header = JSON.parse(new TextDecoder().decode(base64UrlToBytes(parts[0])));
    const payload = JSON.parse(new TextDecoder().decode(base64UrlToBytes(parts[1])));
    if (header.alg !== 'RS256' || typeof header.kid !== 'string') return false;

    const nowSec = Math.floor(now.getTime() / 1000);
    if (typeof payload.exp !== 'number' || payload.exp <= nowSec) return false;
    if (typeof payload.nbf === 'number' && payload.nbf > nowSec + 60) return false;

    const expectedIss = `https://${teamDomain}`;
    if (payload.iss !== expectedIss) return false;
    const audList = Array.isArray(payload.aud) ? payload.aud : [payload.aud];
    if (!audList.includes(aud)) return false;

    const keys = await fetchAccessKeys(teamDomain, now.getTime(), jwksFetcher);
    const jwk = keys.find((k) => k.kid === header.kid);
    if (!jwk) return false;

    const cryptoKey = await crypto.subtle.importKey(
      'jwk',
      jwk,
      { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
      false,
      ['verify'],
    );
    const signingInput = new TextEncoder().encode(`${parts[0]}.${parts[1]}`);
    const signature = base64UrlToBytes(parts[2]);
    return await crypto.subtle.verify(
      'RSASSA-PKCS1-v1_5',
      cryptoKey,
      signature,
      signingInput,
    );
  } catch {
    return false;
  }
}

async function authenticateAdmin(request, env, now, options) {
  const expectedToken = env.TELEMETRY_ADMIN_TOKEN?.trim();
  const hasAccessConfig =
    Boolean(env.CF_ACCESS_TEAM_DOMAIN?.trim()) &&
    Boolean(env.CF_ACCESS_AUD?.trim());

  if (!expectedToken && !hasAccessConfig) {
    return { ok: false, response: json({ ok: false, error: 'Admin auth not configured' }, 503) };
  }

  const accessJwt = request.headers.get('Cf-Access-Jwt-Assertion')?.trim();
  if (hasAccessConfig && accessJwt) {
    const validJwt = await verifyCloudflareAccessJwt(
      accessJwt,
      env,
      now,
      options?.jwksFetcher,
    );
    if (validJwt) return { ok: true };
  }

  if (expectedToken) {
    const authHeader = request.headers.get('Authorization') ?? '';
    const match = /^Bearer\s+(.+)$/i.exec(authHeader);
    if (match && (await timingSafeEqualString(match[1].trim(), expectedToken))) {
      return { ok: true };
    }
  }

  return { ok: false, response: json({ ok: false, error: 'Unauthorized' }, 401) };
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

  const maxPerWindow = positiveIntEnv(
    env.DAU_RATE_MAX_PER_WINDOW,
    DEFAULT_RATE_MAX_PER_WINDOW,
  );
  const maxDailyInserts = positiveIntEnv(
    env.DAU_MAX_DAILY_INSERTS,
    DEFAULT_MAX_DAILY_INSERTS,
  );
  const windowStartMs = Math.floor(now.getTime() / RATE_WINDOW_MS) * RATE_WINDOW_MS;
  // 只信 Cloudflare 边缘注入的 CF-Connecting-IP，忽略可伪造的 X-Forwarded-For；
  // 按日轮换哈希盐（可配置 TELEMETRY_RATE_SALT 加强不可关联性），不落盘明文 IP。
  const clientIp = request.headers.get('CF-Connecting-IP')?.trim() || 'unknown';
  const salt = env.TELEMETRY_RATE_SALT?.trim() || APP_CLIENT_HEADER;

  try {
    await ensureRateLimitTable(env.DB);
  } catch {
    // fail-closed：限流表不可用时宁可暂不计数，也不放开无限制写入。
    return json({ ok: false, error: 'Rate limit storage unavailable' }, 503);
  }

  const tokenHash = await sha256Hex(`${day}:${dailyToken}`);
  const ipHash = await sha256Hex(`dau-rate:v1:${salt}:${today}:${clientIp}`);
  const updatedAt = now.toISOString();

  // 单次 D1 batch 原子事务：
  // 1) 原子自增当前 IP 的窗口请求计数；
  // 2) 读取自增后的窗口计数与当日已计数 DAU；
  // 3) 仅当未超窗口限流且未触单日总量上限时才 INSERT OR IGNORE 去重 token；
  // 4) 仅当第 3 步实际插入新 token（changes() > 0）时才自增 dau_daily。
  // 任何一步失败整个事务回滚，超限请求不会写入伪造活跃数。
  const batchResults = await env.DB.batch([
    env.DB.prepare(
      `INSERT INTO dau_rate_bucket (window_start_ms, ip_hash, hits, updated_at)
       VALUES (?1, ?2, 1, ?3)
       ON CONFLICT(window_start_ms, ip_hash) DO UPDATE SET
         hits = hits + 1,
         updated_at = excluded.updated_at`,
    ).bind(windowStartMs, ipHash, updatedAt),
    env.DB.prepare(
      `SELECT
         (SELECT hits FROM dau_rate_bucket WHERE window_start_ms = ?1 AND ip_hash = ?2) AS window_hits,
         (SELECT COALESCE(SUM(active_count), 0) FROM dau_daily WHERE day = ?3) AS day_count`,
    ).bind(windowStartMs, ipHash, day),
    env.DB.prepare(
      `INSERT OR IGNORE INTO dau_seen (day, token_hash)
       SELECT ?1, ?2
       WHERE (SELECT hits FROM dau_rate_bucket WHERE window_start_ms = ?3 AND ip_hash = ?4) <= ?5
         AND (SELECT COALESCE(SUM(active_count), 0) FROM dau_daily WHERE day = ?1) < ?6`,
    ).bind(day, tokenHash, windowStartMs, ipHash, maxPerWindow, maxDailyInserts),
    env.DB.prepare(
      `INSERT INTO dau_daily (day, active_count, updated_at)
       SELECT ?1, 1, ?2 WHERE changes() > 0
       ON CONFLICT(day) DO UPDATE SET
         active_count = dau_daily.active_count + 1,
         updated_at = excluded.updated_at`,
    ).bind(day, updatedAt),
  ]);

  const stateRow = batchResults?.[1]?.results?.[0] ?? {};
  const windowHits = Number(stateRow.window_hits ?? 0);
  const dayCountBefore = Number(stateRow.day_count ?? 0);
  const counted = (batchResults?.[2]?.meta?.changes ?? 0) > 0;

  const pruneCutoffDay = shiftDay(today, -RETENTION_DAYS);
  const pruneWindowBeforeMs = now.getTime() - RATE_RETENTION_MS;
  // 短期去重明细与过期限流桶定期清理，失败不影响本次上报结果。
  try {
    await env.DB.batch([
      env.DB.prepare('DELETE FROM dau_seen WHERE day < ?1').bind(pruneCutoffDay),
      env.DB.prepare(
        'DELETE FROM dau_rate_bucket WHERE window_start_ms < ?1',
      ).bind(pruneWindowBeforeMs),
    ]);
  } catch {
    // 清理失败不影响结果
  }

  if (windowHits > maxPerWindow) {
    const windowEndMs = windowStartMs + RATE_WINDOW_MS;
    const retryAfter = Math.max(1, Math.ceil((windowEndMs - now.getTime()) / 1000));
    return json(
      { ok: false, error: 'Rate limit exceeded' },
      429,
      { 'Retry-After': String(retryAfter) },
    );
  }

  if (!counted && dayCountBefore >= maxDailyInserts) {
    return json(
      { ok: false, error: 'Daily insertion cap reached' },
      429,
      { 'Retry-After': String(secondsToNextShanghaiMidnight(now)) },
    );
  }

  return json({ ok: true, counted, day });
}

function parseDateRange(url, today) {
  const fromParam = url.searchParams.get('from')?.trim();
  const toParam = url.searchParams.get('to')?.trim();
  if (fromParam || toParam) {
    if (
      !fromParam ||
      !toParam ||
      !DAY_PATTERN.test(fromParam) ||
      !DAY_PATTERN.test(toParam)
    ) {
      return { error: 'Invalid from/to date format (expected YYYY-MM-DD)' };
    }
    if (fromParam > toParam) {
      return { error: 'from must be <= to' };
    }
    const span = daysBetweenInclusive(fromParam, toParam);
    if (span < 1 || span > MAX_RANGE_DAYS) {
      return { error: `Date range must be between 1 and ${MAX_RANGE_DAYS} days` };
    }
    return { from: fromParam, to: toParam, days: span };
  }

  const rawDays = Number.parseInt(url.searchParams.get('days') ?? '30', 10);
  const daysLimit = Number.isFinite(rawDays)
    ? Math.max(1, Math.min(90, rawDays))
    : 30;
  return {
    from: shiftDay(today, -(daysLimit - 1)),
    to: today,
    days: daysLimit,
  };
}

async function queryRangeRows(env, range) {
  const queryResult = await env.DB.prepare(
    'SELECT day, active_count, updated_at FROM dau_daily WHERE day >= ?1 AND day <= ?2 ORDER BY day DESC',
  )
    .bind(range.from, range.to)
    .all();
  return Array.isArray(queryResult?.results) ? queryResult.results : [];
}

async function handleSummaryGet(request, env, url, now, options) {
  const auth = await authenticateAdmin(request, env, now, options);
  if (!auth.ok) return auth.response;
  if (!env.DB) {
    return json({ ok: false, error: 'Telemetry storage unavailable' }, 503);
  }

  const today = shanghaiDay(now);
  const yesterday = shiftDay(today, -1);
  const range = parseDateRange(url, today);
  if (range.error) {
    return json({ ok: false, error: range.error }, 400);
  }

  const [rows, recentPairRes, peakRes, avgRes] = await Promise.all([
    queryRangeRows(env, range),
    env.DB.prepare(
      'SELECT day, active_count FROM dau_daily WHERE day IN (?1, ?2)',
    )
      .bind(today, yesterday)
      .all(),
    env.DB.prepare(
      'SELECT day, active_count FROM dau_daily ORDER BY active_count DESC, day DESC LIMIT 1',
    ).all(),
    env.DB.prepare(
      'SELECT AVG(active_count) AS avg_count, COUNT(*) AS total_days FROM dau_daily',
    ).all(),
  ]);

  const recentPair = Array.isArray(recentPairRes?.results)
    ? recentPairRes.results
    : [];
  const todayCount =
    recentPair.find((row) => row.day === today)?.active_count ?? 0;
  const yesterdayCount =
    recentPair.find((row) => row.day === yesterday)?.active_count ?? 0;
  const changeRate =
    yesterdayCount > 0
      ? Number(((todayCount - yesterdayCount) / yesterdayCount).toFixed(4))
      : null;

  const peakRow = peakRes?.results?.[0];
  const peak = peakRow
    ? { day: peakRow.day, count: peakRow.active_count }
    : { day: null, count: 0 };

  const avgRow = avgRes?.results?.[0];
  const totalDays = Number(avgRow?.total_days ?? 0);
  const average =
    totalDays > 0 && avgRow?.avg_count !== null && avgRow?.avg_count !== undefined
      ? Number(Number(avgRow.avg_count).toFixed(2))
      : 0;

  let rangeSum = 0;
  let rangePeak = { day: null, count: 0 };
  for (const row of rows) {
    const c = Number(row.active_count) || 0;
    rangeSum += c;
    if (c > rangePeak.count) {
      rangePeak = { day: row.day, count: c };
    }
  }
  const rangeAverage =
    rows.length > 0 ? Number((rangeSum / rows.length).toFixed(2)) : 0;

  return json({
    ok: true,
    today,
    todayCount,
    yesterday,
    yesterdayCount,
    changeRate,
    peak,
    average,
    totalDays,
    range,
    rangePeak,
    rangeAverage,
    days: rows,
  });
}

function escapeCsvCell(value) {
  const str = String(value ?? '');
  const safe = /^[=+\-@\t\r]/.test(str) ? `'${str}` : str;
  return `"${safe.replace(/"/g, '""')}"`;
}

async function handleExportCsvGet(request, env, url, now, options) {
  const auth = await authenticateAdmin(request, env, now, options);
  if (!auth.ok) return auth.response;
  if (!env.DB) {
    return json({ ok: false, error: 'Telemetry storage unavailable' }, 503);
  }

  const today = shanghaiDay(now);
  const range = parseDateRange(url, today);
  if (range.error) {
    return json({ ok: false, error: range.error }, 400);
  }

  const rows = await queryRangeRows(env, range);
  const lines = ['day,active_count,updated_at'];
  for (const row of rows) {
    lines.push(
      [
        escapeCsvCell(row.day),
        escapeCsvCell(row.active_count),
        escapeCsvCell(row.updated_at),
      ].join(','),
    );
  }

  return new Response(`${lines.join('\n')}\n`, {
    status: 200,
    headers: {
      'Content-Type': 'text/csv; charset=utf-8',
      'Content-Disposition': `attachment; filename="campushub-dau-${range.from}_${range.to}.csv"`,
      'Cache-Control': 'no-store',
      'X-Content-Type-Options': 'nosniff',
    },
  });
}

function handleDashboardGet() {
  return new Response(renderDashboardHtml(), {
    status: 200,
    headers: {
      'Content-Type': 'text/html; charset=utf-8',
      'Cache-Control': 'no-store',
      'Content-Security-Policy': DASHBOARD_CSP,
      'X-Content-Type-Options': 'nosniff',
      'X-Frame-Options': 'DENY',
      'Referrer-Policy': 'no-referrer',
    },
  });
}

export async function handleRequest(request, env, now = new Date(), options = {}) {
  if (request.method === 'OPTIONS') {
    return handleOptions();
  }

  const url = new URL(request.url);
  if (request.method === 'GET' && url.pathname === '/health') {
    return json({ ok: true });
  }
  if (request.method === 'GET' && url.pathname === '/dashboard') {
    return handleDashboardGet();
  }
  if (request.method === 'POST' && url.pathname === '/api/v1/dau') {
    return handleDauPost(request, env, now);
  }
  if (request.method === 'GET' && url.pathname === '/api/v1/dau/summary') {
    return handleSummaryGet(request, env, url, now, options);
  }
  if (request.method === 'GET' && url.pathname === '/api/v1/dau/export.csv') {
    return handleExportCsvGet(request, env, url, now, options);
  }
  return json({ ok: false, error: 'Not found' }, 404);
}

export function resetAccessJwksCacheForTest() {
  jwksCache = { url: '', expiresAt: 0, keys: [] };
  resetRateTableCacheForTest();
}

export default {
  fetch(request, env) {
    return handleRequest(request, env);
  },
};
