import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../domain/models.dart';

typedef DailySales =
    ({DateTime date, SalesSummary summary, List<Map<String, dynamic>> items});

typedef _GroupedSales = ({
  String date,
  String value,
  List<MapEntry<String, int>> parents,
  List<MapEntry<String, int>> children,
});

_GroupedSales _groupDailySales(
  DailySales sales,
  List<Map<String, Object?>> catalog,
) {
  final names = <Object?, String>{};
  final parents = <String, int>{};
  final children = <String, int>{};

  for (final row in catalog) {
    final name = (row['name'] as String?)?.trim();
    if (name == null || name.isEmpty) continue;
    names[row['product_id']] = name;
    final rawMeta = row['metadata_json'];
    String? role = row['role']?.toString();
    if (role == null && rawMeta is String && rawMeta.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawMeta);
        if (decoded is Map) role = decoded['role']?.toString();
      } catch (_) {
        // Ignore malformed metadata and treat as a parent product.
      }
    }
    if (role == 'CHILD') {
      children.putIfAbsent(name, () => 0);
    } else {
      parents.putIfAbsent(name, () => 0);
    }
  }

  String nameOf(Map item) {
    final name = (item['productName'] as String?)?.trim();
    if (name != null && name.isNotEmpty) return name;
    final fromCatalog = names[item['productId']]?.trim();
    if (fromCatalog != null && fromCatalog.isNotEmpty) return fromCatalog;
    final sku = item['sku']?.toString().trim();
    if (sku != null && sku.isNotEmpty) return sku;
    return 'Other';
  }

  for (final item in sales.items) {
    final parentName = nameOf(item);
    final quantity = (item['quantity'] as num?)?.toInt() ?? 0;
    if (quantity <= 0) continue;
    parents[parentName] = (parents[parentName] ?? 0) + quantity;
    final rawChildren = item['children'] as List? ?? const [];
    for (final rawChild in rawChildren) {
      if (rawChild is! Map) continue;
      final childName = nameOf(rawChild);
      final childQty = (rawChild['quantity'] as num?)?.toInt() ?? 0;
      if (childQty <= 0) continue;
      children[childName] = (children[childName] ?? 0) + childQty;
    }
  }

  final value = sales.summary.todayRevenue
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'\.?0+$'), '');
  final date = DateFormat('dd-MM-yy').format(sales.date);
  return (
    date: date,
    value: value,
    parents: parents.entries.toList(growable: false),
    children: children.entries.toList(growable: false),
  );
}

List<String> dailySalesLines(
  DailySales sales,
  List<Map<String, Object?>> catalog,
) {
  final grouped = _groupDailySales(sales, catalog);
  return [
    grouped.date,
    '',
    if (grouped.parents.isEmpty)
      'No sales recorded'
    else
      for (final entry in grouped.parents) '${entry.key} - ${entry.value}',
    if (grouped.children.isNotEmpty) ...[
      '',
      for (final entry in grouped.children) '${entry.key} - ${entry.value}',
    ],
    '',
    'Value = ₹${grouped.value}',
    'Captured in UDI app - ${grouped.date}',
  ];
}

Future<Uint8List> dailySalesImage(
  DailySales sales,
  List<Map<String, Object?>> catalog,
) async {
  final grouped = _groupDailySales(sales, catalog);
  const width = 800.0;
  const padding = 48.0;
  const brandRed = Color(0xffab1e26);
  const ink = Color(0xff1e2430);
  const muted = Color(0xff5f6675);
  const border = Color(0xffe6e2e2);
  const sectionBg = Color(0xfffcf6f6);

  TextPainter makeText(
    String text, {
    required double fontSize,
    required Color color,
    FontWeight weight = FontWeight.normal,
    double maxWidth = width - 2 * padding,
  }) => TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(color: color, fontSize: fontSize, fontWeight: weight),
    ),
    textDirection: ui.TextDirection.ltr,
  )..layout(maxWidth: maxWidth);

  final rowPaint = Paint()..color = border;
  final sectionPaint = Paint()..color = sectionBg;

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawColor(Colors.white, BlendMode.src);

  var y = padding;

  // Date header
  final datePainter = makeText(
    grouped.date,
    fontSize: 44,
    color: brandRed,
    weight: FontWeight.bold,
  );
  datePainter.paint(canvas, Offset(padding, y));
  y += datePainter.height + 16;
  datePainter.dispose();

  canvas.drawRect(
    Rect.fromLTWH(padding, y, width - 2 * padding, 3),
    Paint()..color = brandRed,
  );
  y += 28;

  double drawCard(List<MapEntry<String, int>> entries, {String? emptyText}) {
    final rowsStart = y;
    if (entries.isEmpty && emptyText != null) {
      final emptyPainter = makeText(emptyText, fontSize: 30, color: muted);
      emptyPainter.paint(canvas, Offset(padding + 20, y + 16));
      y += emptyPainter.height + 32;
      emptyPainter.dispose();
    } else {
      for (final (i, entry) in entries.indexed) {
        if (i > 0) {
          canvas.drawRect(
            Rect.fromLTWH(padding + 16, y, width - 2 * padding - 32, 1.5),
            rowPaint,
          );
        }
        final qtyPainter = makeText(
          '${entry.value}',
          fontSize: 34,
          color: entry.value == 0 ? muted : ink,
          weight: FontWeight.bold,
          maxWidth: 160,
        );
        final namePainter = makeText(
          entry.key,
          fontSize: 32,
          color: entry.value == 0 ? muted : ink,
          maxWidth: width - 2 * padding - qtyPainter.width - 64,
        );
        final rowHeight =
            (namePainter.height > qtyPainter.height
                ? namePainter.height
                : qtyPainter.height) +
            28;
        namePainter.paint(
          canvas,
          Offset(padding + 20, y + (rowHeight - namePainter.height) / 2),
        );
        qtyPainter.paint(
          canvas,
          Offset(
            width - padding - 20 - qtyPainter.width,
            y + (rowHeight - qtyPainter.height) / 2,
          ),
        );
        y += rowHeight;
        namePainter.dispose();
        qtyPainter.dispose();
      }
    }
    final card = RRect.fromRectAndRadius(
      Rect.fromLTRB(padding, rowsStart, width - padding, y),
      const Radius.circular(14),
    );
    canvas.drawRRect(
      card,
      Paint()
        ..color = border
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    return y + 26;
  }

  // Separate card for parents, separate card for children (no headings)
  y = drawCard(grouped.parents, emptyText: 'No sales recorded');
  if (grouped.children.isNotEmpty) {
    y = drawCard(grouped.children);
  }

  // Total box
  final valueLabel = makeText(
    'Value',
    fontSize: 38,
    color: brandRed,
    weight: FontWeight.bold,
    maxWidth: 200,
  );
  final valueAmount = makeText(
    '₹${grouped.value}',
    fontSize: 42,
    color: brandRed,
    weight: FontWeight.bold,
    maxWidth: width - 2 * padding - valueLabel.width - 48,
  );
  final totalHeight = valueAmount.height + 30;
  final totalRect = RRect.fromRectAndRadius(
    Rect.fromLTWH(padding, y, width - 2 * padding, totalHeight),
    const Radius.circular(14),
  );
  canvas.drawRRect(totalRect, sectionPaint);
  valueLabel.paint(
    canvas,
    Offset(padding + 20, y + (totalHeight - valueLabel.height) / 2),
  );
  valueAmount.paint(
    canvas,
    Offset(
      width - padding - 20 - valueAmount.width,
      y + (totalHeight - valueAmount.height) / 2,
    ),
  );
  y += totalHeight + 18;
  valueLabel.dispose();
  valueAmount.dispose();

  // Footer
  final footerPainter = makeText(
    'Captured in UDI app - ${grouped.date}',
    fontSize: 24,
    color: muted,
  );
  footerPainter.paint(canvas, Offset(padding, y));
  y += footerPainter.height;
  footerPainter.dispose();

  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(width.toInt(), (y + padding).ceil());
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data!.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}
