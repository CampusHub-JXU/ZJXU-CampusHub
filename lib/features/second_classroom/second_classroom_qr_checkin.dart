/// 第二课堂扫码签到/签退二维码解析结果。
class SecondClassroomQrCheckInTarget {
  const SecondClassroomQrCheckInTarget({
    required this.url,
    required this.title,
    this.activityCode,
    this.action,
  });

  final String url;
  final String title;
  final String? activityCode;
  final String? action;
}

/// 解析第二课堂扫码结果；仅接受学校第二课堂域名（`twdekt.zjxu.edu.cn`）下的
/// `/dekt/` 活动链接，避免误把无关二维码直接加载进带登录态的 WebView。
///
/// 实测样本：
/// `https://twdekt.zjxu.edu.cn/dekt/mobile/hdsm?code=3139&action=qd&dynamic=false`
SecondClassroomQrCheckInTarget? parseSecondClassroomQrCheckIn(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasScheme || !uri.hasAuthority) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;

  final host = uri.host.toLowerCase();
  if (host != 'twdekt.zjxu.edu.cn') return null;
  if (!uri.path.toLowerCase().startsWith('/dekt/')) return null;

  // 统一升级为 https，保证与二课 SESSION Cookie 域一致。
  final normalized = uri.replace(scheme: 'https');
  final action = normalized.queryParameters['action']?.trim().toLowerCase();
  final code = normalized.queryParameters['code']?.trim();
  final title = switch (action) {
    'qd' => '第二课堂扫码签到',
    'qt' => '第二课堂扫码签退',
    _ => '第二课堂扫码',
  };

  return SecondClassroomQrCheckInTarget(
    url: normalized.toString(),
    title: title,
    activityCode: (code != null && code.isNotEmpty) ? code : null,
    action: (action != null && action.isNotEmpty) ? action : null,
  );
}
