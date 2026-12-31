import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/app/router/route_guards.dart';

void main() {
  for (final entry
      in const {
        'FINANCE': '/finance',
        'PROMOTER': '/sales',
        'EMPLOYEE': '/employee',
        'PROMOTER_MANAGER': '/trackers',
        'INVENTORY_MANAGER': '/trackers',
        'ASM': '/trackers',
        'HO': '/trackers',
        'BRAND_MANAGER': '/trackers',
        'ADMIN': '/trackers',
        'SUPER_ADMIN': '/trackers',
      }.entries) {
    test(
      'Routes ${entry.key} to its own workspace without a redirect loop',
      () {
        for (final route in [
          '/',
          '/login',
          '/finance',
          '/trackers',
          '/employee',
          '/sales',
        ]) {
          expect(
            roleRedirect(entry.key, route),
            route == entry.value ? isNull : entry.value,
          );
        }
      },
    );
  }
  test('Promoters retain deep links', () {
    for (final path in [
      '/history',
      '/inventory/products',
      '/inventory/edit',
      '/back-office',
      '/profile',
    ]) {
      expect(roleRedirect('PROMOTER', path), isNull);
    }
  });
}
