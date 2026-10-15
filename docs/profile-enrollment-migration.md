# 设置页手动年级移除与「仅自动识别」迁移

> 状态：随 DeepSeek Issue #50 落地（Draft PR，待人工审查）。
> 适用范围：仅通知相关性排序使用的「入学年级」，不涉及学籍、登录身份、
> 成绩 / 课表 / 考试 / 当前学期。

## 背景

设置页「学期」分组曾提供一行「年级」下拉：哨兵「自动」+ 2016 级至今的
手动年份。对普通学生显得多余，容易被误解为影响学籍或课表。本次改动移除
该手动入口，仅保留从已登录学号自动识别入学年级，供教务处通知相关性排序
使用。

## 变更后的行为

### 生效规则

- `UserProfileController.effectiveEnrollmentYear` 现在**只**等于
  `autoEnrollmentYear`（`autoEnrollmentYear.value`）。
- 不再存在任何可编辑 / 可持久化的手动覆盖；旧的
  `manualEnrollmentYear` / `setManualEnrollmentYear` 公开 API 已删除。
- 自动识别仍由 `NoticeRelevance.inferEnrollmentYearFromId` 完成：取账号 /
  学号开头的 `20XX`（2000–2035 视为合理），非 `20XX` 前缀返回 `null`。

### 升级迁移

- 历史持久化 key `profile_enrollment_year` 在 `UserProfileController.init()`
  时被**安全清理**（仅删除这一个 key，`remove`，不 `clearAll`、不动其他
  偏好）。
- 清理发生在任何生效结果计算之前，因此升级后旧手动值**绝不会**暗中覆盖
  自动识别。
- 未安装该 key 时无副作用。

### 身份来源与刷新时机

- **认证变更（登录 / 换号 / 登出）**：`init()` 挂载到既有认证变更通知
  （`UnifiedAuthService` / `ZhengfangAuth` 的 `ChangeNotifier`）。通知回调
  **同步读内存权威身份** `UnifiedAuthService.verifiedAccount`（优先）/
  `ZhengfangAuth.verifiedStudentId`，不读保存的用户名 / 旧持久 envelope。
  真实登录与登出都会在 `notifyListeners` 之前同步更新内存会话，因此通知
  回调拿到的就是当前身份；登出后 `effectiveEnrollmentYear` 立即变为
  `null`，不会把按设计保留的已保存凭据读成旧年级。
- **冷启动**：首帧准备阶段（`AppBootstrapController._prepareForFirstFrame`）
  调用一次 `refreshAutoEnrollmentYear()`。此时内存尚无身份，函数从**激活的**
  持久 session envelope 恢复一次（`active` 才计，不读保存的用户名 / 密码）；
  读取期间若发生认证变更则以修订号（`_identityRevision`）作废本次结果，
  绝不覆盖更新的内存身份 / 登出；已有内存身份时不读盘、直接以内存为准。
- 不新增认证逻辑、不改动认证会话、不调用登出 / 撤销 / 删除凭据。

### Fail-open 语义（未知年级）

- 学号为 `null`、非 `20XX` 前缀时，年级为 `unknown`。
- `NoticeRelevance` 保持 fail-open：`isRelevant` 在 `enrollmentYear == null`
  时一律返回 `true`；`orderByRelevanceThenDate` 在未知年级时退化为纯日期
  倒序。
- 不猜测其他身份证明或学籍；年级只影响排序，不删除 / 隐藏 / 过滤通知，
  不影响拉取、推送、未读统计。

## 设置页 UI

- 移除 `_EnrollmentYearRow`（连同仅服务于它的 `AppDropdown` 选项构造、
  哨兵值与状态监听）。
- 「学期」分组保留「当前学期」「开学日」（及按需出现的「恢复默认开学日」），
  布局与几何不变。
- 无残留「年级」文案、无僵尸数据逻辑、无无用状态监听。

## 测试覆盖

- `test/core/profile/user_profile_controller_test.dart`（新增）：
  1. 遗留 `profile_enrollment_year` 在 `init()` 被清理，且生效年级来自身份
     自动识别而非旧手动值（确定性迁移）。
  2. 登录通知按内存权威身份识别（合法账号 `20230101` → 2023）。
  3. 未知 / 非法身份（`32123456`）为 unknown，fail-open。
  4. 统一认证身份优先于正方学生号（换正方号不越过统一认证）。
  5. **真实 `markLoggedOut`**（合成保留凭据）：通知后立即 unknown、持久撤销
     完成后仍 unknown，且保存的凭据仍在（profile 不清凭据）。
  6. **迟到冷启动读取**（`GatedSecureStoragePlatform` 挂起读盘）：读取期间
     真实登出，释放旧读盘后年级仍为 unknown，旧持久身份不复活。
  7. `init()` 重复调用幂等，`debugReset()` 释放监听后不再响应通知。
- `test/features/settings/settings_page_test.dart`（更新）：
  - 移除手动年级下拉的交互断言；
  - 新增：学期分组不再出现「年级」，且「当前学期」「开学日」仍在。
- `test/core/notice/notice_relevance_test.dart`：未改动（未知年级 fail-open
  已有既有用例覆盖）。

## 范围外 / 残留

- 仅修改 `lib/core/notice/notice_relevance.dart` 中
  `inferEnrollmentYearFromId` 的行内注释（原提及「用户可在『我的』手动设置」，
  改为自动识别 / fail-open 语义），无任何逻辑或测试改动。
- 未改动任何全局文档（`docs/agents/*`、`docs/design-guidelines.md`）；
  经核查这些文档当前并未描述手动年级覆盖，无需同步措辞。
- 未改动认证 / 服务 / Cookie / 缓存 / 网络 / 通知中心 / 首页。
- 仅单测 / 分析器验证，**未做真机端到端登录 / 登出验收**；不据此宣称
  设备端登录行为已验证。

