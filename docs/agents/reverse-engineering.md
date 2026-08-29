# MCP Tools Priority (Reverse Engineering Focus)

> 本文自仓库根目录 AGENTS.md 拆分（渐进式加载，2026-08-29）。同步约束见 AGENTS.md 的「AGENTS.md 维护约束」。

本项目核心挑战是**逆向学校教务系统 API**，因此 MCP 工具使用优先级如下：

| 优先级 | MCP 工具 | 用途 |
|-------|---------|------|
| **P0** | **Chrome DevTools MCP** | 抓包分析教务系统 HTTP/HTTPS 请求、逆向 JS 加密、分析 Cookie/Session 机制 |
| P1 | Flutter DevTools | Flutter UI 调试、应用内网络监控 |

### 逆向工程工作流

1. **需求分析**：确定需要逆向的教务功能（如课表查询、成绩查询）
2. **Chrome DevTools 抓包**：
   - 在浏览器中打开教务系统
   - 使用 Chrome DevTools MCP 捕获关键操作的网络请求
   - 分析请求 URL、Headers、Payload、Response 结构
   - 如有加密/签名，定位前端 JS 代码并逆向算法
   - 涉及教务系统页面结构、登录态判断、Cookie/Session 行为时，优先直接用 Chrome DevTools MCP 抓真实页面和网络数据，不要用 `webfetch`、网页摘要或搜索结果替代，除非用户明确允许
3. **API 封装**：在 `lib/core/network/` 或对应 feature 的 service 中实现
4. **UI 开发**：在 `lib/features/<module>/` 中实现页面

### 关键注意点

- 教务系统通常有反爬机制，需控制请求频率
- 注意处理登录态（Cookie/JWT）的获取和刷新
- 验证码识别可能需要额外处理
- 部分接口需要特定 Headers（如 `Referer`, `X-Requested-With`）

## 相关文档

- 网络与认证安全约束：`@docs/agents/networking-auth-security.md`
