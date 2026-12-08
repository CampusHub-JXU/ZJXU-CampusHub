import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:jxu_campus_hub/core/auth/academic_cas_sso_adapter.dart';
import 'package:jxu_campus_hub/core/auth/background_session_gate.dart';
import 'package:jxu_campus_hub/core/auth/unified_auth.dart';
import 'package:jxu_campus_hub/core/auth/zhengfang_auth.dart';
import 'package:jxu_campus_hub/core/network/campus_network_controller.dart';
import 'package:jxu_campus_hub/core/semester/current_term_resolver.dart';
import 'package:jxu_campus_hub/core/update/mandatory_update_controller.dart';
import 'package:jxu_campus_hub/features/campus_card/campus_card_service.dart';
import 'package:jxu_campus_hub/features/exam/exam_service.dart';
import 'package:jxu_campus_hub/features/grades/grades_service.dart';
import 'package:jxu_campus_hub/features/grades/progress/academic_progress_service.dart';
import 'package:jxu_campus_hub/features/schedule/schedule_service.dart';
import 'package:jxu_campus_hub/features/second_classroom/second_classroom_service.dart';

// Local .dev target. The operator signs in through the normal app first.
// The controller only receives fixed labels, counts and result types.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox.shrink());
  debugPrint('L3 begin');
  try {
    if (await MandatoryUpdateController.instance
        .ensureEvaluatedBeforeNetwork()) {
      debugPrint('L3 NOT_RUN mandatory_update');
      return;
    }
    await BackgroundSessionGate.instance.enterForeground(coldStart: true);
    await CampusNetworkController.instance.start();
    await UnifiedAuthService.instance.restoreSession(syncWebViewCookies: false);
    if (!UnifiedAuthService.instance.isLoggedIn) {
      debugPrint('L3 NOT_RUN manual_login_required');
      return;
    }
    final academic = ZhengfangAuth.instance;
    await academic.restoreSession();
    final sso = await academic.establishSessionViaCas(
      syncWebViewCookies: false,
      automatic: true,
    );
    final owner = academic.verifiedStudentId;
    if (sso is AcademicCasSsoSuccess &&
        owner != null &&
        owner == sso.studentId &&
        owner == sso.receipt.account) {
      debugPrint('L3 academic_sso PASS');
      await Future.wait([
        _check('schedule', () async {
          final term = await CurrentTermResolver.instance.resolve(
            studentId: owner,
            forceRefresh: true,
          );
          if (term == null) return 0;
          final courses = await ScheduleService.instance.fetchSchedule(
            owner,
            term.academicYear,
            term.term,
          );
          return courses
              .where(
                (course) => course.courseName.isNotEmpty && course.weekday > 0,
              )
              .length;
        }),
        _check(
          'grades',
          () async =>
              (await GradesService.instance.fetchGrades(
                    owner,
                    forceRefresh: true,
                  ))
                  .where(
                    (grade) =>
                        grade.courseName.isNotEmpty && grade.grade.isNotEmpty,
                  )
                  .length,
        ),
        _check(
          'exams',
          () async =>
              (await ExamService.instance.fetchExams(
                    studentId: owner,
                    forceRefresh: true,
                  ))
                  .where(
                    (exam) =>
                        exam.courseName.isNotEmpty &&
                        exam.examTimeRaw.isNotEmpty,
                  )
                  .length,
        ),
        _check(
          'progress',
          () async => (await AcademicProgressService.instance.fetchReport(
            forceRefresh: true,
          )).allCourses.length,
        ),
      ]);
    } else {
      debugPrint(
        'L3 academic_sso FAIL ${sso is AcademicCasSsoFailure ? sso.kind.name : 'identity'}',
      );
    }
    await _check(
      'campus_card',
      () async =>
          (await CampusCardService.instance.fetchBalance(forceRefresh: true))
                  ?.isFinite ==
              true
          ? 1
          : 0,
    );
    await _check(
      'second_classroom',
      () async => (await SecondClassroomService.instance.fetchMySummary())
          .categories
          .length,
    );
  } catch (error) {
    debugPrint('L3 setup FAIL ${error.runtimeType}');
  } finally {
    debugPrint('L3 end');
  }
}

Future<void> _check(String name, Future<int> Function() load) async {
  try {
    final count = await load();
    debugPrint('L3 $name ${count > 0 ? 'PASS' : 'UNCONFIRMED'} count=$count');
  } catch (error) {
    debugPrint('L3 $name FAIL ${error.runtimeType}');
  }
}
