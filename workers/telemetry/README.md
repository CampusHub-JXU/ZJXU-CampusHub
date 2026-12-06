# CampusHub 匿名遥测 Worker 与管理面板 (`workers/telemetry`)

本 Worker 为 CampusHub 提供隐私友好的匿名日活（DAU）收集与管理后台，部署于 Cloudflare Workers + D1，无外部后端服务。

## 接口与访问地址

- **在线面板地址**：`https://telemetry.fhfanshu.xyz/dashboard`
- **健康检查**：`GET /health`
- **匿名 DAU 上报**：`POST /api/v1/dau`（需请求头 `X-App-Client: jxu-campushub`）
- **汇总数据接口**：`GET /api/v1/dau/summary?days=30` 或 `?from=YYYY-MM-DD&to=YYYY-MM-DD`
- **CSV 导出接口**：`GET /api/v1/dau/export.csv?days=30` 或 `?from=YYYY-MM-DD&to=YYYY-MM-DD`

## 隐私边界与原子性

1. **匿名边界**：客户端按日生成随机令牌，服务端仅存储 `SHA-256("${day}:${dailyToken}")` 用于当日去重，并在 14 天后清理 `dau_seen` 明细；不采集或存储 IP、User-Agent、学号或硬件标识。
2. **原子去重计数**：`POST /api/v1/dau` 使用单次 `DB.batch([...])` 事务执行 `INSERT OR IGNORE INTO dau_seen` 与 `INSERT INTO dau_daily ... SELECT ... WHERE changes() > 0 ON CONFLICT DO UPDATE`，确保去重记录与日活增量严格一致、不会因半途失败产生漏计。

## 鉴权配置（二选一或同时启用）

> **安全原则**：严禁将 `TELEMETRY_ADMIN_TOKEN` 硬编码在前端 HTML/JS 或提交到仓库。

### 方式 A：Cloudflare Zero Trust Access（推荐）

1. 在 Cloudflare Zero Trust 中为 `telemetry.fhfanshu.xyz/dashboard` 与 `telemetry.fhfanshu.xyz/api/v1/dau/*` 配置 Access Application，仅允许维护者邮箱登录。
2. 为 Worker 配置环境变量（在 `wrangler.toml` `[vars]` 或 Cloudflare Dashboard 注入，**注意不要提交私有 Team ID 若需保密**）：
   - `CF_ACCESS_TEAM_DOMAIN`：如 `<team>.cloudflareaccess.com`
   - `CF_ACCESS_AUD`：Access 应用的 Application Audience (AUD) Tag
3. Worker 收到请求时会自动验证 `Cf-Access-Jwt-Assertion` 签名、`iss`、`aud` 与有效期，面板打开即自动加载数据。

### 方式 B：Bearer Token 鉴权

通过 `cf` CLI 写入 Secret（推荐优先使用 `cf` CLI）：

```bash
cd workers/telemetry
cf workers secrets update TELEMETRY_ADMIN_TOKEN --script-name jxuc-dau-worker --type secret_text --text "<你的随机管理员密钥>"
```

打开 `/dashboard` 后若未通过 Access 鉴权，界面会弹出 Bearer Token 输入框，仅保存在当前浏览器标签页的 `sessionStorage` 中，关闭标签页即清除。

## 部署与本地验证

```bash
cd workers/telemetry
npm run check
npm test

# 初始化 D1 表结构（首次部署，按 schema.sql 执行建表 SQL）
cf d1 query cac0a098-1040-4ac9-b0d8-6c83df3c7675 --sql "CREATE TABLE IF NOT EXISTS dau_daily (...)"

# 部署 Worker（使用 cf CLI）
cf deploy
```
