import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/system_surface/system_settings_launcher.dart';
import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../../shared/widgets/app_app_bar.dart';
import 'second_classroom_model.dart';
import 'second_classroom_rapid_service.dart';
import 'second_classroom_subscription_service.dart';

class SecondClassroomRapidPage extends StatefulWidget {
  const SecondClassroomRapidPage({super.key, this.service});
  final SecondClassroomRapidService? service;
  @override
  State<SecondClassroomRapidPage> createState() =>
      _SecondClassroomRapidPageState();
}

class _SecondClassroomRapidPageState extends State<SecondClassroomRapidPage>
    with WidgetsBindingObserver {
  late final _service = widget.service ?? SecondClassroomRapidService.instance;
  SystemBackgroundStatus _status = SystemBackgroundStatus.unknown;
  List<SecondClassroomActivity>? _candidates;
  int _ruleCount = 0;
  bool _autoEnroll = false;
  bool _loadingPreview = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_readPermissions());
  }

  Future<void> _readPermissions() async {
    final status = await SystemSettingsLauncher.instance.getStatus();
    if (mounted) setState(() => _status = status);
  }

  Future<void> _refresh() async {
    await _readPermissions();
    final subscriptions = SecondClassroomSubscriptionService.instance;
    final rules = await subscriptions.loadRuleSubscriptions();
    final autoEnroll = await subscriptions.isAutoEnrollEnabled();
    if (!mounted) return;
    setState(() {
      _ruleCount = rules.length;
      _autoEnroll = autoEnroll;
    });
    // The running loop owns the authenticated session and all network requests.
    if (_service.running || _service.starting) {
      setState(() => _loadingPreview = false);
      return;
    }
    setState(() => _loadingPreview = true);
    try {
      final candidates = await _service.loadCandidates();
      if (mounted) {
        setState(() {
          _candidates = candidates;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = '活动预览暂不可用；开启后会自动重试');
    } finally {
      if (mounted) setState(() => _loadingPreview = false);
    }
  }

  Future<void> _authorize() async {
    await _readPermissions();
    if (!mounted) return;
    final target = _status.notificationsEnabled != true
        ? SystemSettingsTarget.notifications
        : SystemSettingsTarget.batteryOptimization;
    final result = await SystemSettingsLauncher.instance.open(target);
    if (mounted && result == SystemSettingsOpenResult.unavailable) {
      setState(() => _error = '无法打开设置，请在系统应用设置中开启通知与电池优化豁免');
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _service,
    builder: (context, _) {
      final candidates = _service.running
          ? _service.candidates
          : _candidates ?? _service.candidates;
      final granted =
          _status.notificationsEnabled == true &&
          _status.ignoringBatteryOptimizations == true;
      return Scaffold(
        appBar: const AppAppBar(title: Text('持续后台报名')),
        body: ListView(
          padding: const EdgeInsets.all(AppSpacing.listGutter),
          children: [
            Text('预热后持续守候，开放后自动尝试报名', style: context.appText.title),
            const SizedBox(height: 8),
            const Text(
              '开启后持续监测所有命中关键词的预热和招募活动，约每 25 秒检查一轮，没有运行时长上限。'
              '不依赖预热结束时间，是否允许报名由学校服务器判断。目标是在正常联网时约一分钟内发现并尝试报名，实际速度受接口和手机后台限制影响。',
            ),
            const SizedBox(height: 16),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('通知权限（必需）'),
              subtitle: Text(
                _status.notificationsEnabled == true ? '已开启' : '未开启或状态未知',
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('不受电池优化限制（必需）'),
              subtitle: Text(
                _status.ignoringBatteryOptimizations == true
                    ? '已允许'
                    : '请在系统列表中选择本应用并允许',
              ),
            ),
            if (!granted)
              FilledButton(
                onPressed: _service.running || _service.starting
                    ? null
                    : _authorize,
                child: const Text('授权后台运行'),
              ),
            TextButton(
              onPressed: () => SystemSettingsLauncher.instance.open(
                SystemSettingsTarget.autostart,
              ),
              child: const Text('查看手机后台与自启动设置（可选）'),
            ),
            const Text('运行期间仅保留一条静默常驻通知，可随时关闭监测。无需精确闹钟、无障碍、悬浮窗或 Root 权限。'),
            const SizedBox(height: 16),
            Text('已配置 $_ruleCount 条关键词规则；自动报名${_autoEnroll ? '已开启' : '未开启'}'),
            if (!_autoEnroll || _ruleCount == 0)
              const Text('请先返回订阅管理，添加关键词并开启“命中后直接自动报名”。'),
            const SizedBox(height: 8),
            const Text('当前命中活动'),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (_loadingPreview && candidates == null && _error == null)
              const Center(child: CircularProgressIndicator())
            else if (candidates == null && _error == null)
              Text(_service.running ? '正在监测，命中活动将在检查后显示。' : '点击刷新可查看当前命中活动。')
            else if (candidates?.isEmpty ?? false)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('暂无命中活动。开启后会持续发现新发布的匹配活动，无需逐个选择。'),
              ),
            for (final activity in candidates ?? <SecondClassroomActivity>[])
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(activity.title),
              ),
            TextButton(
              onPressed: _service.running || _service.starting
                  ? null
                  : _refresh,
              child: const Text('刷新活动和授权状态'),
            ),
            const SizedBox(height: 12),
            Text(_service.message),
            if (_service.lastOutcome != null) Text(_service.lastOutcome!),
            const SizedBox(height: 12),
            if (_service.running)
              FilledButton(
                onPressed: () => _service.stop(),
                child: const Text('关闭后台监测'),
              )
            else
              FilledButton(
                onPressed:
                    granted &&
                        _autoEnroll &&
                        _ruleCount > 0 &&
                        !_service.starting
                    ? _service.start
                    : null,
                child: Text(_service.starting ? '正在准备…' : '开启持续后台报名'),
              ),
            const SizedBox(height: 8),
            const Text(
              '报名成功后继续关注其他命中活动；需要填表的活动请手动处理。网络中断或限流后会自动退避重试，'
              '不反复弹出提醒。已发送但结果不明的请求只核验，不重复提交，请在活动详情确认。'
              '切换账号、关闭自动报名或撤销后台授权会停止监测。系统强行停止、回收进程或重启后需重新开启；'
              '停止不能撤回已送达学校的请求。持续联网会增加耗电和流量。',
            ),
          ],
        ),
      );
    },
  );
}
