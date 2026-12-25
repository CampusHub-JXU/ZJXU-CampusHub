import 'dart:async';
import 'dart:typed_data';

import 'package:prism_ui/checkbox.dart' as prism;
import 'package:prism_ui/campus.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_rate_limiter.dart';
import '../../core/network/campus_transport_exception.dart';
import '../../core/theme/app_design_tokens.dart';

/// 将认证请求抛出的网络/传输异常映射为清晰、无凭据泄露的用户提示文案。
String friendlyLoginNetworkMessage(
  Object error, {
  required String domainName,
  required String fallback,
}) {
  final transport = error is CampusTransportException
      ? error
      : (error is DioException && error.error is CampusTransportException
            ? error.error as CampusTransportException
            : null);
  if (transport != null) {
    return switch (transport.kind) {
      CampusTransportErrorKind.vpnPolicyBlocked =>
        '系统或 VPN 策略禁止应用直连校园网，请关闭代理或检查系统 VPN 设置后重试',
      CampusTransportErrorKind.fakeIpDetected =>
        '检测到代理返回虚构 IP（Fake-IP），请检查分流设置或关闭代理后重试',
      CampusTransportErrorKind.dnsFailed =>
        '无法解析$domainName域名（DNS 失败），请检查网络连接或 Private DNS 设置',
      CampusTransportErrorKind.networkUnavailable =>
        '当前无可用的直连物理网络，请检查 Wi-Fi 或蜂窝网络',
      CampusTransportErrorKind.connectFailed => '无法连接$domainName服务器，请确认网络畅通后重试',
      CampusTransportErrorKind.localBackpressure => '校园直连请求较多，请稍后重试',
      CampusTransportErrorKind.replayBlocked => '请求可能已生效，请确认结果后再操作',
      CampusTransportErrorKind.cleartextBlocked =>
        '$domainName的明文 HTTP 回调被系统安全策略拦截，请更新应用后重试',
      CampusTransportErrorKind.tlsFailed =>
        '与$domainName建立安全连接失败（TLS 校验异常），请检查网络或代理设置',
      CampusTransportErrorKind.timeout =>
        '连接$domainName超时，请切换网络后重试；如使用代理或 VPN，请检查其设置',
      CampusTransportErrorKind.networkChanged => '网络刚刚发生切换，请重试',
      CampusTransportErrorKind.cancelled => fallback,
    };
  }
  if (error is AuthRateLimitException) {
    return error.message;
  }
  if (error is TimeoutException) {
    return '请求超时，请切换网络后重试；如使用代理或 VPN，请检查其设置';
  }
  final text = error.toString().toLowerCase();
  if (text.contains('handshakeexception') ||
      text.contains('connection terminated during handshake')) {
    return '无法连接$domainName，请检查系统代理、VPN 或网络证书环境后重试';
  }
  if (error is DioException) {
    if (error.type == DioExceptionType.badResponse) {
      final status = error.response?.statusCode ?? 0;
      if (status == 429 || status == 503) {
        return '学校服务端请求繁忙（HTTP $status），请稍后再试';
      }
      if (status >= 500 && status < 600) {
        return '学校服务暂时异常（HTTP $status），请稍后重试';
      }
    }
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout) {
      return '请求超时，请切换网络后重试；如使用代理或 VPN，请检查其设置';
    }
    if (error.type == DioExceptionType.connectionError) {
      return '无法连接$domainName，请检查网络或系统代理设置';
    }
    return '网络错误：${error.message ?? "请稍后重试"}';
  }
  return fallback;
}

/// 「记住账号并自动登录」勾选行，统一认证与教务登录共用。
///
/// 使用紧凑自定义行而非 [CheckboxListTile]：在窄屏（含 600 高的最小测试
/// 视口）下不会把表单顶出可视区。纯展示：勾选状态由调用方持有，
/// 点整行或点复选框都回调 [onChanged]。
class RememberAccountTile extends StatelessWidget {
  const RememberAccountTile({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tt = theme.textTheme;
    return MergeSemantics(
      child: InkWell(
        onTap: () => onChanged(!value),
        borderRadius: AppRadius.inputBorder,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          child: Row(
            children: [
              SizedBox(
                width: 40,
                height: 40,
                child: CampusPrismTheme(
                  child: prism.Checkbox(
                    value: value,
                    onChanged: (next) => onChanged(next ?? false),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '记住账号并自动登录',
                  style: tt.bodyMedium?.copyWith(color: cs.onSurface),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 验证码输入框 + 可点击刷新的验证码图块，统一认证与教务登录共用。
///
/// 纯展示：不持有验证码/ challenge 状态。两处调用只在提示文案、控制器与
/// 刷新回调上不同，验证码位数（CAS 4 / 正方 6）不在此处校验。刷新在
/// [loading]（正在提交）或 [captchaLoading]（正在取码）时禁用，无障碍 tap
/// 与 InkWell 点击保持一致。
class CaptchaRow extends StatelessWidget {
  const CaptchaRow({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.hintText,
    required this.bytes,
    required this.loading,
    required this.captchaLoading,
    required this.hasError,
    required this.onRefresh,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintText;

  /// 当前验证码图片；为空时按 [hasError] / [captchaLoading] 显示重试图标或转圈。
  final Uint8List? bytes;

  /// 正在提交登录。
  final bool loading;

  /// 正在加载验证码。
  final bool captchaLoading;

  /// 页面存在错误提示（无图且非加载中时显示重试图标）。
  final bool hasError;

  final VoidCallback onRefresh;
  final VoidCallback onSubmitted;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final VoidCallback? refresh = (loading || captchaLoading)
        ? null
        : onRefresh;
    final image = bytes;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            decoration: InputDecoration(
              hintText: hintText,
              prefixIcon: const Icon(Icons.shield_outlined),
            ),
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => onSubmitted(),
          ),
        ),
        const SizedBox(width: 12),
        Semantics(
          button: true,
          label: '刷新验证码',
          // 加载状态由帮助行播报，避免进度组件的标签并入按钮名称。
          excludeSemantics: true,
          enabled: refresh != null,
          // 内层 InkWell 关闭了自身语义，这里补上等价的 tap 动作（含加载态
          // 禁用分支），避免无障碍服务只播报按钮却无法激活刷新。
          onTap: refresh,
          child: SizedBox(
            width: 140,
            height: 72,
            child: Material(
              color: Colors.white,
              shape: RoundedSuperellipseBorder(
                borderRadius: AppRadius.inputBorder,
                side: BorderSide(
                  color: cs.outlineVariant.withValues(alpha: 0.5),
                  width: 0.8,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: refresh,
                excludeFromSemantics: true,
                child: image != null
                    ? Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.xs,
                          vertical: AppSpacing.compact,
                        ),
                        child: Image.memory(
                          image,
                          fit: BoxFit.contain,
                          filterQuality: FilterQuality.high,
                        ),
                      )
                    : (hasError && !captchaLoading)
                    ? Icon(Icons.refresh, color: cs.error, size: 24)
                    : const Center(child: CampusSpinner()),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
