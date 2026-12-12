part of 'app_logger.dart';

final RegExp _studentIdPattern = RegExp(r'\d{10,12}');
final RegExp _paymentCodeDigitsPattern = RegExp(r'(?<!\d)\d{16,24}(?!\d)');
final RegExp _mmPattern = RegExp(r'mm=[^\s&;]+');
final RegExp _passwordPattern = RegExp(r'password=[^\s&;]+');
final RegExp _sessionIdPattern = RegExp(
  r'JSESSIONID=[^\s;?&#]+',
  caseSensitive: false,
);
final RegExp _ticketPattern = RegExp(r'ticket=[^\s&;]+');
final RegExp _tokenIdPattern = RegExp(
  r'tokenId=[^\s&;]+',
  caseSensitive: false,
);
final RegExp _usernamePattern = RegExp(r'username=[^\s&;]+');
final RegExp _sysDatePattern = RegExp(r'sysDate=[^\s&;]+');
final RegExp _verifyPattern = RegExp(r'verify=[^\s&;]+');
// Authorization 的凭证体整体遮蔽到行尾/管道符：Basic、Digest 等 scheme
// 的值含空格与 base64 正文，只匹配单个非空白 token 会泄漏 scheme 之后的
// 凭证。
final RegExp _cookieHeaderPattern = RegExp(
  r'\b((?:set-)?cookie)\s*:\s*[^\r\n|]+|\b(authorization)\s*:\s*(?:Bearer\s+|Basic\s+|Digest\s+)?[^\r\n|]+',
  caseSensitive: false,
);
final RegExp _bearerPattern = RegExp(
  r'\bBearer\s+[A-Za-z0-9._~+/=-]+',
  caseSensitive: false,
);
final RegExp _extraSecretKvPattern = RegExp(
  r'\b(passwd|secret|tgc|castgc|mod_auth_cas|wengine_vpn_ticket[^\s=;,&]*|session|access_token|refresh_token|pay(?:ment)?[_-]?code|qr[_-]?code|bar[_-]?code|auth[_-]?code|cookie|set-cookie)\s*=\s*[^\s&;,"\}\]|]+',
  caseSensitive: false,
);
final RegExp _jsonSecretPattern = RegExp(
  r'"(password|passwd|mm|ticket|tgc|castgc|cookie|set-cookie|token|tokenId|access_token|refresh_token|pay(?:ment)?[_-]?code|qr[_-]?code|bar[_-]?code|auth[_-]?code|secret)"\s*:\s*"[^"]*"',
  caseSensitive: false,
);
final RegExp _casTicketValuePattern = RegExp(
  r'\b(?:ST|TGT|TGC)-[A-Za-z0-9._-]+\b',
);
final RegExp _queryParameterPattern = RegExp(r'([?&][^=\s&#]+)=([^&#\s]*)');
final RegExp _phonePattern = RegExp(r'1[3-9]\d{9}');
String _singleLine(String value) =>
    value.replaceAll('\r', ' ').replaceAll('\n', ' ');

/// 限长截断，避免对超大 error / stackTrace 文本做昂贵的正则脱敏。
String _boundedText(String value, int maxChars) => value.length <= maxChars
    ? value
    : '${value.substring(0, maxChars)}...(truncated)';

String _scrub(String input) {
  var result = input;
  result = result.replaceAll(_sessionIdPattern, 'JSESSIONID=[REDACTED]');
  result = result.replaceAll(_ticketPattern, 'ticket=[REDACTED]');
  result = result.replaceAll(_tokenIdPattern, 'tokenId=[REDACTED]');
  result = result.replaceAll(_usernamePattern, 'username=[REDACTED]');
  result = result.replaceAll(_sysDatePattern, 'sysDate=[REDACTED]');
  result = result.replaceAll(_verifyPattern, 'verify=[REDACTED]');
  result = result.replaceAll(_passwordPattern, 'password=[REDACTED]');
  result = result.replaceAll(_mmPattern, 'mm=[REDACTED]');
  result = result.replaceAllMapped(
    _cookieHeaderPattern,
    (match) => '${match.group(1) ?? match.group(2)}: [REDACTED]',
  );
  result = result.replaceAll(_bearerPattern, 'Bearer [REDACTED]');
  result = result.replaceAllMapped(
    _extraSecretKvPattern,
    (match) => '${match.group(1)}=[REDACTED]',
  );
  result = result.replaceAllMapped(
    _jsonSecretPattern,
    (match) => '"${match.group(1)}":"[REDACTED]"',
  );
  result = result.replaceAll(_casTicketValuePattern, '[REDACTED]');
  result = result.replaceAll(_paymentCodeDigitsPattern, '[REDACTED]');
  result = result.replaceAll(_phonePattern, '[REDACTED]');
  result = result.replaceAll(_studentIdPattern, '[REDACTED]');
  // Vendor-specific query keys can carry one-time CAS/WebVPN credentials.
  // Preserve keys for diagnosis, but never export query values.
  result = result.replaceAllMapped(
    _queryParameterPattern,
    (match) => '${match.group(1)}=[REDACTED]',
  );
  return result;
}

String _cleanField(String value) =>
    _scrub(_singleLine(value)).trim().replaceAll(RegExp(r'\s+'), '_');

String? _scrubStructuredField(String? value) =>
    value == null ? null : _boundedText(_scrub(_singleLine(value)), 512);
