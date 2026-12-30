import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/app/app.dart';
import 'package:promoter_kiosk/app/providers.dart';
import 'package:promoter_kiosk/core/network/api_client.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/features/inventory/data/inventory_sync.dart';
import 'package:promoter_kiosk/features/sales/domain/models.dart';
import 'package:promoter_kiosk/features/sales/domain/promoter_models.dart';

class _Api extends ApiClient {
  _Api(super.tokens);
  @override
  Future<SalesSummary> getSummary() async =>
      const SalesSummary(todayRevenue: 80, unitsSold: 2);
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
    expect(dependencies.inventorySync.queue, isNull);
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
            value: dependencies.inventorySync,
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
    expect(find.text('2 units sold today'), findsOneWidget);
    tester.view.physicalSize = const Size(800, 600);
    await tester.pumpAndSettle();
    expect(notice, findsOneWidget);
    expect(find.text('Record a sale'), findsNothing);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(find.text('Record a sale'), findsOneWidget);
    await tester.tap(find.byTooltip('Sign out'));
    await tester.pumpAndSettle();
    expect(find.text('Login'), findsOneWidget);
    expect(find.text('Offline Access'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  }, skip: !kIsWeb);
}
