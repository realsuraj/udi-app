// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../../core/network/api_client.dart';
import '../../../core/widgets/loacker_page.dart';
import '../../authentication/presentation/bloc/auth_cubit.dart';
import '../../inventory/data/inventory_sync.dart';
import '../domain/models.dart';
import '../domain/promoter_models.dart';
import 'order_card.dart';
import 'pack_sale_sheet.dart';

class WebSalesScreen extends StatefulWidget {
  const WebSalesScreen({super.key, this.history = false});
  final bool history;

  @override
  State<WebSalesScreen> createState() => _WebSalesScreenState();
}

class _WebSalesScreenState extends State<WebSalesScreen> {
  late final _api = context.read<ApiClient>();
  late var _data = _load();
  var _loadingProducts = false;

  Future<(SalesSummary, List<SaleHistory>, Map<String, String?>)>
  _load() async {
    final (summary, orders, products) =
        await (
          _api.getSummary(),
          _api.getSalesHistory(),
          _api.getProducts().catchError((Object _) => const <Product>[]),
        ).wait;
    return (
      summary,
      orders,
      {for (final product in products) product.id: product.imageUrl},
    );
  }

  void _refresh() {
    setState(() {
      _data = _load();
    });
  }

  Future<void> _record() async {
    setState(() => _loadingProducts = true);
    try {
      final products = await _api.getProducts();
      if (!mounted) return;
      if (!products.any((product) => !product.isChild)) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('No products available.')));
        return;
      }
      // A lost response can be retried safely until the cart changes.
      var key = const Uuid().v4();
      final inventory = context.read<InventorySync>();
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useRootNavigator: true,
        useSafeArea: true,
        builder:
            (_) => PackSaleSheet(
              products: products,
              initialItems: const [],
              onChanged: (_) => key = const Uuid().v4(),
              onSave: (items) async {
                try {
                  await _api.recordSaleItems(
                    items: [
                      for (final item in items)
                        {
                          'productId': item['productId']!,
                          'quantity': item['quantity']!,
                          'children': item['children'] ?? const [],
                        },
                    ],
                    idempotencyKey: key,
                  );
                } catch (_) {
                  throw StateError(
                    'Sale not confirmed. Retry or check order history.',
                  );
                }
                if (!mounted) return;
                inventory.stockChanged();
                _refresh();
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('Sale saved.')));
              },
            ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not load products. Try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _loadingProducts = false);
    }
  }

  @override
  Widget build(BuildContext context) => LoackerPage(
    title: widget.history ? 'Order history' : 'Sales',
    subtitle: widget.history ? 'All orders' : 'Today',
    leading:
        widget.history
            ? IconButton(
              tooltip: 'Sales',
              onPressed: () => context.go('/sales'),
              icon: const Icon(Icons.arrow_back),
            )
            : null,
    actions: [
      IconButton(
        tooltip: 'Refresh',
        onPressed: _refresh,
        icon: const Icon(Icons.refresh),
      ),
      IconButton(
        tooltip: 'Sign out',
        onPressed: context.read<AuthCubit>().logout,
        icon: const Icon(Icons.logout),
      ),
    ],
    child: FutureBuilder(
      future: _data,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: _refresh,
              child: const Text('Could not load sales. Retry'),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final (summary, orders, productImages) = snapshot.requireData;
        final money = NumberFormat.currency(locale: 'en_IN', symbol: '\u20b9');
        final shown = widget.history ? orders : orders.take(5).toList();
        return ListView.builder(
          padding: loackerPagePadding,
          itemCount: shown.length + 1,
          itemBuilder: (context, index) {
            if (index > 0) {
              return OrderCard(
                sale: shown[index - 1],
                productImages: productImages,
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!widget.history) ...[
                  LoackerCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          money.format(summary.todayRevenue),
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        Text('${summary.unitsSold} units sold today'),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _loadingProducts ? null : _record,
                          icon: const Icon(Icons.add),
                          label: const Text('Record a sale'),
                        ),
                      ],
                    ),
                  ),
                  Row(
                    children: [
                      const Expanded(child: Text('Recent sales')),
                      TextButton(
                        onPressed: () => context.go('/history'),
                        child: const Text('Order history'),
                      ),
                    ],
                  ),
                ],
                if (shown.isEmpty)
                  const LoackerCard(child: Text('No sales recorded.')),
              ],
            );
          },
        );
      },
    ),
  );
}
