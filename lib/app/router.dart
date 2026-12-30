import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/ai/ai_chat_page.dart';
import '../features/ai/ai_quick_add_page.dart';
import '../features/ai/weekly_report_page.dart';
import '../features/calendar/calendar_page.dart';
import '../features/diet/diet_page.dart';
import '../features/diet/diet_preferences_page.dart';
import '../features/expenses/expense_form_page.dart';
import '../features/expenses/expenses_page.dart';
import '../domain/models/pet.dart';
import '../features/health/health_page.dart';
import '../features/health/vet_card_page.dart';
import '../features/health/yearbook_page.dart';
import '../features/expenses/expense_yearbook_page.dart';
import '../features/health/health_record_form_page.dart';
import '../features/home/home_page.dart';
import '../features/onboarding/onboarding_page.dart';
import '../features/pets/pet_detail_page.dart';
import '../features/pets/pet_form_page.dart';
import '../features/profile/profile_page.dart';
import '../features/record/record_page.dart';
import '../features/settings/about_page.dart';
import '../features/settings/ai_settings_page.dart';
import '../features/settings/backup_page.dart';
import '../features/settings/cloud_account_page.dart';
import '../features/settings/family_page.dart';
import '../features/settings/settings_page.dart';
import '../features/timeline/moment_detail_page.dart';
import '../features/timeline/moment_form_page.dart';
import '../features/timeline/timeline_page.dart';
import 'app_shell.dart';
import 'providers.dart';
import '../features/timeline/social_feed_page.dart';
import '../features/timeline/interactions_page.dart';
import '../features/timeline/friends_page.dart';

/// 全局导航 key：本地通知点击跳转用。
final rootNavigatorKey = GlobalKey<NavigatorState>();

/// 新建表单的预填日期（`?date=2026-12-30`，日历页带入）。
DateTime? _dateParam(GoRouterState state) =>
    DateTime.tryParse(state.uri.queryParameters['date'] ?? '');

/// 路由集中配置。
final routerProvider = Provider<GoRouter>((ref) {
  final repo = ref.read(settingsRepoProvider);
  // onboarded 只会从 false 变 true，为 true 后缓存住，
  // 避免每次导航都查一次数据库。
  var onboarded = false;
  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/home',
    redirect: (context, state) async {
      if (!onboarded) {
        onboarded = await repo.getBool('onboarded') ?? false;
      }
      final isOnboarding = state.matchedLocation == '/onboarding';
      if (!onboarded && !isOnboarding) return '/onboarding';
      if (onboarded && isOnboarding) return '/home';
      return null;
    },
    routes: [
      GoRoute(
            path: '/social/feed',
            builder: (context, state) => const SocialFeedPage(),
          ),
          GoRoute(
            path: '/social/friends',
            builder: (context, state) => const FriendsPage(),
          ),
          GoRoute(
            path: '/social/interactions',
            builder: (context, state) => const InteractionsPage(),
          ),
          GoRoute(
            path: '/social/profile',
            builder: (context, state) {
              final f = state.extra as Map<String, dynamic>;
              return SocialFeedPage(
                ownerSub: f['sub'] as String,
                ownerName: f['name'] as String?,
              );
            },
          ),
          GoRoute(
        path: '/onboarding',
        builder: (context, state) => const OnboardingHost(),
      ),
      GoRoute(
        path: '/pet/new',
        builder: (context, state) => const PetFormPage(),
      ),
      GoRoute(
        path: '/pet/:id',
        builder: (context, state) =>
            PetDetailPage(state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/pet/:id/edit',
        builder: (context, state) =>
            PetFormPage(existingId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/health/record/new',
        builder: (context, state) => HealthRecordFormPage(
          initialType: state.extra is String ? state.extra as String : null,
          initialDate: _dateParam(state),
          initialValue: state.uri.queryParameters['value'],
          initialSymptoms: state.uri.queryParameters['symptoms'],
          initialSeverity: state.uri.queryParameters['severity'],
        ),
      ),
      GoRoute(
        path: '/health/record/:id/edit',
        builder: (context, state) => HealthRecordFormPage(
          existingId: state.pathParameters['id'],
        ),
      ),
      GoRoute(
        path: '/health/vetcard',
        builder: (context, state) =>
            VetCardPage(pet: state.extra! as Pet),
      ),
      GoRoute(
        path: '/health/yearbook',
        builder: (context, state) =>
            YearbookPage(pet: state.extra! as Pet),
      ),
      GoRoute(
        path: '/expenses/yearbook',
        builder: (context, state) => ExpenseYearbookPage(
            year: state.extra is int ? state.extra as int : null),
      ),
      GoRoute(
        path: '/calendar',
        builder: (context, state) => const CalendarPage(),
      ),
      GoRoute(
        path: '/expenses',
        builder: (context, state) => const ExpensesPage(),
      ),
      GoRoute(
        path: '/moment/new',
        builder: (context, state) =>
            MomentFormPage(
          initialDate: _dateParam(state),
          initialImages: state.extra is List<String>
              ? state.extra! as List<String>
              : const [],
        ),
      ),
      GoRoute(
        path: '/moment/:id/detail',
        builder: (context, state) =>
            MomentDetailPage(momentId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/moment/:id/edit',
        builder: (context, state) =>
            MomentFormPage(existingId: state.pathParameters['id']),
      ),
      GoRoute(
        path: '/record',
        builder: (context, state) => RecordPage(
          initial: RecordKind.fromName(state.uri.queryParameters['type']),
        ),
      ),
      GoRoute(
        path: '/diet',
        builder: (context, state) => const DietPage(),
      ),
      GoRoute(
        path: '/diet/preferences',
        builder: (context, state) => const DietPreferencesPage(),
      ),
      GoRoute(
        path: '/expense/new',
        builder: (context, state) =>
            ExpenseFormPage(
          initialDate: _dateParam(state),
          initialAmount: state.uri.queryParameters['amount'],
          initialCategory: state.uri.queryParameters['category'],
        ),
      ),
      GoRoute(
        path: '/expense/:id/edit',
        builder: (context, state) =>
            ExpenseFormPage(existingId: state.pathParameters['id']),
      ),
      GoRoute(
        path: '/ai/chat',
        builder: (context, state) => const AiChatPage(),
      ),
      GoRoute(
        path: '/ai/quick-add',
        builder: (context, state) => AiQuickAddPage(
          initialText: state.extra is String ? state.extra! as String : null,
        ),
      ),
      GoRoute(
        path: '/ai/weekly',
        builder: (context, state) => const WeeklyReportPage(),
      ),
      GoRoute(
        path: '/settings',
        builder: (context, state) => const SettingsPage(),
      ),
      GoRoute(
        path: '/settings/ai',
        builder: (context, state) => const AiSettingsPage(),
      ),
      GoRoute(
        path: '/settings/backup',
        builder: (context, state) => const BackupPage(),
      ),
      GoRoute(
        path: '/settings/cloud',
        builder: (context, state) => const FamilyPage(),
      ),
      GoRoute(
        path: '/settings/account',
        builder: (context, state) => const CloudAccountPage(),
      ),
      GoRoute(
        path: '/settings/about',
        builder: (context, state) => const AboutPage(),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/home',
              builder: (context, state) => const HomePage(),
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/health',
              builder: (context, state) => const HealthPage(),
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/timeline',
              builder: (context, state) => const TimelinePage(),
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: '/profile',
              builder: (context, state) => const ProfilePage(),
            ),
          ]),
        ],
      ),
    ],
  );
});
