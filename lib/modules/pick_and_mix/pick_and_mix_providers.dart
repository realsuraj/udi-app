import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/network/api_client.dart';
import '../../core/security/token_store.dart';
import 'features/attendance/data/attendance_tracking_service.dart';
import 'features/inventory/data/inventory_sync.dart';
import 'features/sales/data/offline_sales_queue.dart';
import 'features/sales/data/sales_orders.dart';
import 'features/sales/presentation/products_revision.dart';

class PickAndMixDependencies {
  PickAndMixDependencies(ApiClient apiClient, TokenStore tokenStore)
    : productsRevision = ProductsRevisionCubit() {
    if (!kIsWeb) offlineQueue = OfflineSalesQueue.open();
    inventorySync = InventorySync(
      queue: kIsWeb ? null : offlineQueue,
      api: apiClient,
      tokens: tokenStore,
      onKioskStockChanged: productsRevision.increment,
    );
    if (kIsWeb) return;
    salesOrders = SalesOrders(
      queue: offlineQueue,
      api: apiClient,
      tokens: tokenStore,
    );
    attendanceTrackingService = AttendanceTrackingService(
      api: apiClient,
      tokens: tokenStore,
      queue: offlineQueue,
    );
  }

  late final Future<OfflineSalesQueue> offlineQueue;
  late final InventorySync inventorySync;
  late final SalesOrders salesOrders;
  late final AttendanceTrackingService attendanceTrackingService;
  final ProductsRevisionCubit productsRevision;

  void dispose() {
    unawaited(inventorySync.close());
    unawaited(productsRevision.close());
    if (kIsWeb) return;
    unawaited(attendanceTrackingService.stop(stopNative: false));
    unawaited(
      offlineQueue.then((queue) => queue.close()).catchError((Object _) {}),
    );
  }
}
