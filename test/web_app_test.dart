import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/app/app.dart';
import 'package:promoter_kiosk/app/di/providers.dart';
import 'package:promoter_kiosk/core/network/api_client.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/inventory/data/inventory_sync.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/sales/domain/models.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/sales/domain/promoter_models.dart';

class _Api extends ApiClient {
  _Api(super.tokens);
  @override
  Future<SalesSummary> getSummary() async =>
      const SalesSummary(todayRevenue: 80, unitsSold: 2);
  @override
  Future<({double total, double today, double previous})>
  getIncentiveSummary() async => (total: 100.0, today: 20.0, previous: 80.0);
  @override
  Future<List<Product>> getProducts() async => const [];
  @override
  Future<PromoterProfile> getPromoterProfile() async => PromoterProfile(
    id: '1',
    employeeCode: '1001',
    fullName: 'Test Promoter',
    mobile: null,
    email: null,
    locationId: 'loc-1',
    locationName: 'Test Store',
    latitude: null,
    longitude: null,
    geofenceRadiusMeters: 100,
    shiftId: null,
    shiftName: 'Morning Shift',
    shiftStartsAt: '09:00',
    shiftEndsAt: '18:00',
    shiftTimezone: 'Asia/Kolkata',
    expectedMinutes: 540,
    graceMinutes: 15,
    trackingAuthorized: false,
    serverTime: DateTime.utc(2026, 12, 30, 10),
    trackingAuthorizedUntil: null,
  );
  @override
  Future<List<SaleHistory>> getSalesHistory() async => [];
  @override
  Future<void> logout(String refreshToken) async {}
}

void main() {
  testWidgets('web uses online sales and login without mobile services', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    FlutterSecureStorage.setMockInitialValues({});
    final dependencies = AppDependencies();
    addTearDown(dependencies.dispose);
    expect(dependencies.pickAndMix.inventorySync.queue, isNull);
    final tokens = dependencies.tokenStore;
    await tokens.save(
      access: 'header.eyJzdWIiOiIxIiwicm9sZSI6IlBST01PVEVSIn0.signature',
      refresh: 'refresh',
      expiresAt: DateTime.now().add(const Duration(hours: 1)).toIso8601String(),
    );
    await tester.pumpWidget(
      MultiRepositoryProvider(
        providers: [
          RepositoryProvider<TokenStore>.value(value: tokens),
          RepositoryProvider<ApiClient>.value(value: _Api(tokens)),
          RepositoryProvider<InventorySync>.value(
            value: dependencies.pickAndMix.inventorySync,
          ),
        ],
        child: const PromoterApp(),
      ),
    );
    await tester.pumpAndSettle();
    final notice = find.text('Open this app in a phone-sized window.');
    expect(notice, findsOneWidget);
    expect(find.text('Login'), findsNothing);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(find.text('Record Sales'), findsOneWidget);
    expect(find.text('Punch In'), findsOneWidget);
    await tester.tap(find.text('Punch In'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Please download the mobile application for punch in and punch out.',
      ),
      findsOneWidget,
    );
    expect(find.text('Download APK'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(800, 600);
    await tester.pumpAndSettle();
    expect(notice, findsOneWidget);
    expect(find.text('Record Sales'), findsNothing);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(find.text('Record Sales'), findsOneWidget);
    await tester.tap(find.byTooltip('More options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(find.text('Login'), findsOneWidget);
    expect(find.text('Offline Access'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  }, skip: !kIsWeb);
}
