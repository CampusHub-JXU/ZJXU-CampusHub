import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/notification/app_notification_service.dart';
import '../../core/system_surface/system_settings_launcher.dart';
import '../../shared/widgets/app_feedback.dart';

/// Both subscription entry points save the rule even if alerts are unavailable.
Future<void> showSecondClassroomSubscriptionFeedback(
  BuildContext context,
  String savedMessage,
) async {
  final state = await AppNotificationService.instance.prepareDelivery(
    AppNotificationService.secondClassroomChannelId,
  );
  if (!context.mounted) return;

  if (state == AppNotificationAvailability.ready) {
    AppFeedback.toast(context, savedMessage);
    return;
  }
  AppFeedback.toast(
    context,
    state == AppNotificationAvailability.unknown
        ? '$savedMessage，暂时无法确认通知设置'
        : '$savedMessage，当前通知关闭，暂不能提醒',
    actionLabel: '去设置',
    onAction: () => unawaited(_openNotificationSettings(context, state)),
  );
}

Future<void> _openNotificationSettings(
  BuildContext context,
  AppNotificationAvailability state,
) async {
  final openApp = state == AppNotificationAvailability.appDisabled;
  final result = await SystemSettingsLauncher.instance.open(
    openApp
        ? SystemSettingsTarget.notifications
        : SystemSettingsTarget.notificationChannel,
    channelId: openApp ? null : AppNotificationService.secondClassroomChannelId,
  );
  if (context.mounted && result == SystemSettingsOpenResult.unavailable) {
    AppFeedback.toast(context, '请在系统应用信息中打开嘉兴大学的通知设置');
  }
}
