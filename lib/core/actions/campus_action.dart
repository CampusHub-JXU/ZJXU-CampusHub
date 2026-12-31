/// 校园系统动作（CampusAction）。
///
/// Action ID 与 Route 解耦：feature / widget / shortcut / deep link 只引用稳定
/// 的 action id，启动方式（Route / WeChat；WebView 经 `external-webview` 路由）由
/// [CampusActionRegistry] 决定、由 [CampusActionExecutor] 执行。
///
/// 分层说明：本层放在 core 而非 app，因为 feature 需要同时“产生”和“分发”动作，
/// 而 feature 不得依赖 app（见 test/structure/import_layering_test.dart）。
library;

/// 动作执行结果，对应 PRD 0.7.0 §6。
enum CampusActionStatus {
  success,
  unsupported,
  targetUnavailable,
  permissionRequired,
  fallbackAvailable,
  failed,
}

class CampusActionResult {
  const CampusActionResult(this.status, {this.message});

  final CampusActionStatus status;
  final String? message;

  bool get isSuccess => status == CampusActionStatus.success;
}

/// 动作的启动目标（sealed，便于执行器穷尽分支）。
sealed class CampusActionTarget {
  const CampusActionTarget();
}

class RouteActionTarget extends CampusActionTarget {
  const RouteActionTarget(this.routeName, {this.extra});

  final String routeName;

  /// 随路由传递的参数（如受信教务 H5 入口标记）。
  final Map<String, Object?>? extra;
}

class WechatActionTarget extends CampusActionTarget {
  const WechatActionTarget(
    this.url, {
    this.searchKeyword,
    this.officialAccountUsername,
  });

  /// 直达公众号未发出时降级使用的链接（配合 [searchKeyword] 复制关键词）。
  final String url;

  /// 拉起失败/降级时写进剪贴板的微信「搜一搜」关键词（公众号/小程序名）。
  /// 非空时降级语义从「复制链接」变为「复制关键词到微信搜索」。
  final String? searchKeyword;

  /// 公众号原始 ID（gh_...）：非空时优先用 BIZSHORTCUT 直达其会话页。
  final String? officialAccountUsername;
}

/// 微信扫一扫（无人话术降级）：由执行器调用微信原生扫一扫入口。
class WechatScanActionTarget extends CampusActionTarget {
  const WechatScanActionTarget();
}

/// 仅供注册表定义固定的受信应用入口，不接受调用者传入的 URI。
final class ExternalAppActionTarget extends CampusActionTarget {
  const ExternalAppActionTarget({
    required this.uri,
    required this.failureMessage,
  });

  final String uri;
  final String failureMessage;
}

class ExternalUrlActionTarget extends CampusActionTarget {
  const ExternalUrlActionTarget(this.url);

  final String url;
}

class CampusAction {
  const CampusAction({
    required this.id,
    required this.title,
    required this.target,
  });

  final String id;
  final String title;
  final CampusActionTarget target;
}
