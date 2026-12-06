import 'package:flutter_test/flutter_test.dart';

import 'package:jxu_campus_hub/app/profile_overview_loader.dart';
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
          const ProfileOverview(gpa: 3.5),
          academicLoggedIn: true,
          campusLoggedIn: true,
          now: now,
        ),
        isTrue,
      );
    });

    test('fresh data within TTL does not need refresh', () {
      final overview = ProfileOverview(
        gpa: 3.5,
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
      const overview = ProfileOverview(gpa: 3.5, cardBalance: 20);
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
}
