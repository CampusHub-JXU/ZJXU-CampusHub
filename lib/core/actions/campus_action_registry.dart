import '../config/app_config.dart';
import '../epay100/epay100_gateway.dart';
import 'campus_action.dart';
import 'campus_action_ids.dart';

/// Action Registry：稳定 Action ID → 启动目标（PRD 0.7.0 §5、§7）。
///
/// 平台启动细节全部集中在这里，Feature Catalog 只保存 action id，不理解
/// Route / WeChat / WebView。
class CampusActionRegistry {
  CampusActionRegistry._();

  static final CampusActionRegistry instance = CampusActionRegistry._();

  static const _resetPasswordUrl =
      'https://newca.zjxu.edu.cn/security/start/index.html#/business/security/mResetPassword';

  static const _microLifeUrl =
      'http://jdhq.wap.zjxu.edu.cn/Base/Center/center/account_id/6';

  static const _smartRepairUrl =
      'http://jdhq.wap.zjxu.edu.cn/base/repairjx/orderList/repairId/2';

  static const _mentalHealthUrl = 'https://jdxljk.zjxu.edu.cn/user/web-v2/sso';

  static const _jiaAiUrl = 'https://heling.zjxu.edu.cn/chat';

  static const _oneStopServiceUrl =
      'https://webvpn.zjxu.edu.cn/https/77726476706e69737468656265737421e3e05b84692a62486b468ca88d1b203b/';

  static const shuatiUrl = 'https://fhfanshu.github.io/shuatipwa/';

  late final Map<String, CampusAction> _byId = {
    for (final action in _build()) action.id: action,
  };

  CampusAction? findById(String id) => _byId[id.trim()];

  Iterable<CampusAction> get all => _byId.values;

  bool contains(String id) => _byId.containsKey(id.trim());

  static List<CampusAction> _build() => [
    const CampusAction(
      id: CampusActionIds.scheduleOpen,
      title: '课表',
      target: RouteActionTarget('schedule'),
    ),
    const CampusAction(
      id: CampusActionIds.scheduleToday,
      title: '今日课表',
      target: RouteActionTarget('schedule'),
    ),
    const CampusAction(
      id: CampusActionIds.gradesOpen,
      title: '成绩查询',
      target: RouteActionTarget('grades'),
    ),
    const CampusAction(
      id: CampusActionIds.examOpen,
      title: '考试安排',
      target: RouteActionTarget('exam'),
    ),
    const CampusAction(
      id: CampusActionIds.academicProgressOpen,
      title: '学业情况',
      target: RouteActionTarget('academic-progress'),
    ),
    // 受信教务 H5 入口：由 AcademicWebEntryPage 预检登录态与直连/WebVPN
    // 选路，未登录时引导先登录；与「我的 › 教务系统」同一入口。
    const CampusAction(
      id: CampusActionIds.academicWebOpen,
      title: '教务系统',
      target: RouteActionTarget(
        'external-webview',
        extra: {'title': '教务系统', 'academicEntry': true},
      ),
    ),
    const CampusAction(
      id: CampusActionIds.shuatiOpen,
      title: '刷题助手',
      target: ExternalUrlActionTarget(shuatiUrl),
    ),
    const CampusAction(
      id: CampusActionIds.secondClassroomOpen,
      title: '第二课堂',
      target: RouteActionTarget('second-classroom'),
    ),
    const CampusAction(
      id: CampusActionIds.campusCardOpen,
      title: '一卡通',
      target: RouteActionTarget('campus-card'),
    ),
    const CampusAction(
      id: CampusActionIds.campusCardLoss,
      title: '校园卡挂失解挂',
      target: RouteActionTarget('campus-card-loss'),
    ),
    const CampusAction(
      id: CampusActionIds.campusCardLostFound,
      title: '校园卡拾遗',
      target: RouteActionTarget('campus-card-lost-found'),
    ),
    const CampusAction(
      id: CampusActionIds.campusCardPayment,
      title: '付款码',
      target: RouteActionTarget('campus-card-payment'),
    ),
    CampusAction(
      id: CampusActionIds.campusCardRecharge,
      title: '一卡通充值',
      target: WechatActionTarget(
        AppConfig.xiaofubaoRechargeUri.toString(),
        searchKeyword: '嘉兴大学校园卡',
      ),
    ),
    const CampusAction(
      id: CampusActionIds.campusCardResetPassword,
      title: '忘记密码',
      // 统一认证直连找回密码页面：走受保护 WebView。
      target: RouteActionTarget(
        'external-webview',
        extra: <String, Object?>{
          'title': '重置一卡通密码',
          'url': _resetPasswordUrl,
          'requireUnifiedAuthProtection': true,
          'warmUpAsResource': true,
          'loginDescription': '登录统一认证后可重置一卡通密码',
          'showWebViewBottomBackButton': true,
        },
      ),
    ),
    const CampusAction(
      id: CampusActionIds.electricityOpen,
      title: '宿舍电费',
      target: RouteActionTarget('dorm-electricity'),
    ),
    const CampusAction(
      id: CampusActionIds.electricityRecharge,
      title: '电费充值',
      target: WechatActionTarget(
        HeadlessEpay100Gateway.rechargeUrl,
        searchKeyword: '嘉大微生活',
      ),
    ),
    const CampusAction(
      id: CampusActionIds.qzxyBathOpen,
      title: '洗澡（趣智校园）',
      target: RouteActionTarget('qzxy-bath'),
    ),
    const CampusAction(
      id: CampusActionIds.libraryOpen,
      title: '图书馆',
      target: RouteActionTarget('library'),
    ),
    const CampusAction(
      id: CampusActionIds.noticeInbox,
      title: '教务处公告',
      target: RouteActionTarget('notification-center'),
    ),
    const CampusAction(
      id: CampusActionIds.notificationCenter,
      title: '通知中心',
      target: RouteActionTarget('notification-center'),
    ),
    const CampusAction(
      id: CampusActionIds.serviceHallOpen,
      title: '服务大厅',
      target: RouteActionTarget('service-hall'),
    ),
    const CampusAction(
      id: CampusActionIds.changxingJiadaOpen,
      title: '畅行嘉大',
      target: RouteActionTarget('changxing-jiada'),
    ),
    const CampusAction(
      id: CampusActionIds.sjjxNoticeOpen,
      title: '实践通知',
      target: RouteActionTarget('sjjx-notice-list'),
    ),
    const CampusAction(
      id: CampusActionIds.oneStopServiceOpen,
      title: '校务服务',
      // 与「服务大厅」并列的独立入口；经 WebVPN 资源预热的受保护 WebView。
      target: RouteActionTarget(
        'external-webview',
        extra: <String, Object?>{
          'title': '校务服务',
          'url': _oneStopServiceUrl,
          'requireUnifiedAuthProtection': true,
          'warmUpAsResource': true,
          'loginDescription': '校务服务经 WebVPN 访问，请先完成统一认证登录',
          'showWebViewBottomBackButton': true,
        },
      ),
    ),
    const CampusAction(
      id: CampusActionIds.microLifeOpen,
      title: '嘉大微生活',
      // 后勤 H5 属微信生态：直接拉起微信打开，直达失败时复制「嘉大微生活」
      // 供搜一搜兜底（与电费充值同一模式），不再走应用内 WebView。
      target: WechatActionTarget(_microLifeUrl, searchKeyword: '嘉大微生活'),
    ),
    const CampusAction(
      id: CampusActionIds.smartRepairOpen,
      title: '智能报修',
      // 智能报修 H5 可直接在应用内打开，保留官方列表、表单与图片上传流程。
      target: RouteActionTarget(
        'external-webview',
        extra: <String, Object?>{
          'title': '智能报修',
          'url': _smartRepairUrl,
          'showWebViewBottomBackButton': true,
        },
      ),
    ),
    const CampusAction(
      id: CampusActionIds.mentalHealthOpen,
      title: '心理健康',
      target: RouteActionTarget(
        'external-webview',
        extra: <String, Object?>{
          'title': '心理健康',
          'url': _mentalHealthUrl,
          'requireUnifiedAuthProtection': true,
          'warmUpAsResource': true,
          'loginDescription': '心理健康平台需先完成统一认证',
          'showWebViewBottomBackButton': true,
        },
      ),
    ),
    const CampusAction(
      id: CampusActionIds.jiaAiOpen,
      title: '嘉大AI',
      target: RouteActionTarget(
        'external-webview',
        extra: <String, Object?>{
          'title': '嘉大AI',
          'url': _jiaAiUrl,
          'requireUnifiedAuthProtection': true,
          'warmUpAsResource': true,
          'loginDescription': '嘉大AI 需先完成统一认证',
          'showWebViewBottomBackButton': true,
        },
      ),
    ),
    const CampusAction(
      id: CampusActionIds.physicalTestOpen,
      title: '体测成绩',
      target: RouteActionTarget('physical-test'),
    ),
  ];
}
