import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../core/network/api_client.dart';
import '../modules/tnv_tracker/features/tracking/data/tracker_cache.dart';
import '../core/security/token_store.dart';
import '../modules/pick_and_mix/features/attendance/data/attendance_tracking_service.dart';
import '../modules/pick_and_mix/features/inventory/data/inventory_sync.dart';
import '../modules/pick_and_mix/features/sales/data/sales_orders.dart';
import '../modules/pick_and_mix/features/sales/presentation/products_revision.dart';
import '../shared/features/authentication/data/offline_access_service.dart';
import 'app.dart';
import 'di/providers.dart';

void bootstrap() {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    for (final file in [
      'LICENSE',
      'NOTICE-SOURCES.txt',
      'NOTICE-4-72-Clausula-Licencia-Abierta.txt',
      'NOTICE-pc_rebuild_7-distribution-notices.txt',
      'NOTICE-Posti-postal-code-terms.txt',
      'NOTICE-Unicode-3.0.txt',
    ]) {
      yield LicenseEntryWithLineBreaks([
        'Country State City data',
      ], await rootBundle.loadString('assets/india_locations/$file'));
    }
  });
  final dependencies = AppDependencies();
  runApp(
    MultiRepositoryProvider(
      providers: [
        RepositoryProvider<TokenStore>.value(value: dependencies.tokenStore),
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
          RepositoryProvider<TrackerDatabase>(create: (_) => TrackerDatabase()),
        RepositoryProvider<ApiClient>.value(value: dependencies.apiClient),
        if (!kIsWeb)
          RepositoryProvider<SalesOrders>.value(
            value: dependencies.pickAndMix.salesOrders,
          ),
        RepositoryProvider<InventorySync>.value(
          value: dependencies.pickAndMix.inventorySync,
        ),
        if (!kIsWeb)
          RepositoryProvider<OfflineAccessService>.value(
            value: dependencies.offlineAccessService!,
          ),
        if (!kIsWeb)
          RepositoryProvider<AttendanceTrackingService>.value(
            value: dependencies.pickAndMix.attendanceTrackingService,
          ),
        RepositoryProvider<ProductsRevisionCubit>.value(
          value: dependencies.pickAndMix.productsRevision,
        ),
      ],
      child: _DependenciesLifecycle(
        dependencies: dependencies,
        child: const PromoterApp(),
      ),
    ),
  );
}

class _DependenciesLifecycle extends StatefulWidget {
  const _DependenciesLifecycle({
    required this.dependencies,
    required this.child,
  });
  final AppDependencies dependencies;
  final Widget child;
  @override
  State<_DependenciesLifecycle> createState() => _DependenciesLifecycleState();
}

class _DependenciesLifecycleState extends State<_DependenciesLifecycle> {
  @override
  void dispose() {
    widget.dependencies.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
