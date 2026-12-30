import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:promoter_kiosk/app/shell/promoter_navigation.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/inventory/presentation/inventory_screen.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/sales/presentation/pages/mobile/sales_history_screen.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/sales/presentation/pages/mobile/sales_screen.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/sales/presentation/pages/web/web_sales_screen.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/sales/presentation/products_screen.dart';
import 'package:promoter_kiosk/shared/features/profile/presentation/profile_screen.dart';

import '../../core/updates/app_version.dart';

StatefulShellRoute pickAndMixRoutes({
  required Future<AppVersion?> installedVersion,
  required VoidCallback? onCheckForUpdates,
}) => StatefulShellRoute.indexedStack(
  builder:
      (context, state, navigationShell) =>
          PromoterNavigation(navigationShell: navigationShell),
  branches: [
    StatefulShellBranch(
      routes: [
        GoRoute(
          path: '/sales',
          builder:
              (context, state) =>
                  kIsWeb ? const WebSalesScreen() : const SalesScreen(),
        ),
        GoRoute(
          path: '/history',
          builder:
              (context, state) =>
                  kIsWeb
                      ? const WebSalesScreen(history: true)
                      : const SalesHistoryScreen(),
        ),
      ],
    ),
    StatefulShellBranch(
      routes: [
        GoRoute(
          path: '/inventory',
          builder: (context, state) => const InventoryScreen(),
          routes: [
            GoRoute(
              path: 'products',
              builder: (context, state) => const ProductsScreen(),
            ),
            GoRoute(
              path: 'edit',
              builder:
                  (context, state) => InventoryScreen(
                    productId: state.uri.queryParameters['product'],
                  ),
            ),
          ],
        ),
      ],
    ),
    StatefulShellBranch(
      routes: [
        GoRoute(
          path: '/back-office',
          builder: (context, state) => const InventoryScreen(backOffice: true),
        ),
      ],
    ),
    StatefulShellBranch(
      routes: [
        GoRoute(
          path: '/profile',
          builder:
              (context, state) => ProfileScreen(
                installedVersion: kIsWeb ? null : installedVersion,
                onCheckForUpdates: onCheckForUpdates,
              ),
        ),
      ],
    ),
  ],
);
