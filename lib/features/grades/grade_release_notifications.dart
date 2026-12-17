import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../core/auth/academic_request_identity.dart';
import '../../core/logging/app_logger.dart';
import '../../core/notice/notice_model.dart';
import '../../core/notice/notice_sync_store.dart';
import '../../core/notification/app_notification_service.dart';
import '../../core/notification/feature_notification_inbox.dart';
import 'grades_model.dart';

Future<void> recordGradeReleases(
  AcademicSession session,
  List<GradeEntry> grades,
) async {
  final ownerKey = NoticeSyncStore.gradeOwnerKey(session.owner);
  final now = DateTime.now();
  final releases = <Notice>[];
  for (final grade in grades) {
    final course = grade.courseName.trim();
    final score = grade.grade.trim();
    if (course.isEmpty || score.isEmpty || score == '-' || score == '未出分') {
      continue;
    }
    final code = grade.courseCode.trim();
    final key = sha256.convert(
      utf8.encode(
        jsonEncode([
          grade.academicYear.trim(),
          grade.semester.trim(),
          code.isEmpty ? course : code,
          grade.examType.trim(),
        ]),
      ),
    );
    releases.add(
      Notice(
        title: '$course出新成绩了',
        url: 'campushub://grade-release/$ownerKey/$key',
        category: Notice.gradeCategory,
        date: now.toIso8601String(),
      ),
    );
  }
  try {
    await NoticeSyncStore.instance.commitSync(
      NoticeSyncCommit(
        freshNotices: releases,
        gradeBaselineId: 'grade-baseline:$ownerKey',
        now: now,
      ),
    );
  } catch (error) {
    AppLogger.instance.storage(LogLevel.warn, '保存出分消息失败：${error.runtimeType}');
  }
}

Future<void> notifyGradeReleases() async {
  final identity = currentAcademicIdentity;
  if (identity.owner == null) return;
  final store = NoticeSyncStore.instance;
  final service = AppNotificationService.instance;
  var batch = const <Notice>[];
  try {
    if (!await service.areNotificationsEnabled()) return;
    batch = await store.claimNotifyBatch(canNotify: true, gradeReleases: true);
    if (batch.isEmpty) return;
    if (identity != currentAcademicIdentity) {
      await store.rollbackNotifyBatch(batch);
      return;
    }
    final titles = batch.take(3).map((notice) => notice.title).join('、');
    final body = batch.length > 3 ? '$titles等 ${batch.length} 门' : titles;
    await service.showAppNotification(
      id: 302,
      title: '考试成绩更新',
      body: body,
      payload: 'grades',
      priority: AppNotificationPriority.normal,
      channel: AppNotificationChannel.gradeRelease,
    );
    await FeatureNotificationInbox.instance.record(
      featureId: 'grades',
      featureLabel: '成绩查询',
      title: '考试成绩更新',
      body: body,
      routeName: 'grades',
      dedupeKey: 'grades:${batch.map((n) => n.id).join(",")}',
    );
    await store.confirmNotified(batch);
  } catch (error) {
    if (batch.isNotEmpty) {
      try {
        await store.rollbackNotifyBatch(batch);
      } catch (_) {}
    }
    AppLogger.instance.storage(LogLevel.warn, '发送出分提醒失败：${error.runtimeType}');
  }
}
