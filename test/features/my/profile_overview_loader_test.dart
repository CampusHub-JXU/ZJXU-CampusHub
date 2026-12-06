import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/app/profile_overview_loader.dart';
import 'package:jxu_campus_hub/features/grades/progress/academic_progress_model.dart';
import 'package:jxu_campus_hub/features/my/profile_overview.dart';

void main() {
  group('profileOverviewNeedsRefresh', () {
    final now = DateTime(2026, 12, 6, 14, 30);

    test('no logged-in domain never needs refresh', () {
      expect(
        profileOverviewNeedsRefresh(
          const ProfileOverview(),
          academicLoggedIn: false,
          campusLoggedIn: false,
          now: now,
        ),
        isFalse,
      );
    });

    test('logged-in academic with empty cache needs refresh', () {
      expect(
        profileOverviewNeedsRefresh(
          const ProfileOverview(),
          academicLoggedIn: true,
          campusLoggedIn: false,
          now: now,
        ),
        isTrue,
      );
    });

    test('logged-in campus with no balance needs refresh', () {
      expect(
        profileOverviewNeedsRefresh(
          ProfileOverview(gradesUpdatedAt: now),
          academicLoggedIn: false,
          campusLoggedIn: true,
          now: now,
        ),
        isTrue,
      );
    });

    for (final missing in ['gpa', 'averageScore', 'earnedCredits']) {
      test('fresh academic cache missing only $missing needs refresh', () {
        expect(
          profileOverviewNeedsRefresh(
            ProfileOverview(
              gpa: missing == 'gpa' ? null : 3.5,
              averageScore: missing == 'averageScore' ? null : 85,
              earnedCredits: missing == 'earnedCredits' ? null : 90,
              gradesUpdatedAt: now,
              progressUpdatedAt: now,
            ),
            academicLoggedIn: true,
            campusLoggedIn: false,
            now: now,
          ),
          isTrue,
        );
      });
    }

    test('fresh data within TTL does not need refresh', () {
      final overview = ProfileOverview(
        gpa: 3.5,
        averageScore: 85,
        earnedCredits: 90,
        cardBalance: 20,
        gradesUpdatedAt: now.subtract(const Duration(minutes: 5)),
        progressUpdatedAt: now.subtract(const Duration(minutes: 6)),
        balanceUpdatedAt: now.subtract(const Duration(minutes: 4)),
      );
      expect(
        profileOverviewNeedsRefresh(
          overview,
          academicLoggedIn: true,
          campusLoggedIn: true,
          now: now,
        ),
        isFalse,
      );
    });

    test('data older than TTL needs refresh', () {
      final overview = ProfileOverview(
        gpa: 3.5,
        averageScore: 85,
        earnedCredits: 90,
        cardBalance: 20,
        gradesUpdatedAt: now.subtract(const Duration(minutes: 40)),
        progressUpdatedAt: now.subtract(const Duration(minutes: 40)),
        balanceUpdatedAt: now.subtract(const Duration(minutes: 40)),
      );
      expect(
        profileOverviewNeedsRefresh(
          overview,
          academicLoggedIn: true,
          campusLoggedIn: true,
          now: now,
        ),
        isTrue,
      );
    });

    test('present data without any timestamp is treated as stale', () {
      const overview = ProfileOverview(
        gpa: 3.5,
        averageScore: 85,
        earnedCredits: 90,
        cardBalance: 20,
      );
      expect(
        profileOverviewNeedsRefresh(
          overview,
          academicLoggedIn: true,
          campusLoggedIn: true,
          now: now,
        ),
        isTrue,
      );
    });
  });

  test('sums root credits when leaves have no credit values', () {
    final overview = buildProfileOverviewFromParts(
      progress: AcademicProgressReport(
        summary: const AcademicProgressSummary(),
        roots: const [
          RequirementNode(
            id: 'a',
            name: '必修',
            earnedCredits: 15,
            requiredCredits: 20,
            children: [RequirementNode(id: 'a1', name: '课程一', isLeaf: true)],
          ),
          RequirementNode(
            id: 'b',
            name: '选修',
            earnedCredits: 4,
            requiredCredits: 8,
            children: [RequirementNode(id: 'b1', name: '课程二', isLeaf: true)],
          ),
        ],
      ),
    );
    expect(overview.earnedCredits, 19);
    expect(overview.requiredCredits, 28);
  });

  test('childless unmarked node supplies credits before root fallback', () {
    final overview = buildProfileOverviewFromParts(
      progress: AcademicProgressReport(
        summary: const AcademicProgressSummary(),
        roots: const [
          RequirementNode(
            id: 'a',
            name: '必修',
            earnedCredits: 15,
            requiredCredits: 20,
            children: [RequirementNode(id: 'a1', name: '课程', earnedCredits: 0)],
          ),
        ],
      ),
    );
    expect(overview.earnedCredits, 0);
    expect(overview.requiredCredits, 20);
  });
}
