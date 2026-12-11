import 'package:flutter/foundation.dart';

/// 校园数据业务域（Phase 4 分域事件总线的域划分）。
///
/// 事件只表达「该域数据已变更或失效」，不携带业务模型、凭据或命令，
/// 消费方据此重建自己的投影；它绝不作为隐式业务控制流使用。
enum CampusDomain {
  /// 课表快照 / 学期课表。
  schedule,

  /// 考试安排。
  exam,

  /// 成绩与学业进度。
  grades,

  /// 校园卡余额与消费。
  campusCard,

  /// 寝室电费与用量。
  dormElectricity,

  /// 校园公告。
  notice,

  /// 身份边界（登出 / 切账号）导致的 owner 作用域数据失效。
  ///
  /// 身份状态本身由会话层的 revision 契约定权；本域只广播「owner 作用域
  /// 数据已失效」，供投影类消费方统一重算。
  auth,
}

/// 分域校园数据变更总线（PRD 0.7.0 §14）。
///
/// 取代旧全局单计数器 `CampusDataChangeBus`：每个域独立自增版本号，
/// 消费方只订阅自己关心的域，单域变更绝不唤醒无关模块（例如校园卡余额
/// 变化不会触发日历同步或上课提醒重算）。
class DomainEventBus {
  DomainEventBus._();

  static final DomainEventBus instance = DomainEventBus._();

  final Map<CampusDomain, ValueNotifier<int>> _revisions = {
    for (final domain in CampusDomain.values) domain: ValueNotifier<int>(0),
  };

  /// 指定域的版本号；监听它等价于监听「该域数据已变更/失效」。
  ValueNotifier<int> revision(CampusDomain domain) => _revisions[domain]!;

  /// 发布一次域变更：只自增该域版本号，不影响其它域。
  void publish(CampusDomain domain) {
    _revisions[domain]!.value++;
  }

  /// 订阅多个域（聚合投影类消费方）。重复的域只订阅一次。
  void addListener(Iterable<CampusDomain> domains, VoidCallback listener) {
    for (final domain in domains.toSet()) {
      _revisions[domain]!.addListener(listener);
    }
  }

  void removeListener(Iterable<CampusDomain> domains, VoidCallback listener) {
    for (final domain in domains.toSet()) {
      _revisions[domain]!.removeListener(listener);
    }
  }

  @visibleForTesting
  void debugReset() {
    for (final notifier in _revisions.values) {
      notifier.value = 0;
    }
  }
}
