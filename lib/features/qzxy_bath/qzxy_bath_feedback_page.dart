import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/campus.dart';

import '../../core/feedback/feedback_service.dart';
import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/app_filter_chips.dart';
import '../../shared/widgets/app_tile_surface.dart';
import '../../shared/widgets/external_url_launcher.dart';
import '../../shared/widgets/glass_top_bar.dart';
import '../../shared/widgets/plain_list.dart';
import 'qzxy_bath_help_page.dart';
import 'qzxy_bath_service.dart';

enum _BathFeedbackMode { fault, opinion }

/// 洗澡模块的问题反馈页：涵盖官方故障报修表单字段与意见反馈。
///
/// 提交走本 App 已有的反馈中转（创建公开 GitHub Issue），不伪装成已提交给
/// 趣智校园运营商；页面同时给出官方客服电话，便于真正需要上门维修时联系。
class QzxyBathFeedbackPage extends StatefulWidget {
  const QzxyBathFeedbackPage({
    super.key,
    required this.service,
    this.feedbackService,
  });

  final QzxyBathService service;
  final FeedbackService? feedbackService;

  @override
  State<QzxyBathFeedbackPage> createState() => _QzxyBathFeedbackPageState();
}

class _QzxyBathFeedbackPageState extends State<QzxyBathFeedbackPage> {
  static const List<String> _faultTypes = [
    '洗澡',
    '饮水',
    '洗衣',
    '吹风',
    '充电',
    '空调',
    '绑卡机',
    '洗衣液投放器',
    '沐浴露洗发液投放器',
  ];

  late final FeedbackService _feedbackService;
  final TextEditingController _deviceController = TextEditingController();
  final TextEditingController _addressController = TextEditingController();
  final TextEditingController _faultDescController = TextEditingController();
  final TextEditingController _opinionController = TextEditingController();
  final TextEditingController _phoneController = TextEditingController();

  _BathFeedbackMode _mode = _BathFeedbackMode.fault;
  String _faultType = '洗澡';
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _feedbackService = widget.feedbackService ?? FeedbackService();
    final snapshot = widget.service.snapshot;
    final device = snapshot.device;
    if (device != null) {
      _deviceController.text = device.name;
      _addressController.text = device.info?.locationText ?? device.name;
    }
  }

  @override
  void dispose() {
    _deviceController.dispose();
    _addressController.dispose();
    _faultDescController.dispose();
    _opinionController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  void _fillAccountPhone() {
    final phone = widget.service.snapshot.session?.telephone.trim() ?? '';
    if (phone.isEmpty) {
      _toast('当前账号未记录手机号，请手动输入');
      return;
    }
    setState(() => _phoneController.text = phone);
  }

  Widget _buildPhoneInput(AppTypography text) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text('联系电话（可选，将公开显示）', style: text.rowTitleStrong)),
            TextButton(
              key: const Key('bath-fill-account-phone'),
              onPressed: _submitting ? null : _fillAccountPhone,
              child: const Text('填入账号手机号'),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        TextField(
          controller: _phoneController,
          enabled: !_submitting,
          keyboardType: TextInputType.phone,
          maxLength: 11,
          decoration: const InputDecoration(
            hintText: '自愿填写 11 位手机号，将出现在公开 Issue 中',
            prefixIcon: Icon(Icons.phone_android_outlined),
            counterText: '',
          ),
        ),
      ],
    );
  }

  void _toast(String message) {
    if (!mounted) return;
    AppFeedback.toast(context, message);
  }

  String _short(String value, [int max = 24]) {
    final normalized = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.length <= max) return normalized;
    return '${normalized.substring(0, max)}…';
  }

  Future<void> _callOfficialService() async {
    final ok = await launchExternalUriFromWebView(
      Uri(scheme: 'tel', path: QzxyBathHelpPage.officialServicePhone),
      logPrefix: '洗澡官方客服',
    );
    if (!ok) {
      _toast('无法调起拨号，请手动拨打 ${QzxyBathHelpPage.officialServicePhone}');
    }
  }

  Future<void> _copyOfficialService() async {
    try {
      await Clipboard.setData(
        const ClipboardData(text: QzxyBathHelpPage.officialServicePhone),
      );
      _toast('已复制官方客服电话');
    } on PlatformException {
      _toast('复制失败，请重试');
    }
  }

  bool _validatePhone(String phone, {required bool required}) {
    final value = phone.trim();
    if (value.isEmpty) {
      if (required) {
        _toast('请填写联系电话');
        return false;
      }
      return true;
    }
    if (!RegExp(r'^\d{11}$').hasMatch(value)) {
      _toast('请填写 11 位联系电话');
      return false;
    }
    return true;
  }

  Future<FeedbackSubmission?> _buildSubmission() async {
    if (_mode == _BathFeedbackMode.fault) {
      final device = _deviceController.text.trim();
      final address = _addressController.text.trim();
      final description = _faultDescController.text.trim();
      final phone = _phoneController.text.trim();
      if (device.isEmpty || address.isEmpty) {
        _toast('请填写故障设备和设备地址');
        return null;
      }
      if (description.length < 5) {
        _toast('请填写至少 5 个字的故障描述');
        return null;
      }
      if (!_validatePhone(phone, required: false)) return null;
      final env = await _feedbackService.collectEnvironment();
      return FeedbackSubmission(
        type: FeedbackType.bug,
        title: '[洗澡故障报修] $_faultType / ${_short(device)}',
        description: [
          '来源：洗澡（趣智校园）',
          '反馈类型：故障报修',
          '故障设备：$device',
          '设备地址：$address',
          '故障类型：$_faultType',
          '故障描述：$description',
          if (phone.isNotEmpty) '联系电话：$phone',
        ].join('\n'),
        campus: FeedbackCampus.unspecified,
        contact: phone,
        environment: env,
      );
    }

    final description = _opinionController.text.trim();
    final phone = _phoneController.text.trim();
    if (description.length < 5) {
      _toast('请填写至少 5 个字的意见内容');
      return null;
    }
    if (description.length > 500) {
      _toast('意见内容请控制在 500 字以内');
      return null;
    }
    if (!_validatePhone(phone, required: false)) return null;
    final env = await _feedbackService.collectEnvironment();
    return FeedbackSubmission(
      type: FeedbackType.feature,
      title: '[洗澡意见反馈] ${_short(description)}',
      description: [
        '来源：洗澡（趣智校园）',
        '反馈类型：意见反馈',
        '意见内容：$description',
        if (phone.isNotEmpty) '联系电话：$phone',
      ].join('\n'),
      campus: FeedbackCampus.unspecified,
      contact: phone,
      environment: env,
    );
  }

  Future<void> _copyIssueUrl(String url) async {
    try {
      await Clipboard.setData(ClipboardData(text: url));
      _toast('已复制 Issue 链接');
    } on PlatformException {
      _toast('复制失败，请重试');
    }
  }

  Future<void> _submit() async {
    if (_submitting) return;
    FocusScope.of(context).unfocus();
    setState(() => _submitting = true);
    FeedbackSubmission? submission;
    try {
      submission = await _buildSubmission();
    } catch (_) {
      _toast('无法收集运行环境信息，请重试');
    }
    if (!mounted) return;
    if (submission == null) {
      setState(() => _submitting = false);
      return;
    }
    final confirmed = await AppFeedback.confirm(
      context,
      title: '确认提交反馈',
      message:
          '内容将发布到 CampusHub 公开 GitHub Issue，供开发者跟进（不会直接提交给运营商），请勿填写密码等敏感信息。'
          '${submission.description.contains('联系电话：') ? '\n\n注意：你填写的联系电话也会一并公开。' : ''}'
          '\n\n如需官方运营商上门维修，请同时拨打官方客服 ${QzxyBathHelpPage.officialServicePhone}，或前往趣智校园小程序提交故障报修。',
      confirmLabel: '确认提交',
    );
    if (!mounted || !confirmed) {
      if (mounted) setState(() => _submitting = false);
      return;
    }
    FeedbackSubmitResult? result;
    try {
      result = await _feedbackService.submit(submission);
    } on FeedbackSubmitException catch (error) {
      _toast(error.message);
    } catch (_) {
      _toast('无法确认提交结果，请先查看 GitHub 反馈列表，避免重复提交');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
    if (!mounted || result == null) return;
    if (_mode == _BathFeedbackMode.fault) {
      _faultDescController.clear();
    } else {
      _opinionController.clear();
    }
    final created = result;
    final openIssue = await showCampusBottomSheet<bool>(
      context,
      useRootNavigator: true,
      constraints: const BoxConstraints(maxWidth: AppLayout.contentMaxWidth),
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('提交成功', style: sheetContext.appText.section),
          const SizedBox(height: AppSpacing.md),
          SelectableText(
            '已创建反馈 #${created.issueNumber}，感谢你的帮助！\n${created.issueUrl}',
          ),
          const SizedBox(height: AppSpacing.md),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              CampusButton(
                variant: CampusButtonVariant.ghost,
                onPressed: () async {
                  await _copyIssueUrl(created.issueUrl);
                },
                child: const Text('复制链接'),
              ),
              CampusButton(
                variant: CampusButtonVariant.ghost,
                onPressed: () => Navigator.of(sheetContext).pop(false),
                child: const Text('完成'),
              ),
              CampusButton(
                onPressed: () => Navigator.of(sheetContext).pop(true),
                child: const Text('查看 Issue'),
              ),
            ],
          ),
        ],
      ),
    );
    if (openIssue == true && mounted) {
      await openInExternalBrowser(created.issueUrl, logPrefix: '洗澡问题反馈');
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = context.appText;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: const GlassTopBar(title: Text('问题反馈')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.listGutter,
          AppSpacing.md,
          AppSpacing.listGutter,
          AppSpacing.xxl,
        ),
        children: [
          Text(
            '可以反馈洗澡过程中的故障或使用建议。故障报修按官方表单收集设备、故障类型和描述；需要运营商上门处理时，也可直接联系官方客服。',
            style: text.meta,
          ),
          const SizedBox(height: AppSpacing.md),
          IgnorePointer(
            ignoring: _submitting,
            child: CampusGlassSegmentedControl<_BathFeedbackMode>(
              items: const {
                _BathFeedbackMode.fault: '故障报修',
                _BathFeedbackMode.opinion: '意见反馈',
              },
              value: _mode,
              onChanged: (mode) {
                if (!_submitting) setState(() => _mode = mode);
              },
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          if (_mode == _BathFeedbackMode.fault)
            ..._buildFaultForm(text)
          else
            ..._buildOpinionForm(text),
          const SizedBox(height: AppSpacing.lg),
          CampusButton.icon(
            key: const Key('bath-feedback-submit'),
            onPressed: _submitting ? null : _submit,
            icon: _submitting
                ? CampusSpinner(
                    size: 18,
                    color: Theme.of(context).colorScheme.onPrimary,
                  )
                : const Icon(Icons.send_outlined),
            label: Text(_submitting ? '正在提交...' : '提交'),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            '提交后会创建一条公开的 CampusHub 反馈 Issue 供开发者跟进，请不要填写密码、验证码等敏感信息。',
            style: text.meta.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.lg),
          const PlainSectionHeader('官方渠道'),
          PlainListGroup(
            children: [
              PlainListRow(
                leading: Icon(Icons.support_agent_rounded, color: cs.primary),
                title: '官方客服电话',
                subtitle: QzxyBathHelpPage.officialServicePhone,
                showChevron: false,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: '拨打官方客服',
                      onPressed: _submitting
                          ? null
                          : () => unawaited(_callOfficialService()),
                      icon: const Icon(Icons.call_outlined),
                    ),
                    IconButton(
                      tooltip: '复制官方客服电话',
                      onPressed: _submitting
                          ? null
                          : () => unawaited(_copyOfficialService()),
                      icon: const Icon(Icons.copy_outlined),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _buildFaultForm(AppTypography text) {
    return [
      AppTileSurface(
        blurred: false,
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('故障设备', style: text.rowTitleStrong),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: _deviceController,
              enabled: !_submitting,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                hintText: '例如：热水-嘉兴大学-学生公寓HX6-1层-111房',
                prefixIcon: Icon(Icons.shower_outlined),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text('设备地址 *', style: text.rowTitleStrong),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: _addressController,
              enabled: !_submitting,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                hintText: '宿舍楼、楼层、房间号',
                prefixIcon: Icon(Icons.location_on_outlined),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text('故障类型 *', style: text.rowTitleStrong),
            const SizedBox(height: AppSpacing.sm),
            AppFilterChips<String>(
              options: [
                for (final type in _faultTypes)
                  AppFilterOption<String>(type, type),
              ],
              selected: _faultType,
              wrap: true,
              padding: EdgeInsets.zero,
              onSelected: _submitting
                  ? (_) {}
                  : (type) => setState(() => _faultType = type),
            ),
            const SizedBox(height: AppSpacing.md),
            Text('故障描述 *', style: text.rowTitleStrong),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: _faultDescController,
              enabled: !_submitting,
              maxLines: 4,
              maxLength: 100,
              decoration: const InputDecoration(
                hintText: '请描述设备故障现象（不超过100字）',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            _buildPhoneInput(text),
          ],
        ),
      ),
    ];
  }

  List<Widget> _buildOpinionForm(AppTypography text) {
    return [
      AppTileSurface(
        blurred: false,
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('意见内容 *', style: text.rowTitleStrong),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: _opinionController,
              enabled: !_submitting,
              maxLines: 6,
              maxLength: 500,
              decoration: const InputDecoration(
                hintText: '请描述你遇到的问题或对洗澡功能的建议（至少 5 个字）',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            _buildPhoneInput(text),
          ],
        ),
      ),
    ];
  }
}
