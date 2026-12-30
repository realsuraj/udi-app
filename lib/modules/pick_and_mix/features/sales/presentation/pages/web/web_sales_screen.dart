// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import 'package:promoter_kiosk/core/network/api_client.dart';
import 'package:promoter_kiosk/core/platform/open_external_url.dart';
import 'package:promoter_kiosk/shared/widgets/kiosk_icon.dart';
import 'package:promoter_kiosk/shared/widgets/loacker_brand.dart';
import 'package:promoter_kiosk/shared/widgets/loacker_dashboard.dart';
import 'package:promoter_kiosk/shared/widgets/loacker_page.dart';
import 'package:promoter_kiosk/shared/widgets/share_image_button.dart';
import 'package:promoter_kiosk/shared/widgets/shimmer_loading.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/attendance/presentation/kiosk_coordinates_dialog.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/attendance/presentation/kiosk_presence_timers.dart';
import 'package:promoter_kiosk/shared/features/authentication/presentation/bloc/auth_cubit.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/inventory/data/inventory_sync.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/sales/domain/models.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/sales/domain/promoter_models.dart';
import '../../daily_sales_image.dart';
import '../../order_card.dart';
import '../../pack_sale_sheet.dart';

const _androidApkDownloadUrl =
    'https://github.com/realsuraj/promoter_app/releases/latest/download/Promoter-Presence.apk';

typedef _WebSalesData = ({
  PromoterProfile? profile,
  SalesSummary summary,
  List<SaleHistory> orders,
  List<Product> products,
  Map<String, String?> productImages,
});

/// Phone-matched Sales UI for Flutter Web (online-only, no local database).
/// Punch in / punch out prompts the promoter to download the mobile app.
class WebSalesScreen extends StatefulWidget {
  const WebSalesScreen({super.key, this.history = false});
  final bool history;

  @override
  State<WebSalesScreen> createState() => _WebSalesScreenState();
}

class _WebSalesScreenState extends State<WebSalesScreen> {
  late final _api = context.read<ApiClient>();
  late Future<_WebSalesData> _data = _load();
  var _loadingProducts = false;
  var _findingCoordinates = false;

  Future<_WebSalesData> _load() async {
    final (summary, incentives, orders, products, profile) =
        await (
          _api.getSummary(),
          _api
              .getIncentiveSummary()
              .then<({double total, double today, double previous})?>(
                (value) => value,
              )
              .catchError((Object _) => null),
          _api.getSalesHistory(),
          _api.getProducts().catchError((Object _) => const <Product>[]),
          _api
              .getPromoterProfile()
              .then<PromoterProfile?>((value) => value)
              .catchError((Object _) => null),
        ).wait;
    final enrichedSummary = SalesSummary(
      todayRevenue: summary.todayRevenue,
      unitsSold: summary.unitsSold,
      incentiveAmount: incentives?.total ?? summary.incentiveAmount ?? 0,
      todayIncentiveAmount:
          incentives?.today ?? summary.todayIncentiveAmount ?? 0,
      previousIncentiveAmount:
          incentives?.previous ?? summary.previousIncentiveAmount ?? 0,
    );
    return (
      profile: profile,
      summary: enrichedSummary,
      orders: orders,
      products: products,
      productImages: {
        for (final product in products) product.id: product.imageUrl,
      },
    );
  }

  void _refresh() {
    setState(() {
      _data = _load();
    });
  }

  Future<void> _showMobileAppAlert({
    String title = 'Download mobile app',
    String message =
        'Please download the mobile application for punch in and punch out.',
  }) => showDialog<void>(
    context: context,
    builder:
        (dialogContext) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          icon: Container(
            width: 52,
            height: 52,
            decoration: const BoxDecoration(
              color: Color(0xFFFFE5E0),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.smartphone_rounded,
              color: loackerRed,
              size: 28,
            ),
          ),
          title: Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: loackerInk,
            ),
          ),
          content: Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 14.5,
              color: Color(0xFF626578),
              height: 1.45,
            ),
          ),
          actionsAlignment: MainAxisAlignment.center,
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Close'),
            ),
            FilledButton.icon(
              onPressed: () {
                final opened = openExternalUrl(_androidApkDownloadUrl);
                if (!opened) {
                  unawaited(
                    Clipboard.setData(
                      const ClipboardData(text: _androidApkDownloadUrl),
                    ),
                  );
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Download link copied.')),
                  );
                }
              },
              icon: const Icon(Icons.download_rounded, size: 18),
              label: const Text('Download APK'),
            ),
          ],
        ),
  );

  bool _isToday(DateTime value) {
    final local = value.toLocal();
    final now = DateTime.now();
    return local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
  }

  DailySales _todaySalesFrom(List<SaleHistory> orders, SalesSummary summary) {
    final todayOrders = orders.where((sale) => _isToday(sale.createdAt));
    final items = <Map<String, dynamic>>[];
    var revenue = 0.0;
    var units = 0;
    for (final sale in todayOrders) {
      if (sale.status == 'REJECTED') continue;
      for (final item in sale.items) {
        items.add({
          'productId': item.productId ?? '',
          'productName': item.productName,
          'sku': item.sku,
          'quantity': item.quantity,
          'unitPrice': item.unitPrice,
          'totalAmount': item.totalAmount,
          'children': item.children,
        });
        units += item.quantity;
        revenue += item.totalAmount;
      }
    }
    return (
      date: DateTime.now(),
      summary: SalesSummary(
        todayRevenue: revenue > 0 ? revenue : summary.todayRevenue,
        unitsSold: units > 0 ? units : summary.unitsSold,
      ),
      items: items,
    );
  }

  List<Map<String, Object?>> _catalogRows(List<Product> products) => [
    for (final product in products)
      {
        'product_id': product.id,
        'name': product.name,
        'role': product.role,
      },
  ];

  Future<String> _loadDailySalesText() async {
    final data = await _data;
    return dailySalesLines(
      _todaySalesFrom(data.orders, data.summary),
      _catalogRows(data.products),
    ).join('\n');
  }

  Future<Uint8List> _loadDailySalesImage() async {
    final data = await _data;
    return dailySalesImage(
      _todaySalesFrom(data.orders, data.summary),
      _catalogRows(data.products),
    );
  }

  Future<void> _openLocation() async {
    if (_findingCoordinates) return;
    setState(() => _findingCoordinates = true);
    try {
      final profile = await _api.getPromoterProfile();
      if (!mounted) return;
      await showCurrentLocationSheet(context, profile);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not open current location. Try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _findingCoordinates = false);
    }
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
  Widget build(BuildContext context) {
    if (widget.history) {
      return LoackerPage(
        title: 'Order history',
        subtitle: 'All orders',
        leading: IconButton(
          tooltip: 'Sales',
          onPressed: () => context.go('/sales'),
          icon: const Icon(Icons.arrow_back),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
        child: FutureBuilder<_WebSalesData>(
          future: _data,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: TextButton(
                  onPressed: _refresh,
                  child: const Text('Could not load orders. Retry'),
                ),
              );
            }
            if (!snapshot.hasData) {
              return const Padding(
                padding: loackerPagePadding,
                child: ShimmerCardRows(label: 'Loading orders', count: 3),
              );
            }
            final data = snapshot.requireData;
            if (data.orders.isEmpty) {
              return const Padding(
                padding: loackerPagePadding,
                child: LoackerCard(child: Text('No sales recorded.')),
              );
            }
            return RefreshIndicator(
              onRefresh: () async => _refresh(),
              child: ListView.builder(
                padding: loackerPagePadding,
                itemCount: data.orders.length,
                itemBuilder:
                    (_, index) => OrderCard(
                      sale: data.orders[index],
                      productImages: data.productImages,
                    ),
              ),
            );
          },
        ),
      );
    }

    return LoackerPage(
      title: 'Sales',
      actions: [
        ShareImageButton(
          label: "Share today's sales",
          color: Colors.white,
          fileName: 'UDI-sales.png',
          load: _loadDailySalesImage,
          loadText: _loadDailySalesText,
        ),
        IconButton(
          tooltip: 'Refresh',
          onPressed: _refresh,
          icon: const Icon(Icons.refresh),
        ),
        PopupMenuButton<String>(
          tooltip: 'More options',
          onSelected: (action) {
            switch (action) {
              case 'history':
                context.go('/history');
              case 'logout':
                context.read<AuthCubit>().logout();
            }
          },
          itemBuilder:
              (_) => const [
                PopupMenuItem(value: 'history', child: Text('Order history')),
                PopupMenuItem(value: 'logout', child: Text('Sign out')),
              ],
        ),
      ],
      child: RefreshIndicator(
        onRefresh: () async {
          _refresh();
          try {
            await _data;
          } catch (_) {}
        },
        child: FutureBuilder<_WebSalesData>(
          future: _data,
          builder:
              (context, snapshot) => LoackerHomeLayout(
                headerBuilder:
                    (compact) => _WebLocationHeader(
                      profile: snapshot.data?.profile,
                      loading: !snapshot.hasData && !snapshot.hasError,
                      compact: compact,
                      findingCoordinates: _findingCoordinates,
                      onOpenLocation: _openLocation,
                      onMobileOnlyAction: _showMobileAppAlert,
                    ),
                punchBuilder:
                    (height, compact) => _webAttendancePunchCard(
                      tileHeight: height,
                      compact: compact,
                    ),
                summary:
                    snapshot.hasError
                        ? _WebLoadError(onRetry: _refresh)
                        : !snapshot.hasData
                        ? const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 4,
                          ),
                          child: ShimmerLoading(
                            label: 'Loading sales summary',
                            child: ShimmerBar(height: 56, radius: 16),
                          ),
                        )
                        : _WebSummarySection(
                          summary: snapshot.requireData.summary,
                        ),
                action: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: _loadingProducts ? null : _record,
                    icon: const KioskIcon('plus', size: 22, color: Colors.white),
                    label: Text(
                      _loadingProducts ? 'Loading…' : 'Record Sales',
                    ),
                  ),
                ),
                recentSales: _todaySalesSection(snapshot),
              ),
        ),
      ),
    );
  }

  Widget _webAttendancePunchCard({
    double tileHeight = 104,
    bool compact = false,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (!compact) ...[
        Row(
          children: [
            const Expanded(
              child: Text(
                'Attendance',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: loackerInk,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: const Color(0xFFF0F1F3),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                'Mobile app required',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF686E7C),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
      ],
      IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: LoackerPunchTile(
                height: tileHeight,
                filled: true,
                label: 'Punch In',
                subtitle: '00:00:00',
                onPressed: () => unawaited(_showMobileAppAlert()),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: LoackerPunchTile(
                height: tileHeight,
                filled: false,
                label: 'Punch Out',
                subtitle: '00:00:00',
                onPressed: () => unawaited(_showMobileAppAlert()),
              ),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _todaySalesSection(AsyncSnapshot<_WebSalesData> snapshot) => Column(
    key: const ValueKey('home-recent-sales'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          const Expanded(
            child: Text(
              "Today's Sales",
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: loackerInk,
              ),
            ),
          ),
          ShareImageButton(
            label: "Share today's sales",
            text: 'Share',
            color: loackerRed,
            fileName: 'UDI-sales.png',
            load: _loadDailySalesImage,
            loadText: _loadDailySalesText,
          ),
        ],
      ),
      if (snapshot.hasError)
        const LoackerCard(child: Text('Could not load recent sales.'))
      else if (!snapshot.hasData)
        const ShimmerCardRows(label: "Loading today's sales", count: 2)
      else
        Builder(
          builder: (_) {
            final todayOrders =
                snapshot.requireData.orders
                    .where((sale) => _isToday(sale.createdAt))
                    .toList(growable: false);
            if (todayOrders.isEmpty) {
              return const LoackerCard(child: Text('No sales recorded today.'));
            }
            final shownOrders = todayOrders.take(4).toList(growable: false);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LoackerCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (var i = 0; i < shownOrders.length; i++) ...[
                        if (i > 0) const Divider(height: 1),
                        _WebRecentSaleRow(sale: shownOrders[i]),
                      ],
                    ],
                  ),
                ),
                if (todayOrders.length > 4)
                  Align(
                    alignment: Alignment.center,
                    child: TextButton(
                      onPressed: () => context.go('/history'),
                      child: const Text('Show More'),
                    ),
                  ),
              ],
            );
          },
        ),
    ],
  );
}

class _WebLocationHeader extends StatelessWidget {
  const _WebLocationHeader({
    required this.profile,
    required this.loading,
    required this.compact,
    required this.findingCoordinates,
    required this.onOpenLocation,
    required this.onMobileOnlyAction,
  });

  final PromoterProfile? profile;
  final bool loading;
  final bool compact;
  final bool findingCoordinates;
  final VoidCallback onOpenLocation;
  final Future<void> Function({String title, String message})
  onMobileOnlyAction;

  String _shiftLabel(PromoterProfile profile) {
    String? formatTime(String? input) {
      if (input == null) return null;
      final parts = input.split(':');
      final hour = int.tryParse(parts.first);
      final minute = parts.length > 1 ? int.tryParse(parts[1]) : null;
      if (hour == null || minute == null) return input;
      return DateFormat('hh:mm a').format(DateTime(2000, 1, 1, hour, minute));
    }

    final start = formatTime(profile.shiftStartsAt);
    final end = formatTime(profile.shiftEndsAt);
    if (start == null || end == null) {
      return profile.shiftName ?? 'No shift assigned';
    }
    return '$start \u2013 $end';
  }

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    elevation: 1,
    shadowColor: const Color(0x23192134),
    surfaceTintColor: Colors.transparent,
    color: Colors.white,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: Color(0xFFE4DEDC)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFFFEFEF), Color(0xFFFFFBF9)],
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(height: 5, color: loackerRed),
              Padding(
                padding: EdgeInsets.all(compact ? 12 : 16),
                child: _identity(),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: Color(0xFFF0DEDC))),
          ),
          child: LoackerShortcutRow(
            actions: [
              LoackerShortcut(
                icon: Icons.coffee_outlined,
                label: 'Take Break',
                description: 'Use the mobile app to take a break',
                onPressed:
                    () => unawaited(
                      onMobileOnlyAction(
                        title: 'Download mobile app',
                        message:
                            'Please download the mobile application for punch in, punch out, and breaks.',
                      ),
                    ),
              ),
              LoackerShortcut(
                icon: Icons.warning_amber_rounded,
                label: 'Report Issue',
                description: 'Use the mobile app to report an issue',
                onPressed:
                    () => unawaited(
                      onMobileOnlyAction(
                        title: 'Download mobile app',
                        message:
                            'Please download the mobile application to report an issue with photos.',
                      ),
                    ),
              ),
              LoackerShortcut(
                icon: Icons.add_a_photo_outlined,
                label: 'Attendance Photo',
                description: 'Use the mobile app for attendance photos',
                onPressed:
                    () => unawaited(
                      onMobileOnlyAction(
                        title: 'Download mobile app',
                        message:
                            'Please download the mobile application for punch in, punch out, and attendance photos.',
                      ),
                    ),
              ),
            ],
          ),
        ),
        Container(
          padding: EdgeInsets.symmetric(
            horizontal: 10,
            vertical: compact ? 8 : 11,
          ),
          decoration: const BoxDecoration(
            color: Color(0xFFFFF5F4),
            border: Border(top: BorderSide(color: Color(0xFFF0DEDC))),
          ),
          child: const KioskTimerRow(),
        ),
      ],
    ),
  );

  Widget _identity() {
    final data = profile;
    if (loading) {
      return ShimmerLoading(
        label: 'Loading working location',
        child: Row(
          children: [
            ShimmerBar(
              width: compact ? 62 : 78,
              height: compact ? 80 : 100,
              radius: 10,
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ShimmerBar(width: 54, height: 11),
                  SizedBox(height: 5),
                  ShimmerBar(width: 150, height: 21),
                  SizedBox(height: 8),
                  ShimmerBar(width: 125, height: 14),
                  SizedBox(height: 5),
                  ShimmerBar(width: 100, height: 13),
                ],
              ),
            ),
          ],
        ),
      );
    }
    if (data == null) {
      return const LoackerLocationRow(
        icon: Icons.location_on_outlined,
        label: 'Working location',
        value: 'Unavailable',
      );
    }
    return LoackerGreeting(
      name: data.fullName,
      profilePhotoUrl: data.profilePhotoUrl,
      compact: compact,
      trailing: const SizedBox.shrink(),
      details: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LoackerLocationRow(
            icon: Icons.location_on_outlined,
            label: 'Working Location',
            value:
                data.locationCity?.trim().isNotEmpty == true
                    ? data.locationCity!.trim()
                    : data.locationName ?? 'No kiosk assigned',
          ),
          SizedBox(height: compact ? 5 : 7),
          Row(
            children: [
              const SizedBox(
                width: 16,
                child: Icon(
                  Icons.calendar_today_outlined,
                  size: 16,
                  color: loackerRed,
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  _shiftLabel(data),
                  semanticsLabel: 'Shift: ${_shiftLabel(data)}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (data.hasAssignedKioskCoordinates &&
                  data.coordinateRequestStatus == 'APPROVED')
                const Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: Tooltip(
                    message: 'Kiosk coordinates approved by admin',
                    child: Icon(
                      Icons.verified,
                      size: 15,
                      color: Color(0xFF37852C),
                    ),
                  ),
                ),
            ],
          ),
          SizedBox(height: compact ? 7 : 9),
          Semantics(
            button: true,
            label: 'Open get current location',
            child: Material(
              color: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: const BorderSide(color: Color(0xFFEACFC9)),
              ),
              elevation: 0.5,
              shadowColor: const Color(0x1F192134),
              child: InkWell(
                onTap: findingCoordinates ? null : onOpenLocation,
                borderRadius: BorderRadius.circular(20),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 9 : 11,
                    vertical: compact ? 4 : 5,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (findingCoordinates)
                        const SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: loackerRed,
                          ),
                        )
                      else
                        const Icon(
                          Icons.my_location_rounded,
                          size: 14,
                          color: loackerRed,
                        ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          findingCoordinates
                              ? 'Opening location…'
                              : 'Get current location',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: loackerInk,
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      const Icon(
                        Icons.chevron_right_rounded,
                        size: 15,
                        color: loackerRed,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WebRecentSaleRow extends StatelessWidget {
  const _WebRecentSaleRow({required this.sale});

  final SaleHistory sale;

  @override
  Widget build(BuildContext context) {
    final title =
        sale.items.isEmpty
            ? 'Sale'
            : sale.items.map((item) => item.productName).join(', ');
    final quantity = sale.items.fold<int>(
      0,
      (total, item) => total + item.quantity,
    );
    final amount = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '\u20B9',
      decimalDigits: 2,
    ).format(sale.totalAmount);
    final status = switch (sale.status) {
      'SYNCED' || 'CONFIRMED' => 'Synced',
      'PENDING' => 'Pending sync',
      _ => sale.status.replaceAll('_', ' '),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFFFFEEEB),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(
              Icons.receipt_long_outlined,
              size: 20,
              color: loackerRed,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${DateFormat('dd MMM, hh:mm a').format(sale.createdAt.toLocal())} \u00B7 $quantity ${quantity == 1 ? 'unit' : 'units'}',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF737686),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  amount,
                  textAlign: TextAlign.end,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  status,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color:
                        status == 'Synced'
                            ? const Color(0xFF276720)
                            : const Color(0xFF916000),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _WebSummarySection extends StatelessWidget {
  const _WebSummarySection({required this.summary});
  final SalesSummary summary;

  @override
  Widget build(BuildContext context) {
    final money = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '\u20B9',
      decimalDigits: 0,
    );
    final total = summary.incentiveAmount ?? 0;
    final today = summary.todayIncentiveAmount ?? 0;
    final hasTotal = total > 0;
    const green = Color(0xFF276720);
    const greenTint = Color(0xFFE8F5E9);
    const labelStyle = TextStyle(
      fontSize: 11,
      color: Color(0xFF6E7181),
      fontWeight: FontWeight.w500,
    );

    return LayoutBuilder(
      builder: (context, bounds) {
        final compact = bounds.maxHeight < 76;
        final dividerHeight = compact ? 28.0 : 34.0;

        Widget divider() => Container(
          width: 1,
          height: dividerHeight,
          margin: const EdgeInsets.symmetric(horizontal: 10),
          color: const Color(0xFFECE6E4),
        );

        return Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFEAE3E1)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0A000000),
                blurRadius: 10,
                offset: Offset(0, 3),
              ),
            ],
          ),
          padding: EdgeInsets.symmetric(
            horizontal: 12,
            vertical:
                bounds.maxHeight < 54
                    ? 2
                    : compact
                    ? 5
                    : 8,
          ),
          child: Row(
            children: [
              Container(
                width: compact ? 36 : 42,
                height: compact ? 36 : 42,
                decoration: BoxDecoration(
                  color: hasTotal ? greenTint : const Color(0xFFFFEEEB),
                  borderRadius: BorderRadius.circular(11),
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.emoji_events_outlined,
                  size: compact ? 20 : 23,
                  color: hasTotal ? green : loackerRed,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Total Incentive',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: labelStyle,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      money.format(total),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: compact ? 18 : 21,
                        fontWeight: FontWeight.w800,
                        height: 1.1,
                        color: hasTotal ? green : loackerInk,
                      ),
                    ),
                  ],
                ),
              ),
              divider(),
              Expanded(
                flex: 3,
                child: Row(
                  children: [
                    Container(
                      width: compact ? 36 : 42,
                      height: compact ? 36 : 42,
                      decoration: BoxDecoration(
                        color: greenTint,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.trending_up_rounded,
                        size: compact ? 20 : 23,
                        color: green,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Today Incentive',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: labelStyle,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            today > 0
                                ? '+${money.format(today)}'
                                : money.format(0),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: compact ? 18 : 21,
                              fontWeight: FontWeight.w800,
                              height: 1.1,
                              color: green,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _WebLoadError extends StatelessWidget {
  const _WebLoadError({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        children: [
          const Icon(Icons.cloud_off_outlined, size: 22),
          const SizedBox(width: 10),
          const Expanded(
            child: Tooltip(
              message: 'Could not reach the service. Check your connection.',
              child: Text(
                'Could not reach the service. Check your connection.',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Try again',
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
    ),
  );
}
