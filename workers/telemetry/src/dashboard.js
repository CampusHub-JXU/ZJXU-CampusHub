/**
 * 零依赖、响应式的遥测管理界面 HTML。
 *
 * 安全边界：
 *   - 绝不在 HTML/JS 中硬编码 TELEMETRY_ADMIN_TOKEN。
 *   - 优先尝试直接访问受保护接口（适用于 Cloudflare Access 鉴权环境）；
 *     若返回 401，则由管理员在前端输入 Bearer Token 并仅保存在当前标签页 sessionStorage。
 */
export function renderDashboardHtml() {
  return `<!doctype html>
<html lang="zh-CN">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>CampusHub 遥测管理面板</title>
  <style>
    :root {
      color-scheme: light dark;
      --bg: #f6f8fb;
      --surface: #ffffff;
      --surface-muted: #eef2f7;
      --border: #d9e1ec;
      --text: #0f172a;
      --muted: #64748b;
      --accent: #2563eb;
      --accent-soft: rgba(37, 99, 235, 0.12);
      --good: #16a34a;
      --bad: #dc2626;
      --shadow: 0 1px 3px rgba(15, 23, 42, 0.08);
    }
    @media (prefers-color-scheme: dark) {
      :root {
        --bg: #0b1220;
        --surface: #131d31;
        --surface-muted: #1b2842;
        --border: #253451;
        --text: #e2e8f0;
        --muted: #94a3b8;
        --accent: #60a5fa;
        --accent-soft: rgba(96, 165, 250, 0.16);
        --good: #4ade80;
        --bad: #f87171;
        --shadow: 0 2px 8px rgba(0, 0, 0, 0.35);
      }
    }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "PingFang SC", "Microsoft YaHei", sans-serif;
      background: var(--bg);
      color: var(--text);
      line-height: 1.5;
    }
    .wrap {
      max-width: 1080px;
      margin: 0 auto;
      padding: 20px 16px 40px;
    }
    header {
      display: flex;
      flex-wrap: wrap;
      align-items: center;
      justify-content: space-between;
      gap: 12px;
      margin-bottom: 18px;
    }
    h1 {
      font-size: 20px;
      margin: 0;
      font-weight: 700;
      letter-spacing: -0.02em;
    }
    .subtitle {
      font-size: 13px;
      color: var(--muted);
      margin-top: 2px;
    }
    .card {
      background: var(--surface);
      border: 1px solid var(--border);
      border-radius: 12px;
      padding: 16px;
      box-shadow: var(--shadow);
    }
    .auth-box {
      max-width: 440px;
      margin: 48px auto;
    }
    .auth-box h2 {
      margin: 0 0 8px;
      font-size: 18px;
    }
    .row {
      display: flex;
      flex-wrap: wrap;
      gap: 8px;
      align-items: center;
    }
    input[type="password"], input[type="date"], button {
      font: inherit;
      border-radius: 8px;
      border: 1px solid var(--border);
      padding: 8px 12px;
      background: var(--surface);
      color: var(--text);
    }
    input[type="password"] {
      flex: 1 1 220px;
    }
    button {
      cursor: pointer;
      font-weight: 600;
      transition: opacity 0.15s ease, background-color 0.15s ease;
    }
    button.primary {
      background: var(--accent);
      border-color: var(--accent);
      color: #ffffff;
    }
    button.pill {
      background: var(--surface-muted);
      font-size: 13px;
      padding: 6px 12px;
    }
    button.pill.active {
      background: var(--accent);
      border-color: var(--accent);
      color: #ffffff;
    }
    button:disabled { opacity: 0.55; cursor: not-allowed; }
    .toolbar {
      display: flex;
      flex-wrap: wrap;
      gap: 10px;
      align-items: center;
      justify-content: space-between;
      margin-bottom: 16px;
    }
    .kpis {
      display: grid;
      grid-template-columns: repeat(auto-fit, minmax(180px, 1fr));
      gap: 12px;
      margin-bottom: 16px;
    }
    .kpi-label {
      font-size: 12px;
      color: var(--muted);
    }
    .kpi-value {
      font-size: 26px;
      font-weight: 700;
      margin-top: 4px;
      font-variant-numeric: tabular-nums;
    }
    .kpi-sub {
      font-size: 12px;
      margin-top: 4px;
      color: var(--muted);
    }
    .up { color: var(--good); }
    .down { color: var(--bad); }
    .chart-wrap {
      position: relative;
      margin-bottom: 16px;
    }
    .chart-head {
      display: flex;
      justify-content: space-between;
      align-items: baseline;
      margin-bottom: 10px;
      gap: 8px;
      flex-wrap: wrap;
    }
    .chart-head h2 { margin: 0; font-size: 15px; }
    .chart-tip {
      font-size: 12px;
      color: var(--muted);
      font-variant-numeric: tabular-nums;
    }
    svg { width: 100%; height: 220px; display: block; overflow: visible; }
    table {
      width: 100%;
      border-collapse: collapse;
      font-size: 13px;
      font-variant-numeric: tabular-nums;
    }
    th, td {
      text-align: left;
      padding: 8px 10px;
      border-bottom: 1px solid var(--border);
    }
    th { color: var(--muted); font-weight: 600; }
    .error { color: var(--bad); font-size: 13px; margin-top: 8px; }
    .hidden { display: none !important; }
  </style>
</head>
<body>
  <div class="wrap">
    <header>
      <div>
        <h1>CampusHub 匿名日活统计</h1>
        <div class="subtitle">仅汇总按日去重匿名计数（Asia/Shanghai），无个人身份或设备信息</div>
      </div>
      <div class="row hidden" id="header-actions">
        <button id="export-btn" type="button">导出 CSV</button>
        <button id="logout-btn" type="button" class="pill hidden">清除令牌</button>
      </div>
    </header>

    <section id="auth-section" class="card auth-box hidden">
      <h2>管理员鉴权</h2>
      <p class="subtitle">如未配置 Cloudflare Access，请输入 TELEMETRY_ADMIN_TOKEN（仅缓存在当前标签页 sessionStorage）。</p>
      <form id="auth-form" class="row" style="margin-top: 12px;">
        <input id="token-input" type="password" placeholder="输入管理员 Bearer Token" autocomplete="off" required />
        <button type="submit" class="primary">验证</button>
      </form>
      <div id="auth-error" class="error hidden"></div>
    </section>

    <main id="main-section" class="hidden">
      <div class="toolbar card">
        <div class="row">
          <button type="button" class="pill" data-days="7">近 7 天</button>
          <button type="button" class="pill active" data-days="30">近 30 天</button>
          <button type="button" class="pill" data-days="90">近 90 天</button>
        </div>
        <div class="row">
          <input id="from-input" type="date" aria-label="开始日期" />
          <span>至</span>
          <input id="to-input" type="date" aria-label="结束日期" />
          <button id="apply-range-btn" type="button" class="primary">筛选</button>
        </div>
      </div>

      <section class="kpis">
        <div class="card">
          <div class="kpi-label">今日 DAU</div>
          <div class="kpi-value" id="kpi-today">-</div>
          <div class="kpi-sub" id="kpi-today-date">-</div>
        </div>
        <div class="card">
          <div class="kpi-label">昨日 DAU 与日环比</div>
          <div class="kpi-value" id="kpi-yesterday">-</div>
          <div class="kpi-sub" id="kpi-change">-</div>
        </div>
        <div class="card">
          <div class="kpi-label">历史峰值 DAU</div>
          <div class="kpi-value" id="kpi-peak">-</div>
          <div class="kpi-sub" id="kpi-peak-day">-</div>
        </div>
        <div class="card">
          <div class="kpi-label">历史平均 DAU</div>
          <div class="kpi-value" id="kpi-avg">-</div>
          <div class="kpi-sub" id="kpi-range-avg">-</div>
        </div>
      </section>

      <section class="card chart-wrap">
        <div class="chart-head">
          <h2 id="chart-title">日活趋势</h2>
          <div class="chart-tip" id="chart-tip">悬停数据点查看明细</div>
        </div>
        <svg id="trend-svg" viewBox="0 0 800 220" preserveAspectRatio="none" aria-label="日活趋势图"></svg>
      </section>

      <section class="card">
        <div class="chart-head">
          <h2>每日明细</h2>
          <div class="chart-tip" id="table-meta">-</div>
        </div>
        <div style="overflow-x: auto;">
          <table>
            <thead>
              <tr>
                <th>日期 (Asia/Shanghai)</th>
                <th>活跃设备数</th>
                <th>最后更新 (UTC)</th>
              </tr>
            </thead>
            <tbody id="daily-tbody"></tbody>
          </table>
        </div>
      </section>
    </main>
  </div>

  <script>
    (function () {
      const TOKEN_KEY = 'jxuc_telemetry_admin_token';
      const state = { days: 30, from: '', to: '', lastData: null };

      const authSection = document.getElementById('auth-section');
      const mainSection = document.getElementById('main-section');
      const headerActions = document.getElementById('header-actions');
      const logoutBtn = document.getElementById('logout-btn');
      const authForm = document.getElementById('auth-form');
      const tokenInput = document.getElementById('token-input');
      const authError = document.getElementById('auth-error');
      const fromInput = document.getElementById('from-input');
      const toInput = document.getElementById('to-input');
      const applyRangeBtn = document.getElementById('apply-range-btn');
      const exportBtn = document.getElementById('export-btn');
      const pillButtons = Array.from(document.querySelectorAll('button[data-days]'));

      function getToken() {
        return sessionStorage.getItem(TOKEN_KEY) || '';
      }

      function buildQuery() {
        const params = new URLSearchParams();
        if (state.from && state.to) {
          params.set('from', state.from);
          params.set('to', state.to);
        } else {
          params.set('days', String(state.days));
        }
        return params.toString();
      }

      function authHeaders() {
        const t = getToken();
        return t ? { Authorization: 'Bearer ' + t } : {};
      }

      function showAuth(msg) {
        mainSection.classList.add('hidden');
        headerActions.classList.add('hidden');
        authSection.classList.remove('hidden');
        if (msg) {
          authError.textContent = msg;
          authError.classList.remove('hidden');
        } else {
          authError.classList.add('hidden');
        }
      }

      function showMain() {
        authSection.classList.add('hidden');
        mainSection.classList.remove('hidden');
        headerActions.classList.remove('hidden');
        logoutBtn.classList.toggle('hidden', !getToken());
      }

      function formatChange(rate) {
        if (rate === null || rate === undefined) return '昨日无基线数据';
        const pct = (rate * 100).toFixed(1);
        const sign = rate > 0 ? '+' : '';
        return sign + pct + '% 较昨日';
      }

      function renderChart(rowsAsc) {
        const svg = document.getElementById('trend-svg');
        const tip = document.getElementById('chart-tip');
        svg.textContent = '';
        if (!rowsAsc.length) {
          const t = document.createElementNS('http://www.w3.org/2000/svg', 'text');
          t.setAttribute('x', '400');
          t.setAttribute('y', '110');
          t.setAttribute('text-anchor', 'middle');
          t.setAttribute('fill', 'currentColor');
          t.setAttribute('opacity', '0.5');
          t.textContent = '当前时间段暂无数据';
          svg.appendChild(t);
          return;
        }
        const W = 800, H = 220, padL = 36, padR = 16, padT = 16, padB = 28;
        const innerW = W - padL - padR;
        const innerH = H - padT - padB;
        const maxVal = Math.max(1, ...rowsAsc.map((r) => Number(r.active_count) || 0));

        const coords = rowsAsc.map((r, i) => {
          const x = rowsAsc.length === 1
            ? padL + innerW / 2
            : padL + (i / (rowsAsc.length - 1)) * innerW;
          const y = padT + innerH - ((Number(r.active_count) || 0) / maxVal) * innerH;
          return { x, y, r };
        });

        for (let g = 0; g <= 4; g++) {
          const gy = padT + (innerH * g) / 4;
          const line = document.createElementNS('http://www.w3.org/2000/svg', 'line');
          line.setAttribute('x1', String(padL));
          line.setAttribute('x2', String(W - padR));
          line.setAttribute('y1', String(gy));
          line.setAttribute('y2', String(gy));
          line.setAttribute('stroke', 'currentColor');
          line.setAttribute('opacity', '0.12');
          svg.appendChild(line);

          const lbl = document.createElementNS('http://www.w3.org/2000/svg', 'text');
          lbl.setAttribute('x', String(padL - 6));
          lbl.setAttribute('y', String(gy + 4));
          lbl.setAttribute('text-anchor', 'end');
          lbl.setAttribute('font-size', '11');
          lbl.setAttribute('fill', 'currentColor');
          lbl.setAttribute('opacity', '0.55');
          lbl.textContent = String(Math.round(maxVal * (1 - g / 4)));
          svg.appendChild(lbl);
        }

        const polyPoints = coords.map((c) => c.x.toFixed(1) + ',' + c.y.toFixed(1)).join(' ');
        if (coords.length > 1) {
          const areaPath = [
            'M ' + coords[0].x.toFixed(1) + ' ' + (padT + innerH),
            ...coords.map((c) => 'L ' + c.x.toFixed(1) + ' ' + c.y.toFixed(1)),
            'L ' + coords[coords.length - 1].x.toFixed(1) + ' ' + (padT + innerH),
            'Z',
          ].join(' ');
          const area = document.createElementNS('http://www.w3.org/2000/svg', 'path');
          area.setAttribute('d', areaPath);
          area.setAttribute('fill', 'var(--accent-soft)');
          svg.appendChild(area);

          const line = document.createElementNS('http://www.w3.org/2000/svg', 'polyline');
          line.setAttribute('points', polyPoints);
          line.setAttribute('fill', 'none');
          line.setAttribute('stroke', 'var(--accent)');
          line.setAttribute('stroke-width', '2.5');
          line.setAttribute('stroke-linejoin', 'round');
          svg.appendChild(line);
        }

        const labelIndices = new Set([0, Math.floor((coords.length - 1) / 2), coords.length - 1]);
        coords.forEach((c, idx) => {
          const dot = document.createElementNS('http://www.w3.org/2000/svg', 'circle');
          dot.setAttribute('cx', c.x.toFixed(1));
          dot.setAttribute('cy', c.y.toFixed(1));
          dot.setAttribute('r', coords.length <= 35 ? '4' : '2.8');
          dot.setAttribute('fill', 'var(--accent)');
          dot.style.cursor = 'pointer';
          dot.addEventListener('mouseenter', () => {
            tip.textContent = c.r.day + '：' + c.r.active_count + ' DAU';
          });
          dot.addEventListener('click', () => {
            tip.textContent = c.r.day + '：' + c.r.active_count + ' DAU';
          });
          svg.appendChild(dot);

          if (labelIndices.has(idx)) {
            const xLbl = document.createElementNS('http://www.w3.org/2000/svg', 'text');
            xLbl.setAttribute('x', c.x.toFixed(1));
            xLbl.setAttribute('y', String(H - 6));
            xLbl.setAttribute('text-anchor', idx === 0 ? 'start' : idx === coords.length - 1 ? 'end' : 'middle');
            xLbl.setAttribute('font-size', '11');
            xLbl.setAttribute('fill', 'currentColor');
            xLbl.setAttribute('opacity', '0.6');
            xLbl.textContent = c.r.day.slice(5);
            svg.appendChild(xLbl);
          }
        });
      }

      function renderSummary(data) {
        state.lastData = data;
        document.getElementById('kpi-today').textContent = String(data.todayCount ?? 0);
        document.getElementById('kpi-today-date').textContent = data.today || '-';
        document.getElementById('kpi-yesterday').textContent = String(data.yesterdayCount ?? 0);

        const changeEl = document.getElementById('kpi-change');
        changeEl.textContent = formatChange(data.changeRate);
        changeEl.className = 'kpi-sub ' + (
          data.changeRate > 0 ? 'up' : data.changeRate < 0 ? 'down' : ''
        );

        const peak = data.peak || { day: null, count: 0 };
        document.getElementById('kpi-peak').textContent = String(peak.count ?? 0);
        document.getElementById('kpi-peak-day').textContent = peak.day || '暂无峰值记录';

        document.getElementById('kpi-avg').textContent = String(data.average ?? 0);
        document.getElementById('kpi-range-avg').textContent =
          '区间均值 ' + String(data.rangeAverage ?? 0) + '（共 ' + String(data.totalDays ?? 0) + ' 天有记录）';

        if (data.range) {
          fromInput.value = data.range.from || '';
          toInput.value = data.range.to || '';
          document.getElementById('chart-title').textContent =
            '日活趋势（' + data.range.from + ' ~ ' + data.range.to + '）';
        }

        const rowsDesc = Array.isArray(data.days) ? data.days : [];
        const rowsAsc = rowsDesc.slice().sort((a, b) => a.day.localeCompare(b.day));
        renderChart(rowsAsc);

        const tbody = document.getElementById('daily-tbody');
        tbody.textContent = '';
        rowsDesc.forEach((row) => {
          const tr = document.createElement('tr');
          const tdDay = document.createElement('td');
          tdDay.textContent = row.day;
          const tdCnt = document.createElement('td');
          tdCnt.textContent = String(row.active_count);
          const tdUpd = document.createElement('td');
          tdUpd.textContent = row.updated_at || '';
          tr.append(tdDay, tdCnt, tdUpd);
          tbody.appendChild(tr);
        });
        document.getElementById('table-meta').textContent = '显示 ' + rowsDesc.length + ' 条记录';
      }

      async function loadSummary() {
        const res = await fetch('/api/v1/dau/summary?' + buildQuery(), {
          headers: authHeaders(),
        });
        if (res.status === 401) {
          sessionStorage.removeItem(TOKEN_KEY);
          showAuth(getToken() ? '令牌无效或已过期' : '');
          return;
        }
        if (!res.ok) {
          const err = await res.json().catch(() => ({}));
          showAuth(err.error || '加载统计数据失败 (' + res.status + ')');
          return;
        }
        const data = await res.json();
        showMain();
        renderSummary(data);
      }

      authForm.addEventListener('submit', async (ev) => {
        ev.preventDefault();
        const val = tokenInput.value.trim();
        if (!val) return;
        sessionStorage.setItem(TOKEN_KEY, val);
        tokenInput.value = '';
        await loadSummary();
      });

      logoutBtn.addEventListener('click', () => {
        sessionStorage.removeItem(TOKEN_KEY);
        showAuth('');
      });

      pillButtons.forEach((btn) => {
        btn.addEventListener('click', () => {
          state.days = Number(btn.dataset.days) || 30;
          state.from = '';
          state.to = '';
          pillButtons.forEach((b) => b.classList.toggle('active', b === btn));
          loadSummary();
        });
      });

      applyRangeBtn.addEventListener('click', () => {
        if (!fromInput.value || !toInput.value) return;
        state.from = fromInput.value;
        state.to = toInput.value;
        pillButtons.forEach((b) => b.classList.remove('active'));
        loadSummary();
      });

      exportBtn.addEventListener('click', async () => {
        exportBtn.disabled = true;
        try {
          const res = await fetch('/api/v1/dau/export.csv?' + buildQuery(), {
            headers: authHeaders(),
          });
          if (res.status === 401) {
            showAuth('鉴权已过期，请重新输入令牌');
            return;
          }
          if (!res.ok) return;
          const blob = await res.blob();
          const url = URL.createObjectURL(blob);
          const a = document.createElement('a');
          a.href = url;
          a.download = 'campushub-dau-' + (fromInput.value || 'range') + '_' + (toInput.value || '') + '.csv';
          document.body.appendChild(a);
          a.click();
          a.remove();
          URL.revokeObjectURL(url);
        } finally {
          exportBtn.disabled = false;
        }
      });

      loadSummary();
    })();
  </script>
</body>
</html>`;
}
