import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/features/grades/progress/academic_progress_model.dart';
import 'package:jxu_campus_hub/features/grades/progress/elective_web_overlay.dart';

void main() {
  test('uses curriculum requirements and excludes ambiguous course codes', () {
    const studying = AcademicProgressCourse(
      courseCode: 'ART01',
      courseName: '艺术赏析',
      status: CourseStudyStatus.studying,
      credits: 1.5,
    );
    const shared = AcademicProgressCourse(
      courseCode: 'SHARED',
      courseName: '跨类课程',
      status: CourseStudyStatus.notTaken,
      credits: 1,
    );
    const report = AcademicProgressReport(
      summary: AcademicProgressSummary(),
      roots: [
        RequirementNode(
          id: 'major',
          name: '主修',
          parentId: '',
          children: [
            RequirementNode(
              id: 'general',
              name: '校通识课合计',
              parentId: 'major',
              children: [
                RequirementNode(
                  id: 'arts',
                  name: '艺术类',
                  parentId: 'general',
                  requiredCredits: 3,
                  earnedCredits: 1,
                  courses: [studying, studying, shared],
                ),
                RequirementNode(
                  id: 'science',
                  name: '自然科学类',
                  parentId: 'general',
                  requiredCredits: 2,
                  courses: [shared],
                ),
              ],
            ),
          ],
        ),
      ],
    );
    final payload = electiveProgressPayload(report);
    expect(payload['courses'], {'ART01': '艺术类'});
    expect(payload['groups'], [
      {
        'name': '艺术类',
        'required': 3,
        'earned': 1,
        'studying': 1.5,
        'missing': 2,
      },
      {
        'name': '自然科学类',
        'required': 2,
        'earned': null,
        'studying': 0,
        'missing': null,
      },
    ]);
  });
}
