# CampusHub 匿名遥测 Worker 与管理面板 (`workers/telemetry`)

本 Worker 为 CampusHub 提供隐私友好的匿名日活（DAU）收集与管理后台，部署于 Cloudflare Workers + D1，无外部后端服务。

## 接口与访问地址

- **在线面板地址**：`https://telemetry.fhfanshu.xyz/dashboard`
- **健康检查**：`GET /health`
- **匿名 DAU 上报**：`POST /api/v1/dau`（需请求头 `X-App-Client: jxu-campushub`）
- **汇总数据接口**：`GET /api/v1/dau/summary?days=30` 或 `?from=YYYY-MM-DD&to=YYYY-MM-DD`
- **CSV 导出接口**：`GET /api/v1/dau/export.csv?days=30` 或 `?from=YYYY-MM-DD&to=YYYY-MM-DD`

## 隐私边界与原子性

1. **匿名边界**：客户端按日生成随机令牌，服务端仅存储 `SHA-256("${day}:${dailyToken}")` 用于当日去重，并在 14 天后清理 `dau_seen` 明细；不存储明文 IP、User-Agent、学号或硬件标识。
2. **原子去重与防刷计数**：`POST /api/v1/dau` 使用单次 `DB.batch([...])` 事务执行「IP 窗口桶自增 → 读取窗口计数与当日 DAU → 条件满足时 `INSERT OR IGNORE INTO dau_seen` → `changes() > 0` 时自增 `dau_daily`」，确保限流、去重与日活增量严格一致、不会半途漏计或超限写入。
3. **限流表隐私**：`dau_rate_bucket` 只保存 `SHA-256("dau-rate:v1:${salt}:${day}:${ip}")`（按日轮换盐）、窗口起始毫秒与计数，不保存明文 IP，超过 48 小时的桶自动清理；只信任 Cloudflare 边缘写入的 `CF-Connecting-IP`，忽略客户端可伪造的 `X-Forwarded-For`。

## DAU 上报防刷与限流（Issue #81）

上报接口对现有客户端协议保持完全兼容（仍只需 `X-App-Client: jxu-campushub` 与原 JSON 字段），不强制新密钥头，因此**不会让已发布版本客户端失效**。在此之上增加三层保护：

| 环境变量 | 默认值 | 说明 |
|---|---|---|
| `DAU_RATE_MAX_PER_WINDOW` | `120` | 单个来源 IP 每 10 分钟固定窗口最多允许的请求次数（超限返回 `429` 与 `Retry-After`，窗口内正常重复 token 也去重） |
| `DAU_MAX_DAILY_INSERTS` | `100000` | 单个自然日（UTC+8）允许新增的去重活跃 token 总数上限（防分布式/换 IP 刷量，超出返回 `429`，次日恢复；远低于全校真实活跃量级风险时可下调） |
| `TELEMETRY_RATE_SALT` | `jxu-campushub`（内置前缀） | 可选 Secret：用于 IP 哈希加盐，防止彩虹表反推小规模校园出口 IP；可随时轮换，只影响限流桶键 |

限流存储不可用（如 D1 建表/写入失败）时接口 **fail-closed**（返回 `503` 或事务回滚），不会在限流失效时继续敞开写入。

管理端 `/api/v1/dau/summary` 与 `/api/v1/dau/export.csv` 仍沿用原 `TELEMETRY_ADMIN_TOKEN` Bearer Token / Cloudflare Access JWT 鉴权，不受本次修改影响。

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

# 初始化 D1 表结构（首次部署执行 schema.sql；Worker 冷启动也会自动 CREATE IF NOT EXISTS 限流表）
cf d1 query cac0a098-1040-4ac9-b0d8-6c83df3c7675 --file schema.sql

# 部署 Worker（使用 cf CLI）
cf deploy
```
