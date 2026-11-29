# 私有缓存生命周期

对应 Issue #16。Draft 设计与迁移检查清单，尚未完成全部实现。

## 决策
当前 PrivateOwnerCache 与 PrivateCacheEnvelope 同时以 owner 和 durable epoch 判定缓存有效性。缓存归属应由稳定的已验证账号、资源类型及必要的学期决定；epoch 只用于请求提交资格及来源追踪。已经合法提交的同账号记录允许在后续已验证会话中恢复，保留原 updatedAt 与 TTL。

## 迁移
- 首先审计 grades/exam 共用内核的旧 epoch 拒绝测试；区分已完成缓存与旧请求迟到写入两种情形。
- 兼容现有 v2 envelope；保留 epoch 字段用于诊断，不自动采纳缺失 owner 的旧格式。恢复前后仍需验证当前身份，并保证跨账号与无身份读取被拒绝。
- 恢复旧会话缓存不等于重新授权网络请求。withCurrentSession 及请求 generation 的提交条件不变；切号/显式登出及时隐藏数据。
- 评估校园卡敏感余额是否需要独立政策。先不改校园卡契约。

## 验证
同账号重登恢复原 TTL；A 切换 B 不展示 A；请求跨 epoch 返回不能持久化；forceRefresh、缓存坏记录和旧格式均保持正确。
