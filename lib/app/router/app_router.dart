import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:promoter_kiosk/shared/features/authentication/presentation/employee_screen.dart';
import 'package:promoter_kiosk/shared/features/authentication/presentation/login_screen.dart';
import 'package:promoter_kiosk/shared/features/authentication/presentation/password_change_screen.dart';
import 'package:promoter_kiosk/shared/widgets/loacker_brand.dart';

import '../../core/security/token_store.dart';
import '../../core/updates/app_version.dart';
import '../../modules/finance/finance_routes.dart';
import '../../modules/pick_and_mix/pick_and_mix_routes.dart';
import '../../modules/tnv_tracker/tnv_tracker_routes.dart';
import '../../shared/features/authentication/presentation/bloc/auth_cubit.dart';
import 'route_guards.dart';

GoRouter createAppRouter({
  required AuthCubit authCubit,
  required TokenStore tokens,
  required Future<AppVersion?> installedVersion,
  required VoidCallback? onCheckForUpdates,
}) => GoRouter(
  initialLocation: '/',
  redirect: (context, state) async {
    final auth = authCubit.state;
    final location = state.matchedLocation;
    if (auth.isLoading && location == '/login') return null;
    if (auth.status == AuthStatus.initial || auth.isLoading) {
      return location == '/' ? null : '/';
    }
    if (!auth.isAuthenticated) {
      return location == '/login' ? null : '/login';
    }
    final offlineSession = await tokens.isOfflineSession();
    if (offlineSession && location == '/login') return '/sales';
    if (auth.requiresPasswordChange) {
      return location == '/change-password' ? null : '/change-password';
    }
    final role = await tokens.role();
    return roleRedirect(role, location);
  },
  routes: [
    GoRoute(path: '/', builder: (context, state) => const LoackerSplash()),
    GoRoute(path: '/login', builder: (context, state) => const LoginScreen()),
    GoRoute(
      path: '/change-password',
      builder: (context, state) => const PasswordChangeScreen(),
    ),
    financeRoute(),
    tnvTrackerRoute(onCheckForUpdates),
    GoRoute(
      path: '/employee',
      builder: (context, state) => const EmployeeScreen(),
    ),
    pickAndMixRoutes(
      installedVersion: installedVersion,
      onCheckForUpdates: onCheckForUpdates,
    ),
  ],
);
