# Repository Structure & Key Dependencies

> 本文自仓库根目录 AGENTS.md 拆分（渐进式加载，2026-08-29）。同步约束见 AGENTS.md 的「AGENTS.md 维护约束」。

## Key Dependencies
- `go_router ^18.0.0` — 路由
- `dio ^5.7.0` + `cookie_jar` + `dio_cookie_manager` — 网络 & Cookie 持久化
- `flutter_secure_storage ^9.2.2` — 凭证存储
- `pointycastle ^3.9.1` — 加密（RSA/AES/MD5 等逆向工程算法）
- `flutter_inappwebview ^6.1.5` — 内嵌 WebView
- `html ^0.15.6` — HTML 解析
- `shared_preferences ^2.3.0` — 轻量 KV 存储
- `connectivity_plus ^6.0.0` — 网络状态检测
- `path_provider ^2.1.0` — 文件路径
- `file_picker ^10.1.9` — 文件选择
- `share_plus 12.0.2` — 系统分享（「导出给 AI」；精确版本，仅用户点「分享」时调用，用户取消不算成功）
- `qr_flutter ^4.1.0` — QR 码生成
- `mobile_scanner ^6.0.5` — 原生扫码
- `charset ^2.0.1` — 编码处理
- `flutter_local_notifications ^18.0.1` — 本地通知
- `workmanager ^0.9.0` — 后台任务调度
- `image_picker ^1.1.2` — 图片选择
- `material_color_utilities ^0.13.0` — 背景图 Celebi 量化取色（替代已停更的 palette_generator）
- `url_launcher ^6.3.1` — 外部链接启动
- `package_info_plus ^8.0.0` — 应用信息
- `campus_captcha_ocr`（本地 path 依赖 `packages/campus_captcha_ocr`，仅 Android）— 本地（离线）验证码 OCR 桥，bundled ddddocr `common_old_alnum.ort` + 自编精简 ONNX Runtime `1.30.0`（本地 Maven 仓库 `android/maven-repo/` 里的 AAR，非 Maven Central 的 `onnxruntime-android`；重编与评估脚本在 `tools/ocr_slim/`），许可见 `packages/campus_captcha_ocr/THIRD_PARTY_NOTICES.md`，见 `@docs/agents/platform-channels.md`

> 依赖说明：Firebase 推送已退役，`pubspec.yaml` 无任何 firebase 依赖、仓库无 `PushService`，不要重新引入。功能侧叙述见 `@docs/agents/features.md`。

## Repository Structure
```text
lib/
  main.dart
  app/
    app.dart
    app_bootstrap_controller.dart
    app_route_observer.dart
    app_shell_page.dart
    background_task_dispatcher.dart
    calendar_event_projector.dart
    calendar_sync_coordinator.dart
    routes.dart
    ai_export_sources.dart       # 「导出给 AI」各模块的本地读取 / 联网获取 + 白名单映射（组合层）
    theme.dart
  core/
    academic/                    # 教务纯模型与共用请求（自 features/exam、schedule 下沉）
      academic_exceptions.dart
      effective_week_courses.dart  # buildEffectiveWeekCourses 纯函数
      exam_model.dart
      schedule_cache_snapshot.dart
      schedule_change_rule.dart
      schedule_constants.dart
      schedule_date_override.dart # 特定日期课程编辑（不可变 override 值对象）
      schedule_model.dart
      schedule_slot_times.dart
      zhengfang_query_post.dart    # 成绩/考试共用的正方 query POST
    actions/
      pending_action_inbox.dart    # 深链/快捷方式冷启动动作挂起至导航就绪
    async/
      debouncer.dart
      run_isolated.dart
      serial_queue.dart
    cache/
      cache_policy.dart
      cached_resource.dart
      json_cache_store.dart
      private_owner_cache.dart     # 成绩/考试共用私有缓存核心（owner + epoch + TTL）
    calendar/
      calendar_event_ledger_store.dart
      calendar_sync_channel.dart
      calendar_sync_control.dart
      calendar_sync_models.dart
    captcha/
      captcha_recognizer.dart
    auth/
      academic_auth_guard.dart
      auth_failure.dart
      auth_file_lock.dart
      auth_operation_coordinator.dart
      auth_recovery_state_store.dart
      captcha_challenge.dart
      cas_auth_broker.dart
      connect_mode_resolver.dart
      credential_store.dart
      protected_web_entry_preparer.dart
      unified_auth.dart
      unified_auth_challenge.dart
      zhengfang_auth.dart
      zhengfang_auth_direct.dart
      zhengfang_auth_webvpn.dart
    config/
      app_config.dart
      feature_entry_catalog.dart
      service_hub_usage_store.dart
    crypto/
      auth_crypto.dart
    epay100/
      epay100_gateway.dart
      epay100_gateway_scripts.dart
    logging/
      app_logger.dart
    network/
      cancel_token_x.dart          # CancelToken?.throwIfCancelled()
      cookie_interceptor.dart
      dio_client.dart
      network_settings.dart
      proxy_fallback.dart
      proxy_mode.dart
      webview_direct_route.dart    # WebView 直连覆盖（ProxyController，引用计数租约；startGlobal 随 ignoreSystemProxy 全局常驻，教务 H5 页另持租约）
    notice/
      jwc_html_fetch.dart          # 三个教务处服务共用的 getResource 抓取（三态结果）
      notice_model.dart
      notice_fetch_service.dart
      notice_sync_service.dart
      notice_sync_store.dart
      notice_detail.dart           # 教务处公告详情纯解析（博达 VSB 模板）
      notice_detail_service.dart   # 详情抓取（getResource，不落盘）
      notice_search_service.dart   # 教务处站内全文检索（sousuo.jsp，不缓存）
    semester/
      china_public_holidays.dart   # 法定节假日静态表（逐年维护，表外年份返回 null）
      term_repository.dart         # 四态当前学期唯一权威仓库（吸收旧 CurrentTermResolver）
      schedule_term_context.dart
      semester_calendar.dart
    platform/
      safe_invoke.dart             # MethodChannel 调用的统一降级封装
    shortcut/
      app_shortcut_service.dart
    storage/
      app_preferences_store.dart
      atomic_json_file.dart        # 临时文件 + rename 原子写 JSON
    notification/
      app_notification_service.dart
      background_task_service.dart
    profile/
      user_profile_controller.dart
    theme/
      app_colors.dart
      app_design_tokens.dart
      app_preferences_controller.dart
      app_theme_builder.dart
      app_theme_controller.dart
      app_theme_palette.dart
      app_typography.dart        # 内容层字号角色 ThemeExtension（context.appText：label / rowTitle / readout 76 …）
      glass_style_controller.dart
      page_transition_activity.dart   # 全局「页面转场进行中」计数信号（带看门狗）：Shader 暂停 / 首页刷新让路
      personalization_controller.dart
      surface_material.dart           # MaterialRecipe 亚克力 / 实色配方（blurSigma / surfaceOpacity / saturation 常量）
      text_scale_controller.dart
      widgets/
        app_wallpaper_backdrop.dart
        home_ambient_background.dart
        home_background_layer.dart
        home_fluid_background.dart   # 流体 Shader 壁纸（低分辨率渲染，帧率可调，全实例共用静态时钟）
    util/
      json_coerce.dart
    update/
      update_checker.dart
      update_model.dart
      update_service.dart
      update_source.dart
    wechat/
      wechat_launcher.dart
  features/
    ai_export/                     # 「导出给 AI」（只依赖 core/shared，取数来源由 lib/app/ai_export_sources.dart 注入；详见文末专节）
    campus_card/
      campus_card_page.dart
      campus_card_payment_page.dart
      campus_card_fallback_payment_page.dart
      campus_card_service.dart
      ecard_service.dart
      epay_payment_code_service.dart
    changxing_jiada/
      changxing_jiada_service.dart        # ChangxingJiadaService 门面（公开 API 不变）+ 业务接口（申请/地区/附件上传/各表单提交）
      changxing_api_client.dart           # API 请求管线：选路缓存、token 头重定向白名单、响应分类、身份/绑定复核
      changxing_cas_login.dart            # CAS SSO 登录：选路、取 tokenId、换 JWT、登录总预算/取消
      changxing_sso_urls.dart             # SSO 重定向 URL 规范化与统一认证登录页判定
      changxing_submit_requests.dart      # 请假/离校/返校/超时提交体构造与时间格式化
      (异常类型与 ChangxingSubmitRequest 已迁至 lib/core/changxing/changxing_exceptions.dart)
    dorm_electricity/
      dorm_electricity_background.dart
    exam/
    grades/
      grades_page.dart              # 成绩页：顶部分段「课程成绩 / 学业进度」（GradesPageView），两分段首次可见才加载
      progress/                     # 学业进度（原 academic_progress，正方 xsxyqk，原生）：模型 / 首页 HTML+脚本解析 / 服务 / 嵌入视图 academic_progress_view.dart（主修 GPA 读数 + 培养方案 Graph）/ 学分树画布 requirement_tree_canvas.dart
    home/
      home_page.dart
      home_presentation_resolver.dart
      home_zone_controller.dart
      function_zone/
        function_zone_section.dart   # 搜索框 +「常用」+ 固定分类磁贴
      models/
        home_snapshot.dart
        home_presentation.dart
      widgets/
        home_asset_strip.dart
        home_campus_notice_section.dart
        home_event_banner.dart
        home_primary_status_hero.dart
        home_today_section.dart
    library/
    my/
    notice/
      notice_background.dart
      notice_detail_page.dart      # 教务处公告原生阅读页（/notice-detail）
    notification_center/
      notification_center_page.dart
      campus_notice_site_search.dart  # 搜索态「教务处全站」分区（防抖 + 翻页）
    schedule/
      schedule_page.dart
      schedule_service.dart
      schedule_week_view_model.dart
      controllers/
        schedule_page_controller.dart
      widgets/
        schedule_change_sheet.dart
        schedule_course_cell.dart
        schedule_day_headers.dart
        schedule_grid.dart
        schedule_info_banner.dart
        schedule_slot_column.dart
    second_classroom/
      second_classroom_background.dart
    service_hall/
    service_hub/
    shuati/
      shuati_asset_service.dart
      shuati_webview_page.dart
    settings/
      settings_page.dart
      personalization_page.dart
      theme_settings_page.dart
      widgets/
        appearance_preview.dart            # 预览（scene: 主页 / 功能 / 我的）
        personalization_background_section.dart  # 壁纸
        personalization_effects_section.dart     # 效果（流体 Shader）
        personalization_home_section.dart        # 首页内容
        shader_tuning_controls.dart
    sjjx_notice/
  shared/
    widgets/
      app_app_bar.dart
      app_banner.dart            # 页内细横幅（neutral / error，可带动作按钮）
      app_card.dart
      app_dropdown.dart
      app_empty_view.dart
      app_error_view.dart
      app_filter_chips.dart      # 一行横向单选 chip 筛选条（AppFilterChips<T>；`.multi` 为多选，由调用方决定切换逻辑）
      app_feedback.dart          # 统一轻提示 / 确认框 / 底部弹层入口（AppFeedback.toast / confirm / sheet，走亚克力弹层）
      app_icon_badge.dart
      app_list_tile.dart         # C2 列表页单列行（标题 / 元信息 / 明细 / 右侧值，平色底不模糊）
      app_search_field.dart
      app_state_view_transition.dart
      app_status_tag.dart        # 状态标签（neutral / positive / attention / danger → ColorScheme container）
      app_surface_style.dart
      app_tile_surface.dart
      auth_required_view.dart
      copy_text_feedback.dart
      detail_readout.dart        # 单值详情页骨架：DetailReadout / DetailLevelBar / DetailActionGrid
      external_url_launcher.dart
      frost_grain.dart           # 磨砂颗粒：预生成 512×512 稀疏闪点贴图（assets/textures/frost_grain_peaks.png），经 DecorationImage 平铺（磁贴 / 顶栏 / GlassContainer）
      glass_container.dart
      glass_dialog_route.dart
      glass_nav_bar.dart
      login_shell.dart
      login_parts.dart           # 登录组件共用：RememberAccountTile / CaptchaRow
      login_widget.dart
      network_error_toast.dart
      plain_list.dart
      qr_scanner_page.dart
      refresh_status_line.dart   # 「HH:mm 更新 · 正在刷新」状态行（可带 prefix）
      skeleton_box.dart          # 静态骨架占位
      system_downloader.dart
      unified_auth_login_widget.dart
      unified_auth_protected_webview_page.dart
      update_dialog.dart
      webview_page.dart
      webview_page_build.dart
      webview_page_helpers.dart
      academic_web_entry_page.dart
```

打包字体（`pubspec.yaml` 的 `fonts:`）：

```text
assets/fonts/inter/
  Inter-{Regular,Medium,SemiBold,Bold}.ttf   # Inter 4.1 拉丁 + 数字子集，400–700，中文回退系统字体
  LICENSE.txt                                # SIL OFL 1.1，作为 asset 随包分发
  README.md                                  # 来源、子集范围与重新生成命令
```

本地 Flutter 插件（`pubspec.yaml` path 依赖，仅 Android）：

```text
packages/
  campus_captcha_ocr/
    lib/campus_captcha_ocr.dart
    THIRD_PARTY_NOTICES.md
    android/build.gradle
    android/src/main/kotlin/edu/zjxu/campus_captcha_ocr/CampusCaptchaOcrPlugin.kt
    android/maven-repo/edu/zjxu/campus_captcha_ocr/onnxruntime-android-minimal/1.30.0/   # 自编精简 ORT AAR + POM（tools/ocr_slim/build_ort_minimal_aar.sh）
    android/src/main/assets/captcha_ocr/          # common_old_alnum.ort + charset_alnum.txt + 许可文本
tools/ocr_slim/                                   # OCR 瘦身：模型派生 / 离线评估 / 精简 ORT 编译脚本（README 为准）
```

插件属独立 package：单独跑 `dart analyze`（在 `packages/campus_captcha_ocr` 内）与 Gradle 检查；`android/build.gradle` 的 AGP/Kotlin classpath 与根工程 lockstep，minSdk 与 App 同为 `24`。

## Feature 文件命名约定
- Page: `<module_name>_page.dart`
- Service: `<module_name>_service.dart`
- Model: `<module_name>_model.dart`

## `lib/features/ai_export/`（「导出给 AI」）

只依赖 `core/` 与 `shared/`：`export_model.dart`（七个模块的白名单记录 + 预设 + 状态）、`export_background.dart`（给 AI 的背景说明）、`export_builder.dart` / `export_markdown.dart`（Markdown 纯函数序列化；导出只有 Markdown 一种格式）、`export_controller.dart`（取数契约 `ExportModuleSource`、槽位状态机、账号切换清空）、`export_output.dart`（保存 / 系统分享可注入点）、`ai_export_page.dart`（页面）。取数来源由组合层 `lib/app/ai_export_sources.dart` 注入，路由 `ai-export` 在 `lib/app/routes.dart`。详见 `@docs/agents/features.md` §8a.1。

后台组件本地插件 `campus_widget_store`（path: `packages/campus_widget_store`）：FlutterPlugin 自动注册、无 Activity，仅快照落盘与显式广播。组合入口 `lib/app/campus_widget_background.dart`，契约 `docs/desktop-widget-v2.md` §5。
