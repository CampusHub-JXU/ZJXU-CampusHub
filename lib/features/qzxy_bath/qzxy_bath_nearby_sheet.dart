import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_design_tokens.dart';
import '../../core/theme/app_typography.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_feedback.dart';
import '../../shared/widgets/plain_list.dart';
import 'qzxy_bath_api.dart';
import 'qzxy_bath_ble.dart';
import 'qzxy_bath_protocol.dart';
import 'qzxy_bath_service.dart';

/// 附近水表搜索弹层：扫描 KLCXKJ 前缀的低功耗蓝牙水表，确认房间后绑定。
class QzxyBathNearbySheet extends StatefulWidget {
  const QzxyBathNearbySheet({
    super.key,
    required this.service,
    this.scanDuration = const Duration(seconds: 8),
  });

  final QzxyBathService service;
  final Duration scanDuration;

  @override
  State<QzxyBathNearbySheet> createState() => _QzxyBathNearbySheetState();
}

class _QzxyBathNearbySheetState extends State<QzxyBathNearbySheet> {
  final TextEditingController _manualController = TextEditingController();
  List<QzxyBathNearbyDevice> _devices = const [];
  bool _scanning = false;
  bool _scanned = false;
  String? _error;
  String? _bindingAddress;

  @override
  void initState() {
    super.initState();
    unawaited(_scan());
  }

  @override
  void dispose() {
    _manualController.dispose();
    unawaited(widget.service.disconnectScanOnly());
    super.dispose();
  }

  Future<void> _scan() async {
    if (_scanning || _bindingAddress != null) return;
    setState(() {
      _scanning = true;
      _scanned = false;
      _error = null;
      _devices = const [];
    });
    try {
      final devices = await widget.service.scanNearby();
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _scanned = true;
      });
    } on QzxyBathBleException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _scanned = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = qzxyBathThrowableMessage(error);
        _scanned = true;
      });
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _bind(String rawAddress) async {
    if (_bindingAddress != null) return;
    final mac = normalizeQzxyBathMac(rawAddress);
    if (mac == null) {
      AppFeedback.toast(context, '请输入 12 位水表编号（字母或数字）');
      return;
    }
    setState(() => _bindingAddress = mac);
    try {
      final info = await widget.service.bindByMac(
        mac,
        confirm: (info) async =>
            mounted && await confirmBathMeter(context, info, mac),
      );
      if (!mounted || info == null) return;
      Navigator.of(context).pop(info);
    } catch (error) {
      if (!mounted) return;
      AppFeedback.toast(context, qzxyBathThrowableMessage(error));
    } finally {
      if (mounted) setState(() => _bindingAddress = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = context.appText;
    final cs = Theme.of(context).colorScheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.72;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.roomy,
            0,
            AppSpacing.roomy,
            AppSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text('搜索附近水表', style: text.rowTitleStrong)),
                  IconButton(
                    tooltip: '重新搜索',
                    onPressed: _scanning || _bindingAddress != null
                        ? null
                        : _scan,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              if (_scanning)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: AppSpacing.roomy,
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: cs.primary,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text('正在搜索附近的水表…', style: text.secondary),
                      ),
                    ],
                  ),
                )
              else if (_error != null)
                AppBanner(
                  message: _error!,
                  icon: Icons.bluetooth_disabled_outlined,
                  tone: AppBannerTone.error,
                  actionLabel: '重试',
                  onAction: _scan,
                )
              else if (_devices.isEmpty && _scanned)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                  child: Text('未找到水表，请检查蓝牙和附近设备权限', style: text.secondary),
                )
              else if (_devices.isNotEmpty)
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(bottom: AppSpacing.md),
                    child: PlainListGroup(
                      children: [
                        for (final device in _devices)
                          PlainListRow(
                            title: bathDeviceLabel(device.name),
                            subtitle: macSuffix(device.address),
                            value: _bindingAddress == device.address
                                ? '正在查询…'
                                : '${device.rssi} dBm',
                            showChevron: false,
                            onTap: _bindingAddress == null
                                ? () => _bind(device.address)
                                : null,
                          ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: AppSpacing.md),
              Text('手动输入水表编号', style: text.label),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _manualController,
                      enabled: _bindingAddress == null,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(
                        hintText: '水表上的 12 位编号',
                        isDense: true,
                      ),
                      onSubmitted: _bind,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  FilledButton.tonal(
                    onPressed: _bindingAddress == null
                        ? () => _bind(_manualController.text)
                        : null,
                    child: Text(_bindingAddress == null ? '绑定' : '绑定中…'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String macSuffix(String address) {
  final compact = address.replaceAll(RegExp('[^0-9a-fA-F]'), '');
  return compact.length < 4
      ? '水表'
      : '尾号 ${compact.substring(compact.length - 4).toUpperCase()}';
}

String bathDeviceLabel(String name) {
  final label = name
      .replaceAllMapped(
        RegExp(r'(?:[0-9a-fA-F]{2}[:-]?){5}[0-9a-fA-F]{2}'),
        (match) => macSuffix(match[0]!),
      )
      .trim();
  return label.isEmpty ? '宿舍热水器' : label;
}

Future<bool> confirmBathMeter(
  BuildContext context,
  QzxyBathDeviceInfo info,
  String address,
) {
  final lines = [
    bathDeviceLabel(info.title),
    if (info.locationText case final String location) bathDeviceLabel(location),
    macSuffix(address),
  ];
  return AppFeedback.confirm(
    context,
    title: '确认宿舍水表',
    message: lines.join('\n'),
    confirmLabel: '确认绑定',
  );
}
