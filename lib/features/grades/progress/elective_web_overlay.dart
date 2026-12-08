import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../../core/auth/academic_request_identity.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/network/webvpn_routes.dart';
import 'academic_progress_model.dart';
import 'academic_progress_service.dart';

const _menuPath = '/jwglxt/xtgl/index_initmenu.html';
const _selectionPath = '/jwglxt/xsxk/zzxkyzb_cxzzxkyzbindex.html';

Future<void> updateElectiveWebOverlay(
  InAppWebViewController controller,
  String url,
) async {
  final uri = Uri.tryParse(url);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.port != 443 ||
      uri.userInfo.isNotEmpty ||
      (uri.host != 'jwzx.zjxu.edu.cn' && !WebVpnRoutes.isAcademicProxy(uri))) {
    return;
  }
  final path = uri.path.toLowerCase();
  if (!path.endsWith(_menuPath) && !path.endsWith(_selectionPath)) return;

  try {
    if (path.endsWith(_menuPath)) {
      await controller.evaluateJavascript(source: _openSelectionInPlace);
      return;
    }
    final identity = currentAcademicIdentity;
    final service = AcademicProgressService.instance;
    final script = await rootBundle.loadString('assets/academic/elective.js');
    final style = await rootBundle.loadString('assets/academic/elective.css');
    await service.restoreCache();
    var report = service.cachedReport;
    if (report == null && identity.owner != null) {
      try {
        report = await service.fetchReport();
      } on AcademicProgressRequestException {
        report = null;
      }
    }
    if (identity != currentAcademicIdentity) return;
    await controller.evaluateJavascript(
      source:
          '''
      ($script)(${jsonEncode(uri.origin)}, ${jsonEncode(uri.path)},
        ${jsonEncode(style)}, ${jsonEncode(electiveProgressPayload(report))});
    ''',
    );
  } catch (error) {
    AppLogger.instance.webview(
      LogLevel.warn,
      '公选课学分浮窗加载失败：${error.runtimeType}',
    );
  }
}

Map<String, Object> electiveProgressPayload(AcademicProgressReport? report) {
  final groups = <Map<String, Object?>>[];
  final categoriesByCode = <String, Set<String>>{};
  for (final root in report?.roots ?? const <RequirementNode>[]) {
    for (final group in root.children.where((node) => node.name == '校通识课合计')) {
      for (final category in group.children) {
        final studyingByCode = <String, double>{};
        for (final leaf in category.leaves) {
          for (final course in leaf.courses) {
            final code = course.courseCode.trim();
            if (code.isEmpty) continue;
            (categoriesByCode[code] ??= <String>{}).add(category.name);
            if (course.status == CourseStudyStatus.studying) {
              studyingByCode[code] = course.credits;
            }
          }
        }
        groups.add({
          'name': category.name,
          'required': category.requiredCredits,
          'earned': category.earnedCredits,
          'studying': studyingByCode.values.fold<double>(
            0.0,
            (sum, credits) => sum + credits,
          ),
          'missing': category.earnedCredits == null
              ? null
              : category.missingCredits,
        });
      }
    }
  }
  return {
    'groups': groups,
    'courses': {
      for (final entry in categoriesByCode.entries)
        if (entry.value.length == 1) entry.key: entry.value.single,
    },
  };
}

const _openSelectionInPlace = r'''
(() => {
  const menu = window.jQuery;
  const open = menu?.openWin;
  if (!open || open.campusHubSelection) return;
  function openSelection(url) {
    const target = new URL(url, location.href);
    const prefix = location.pathname.toLowerCase().split('/jwglxt/')[0];
    if (target.origin === location.origin &&
        target.pathname.toLowerCase() ===
          prefix + '/jwglxt/xsxk/zzxkyzb_cxzzxkyzbindex.html') {
      location.assign(target.href);
      return;
    }
    return open.apply(this, arguments);
  }
  openSelection.campusHubSelection = true;
  menu.openWin = openSelection;
})();
''';
