import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/sales/domain/models.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/sales/presentation/daily_sales_image.dart';

void main() {
  testWidgets('includes zero-count catalog parents and children separately', (
    tester,
  ) async {
    final sales = (
      date: DateTime(2026, 12, 28),
      summary: const SalesSummary(todayRevenue: 698, unitsSold: 3),
      items: <Map<String, dynamic>>[
        {'productName': 'Small Bag', 'quantity': 2},
        {'productId': 'medium', 'quantity': 1},
      ],
    );
    final catalog = <Map<String, Object?>>[
      {'product_id': 'small', 'name': 'Small Bag', 'metadata_json': '{"role":"PARENT"}'},
      {'product_id': 'medium', 'name': 'Medium Bag', 'metadata_json': '{"role":"PARENT"}'},
      {'product_id': 'large', 'name': 'Large Bag', 'metadata_json': '{"role":"PARENT"}'},
      {'product_id': 'choc', 'name': 'Chocolate', 'metadata_json': '{"role":"CHILD"}'},
    ];
    expect(dailySalesLines(sales, catalog), [
      '28-12-26',
      '',
      'Small Bag - 2',
      'Medium Bag - 1',
      'Large Bag - 0',
      '',
      'Chocolate - 0',
      '',
      'Value = ₹698',
      'Captured in UDI app - 28-12-26',
    ]);
    final png = await tester.runAsync(() => dailySalesImage(sales, catalog));
    expect(png!.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
  });

  test('separates sold parents and children without headings', () {
    final lines = dailySalesLines((
      date: DateTime(2026, 12, 28),
      summary: const SalesSummary(todayRevenue: 1397.5, unitsSold: 3),
      items: <Map<String, dynamic>>[
        {
          'productName': 'Small Tin',
          'quantity': 1,
          'children': [
            {'productName': 'Double Chocolate', 'quantity': 10},
          ],
        },
        {
          'productName': 'Small Bag',
          'quantity': 1,
          'children': [
            {'productName': 'Vanilla', 'quantity': 10},
          ],
        },
        {
          'productName': 'Tin - 25 Pieces',
          'quantity': 1,
          'children': [
            {'productName': 'Napolitaner', 'quantity': 25},
          ],
        },
      ],
    ), []);
    expect(lines, [
      '28-12-26',
      '',
      'Small Tin - 1',
      'Small Bag - 1',
      'Tin - 25 Pieces - 1',
      '',
      'Double Chocolate - 10',
      'Vanilla - 10',
      'Napolitaner - 25',
      '',
      'Value = ₹1397.5',
      'Captured in UDI app - 28-12-26',
    ]);
  });
}
