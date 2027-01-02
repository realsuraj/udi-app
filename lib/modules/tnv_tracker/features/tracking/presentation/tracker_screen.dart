// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:typed_data';
import 'package:connectivity_plus/connectivity_plus.dart';
import '../data/tracker_cache.dart';
import '../data/display_photos.dart';
import 'package:promoter_kiosk/shared/photos/photo_compression.dart';
import '../data/tracker_data.dart';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show FilteringTextInputFormatter, SystemUiOverlayStyle;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import 'package:promoter_kiosk/core/network/api_client.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/core/updates/app_version.dart';
import 'package:promoter_kiosk/shared/widgets/kiosk_icon.dart';
import 'package:promoter_kiosk/shared/widgets/loacker_brand.dart';
import 'package:promoter_kiosk/shared/widgets/loacker_dashboard.dart';
import 'package:promoter_kiosk/shared/widgets/loacker_page.dart';
import 'package:promoter_kiosk/shared/features/authentication/presentation/bloc/auth_cubit.dart';
import 'india_location_fields.dart';
import 'tracker_dashboard_widgets.dart';

const _ink = Color(0xFF192134);
const _muted = Color(0xFF64748B);
const _canvas = Color(0xFFF8F7F9);
const _line = Color(0xFFE2E5EA);

Color _statusColor(String status) => switch (status) {
  'Planned' => const Color(0xFF986008),
  'Live' => const Color(0xFF167448),
  'Completed' => const Color(0xFF236099),
  _ => const Color(0xFFB32632),
};

String _dateRange(Map<String, dynamic> row) {
  final start = DateTime.parse(row['start']);
  final end = DateTime.parse(row['end']);
  final format = DateFormat('d MMM');
  return start == end
      ? format.format(start)
      : '${format.format(start)} – ${format.format(end)}';
}

String _activityError(Object error, String fallback) {
  if (error is StateError) return error.message;
  if (error is DioException) {
    final body = error.response?.data;
    if (body is Map) {
      final detail = body['detail'] ?? body['message'];
      if (detail is String && detail.isNotEmpty) return detail;
    }
    if (error.response?.statusCode == 409)
      return 'Activity changed. Refresh and try again.';
    if (error.response?.statusCode == 403)
      return 'You do not have permission to change this activity.';
  }
  return fallback;
}

Future<bool> _confirmDeleteActivity(
  BuildContext context,
  TrackerData api,
  String tracker,
  Map<String, dynamic> row,
) async {
  final label = tracker == 'travel' ? 'visit' : 'display';
  final confirmed = await showDialog<bool>(
    context: context,
    builder:
        (context) => AlertDialog(
          title: Text('Delete $label?'),
          content: Text('Remove this $label from your schedule and summaries?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete'),
            ),
          ],
        ),
  );
  if (confirmed != true || !context.mounted) return false;
  try {
    await api.deleteTracker(tracker, row);
    return true;
  } catch (error) {
    if (context.mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _activityError(error, 'Could not delete $label. Try again.'),
          ),
        ),
      );
    return false;
  }
}

bool _personalTracker(String role) =>
    ApiClient.mobileTracker &&
    const {'ASM', 'BRAND_MANAGER', 'HO'}.contains(role);

class TrackerScreen extends StatefulWidget {
  const TrackerScreen({super.key, this.onCheckForUpdates});

  final VoidCallback? onCheckForUpdates;

  @override
  State<TrackerScreen> createState() => _TrackerScreenState();
}

class _TrackerScreenState extends State<TrackerScreen> {
  late TrackerData repository;
  Timer? retryTimer, photoTimer;
  StreamSubscription<List<ConnectivityResult>>? network;
  AppLifecycleListener? lifecycle;
  bool syncing = false;
  bool syncAgain = false;
  bool refreshFailed = false;
  int pending = 0;
  int rejected = 0;

  Future<void> reloadLocal() async {
    if (!mounted) return;
    await Future.wait([load(), loadHome()]);
    final queue = await repository.cache?.pending();
    if (mounted && queue != null) {
      setState(() {
        pending = queue.length;
        rejected = queue.where((op) => op['problem'] != null).length;
      });
    }
  }

  Future<void> afterChange() async {
    await reloadLocal();
    if (mounted && repository.cache != null) unawaited(retry());
  }

  Future<void> retry() async {
    if (!mounted || repository.cache == null) return;
    if (syncing) {
      syncAgain = true;
      return;
    }
    setState(() => syncing = true);
    try {
      final links = await Connectivity().checkConnectivity();
      repository.online = links.any((link) => link != ConnectivityResult.none);
      if (repository.online && mounted) {
        await repository.sync();
        if (mounted) {
          await repository.refresh({DateTime.now().year, month.year});
        }
        refreshFailed = false;
      }
    } catch (_) {
      refreshFailed = true;
    } finally {
      if (mounted) {
        await reloadLocal();
        if (mounted) setState(() => syncing = false);
        if (syncAgain) {
          syncAgain = false;
          unawaited(retry());
        }
      }
    }
  }

  Future<void> refreshPage() async {
    if (repository.cache != null) return retry();
    if (selectedTab == 0) return loadHome();
    return load();
  }

  Future<void> showUploads() async {
    final cache = repository.cache!;
    final queue = await cache.pending();
    if (!mounted) return;
    final discard = await showDialog<String>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: Text(!repository.online ? 'Offline' : 'Tracker sync'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (queue.isEmpty)
                  Text(
                    refreshFailed
                        ? 'Could not refresh. Please retry.'
                        : 'No changes waiting to upload.',
                  ),
                for (final op in queue)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${op['removing'] == 1 ? 'Delete • ' : ''}${cache.decode(op)['store'] ?? cache.decode(op)['purpose']}',
                    ),
                    subtitle: Text(
                      op['problem']?.toString() ??
                          'Saved on this device • Waiting to upload',
                    ),
                    trailing:
                        op['problem'] == null
                            ? null
                            : IconButton(
                              tooltip: 'Discard local change',
                              icon: const Icon(Icons.undo),
                              onPressed:
                                  () => Navigator.pop(context, op['operation']),
                            ),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Close'),
              ),
              TextButton(
                onPressed: () {
                  Navigator.pop(context);
                  unawaited(retry());
                },
                child: const Text('Retry'),
              ),
            ],
          ),
    );
    if (discard == null || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Discard this local change?'),
            content: const Text(
              'Any unsynced edits and photo for this record will be lost.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Discard'),
              ),
            ],
          ),
    );
    if (confirmed == true) {
      await cache.discard(discard);
      await afterChange();
    }
  }

  final search = TextEditingController();
  String tracker = 'visibility';
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  String role = '';
  String loginName = '';
  String customName = '';
  int selectedTab = 0;
  String accountId = '';
  String defaultZone = '', defaultCity = '';
  bool notificationsEnabled = true;
  bool savingPreferences = false;
  late final Future<AppVersion?> appVersion = AppVersion.installed();
  Map<String, dynamic>? homeTravel, homeVisibility;
  bool homeLoading = false;
  bool homeError = false;
  int homeRequest = 0;
  String brand = '', city = '', asm = '', status = '';
  bool travelFullYear = false;
  bool visibilityFullYear = false;
  Map<String, dynamic>? data;
  Object? error;
  int request = 0;

  bool get travel => tracker == 'travel';
  bool get allYear => travel ? travelFullYear : visibilityFullYear;
  bool get personal => _personalTracker(role);

  Map<String, dynamic> scoped(Map<String, dynamic> result) {
    if (!personal) return result;
    return {
      ...result,
      'rows':
          (result['rows'] as List? ?? [])
              .where((row) => accountId.isNotEmpty && row['asmId'] == accountId)
              .toList(),
      'people': [
        {'id': accountId, 'name': loginName},
      ],
    };
  }

  bool get isAsm => role == 'ASM';
  bool get canSeeStoreAndVisitTabs => const {
    'PROMOTER_MANAGER',
    'INVENTORY_MANAGER',
    'ASM',
    'HO',
    'BRAND_MANAGER',
    'ADMIN',
    'SUPER_ADMIN',
  }.contains(role);
  bool get canEditTravel =>
      personal || isAsm || const {'HO', 'ADMIN', 'SUPER_ADMIN'}.contains(role);
  bool get canEditVisibility => canEditTravel || role == 'BRAND_MANAGER';
  bool get canEditCurrentTracker => travel ? canEditTravel : canEditVisibility;
  bool canEditRow(Map<String, dynamic> row, String target) {
    if (row['canEdit'] is bool) return row['canEdit'] == true;
    if (isAsm) return row['asmId'] == accountId;
    return target == 'travel' ? canEditTravel : canEditVisibility;
  }

  bool canDeleteRow(Map<String, dynamic> row) =>
      row['canDelete'] == true ||
      (row['canDelete'] == null && role == 'SUPER_ADMIN');
  List<String> get statuses =>
      travel
          ? ['Planned', 'Completed', 'Cancelled']
          : ['Planned', 'Live', 'Completed', 'Not executed'];
  List<Map<String, dynamic>> get rows =>
      (data?['rows'] as List? ?? []).cast<Map<String, dynamic>>();

  @override
  void initState() {
    super.initState();
    initialize();
  }

  @override
  void dispose() {
    retryTimer?.cancel();
    photoTimer?.cancel();
    network?.cancel();
    lifecycle?.dispose();
    search.dispose();
    super.dispose();
  }

  Future<void> initialize() async {
    final tokens = context.read<TokenStore>();
    final api = context.read<ApiClient>();
    final database = context.read<TrackerDatabase?>();
    final current = await tokens.role();
    final name = await tokens.lastLoginName();
    final owner = await tokens.userId();
    final preferences =
        owner == null
            ? <String, dynamic>{}
            : await tokens.trackerPreferences(owner);
    TrackerCache? cache;
    if (database != null && owner != null && _personalTracker(current)) {
      try {
        cache = TrackerCache(await database.database, owner);
      } catch (_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Device storage unavailable. Only online saves are available.',
            ),
          ),
        );
      }
    }
    if (!mounted) return;
    repository = TrackerData(api, cache);
    setState(() {
      role = current;
      loginName = name ?? '';
      customName = preferences['displayName']?.toString().trim() ?? '';
      accountId = owner ?? '';
      notificationsEnabled = preferences['notifications'] != false;
      defaultZone = preferences['zone']?.toString() ?? '';
      defaultCity = preferences['city']?.toString() ?? '';
      if (!canSeeStoreAndVisitTabs) selectedTab = 2;
    });
    if (cache == null || await cache.read('travel', month.year) != null) {
      await reloadLocal();
    }
    if (!mounted || cache == null) return;
    network = Connectivity().onConnectivityChanged.listen(
      (_) => unawaited(retry()),
    );
    lifecycle = AppLifecycleListener(onResume: () => unawaited(retry()));
    retryTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          (pending > rejected || refreshFailed || !repository.online))
        unawaited(retry());
    });
    await retry();
  }

  Future<void> loadHome() async {
    final id = ++homeRequest;
    setState(() {
      homeLoading = true;
      homeError = false;
    });
    final api = repository;
    final year = DateTime.now().year;
    try {
      final results = await Future.wait([
        api.tracker('travel', year),
        api.tracker('visibility', year),
      ]);
      if (mounted && id == homeRequest)
        setState(() {
          homeTravel = scoped(results[0]);
          homeVisibility = scoped(results[1]);
          homeLoading = false;
        });
    } catch (_) {
      if (mounted && id == homeRequest)
        setState(() {
          homeLoading = false;
          homeError = true;
        });
    }
  }

  Future<void> load() async {
    final id = ++request;
    setState(() {
      data = null;
      error = null;
    });
    try {
      final result = await repository.tracker(tracker, month.year);
      if (mounted && id == request) {
        setState(() => data = scoped(result));
        watchPhotoExpiry();
      }
    } catch (e) {
      if (mounted && id == request) setState(() => error = e);
    }
  }

  Future<void> changeTracker(String value) async {
    if (tracker == value) return;
    FocusScope.of(context).unfocus();
    setState(() {
      tracker = value;
      brand = city = asm = status = '';
    });
    await load();
  }

  Future<void> selectTab(int index) async {
    setState(() => selectedTab = index);
    if (index == 0 && !homeLoading) await loadHome();
    if (index != 1 && index != 2) return;
    final target = index == 1 ? 'travel' : 'visibility';
    if (tracker != target) {
      await changeTracker(target);
    } else if (data == null && error == null) {
      await load();
    }
  }

  void showFullYear(bool value) => setState(() {
    if (travel) {
      travelFullYear = value;
    } else {
      visibilityFullYear = value;
    }
  });

  void changeMonth(DateTime next) {
    final reload = next.year != month.year;
    setState(() {
      month = next;
      if (reload) brand = city = asm = status = '';
    });
    if (reload) {
      load();
      if (repository.cache != null) unawaited(retry());
    }
  }

  Future<void> pickMonth() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: month,
      firstDate: DateTime(1900),
      lastDate: DateTime(9999, 12, 31),
      helpText: 'Jump to a date',
    );
    if (picked != null && mounted) {
      changeMonth(DateTime(picked.year, picked.month));
    }
  }

  List<Map<String, dynamic>> get periodRows {
    final end = DateTime(month.year, month.month + 1, 0);
    final query = search.text.trim().toLowerCase();
    return rows
        .where(
          (row) =>
              (allYear ||
                  (!DateTime.parse(row['start']).isAfter(end) &&
                      !DateTime.parse(row['end']).isBefore(month))) &&
              (brand.isEmpty || row['brand'] == brand) &&
              (city.isEmpty || row['city'] == city) &&
              (asm.isEmpty || row['asmName'] == asm) &&
              (query.isEmpty ||
                  ['store', 'brand', 'city', 'purpose'].any(
                    (key) => (row[key]?.toString() ?? '')
                        .toLowerCase()
                        .contains(query),
                  )),
        )
        .toList();
  }

  int get filterCount =>
      [brand, city, asm].where((value) => value.isNotEmpty).length +
      (allYear ? 1 : 0) +
      (search.text.trim().isEmpty ? 0 : 1);

  Future<void> showFilters() async {
    var nextBrand = brand, nextCity = city, nextAsm = asm;
    var nextFullYear = allYear;
    var nextStatus = status;
    var nextMonth = month;
    var nextSearch = search.text;
    var searchKey = UniqueKey();
    Widget field(
      String title,
      String key,
      String value,
      ValueChanged<String> changed,
    ) {
      final values =
          rows
              .map((row) => row[key]?.toString() ?? '')
              .where((v) => v.isNotEmpty)
              .toSet()
              .toList()
            ..sort();
      return DropdownButtonFormField<String>(
        key: ValueKey('$key-$value'),
        isExpanded: true,
        initialValue: values.contains(value) ? value : '',
        decoration: InputDecoration(labelText: title),
        items: [
          DropdownMenuItem(value: '', child: Text('All $title')),
          ...values.map(
            (v) => DropdownMenuItem(
              value: v,
              child: Text(v, overflow: TextOverflow.ellipsis),
            ),
          ),
        ],
        onChanged: (v) => changed(v ?? ''),
      );
    }

    final applied = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder:
          (sheetContext) => StatefulBuilder(
            builder:
                (context, update) => SafeArea(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Filters & search',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 20),
                        TextFormField(
                          key: searchKey,
                          initialValue: nextSearch,
                          onChanged: (value) => nextSearch = value,
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            labelText: 'Search',
                            hintText: 'Store, brand or city',
                            prefixIcon: const Icon(Icons.search_rounded),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (travel) ...[
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Month'),
                            subtitle: Text(
                              DateFormat('MMMM yyyy').format(nextMonth),
                            ),
                            trailing: const Icon(Icons.calendar_month_outlined),
                            onTap: () async {
                              final picked = await showDatePicker(
                                context: context,
                                initialDate: nextMonth,
                                firstDate: DateTime(1900),
                                lastDate: DateTime(9999, 12, 31),
                                helpText: 'Choose schedule month',
                              );
                              if (picked != null)
                                update(
                                  () =>
                                      nextMonth = DateTime(
                                        picked.year,
                                        picked.month,
                                      ),
                                );
                            },
                          ),
                        ],
                        SwitchListTile(
                          title: const Text('Show full year'),
                          contentPadding: EdgeInsets.zero,
                          value: nextFullYear,
                          onChanged:
                              (value) => update(() => nextFullYear = value),
                        ),
                        DropdownButtonFormField<String>(
                          key: ValueKey('filter-status-$nextStatus'),
                          initialValue: nextStatus,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Status',
                          ),
                          items: [
                            const DropdownMenuItem(
                              value: '',
                              child: Text('All statuses'),
                            ),
                            ...statuses.map(
                              (value) => DropdownMenuItem(
                                value: value,
                                child: Text(value),
                              ),
                            ),
                          ],
                          onChanged:
                              (value) => update(() => nextStatus = value ?? ''),
                        ),
                        const SizedBox(height: 12),
                        if (!personal && !isAsm) ...[
                          field(
                            'Users',
                            'asmName',
                            nextAsm,
                            (v) => update(() => nextAsm = v),
                          ),
                          const SizedBox(height: 12),
                        ],
                        if (!travel) ...[
                          field(
                            'brands',
                            'brand',
                            nextBrand,
                            (v) => update(() => nextBrand = v),
                          ),
                          const SizedBox(height: 12),
                        ],
                        field(
                          'cities',
                          'city',
                          nextCity,
                          (v) => update(() => nextCity = v),
                        ),
                        const SizedBox(height: 20),
                        FilledButton(
                          onPressed: () => Navigator.pop(sheetContext, true),
                          child: const Text('Apply filters'),
                        ),
                        TextButton(
                          onPressed:
                              () => update(() {
                                nextBrand = nextCity = nextAsm = '';
                                nextFullYear = false;
                                nextStatus = '';
                                nextSearch = '';
                                searchKey = UniqueKey();
                                nextMonth = DateTime(
                                  DateTime.now().year,
                                  DateTime.now().month,
                                );
                              }),
                          child: const Text('Reset filters'),
                        ),
                      ],
                    ),
                  ),
                ),
          ),
    );
    if (applied == true && mounted) {
      final reload = nextMonth.year != month.year;
      setState(() {
        brand = nextBrand;
        city = nextCity;
        asm = nextAsm;
        status = nextStatus;
        search.text = nextSearch;
        month = nextMonth;
        if (travel) {
          travelFullYear = nextFullYear;
        } else {
          visibilityFullYear = nextFullYear;
        }
      });
      if (reload) {
        load();
        if (repository.cache != null) unawaited(retry());
      }
    }
  }

  void watchPhotoExpiry() {
    photoTimer?.cancel();
    if (travel) return;
    final now = DateTime.now();
    DateTime? next;
    for (final row in rows) {
      final expiry = _photoExpiry(row);
      if (row['hasPhoto'] == true &&
          expiry != null &&
          expiry.isAfter(now) &&
          (next == null || expiry.isBefore(next)))
        next = expiry;
    }
    if (next != null)
      photoTimer = Timer(
        next.difference(now) + const Duration(milliseconds: 1),
        () {
          if (!mounted) return;
          setState(() {});
          watchPhotoExpiry();
        },
      );
  }

  Future<void> open(
    Map<String, dynamic>? row, {
    bool photosOnly = false,
    String? target,
    Map<String, dynamic>? source,
  }) async {
    final selectedTracker = target ?? tracker;
    final isTrip = selectedTracker == 'travel';
    if (row == null && !(isTrip ? canEditTravel : canEditVisibility)) return;
    if (row != null && !canEditRow(row, selectedTracker)) {
      await showDialog<void>(
        context: context,
        builder:
            (context) => AlertDialog(
              title: Text(isTrip ? '${row['purpose']}' : '${row['store']}'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Dates: ${_dateRange(row)}'),
                  Text('Status: ${row['status']}'),
                  Text('User: ${row['asmName']}'),
                  Text('City: ${row['city']}'),
                  if (!isTrip) ...[
                    Text('Brand: ${row['brand']}'),
                    Text('Channel: ${row['channel'] ?? '—'}'),
                    Text('Visibility: ${row['displayType']}'),
                    Text('Location: ${row['location'] ?? '—'}'),
                  ] else if ((row['purpose'] as String?)?.isNotEmpty == true)
                    Text('Purpose: ${row['purpose']}'),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Close'),
                ),
              ],
            ),
      );
      return;
    }
    final selectedData = source ?? data;
    if (selectedData == null) return;
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder:
            (_) => _ActivityDialog(
              api: repository,
              tracker: selectedTracker,
              role: role,
              data: selectedData,
              row: row,
              month: selectedTab == 0 ? DateTime.now() : month,
              defaultZone: defaultZone,
              defaultCity: defaultCity,
              photosOnly: photosOnly,
              canDelete: !photosOnly && row != null && canDeleteRow(row),
            ),
      ),
    );
    if (result == true && mounted) await afterChange();
  }

  Future<void> deleteActivity(Map<String, dynamic> row) async {
    final target = tracker;
    final api = repository;
    if (!canDeleteRow(row)) return;
    final deleted = await _confirmDeleteActivity(context, api, target, row);
    if (deleted && mounted) await afterChange();
  }

  Widget periodControl() => TrackerPanel(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Row(
      children: [
        if (travel)
          IconButton(
            tooltip: 'Previous ${allYear ? 'year' : 'month'}',
            onPressed:
                month.year == 1900 && (allYear || month.month == 1)
                    ? null
                    : () => changeMonth(
                      DateTime(
                        month.year - (allYear ? 1 : 0),
                        month.month - (allYear ? 0 : 1),
                      ),
                    ),
            icon: const Icon(Icons.chevron_left),
          ),
        Expanded(
          child: TextButton(
            onPressed: pickMonth,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 45),
            ),
            child: Row(
              mainAxisSize: travel ? MainAxisSize.min : MainAxisSize.max,
              children: [
                const Icon(
                  Icons.calendar_month_outlined,
                  size: 20,
                  color: loackerAccent,
                ),
                const SizedBox(width: 8),
                Flexible(
                  fit: travel ? FlexFit.loose : FlexFit.tight,
                  child: Text(
                    allYear
                        ? '${month.year}'
                        : DateFormat('MMMM yyyy').format(month),
                    style: const TextStyle(
                      fontSize: 15,
                      color: _ink,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (!travel)
                  const Icon(Icons.expand_more, size: 18, color: _ink),
              ],
            ),
          ),
        ),
        if (travel)
          IconButton(
            tooltip: 'Next ${allYear ? 'year' : 'month'}',
            onPressed:
                month.year == 9999 && (allYear || month.month == 12)
                    ? null
                    : () => changeMonth(
                      DateTime(
                        month.year + (allYear ? 1 : 0),
                        month.month + (allYear ? 0 : 1),
                      ),
                    ),
            icon: const Icon(Icons.chevron_right),
          ),
      ],
    ),
  );

  Widget filtersButton() => TextButton.icon(
    onPressed: data == null ? null : showFilters,
    icon: const Icon(Icons.tune_rounded, size: 18),
    label: Text(filterCount == 0 ? 'Filters' : 'Filters ($filterCount)'),
    style: TextButton.styleFrom(
      foregroundColor: loackerAccent,
      backgroundColor: loackerBlush,
      disabledBackgroundColor: const Color(0xFFF3EFF1),
      minimumSize: const Size(0, 46),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
  );

  Widget periodToggle(String label, IconData icon, bool yearly) {
    final selected = allYear == yearly;
    return Semantics(
      selected: selected,
      child: FilledButton.icon(
        onPressed: () => showFullYear(yearly),
        icon: Icon(icon, size: 17),
        label: Text(label),
        style: FilledButton.styleFrom(
          backgroundColor: selected ? loackerAccent : Colors.white,
          foregroundColor: selected ? Colors.white : _ink,
          side: BorderSide(color: selected ? loackerAccent : _line),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 8),
          minimumSize: const Size(0, 44),
        ),
      ),
    );
  }

  Widget statusTiles(List<Map<String, dynamic>> period) {
    final displayed = travel ? statuses : statuses.take(3).toList();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final state in displayed) ...[
          if (state != displayed.first) const SizedBox(width: 7),
          Expanded(
            child: TrackerStatusTile(
              label: state,
              count: period.where((row) => row['status'] == state).length,
              icon: switch (state) {
                'Planned' => Icons.event_outlined,
                'Live' => Icons.play_circle_outline_rounded,
                'Completed' => Icons.check_circle_outline_rounded,
                _ => Icons.cancel_outlined,
              },
              color:
                  travel && state == 'Completed'
                      ? _statusColor('Live')
                      : _statusColor(state),
              selected: false,
              onTap: showFilters,
            ),
          ),
        ],
      ],
    );
  }

  Widget activityCard(Map<String, dynamic> row) {
    final state = row['status'].toString();
    final color = _statusColor(state);
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: _line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => open(row),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: .10),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      state,
                      style: TextStyle(
                        color: color,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    _dateRange(row),
                    style: const TextStyle(
                      color: _muted,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  if (!travel && _currentPhotos(row))
                    _DisplayPhoto(
                      key: ValueKey(
                        'display-photo-${row['serial']}-${row['revision']}-${row['pending']}',
                      ),
                      row: row,
                      api: repository,
                      title: '${row['store'] ?? 'Display'}',
                    )
                  else
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF0F2F5),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        travel
                            ? Icons.route_outlined
                            : Icons.storefront_outlined,
                        color: _ink,
                      ),
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${travel ? row['city'] : row['store']}',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: _ink,
                          ),
                        ),
                        if (row['pending'] != null)
                          Text(
                            row['problem'] ?? 'Saved on device • Pending sync',
                            style: TextStyle(
                              fontSize: 12,
                              color:
                                  row['problem'] == null ? _muted : Colors.red,
                            ),
                          ),
                        const SizedBox(height: 3),
                        Text(
                          travel
                              ? '${row['purpose']}'
                              : '${row['brand']} · ${row['displayType']}',
                          style: const TextStyle(color: _muted, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                  if (canEditRow(row, tracker) || canDeleteRow(row))
                    PopupMenuButton<String>(
                      tooltip: 'Activity actions',
                      onSelected: (action) {
                        if (action == 'edit') open(row);
                        if (action == 'delete') deleteActivity(row);
                      },
                      itemBuilder:
                          (_) => [
                            if (canEditRow(row, tracker))
                              const PopupMenuItem(
                                value: 'edit',
                                child: ListTile(
                                  leading: Icon(Icons.edit_outlined),
                                  title: Text('Edit'),
                                ),
                              ),
                            if (canDeleteRow(row))
                              const PopupMenuItem(
                                value: 'delete',
                                child: ListTile(
                                  leading: Icon(
                                    Icons.delete_outline,
                                    color: loackerAccent,
                                  ),
                                  title: Text('Delete'),
                                ),
                              ),
                          ],
                    )
                  else
                    const Icon(Icons.chevron_right, color: _muted),
                ],
              ),
              if (!travel) ...[
                const SizedBox(height: 12),
                const Divider(height: 1, color: _line),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 14,
                  runSpacing: 8,
                  children: [
                    _detail(Icons.location_on_outlined, '${row['city']}'),
                    if (!personal && !isAsm)
                      _detail(Icons.person_outline, '${row['asmName']}'),
                  ],
                ),
                if (!_currentPhotos(row) && canEditRow(row, tracker))
                  const _PhotoWarning(),
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (canEditRow(row, tracker))
                      FilledButton.icon(
                        onPressed: () => open(row, photosOnly: true),
                        icon: const Icon(Icons.add_a_photo_outlined, size: 18),
                        label: const Text('Update photo'),
                      ),
                    TextButton(
                      onPressed:
                          () => _showStorePhotos(context, repository, row),
                      child: const Text('Photos & history'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _detail(IconData icon, String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 15, color: _muted),
      const SizedBox(width: 4),
      Text(text, style: const TextStyle(fontSize: 12, color: _muted)),
    ],
  );

  String get roleLabel => switch (role) {
    'ASM' => 'Area Sales Manager',
    'HO' => 'HO',
    'BRAND_MANAGER' => 'Brand Manager',
    'PROMOTER_MANAGER' => 'Promoter Manager',
    'INVENTORY_MANAGER' => 'Inventory Manager',
    'SUPER_ADMIN' => 'Super Admin',
    'ADMIN' => 'Admin',
    _ => 'Employee',
  };

  List<Map<String, dynamic>> homeRows(Map<String, dynamic>? source) =>
      (source?['rows'] as List? ?? []).cast<Map<String, dynamic>>();

  List<Map<String, dynamic>> get recentVisits {
    final today = DateUtils.dateOnly(DateTime.now());
    return homeRows(homeTravel)
        .where(
          (row) =>
              !DateTime.parse(row['start']).isAfter(today) &&
              (row['status'] != 'Planned' ||
                  DateTime.parse(row['end']).isBefore(today)),
        )
        .toList()
      ..sort((a, b) => '${b['start']}'.compareTo('${a['start']}'));
  }

  List<Map<String, dynamic>> get upcomingVisits {
    final today = DateUtils.dateOnly(DateTime.now());
    final nextWeek = today.add(const Duration(days: 7));
    return homeRows(homeTravel)
        .where(
          (row) =>
              row['status'] == 'Planned' &&
              !DateTime.parse(row['end']).isBefore(today) &&
              !DateTime.parse(row['start']).isAfter(nextWeek),
        )
        .toList()
      ..sort((a, b) => '${a['start']}'.compareTo('${b['start']}'));
  }

  Widget sectionTitle(String label) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      label,
      style: const TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w800,
        color: _ink,
      ),
    ),
  );

  Widget visitRow(Map<String, dynamic> row, {BuildContext? sheetContext}) =>
      ListTile(
        dense: true,
        leading: const Icon(Icons.route_outlined, color: loackerAccent),
        title: Text(
          '${row['city'] ?? 'Visit'}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text('${_dateRange(row)} · ${row['status']}'),
        trailing: Icon(
          canEditRow(row, 'travel') ? Icons.edit_outlined : Icons.chevron_right,
        ),
        onTap: () {
          if (sheetContext != null) Navigator.pop(sheetContext);
          open(row, target: 'travel', source: homeTravel);
        },
      );

  Future<void> showHomeVisits({required bool notifications}) async {
    final entries = notifications ? upcomingVisits : recentVisits;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder:
          (context) => SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height * .65,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  sectionTitle(
                    notifications ? 'Notifications' : 'Recent visits',
                  ),
                  if (notifications && !notificationsEnabled)
                    const Text('In-app reminders are disabled in Settings.')
                  else if (homeLoading)
                    const Center(child: CircularProgressIndicator())
                  else if (homeError && homeTravel == null)
                    const Text(
                      'Could not load visits. Refresh Home and try again.',
                    )
                  else if (entries.isEmpty)
                    Text(
                      notifications
                          ? 'No planned visits in the next 7 days.'
                          : 'No recent visits.',
                    ),
                  for (final row in entries)
                    visitRow(row, sheetContext: context),
                ],
              ),
            ),
          ),
    );
  }

  Widget homeSummary() {
    final now = DateTime.now();
    final first = DateTime(now.year, now.month);
    final next = DateTime(now.year, now.month + 1);
    List<Map<String, dynamic>> monthly(Map<String, dynamic>? source) =>
        homeRows(source)
            .where(
              (row) =>
                  DateTime.parse(row['start']).isBefore(next) &&
                  !DateTime.parse(row['end']).isBefore(first),
            )
            .toList();
    final visits = monthly(homeTravel);
    final displays = monthly(homeVisibility);
    final completed =
        [
          ...visits,
          ...displays,
        ].where((row) => row['status'] == 'Completed').length;
    final total = visits.length + displays.length;
    final progress = total == 0 ? 0.0 : completed / total;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(20)),
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: Color(0xFF5E2730)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.calendar_today_outlined,
                  color: Color(0xFF5E2730),
                  size: 17,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    DateFormat('MMMM yyyy').format(now),
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                  ),
                ),
                if (total > 0)
                  Text(
                    '${(progress * 100).round()}%',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              semanticsLabel: 'Monthly completion',
              borderRadius: BorderRadius.circular(8),
              color: const Color(0xFF8F414A),
              backgroundColor: const Color(0xFF8F414A).withValues(alpha: 0.16),
            ),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final item in [
                  (
                    'Visits',
                    visits.length,
                    Icons.event_outlined,
                    const Color(0xFF986008),
                  ),
                  (
                    'Displays',
                    displays.length,
                    Icons.check_circle_outline_rounded,
                    const Color(0xFF167448),
                  ),
                  (
                    'Completed',
                    completed,
                    Icons.task_alt_rounded,
                    const Color(0xFF236099),
                  ),
                ]) ...[
                  if (item !=
                      (
                        'Visits',
                        visits.length,
                        Icons.event_outlined,
                        const Color(0xFF986008),
                      ))
                    const SizedBox(width: 7),
                  Expanded(
                    child: TrackerStatusTile(
                      label: item.$1,
                      count: item.$2,
                      icon: item.$3,
                      color: item.$4,
                      selected: false,
                      onTap: () {},
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget homeShortcut(bool trip) {
    final editable = trip ? canEditTravel : canEditVisibility;
    final label =
        trip
            ? (editable ? 'Plan a trip' : 'View visits')
            : (editable ? 'Add display' : 'View displays');
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: _line),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          if (editable) {
            open(
              null,
              target: trip ? 'travel' : 'visibility',
              source: trip ? homeTravel : homeVisibility,
            );
          } else {
            selectTab(trip ? 1 : 2);
          }
        },
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              SizedBox(
                height: 56,
                child: TrackerArtwork(travel: trip, banner: true),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    editable ? Icons.add_circle_outline : Icons.arrow_forward,
                    size: 18,
                    color: loackerAccent,
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: _ink,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget homeVisits({required bool upcoming}) {
    final entries = upcoming ? upcomingVisits : recentVisits;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 18),
        sectionTitle(upcoming ? 'Next 7 days' : 'Recent visits'),
        TrackerPanel(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              if (entries.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 22,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        upcoming
                            ? Icons.event_available_outlined
                            : Icons.history,
                        color: _muted,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          upcoming
                              ? 'No visits planned in the next 7 days.'
                              : 'No recent visits',
                          style: const TextStyle(color: _muted),
                        ),
                      ),
                    ],
                  ),
                ),
              for (final (index, row) in entries.take(3).indexed) ...[
                if (index > 0)
                  const Divider(height: 1, indent: 16, endIndent: 16),
                Material(type: MaterialType.transparency, child: visitRow(row)),
              ],
              if (entries.length > 3)
                TextButton(
                  onPressed:
                      () =>
                          upcoming
                              ? selectTab(1)
                              : showHomeVisits(notifications: false),
                  child: Text(
                    upcoming ? 'Open travel plan' : 'View all visits',
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget homePage() => RefreshIndicator(
    onRefresh: refreshPage,
    child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: loackerPagePadding,
      children: [
        LoackerGreeting(
          name: displayName,
          compact: true,
          details: Text(
            roleLabel,
            style: const TextStyle(color: _muted, fontSize: 13),
          ),
          trailing: IconButton(
            tooltip: 'Settings',
            onPressed: () => selectTab(3),
            icon: const Icon(Icons.settings_outlined, color: loackerAccent),
          ),
        ),
        const SizedBox(height: 14),
        if ((homeLoading || syncing) && homeTravel == null)
          const LinearProgressIndicator(),
        if (repository.cache != null &&
            (pending > 0 || !repository.online || refreshFailed))
          TextButton.icon(
            onPressed: showUploads,
            icon: Icon(
              rejected > 0 ? Icons.sync_problem : Icons.cloud_upload_outlined,
            ),
            label: Text(
              rejected > 0
                  ? '$rejected changes need review'
                  : pending > 0
                  ? 'Saved on device • $pending pending'
                  : !repository.online
                  ? 'Offline • Showing saved records'
                  : 'Could not sync • Retry',
            ),
          ),
        if (homeError)
          TextButton.icon(
            onPressed: refreshPage,
            icon: const Icon(Icons.refresh),
            label: Text(
              homeTravel == null
                  ? repository.cache != null
                      ? 'Connect to download tracker data. Retry'
                      : 'Could not load summary. Retry'
                  : 'Could not refresh. Retry',
            ),
          ),
        if (homeTravel != null) ...[
          homeSummary(),
          const SizedBox(height: 12),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: homeShortcut(true)),
                const SizedBox(width: 10),
                Expanded(child: homeShortcut(false)),
              ],
            ),
          ),
          homeVisits(upcoming: true),
          homeVisits(upcoming: false),
        ],
      ],
    ),
  );

  Future<void> savePreferences({
    required bool enabled,
    required String zone,
    required String city,
    String? name,
  }) async {
    if (savingPreferences || accountId.isEmpty) return;
    setState(() => savingPreferences = true);
    try {
      await context.read<TokenStore>().saveTrackerPreferences(accountId, {
        'notifications': enabled,
        'zone': zone,
        'city': city,
        'displayName': name ?? customName,
      });
      if (mounted)
        setState(() {
          notificationsEnabled = enabled;
          defaultZone = zone;
          defaultCity = city;
          customName = name ?? customName;
        });
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save preferences. Try again.'),
          ),
        );
    } finally {
      if (mounted) setState(() => savingPreferences = false);
    }
  }

  String get displayName =>
      customName.isNotEmpty
          ? customName
          : loginName.isNotEmpty
          ? loginName
          : 'Employee';

  Future<void> rename() async {
    final form = GlobalKey<FormState>();
    var name = displayName;
    final result = await showDialog<String>(
      context: context,
      builder:
          (dialogContext) => AlertDialog(
            title: const Text('Rename'),
            content: Form(
              key: form,
              child: TextFormField(
                initialValue: name,
                autofocus: true,
                maxLength: 80,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Name'),
                validator:
                    (value) =>
                        value == null || value.trim().isEmpty
                            ? 'Enter a name'
                            : null,
                onChanged: (value) => name = value.trim(),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  if (form.currentState!.validate())
                    Navigator.pop(dialogContext, name);
                },
                child: const Text('Save'),
              ),
            ],
          ),
    );
    if (result != null && mounted)
      await savePreferences(
        enabled: notificationsEnabled,
        zone: defaultZone,
        city: defaultCity,
        name: result,
      );
  }

  Future<void> editDefaultLocation() async {
    if (homeTravel == null && data == null) await loadHome();
    if (!mounted) return;
    final source = homeTravel ?? homeVisibility ?? data;
    final zones = (source?['zoneStates'] as Map? ?? {}).map(
      (zone, states) =>
          MapEntry(zone.toString(), (states as List).cast<String>()),
    );
    if (zones.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Location options unavailable. Refresh and try again.'),
        ),
      );
      return;
    }
    var zone = defaultZone, city = defaultCity;
    final form = GlobalKey<FormState>();
    final result = await showDialog<bool>(
      context: context,
      builder:
          (dialogContext) => AlertDialog(
            title: const Text('Default location'),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Form(
                  key: form,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Used when creating new visits and displays.'),
                      const SizedBox(height: 12),
                      IndiaLocationFields(
                        value: city,
                        existing: const {},
                        onChanged: (value) => city = value,
                        zone: zone,
                        onZoneChanged: (value) => zone = value,
                        zoneStates: zones,
                        compact: true,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  zone = '';
                  city = '';
                  Navigator.pop(dialogContext, true);
                },
                child: const Text('Clear'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  if (form.currentState!.validate() && city.contains(','))
                    Navigator.pop(dialogContext, true);
                },
                child: const Text('Save'),
              ),
            ],
          ),
    );
    if (result == true && mounted)
      await savePreferences(
        enabled: notificationsEnabled,
        zone: zone,
        city: city,
      );
  }

  Widget settingsPage() => ListView(
    padding: loackerPagePadding,
    children: [
      sectionTitle('Preferences'),
      LoackerCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.badge_outlined, color: loackerAccent),
              title: const Text('Name'),
              subtitle: Text(displayName),
              trailing: const Icon(Icons.edit_outlined, color: loackerAccent),
              onTap: savingPreferences || accountId.isEmpty ? null : rename,
            ),
            const Divider(height: 1),
            SwitchListTile(
              secondary: const Icon(
                Icons.notifications_outlined,
                color: loackerAccent,
              ),
              title: const Text('Activity notifications'),
              subtitle: const Text('In-app reminders for upcoming visits'),
              value: notificationsEnabled,
              onChanged:
                  savingPreferences || accountId.isEmpty
                      ? null
                      : (enabled) => savePreferences(
                        enabled: enabled,
                        zone: defaultZone,
                        city: defaultCity,
                      ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(
                Icons.location_on_outlined,
                color: loackerAccent,
              ),
              title: const Text('Default location'),
              subtitle: Text(
                defaultCity.isEmpty
                    ? 'Set zone and city'
                    : '$defaultZone · $defaultCity',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap:
                  savingPreferences || accountId.isEmpty
                      ? null
                      : editDefaultLocation,
            ),
            if (!kIsWeb) ...[
              const Divider(height: 1),
              ListTile(
                leading: const Icon(
                  Icons.my_location_outlined,
                  color: loackerAccent,
                ),
                title: const Text('Location services'),
                subtitle: const Text('Manage device location settings'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Geolocator.openLocationSettings(),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(
                  Icons.settings_outlined,
                  color: loackerAccent,
                ),
                title: const Text('App permissions'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Geolocator.openAppSettings(),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 16),
      sectionTitle('Account'),
      LoackerCard(
        padding: EdgeInsets.zero,
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.badge_outlined, color: loackerAccent),
              title: const Text('Account role'),
              subtitle: Text(roleLabel),
            ),
            if (!kIsWeb) ...[
              const Divider(height: 1),
              FutureBuilder<AppVersion?>(
                future: appVersion,
                builder:
                    (context, snapshot) => ListTile(
                      leading: const Icon(
                        Icons.info_outline,
                        color: loackerAccent,
                      ),
                      title: const Text('App version'),
                      subtitle: Text(snapshot.data?.label ?? 'UDI Kiosk'),
                    ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(
                  Icons.system_update_outlined,
                  color: loackerAccent,
                ),
                title: const Text('Check for updates'),
                subtitle:
                    widget.onCheckForUpdates == null
                        ? const Text('Unavailable on this device')
                        : null,
                trailing: const Icon(Icons.chevron_right),
                onTap: widget.onCheckForUpdates,
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 12),
      LoackerCard(
        padding: EdgeInsets.zero,
        child: ListTile(
          leading: const Icon(Icons.logout_rounded, color: loackerAccent),
          title: const Text('Log out'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.read<AuthCubit>().logout(),
        ),
      ),
    ],
  );

  Widget resultHeading(int count) => Row(
    children: [
      Expanded(
        child: Text(
          travel ? 'Schedule' : 'Visibility ($count)',
          style: const TextStyle(
            color: _ink,
            fontSize: 19,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      IconButton.filledTonal(
        tooltip:
            filterCount == 0 && status.isEmpty
                ? 'Filters and search'
                : 'Filters applied',
        onPressed: data == null ? null : showFilters,
        style: IconButton.styleFrom(
          foregroundColor: loackerAccent,
          backgroundColor: loackerBlush,
        ),
        icon: Badge(
          isLabelVisible: filterCount > 0 || status.isNotEmpty,
          label: Text('${filterCount + (status.isEmpty ? 0 : 1)}'),
          child: const Icon(Icons.tune_rounded),
        ),
      ),
    ],
  );

  Widget emptyResults() {
    final filtered = status.isNotEmpty || filterCount > 0;
    final hasSearch = search.text.trim().isNotEmpty;
    final message =
        hasSearch
            ? 'No activities match your search. Try another store, brand or city.'
            : filtered
            ? 'Try changing the filters.'
            : travel
            ? 'Add a trip to start your schedule.'
            : 'There are no store displays for the selected period.';
    return TrackerEmptyCard(travel: travel, message: message);
  }

  Widget trackerNavigation() => TrackerPanel(
    padding: EdgeInsets.zero,
    child: NavigationBar(
      height: 62,
      backgroundColor: Colors.transparent,
      indicatorColor: loackerBlush,
      selectedIndex: selectedTab,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      onDestinationSelected: selectTab,
      destinations: const [
        NavigationDestination(
          icon: KioskIcon('nav_tracker_home', size: 24, color: _muted),
          selectedIcon: KioskIcon(
            'nav_tracker_home',
            size: 24,
            color: loackerAccent,
          ),
          label: 'Home',
        ),
        NavigationDestination(
          icon: KioskIcon('nav_tracker_visit', size: 24, color: _muted),
          selectedIcon: KioskIcon(
            'nav_tracker_visit',
            size: 24,
            color: loackerAccent,
          ),
          label: 'Visit',
        ),
        NavigationDestination(
          icon: KioskIcon('nav_tracker_store', size: 24, color: _muted),
          selectedIcon: KioskIcon(
            'nav_tracker_store',
            size: 24,
            color: loackerAccent,
          ),
          label: 'Store',
        ),
        NavigationDestination(
          icon: KioskIcon('nav_tracker_settings', size: 24, color: _muted),
          selectedIcon: KioskIcon(
            'nav_tracker_settings',
            size: 24,
            color: loackerAccent,
          ),
          label: 'Settings',
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final period = periodRows;
    final visible =
        period
            .where((row) => status.isEmpty || row['status'] == status)
            .toList();
    return Scaffold(
      backgroundColor: _canvas,
      appBar: AppBar(
        backgroundColor: loackerAccent,
        foregroundColor: Colors.white,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        scrolledUnderElevation: 0,
        flexibleSpace: const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFFE4001D), Color(0xFFBD0014)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
        title: const TnvTrackerLogo(width: 165),
        actions: [
          if (role.isNotEmpty && repository.cache != null)
            IconButton(
              tooltip:
                  rejected > 0
                      ? 'Review unsynced changes'
                      : pending > 0
                      ? 'Pending uploads'
                      : 'Tracker sync',
              onPressed: showUploads,
              icon: Badge(
                isLabelVisible: pending > 0,
                label: Text('$pending'),
                child: Icon(
                  rejected > 0
                      ? Icons.sync_problem
                      : syncing
                      ? Icons.sync
                      : !repository.online || refreshFailed
                      ? Icons.cloud_off_outlined
                      : pending > 0
                      ? Icons.cloud_upload_outlined
                      : Icons.cloud_done_outlined,
                ),
              ),
            ),
          if (selectedTab == 0)
            IconButton(
              tooltip: 'Notifications',
              onPressed:
                  role.isEmpty
                      ? null
                      : () => showHomeVisits(notifications: true),
              icon: Badge(
                isLabelVisible:
                    notificationsEnabled && upcomingVisits.isNotEmpty,
                label: Text('${upcomingVisits.length}'),
                child: const Icon(Icons.notifications_none_rounded),
              ),
            ),
          if (selectedTab == 1 || selectedTab == 2)
            IconButton(
              tooltip: 'Refresh',
              onPressed: role.isEmpty ? null : refreshPage,
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body:
          role.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : ColoredBox(
                color: const Color(0xFFC50015),
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(21),
                  ),
                  child: ColoredBox(
                    color: _canvas,
                    child:
                        selectedTab == 0
                            ? homePage()
                            : selectedTab == 3
                            ? settingsPage()
                            : RefreshIndicator(
                              onRefresh: refreshPage,
                              child: CustomScrollView(
                                key: PageStorageKey(tracker),
                                physics: const AlwaysScrollableScrollPhysics(),
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                slivers: [
                                  SliverToBoxAdapter(
                                    child: TrackerHero(travel: travel),
                                  ),
                                  SliverPadding(
                                    padding: EdgeInsets.fromLTRB(
                                      12,
                                      10,
                                      12,
                                      canEditCurrentTracker && data != null
                                          ? 84
                                          : 14,
                                    ),
                                    sliver: SliverList.list(
                                      children: [
                                        if (error != null)
                                          TrackerPanel(
                                            child: Column(
                                              children: [
                                                const Icon(
                                                  Icons.cloud_off_outlined,
                                                  size: 33,
                                                  color: _muted,
                                                ),
                                                const SizedBox(height: 8),
                                                Text(
                                                  _activityError(
                                                    error!,
                                                    'Could not load activities.',
                                                  ),
                                                ),
                                                TextButton(
                                                  onPressed: refreshPage,
                                                  child: const Text(
                                                    'Try again',
                                                  ),
                                                ),
                                              ],
                                            ),
                                          )
                                        else if (data == null)
                                          const Padding(
                                            padding: EdgeInsets.all(22),
                                            child: Center(
                                              child:
                                                  CircularProgressIndicator(),
                                            ),
                                          )
                                        else ...[
                                          statusTiles(period),
                                          const SizedBox(height: 12),
                                          resultHeading(visible.length),
                                          const SizedBox(height: 6),
                                          if (visible.isEmpty)
                                            emptyResults()
                                          else
                                            for (final row in visible)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                  bottom: 6,
                                                ),
                                                child: activityCard(row),
                                              ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                  ),
                ),
              ),
      floatingActionButton:
          role.isEmpty ||
                  selectedTab == 0 ||
                  selectedTab == 3 ||
                  !canEditCurrentTracker ||
                  data == null
              ? null
              : FloatingActionButton(
                onPressed: () => open(null),
                tooltip: travel ? 'Plan a trip' : 'Add visibility',
                backgroundColor: loackerAccent,
                foregroundColor: Colors.white,
                shape: const CircleBorder(),
                child: const Icon(Icons.add_rounded, size: 30),
              ),
      bottomNavigationBar:
          role.isEmpty || !canSeeStoreAndVisitTabs
              ? null
              : SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [trackerNavigation()],
                  ),
                ),
              ),
    );
  }
}

class _DisplayPhoto extends StatefulWidget {
  const _DisplayPhoto({
    super.key,
    required this.row,
    required this.api,
    required this.title,
    this.large = false,
    this.previous = false,
  });

  final bool large, previous;
  final Activity row;
  final TrackerData api;
  final String title;

  @override
  State<_DisplayPhoto> createState() => _DisplayPhotoState();
}

class _DisplayPhotoState extends State<_DisplayPhoto> {
  late Future<Uint8List?> image;

  @override
  void initState() {
    super.initState();
    image = fetch();
  }

  Future<Uint8List?> fetch() async {
    if (!widget.previous) return widget.api.trackerPhoto(widget.row);
    final history = await widget.api.storePhotos(widget.row);
    for (final item in history) {
      if (item['displaySerial'] == widget.row['serial']) {
        return widget.api.storeImage(widget.row, item);
      }
    }
    return null;
  }

  void showPhoto(Uint8List bytes) {
    showDialog<void>(
      context: context,
      builder:
          (context) => Dialog(
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: IconButton(
                    tooltip: 'Close photo',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * .65,
                  ),
                  child: InteractiveViewer(
                    child: Image.memory(bytes, fit: BoxFit.contain),
                  ),
                ),
              ],
            ),
          ),
    );
  }

  Widget unavailable() => IconButton(
    tooltip: 'Photo unavailable. Retry',
    padding: EdgeInsets.zero,
    onPressed: () {
      setState(() {
        image = fetch();
      });
    },
    icon: const Icon(Icons.broken_image_outlined, size: 20, color: _muted),
  );

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(12),
    child: ColoredBox(
      color: const Color(0xFFF0F2F5),
      child: SizedBox(
        height: widget.large ? 184 : 64,
        width: widget.large ? double.infinity : 64,
        child: FutureBuilder<Uint8List?>(
          future: image,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done)
              return const Center(
                child: SizedBox.square(
                  dimension: 17,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              );
            if (snapshot.hasError) return unavailable();
            if (!snapshot.hasData) {
              return Center(
                child: Text(
                  widget.api.online
                      ? 'No previous photo'
                      : 'Connect to view the previous photo',
                ),
              );
            }
            final bytes = snapshot.data!;
            return Tooltip(
              message: 'View display photo',
              child: InkWell(
                onTap: () => showPhoto(bytes),
                child: Image.memory(
                  bytes,
                  fit: widget.large ? BoxFit.contain : BoxFit.cover,
                  errorBuilder: (_, _, _) => unavailable(),
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}

class _PhotoWarning extends StatelessWidget {
  const _PhotoWarning();

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      margin: const EdgeInsets.symmetric(vertical: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xfffff3d9),
        borderRadius: BorderRadius.circular(10),
      ),
      child: const Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: Color(0xff8c5000)),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Please take a new store photo.',
              style: TextStyle(
                color: Color(0xff754000),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

DateTime? _photoExpiry(Activity row) {
  final expiry = DateTime.tryParse(row['photoExpiresAt']?.toString() ?? '');
  if (expiry != null) return expiry;
  final at = DateTime.tryParse(row['photoUploadedAt']?.toString() ?? '');
  final days = row['photoExpiryDays'] as int?;
  return at == null || days == null ? null : at.add(Duration(days: days));
}

bool _currentPhotos(Activity row) {
  final expiry = _photoExpiry(row);
  return row['hasPhoto'] == true &&
      (expiry == null || DateTime.now().isBefore(expiry));
}

void _showStorePhotos(BuildContext context, TrackerData api, Activity row) {
  final photos = api.storePhotos(row);
  showDialog<void>(
    context: context,
    builder:
        (context) => AlertDialog(
          title: Text('${row['store']} photos'),
          content: SizedBox(
            width: 380,
            height: 420,
            child: FutureBuilder<List<Activity>>(
              future: photos,
              builder: (context, snapshot) {
                if (snapshot.hasError)
                  return const Text(
                    'Could not load photos. Reconnect and try again.',
                  );
                final items = snapshot.data;
                if (items == null)
                  return const Center(child: CircularProgressIndicator());
                if (items.isEmpty)
                  return Text(
                    api.online
                        ? 'No photos yet.'
                        : 'Connect to view photo history.',
                  );
                return ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (context, i) {
                    final item = items[i];
                    final at = DateTime.tryParse(
                      item['uploadedAt']?.toString() ?? '',
                    );
                    final label =
                        item['bytes'] != null
                            ? 'Pending upload'
                            : item['current'] == true
                            ? 'Current'
                            : 'Store history';
                    return Column(
                      children: [
                        Text(
                          [
                            label,
                            if (at != null)
                              DateFormat(
                                'd MMM yyyy, h:mm a',
                              ).format(at.toLocal()),
                          ].join(' - '),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: FutureBuilder<Uint8List>(
                            future: api.storeImage(row, item),
                            builder:
                                (context, image) =>
                                    image.hasData
                                        ? SizedBox(
                                          height: 210,
                                          child: InteractiveViewer(
                                            child: Image.memory(
                                              image.data!,
                                              fit: BoxFit.contain,
                                            ),
                                          ),
                                        )
                                        : Text(
                                          image.hasError
                                              ? 'Photo unavailable'
                                              : 'Loading photo...',
                                        ),
                          ),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
  );
}

class _ActivityDialog extends StatefulWidget {
  const _ActivityDialog({
    required this.api,
    required this.tracker,
    required this.role,
    required this.data,
    required this.row,
    required this.month,
    required this.defaultZone,
    required this.defaultCity,
    required this.canDelete,
    required this.photosOnly,
  });
  final bool photosOnly;
  final TrackerData api;
  final String tracker, role;
  final Map<String, dynamic> data;
  final Map<String, dynamic>? row;
  final DateTime month;
  final String defaultZone, defaultCity;
  final bool canDelete;

  @override
  State<_ActivityDialog> createState() => _ActivityDialogState();
}

class _ActivityDialogState extends State<_ActivityDialog> {
  final form = GlobalKey<FormState>();
  late final Map<String, dynamic> draft;
  final photos = <Uint8List>[];
  bool picking = false;
  bool saving = false;
  String? error;

  late Map<String, dynamic> masters;

  bool get travel => widget.tracker == 'travel';
  bool get personal => _personalTracker(widget.role);
  bool endChosen = false;

  String defaultEnd(DateTime start) {
    final end = DateTime(start.year, start.month, start.day + 6);
    return end.year > 9999
        ? '9999-12-31'
        : DateFormat('yyyy-MM-dd').format(end);
  }

  bool get canEnterName =>
      !personal && const {'HO', 'ADMIN', 'SUPER_ADMIN'}.contains(widget.role);
  int get displayMonths {
    final from = DateTime.parse(draft['start']);
    final to = DateTime.parse(draft['end']);
    return (to.year - from.year) * 12 + to.month - from.month + 1;
  }

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final selected =
        widget.month.year == now.year && widget.month.month == now.month
            ? now
            : widget.month;
    final today = DateFormat('yyyy-MM-dd').format(selected);
    final people = widget.data['people'] as List? ?? [];
    masters = Map<String, dynamic>.from(widget.data['masters'] as Map? ?? {});
    draft = {
      'start':
          travel || personal
              ? today
              : DateFormat(
                'yyyy-MM-dd',
              ).format(DateTime(selected.year, selected.month)),
      'end':
          travel
              ? (personal ? defaultEnd(selected) : today)
              : personal
              ? today
              : DateFormat(
                'yyyy-MM-dd',
              ).format(DateTime(selected.year, selected.month + 1, 0)),
      'status': 'Planned',
      if (widget.row == null &&
          widget.defaultZone.isNotEmpty &&
          (widget.data['zoneStates'] as Map? ?? {}).containsKey(
            widget.defaultZone,
          )) ...{
        'zone': widget.defaultZone,
        'city': widget.defaultCity,
      },
      if (people.length == 1) 'asmId': people.first['id'],
      if (people.length == 1) 'asmName': people.first['name'],
      ...?widget.row,
    };
    if (canEnterName && draft['asmId'] == null && draft['asmName'] != null)
      draft['asmId'] = '';
  }

  Widget field(String key, String title, {int? maxLength}) => TextFormField(
    initialValue: draft[key]?.toString() ?? '',
    maxLength: maxLength,
    decoration: InputDecoration(
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
      counterText: '',
      labelText: title,
      prefixIcon: Icon(
        key == 'purpose' ? Icons.notes_rounded : Icons.person_outline,
        size: 19,
      ),
    ),
    validator: (v) => v == null || v.trim().isEmpty ? 'Required' : null,
    onChanged: (v) => draft[key] = v.trim(),
  );

  Widget suggestedField(
    String key,
    String title,
    Iterable<String> suggestions,
    int maxLength,
  ) => Autocomplete<String>(
    initialValue: TextEditingValue(text: draft[key]?.toString() ?? ''),
    optionsBuilder:
        (value) => suggestions
            .toSet()
            .where(
              (option) =>
                  option.toLowerCase().contains(value.text.toLowerCase()),
            )
            .take(80),
    onSelected: (value) => draft[key] = value,
    fieldViewBuilder:
        (context, controller, focusNode, submit) => TextFormField(
          controller: controller,
          focusNode: focusNode,
          maxLength: maxLength,
          decoration: InputDecoration(
            labelText: title,
            prefixIcon: Icon(
              key == 'store' ? Icons.storefront_outlined : Icons.shelves,
              size: 19,
            ),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 4,
              vertical: 9,
            ),
            counterText: '',
          ),
          validator:
              (value) =>
                  value == null || value.trim().isEmpty ? 'Required' : null,
          onChanged: (value) => draft[key] = value.trim(),
          onFieldSubmitted: (_) => submit(),
        ),
  );

  Widget choice(
    String key,
    String title,
    List<DropdownMenuItem<String>> items, {
    ValueChanged<String?>? changed,
  }) => DropdownButtonFormField<String>(
    key: ValueKey('$key-${draft[key]}'),
    isExpanded: true,
    initialValue:
        items.any((item) => item.value == draft[key]) ? draft[key] : null,
    decoration: InputDecoration(
      labelText: title,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
    ),
    items: items,
    validator: (v) => v == null ? 'Required' : null,
    onChanged:
        (v) => setState(() {
          draft[key] = v;
          changed?.call(v);
        }),
  );

  Future<void> addBrand() async {
    var input = '';
    final name = await showDialog<String>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Add brand'),
            content: TextField(
              onChanged: (value) => input = value,
              autofocus: true,
              maxLength: 120,
              decoration: const InputDecoration(labelText: 'Brand name'),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, input.trim()),
                child: const Text('Add'),
              ),
            ],
          ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final existing =
          (masters['brands'] as List? ?? [])
              .where(
                (brand) => brand.toString().toLowerCase() == name.toLowerCase(),
              )
              .firstOrNull;
      final updated =
          existing == null ? await widget.api.addTrackerBrand(name) : masters;
      if (mounted)
        setState(() {
          masters = updated;
          draft['brand'] = existing ?? name;
        });
    } catch (_) {
      if (mounted)
        setState(
          () => error = 'Could not add the brand. Refresh and try again.',
        );
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  List<DropdownMenuItem<String>> options(Iterable<dynamic> values) =>
      values
          .map(
            (v) => DropdownMenuItem(
              value: v.toString(),
              child: Text(v.toString()),
            ),
          )
          .toList();

  Future<void> date(String key) async {
    final result = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(draft[key]),
      firstDate: DateTime(1900),
      lastDate: DateTime(9999, 12, 31),
    );
    if (result != null && mounted) {
      setState(() {
        if (!travel && personal) {
          draft['start'] = DateFormat('yyyy-MM-dd').format(result);
          return;
        }
        if (!travel) {
          setDisplayPeriod(result, displayMonths);
          return;
        }
        draft[key] = DateFormat('yyyy-MM-dd').format(result);
        if (key == 'end') endChosen = true;
        if (key == 'start' && personal && widget.row == null && !endChosen) {
          draft['end'] = defaultEnd(result);
        } else if (key == 'start' &&
            draft['end'].compareTo(draft['start']) < 0) {
          draft['end'] = draft['start'];
        }
      });
    }
  }

  DateTime displayDate(String key) => DateTime.parse('${draft[key]}T00:00:00Z');

  late final initialDisplayDays =
      displayDate('end').difference(displayDate('start')).inDays + 1;

  Widget displayDuration() => TextFormField(
    initialValue: initialDisplayDays.toString(),
    decoration: const InputDecoration(labelText: 'Duration (days)'),
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
    validator: (value) {
      final days = int.tryParse(value ?? '');
      if (days == null || days < 1) return 'Enter at least 1 day';
      final maxDays =
          DateTime.utc(9999, 12, 31).difference(displayDate('start')).inDays +
          1;
      return days > maxDays ? 'Maximum $maxDays days' : null;
    },
    onSaved: (value) {
      final end = displayDate(
        'start',
      ).add(Duration(days: int.parse(value!) - 1));
      draft['end'] = DateFormat('yyyy-MM-dd').format(end);
    },
  );

  void setDisplayPeriod(DateTime start, int months) {
    final first = DateTime(start.year, start.month);
    final end = DateTime(first.year, first.month + months, 0);
    final format = DateFormat('yyyy-MM-dd');
    draft['start'] = format.format(first);
    draft['end'] = format.format(
      end.year > 9999 ? DateTime(9999, 12, 31) : end,
    );
  }

  Widget dateField(String key, String label, String pattern) => InkWell(
    onTap: saving ? null : () => date(key),
    child: InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        suffixIcon: const Icon(Icons.calendar_today_outlined, size: 18),
      ),
      child: Text(
        DateFormat(pattern).format(DateTime.parse(draft[key])),
        style: const TextStyle(fontSize: 14, color: _ink),
      ),
    ),
  );

  bool get canKeepPhotos =>
      widget.row != null &&
      _currentPhotos(widget.row!) &&
      draft['store'] == widget.row!['store'] &&
      draft['city'] == widget.row!['city'];

  Future<void> choosePhotos() => addPhotos(false);

  Future<void> addPhotos(bool camera) async {
    setState(() {
      picking = true;
      error = null;
    });
    try {
      final picker = ImagePicker();
      final files =
          camera
              ? [
                await picker.pickImage(
                  source: ImageSource.camera,
                  maxWidth: 1600,
                  maxHeight: 1600,
                  requestFullMetadata: false,
                ),
              ].whereType<XFile>().toList()
              : await picker.pickMultiImage(
                maxWidth: 1600,
                maxHeight: 1600,
                requestFullMetadata: false,
              );
      if (files.length + photos.length > 10)
        throw StateError('Choose up to 10 photos.');
      final added = <Uint8List>[];
      for (final file in files) {
        if (await file.length() > 10 * 1024 * 1024) {
          throw StateError('Choose photos up to 10 MB each.');
        }
        // Decode one photo at a time to limit memory use on phones.
        added.add(
          await PhotoCompression.display.compress(await file.readAsBytes()),
        );
      }
      if (mounted) setState(() => photos.addAll(added));
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (e) {
      if (mounted)
        setState(
          () =>
              error = _activityError(
                e,
                'Could not open photos. Please try again.',
              ),
        );
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  Future<void> save() async {
    if (saving) return;
    if (!form.currentState!.validate()) return;
    if ((draft['city']?.toString().trim() ?? '').isEmpty) {
      setState(() => error = 'Choose a city.');
      return;
    }
    if (!travel && photos.isEmpty && (widget.photosOnly || !canKeepPhotos)) {
      setState(() => error = 'Add at least one new store photo.');
      return;
    }
    form.currentState!.save();
    if (draft['end'].compareTo(draft['start']) < 0) {
      setState(() => error = 'End date must be on or after start date.');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.api.saveTracker(widget.tracker, {
        ...(widget.photosOnly ? widget.row! : draft),
        if (photos.isNotEmpty) ...{
          'photoUploadedAt': DateTime.now().toUtc().toIso8601String(),
          'photoExpiresAt': null,
        },
        'createOutlet':
            widget.photosOnly ? widget.row!['createOutlet'] == true : !travel,
        'zoneLinkedCity':
            widget.photosOnly
                ? widget.row!['zoneLinkedCity'] == true
                : widget.row == null ||
                    draft['zone'] != widget.row?['zone'] ||
                    draft['city'] != widget.row?['city'],
      }, photos.isEmpty ? null : DisplayPhotos.pack(photos));
      if (mounted) Navigator.pop(context, true);
    } catch (exception) {
      if (mounted) {
        setState(() {
          saving = false;
          error = _activityError(
            exception,
            'Could not save activity. Check the details and refresh if it was edited elsewhere.',
          );
        });
      }
    }
  }

  Future<void> deleteSaved() async {
    if (saving || !widget.canDelete || widget.row == null) return;
    setState(() => saving = true);
    final deleted = await _confirmDeleteActivity(
      context,
      widget.api,
      widget.tracker,
      widget.row!,
    );
    if (!mounted) return;
    if (deleted) {
      Navigator.pop(context, true);
    } else {
      setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final people = widget.data['people'] as List? ?? [];
    final stores = (masters['stores'] as List? ?? []);
    final existingCities = <String, List<String>>{};
    for (final row in widget.data['rows'] as List? ?? []) {
      final zone = row['zone']?.toString() ?? '';
      final city = row['city']?.toString() ?? '';
      if (zone.isNotEmpty && city.isNotEmpty) {
        existingCities.putIfAbsent(zone, () => []).add(city);
      }
    }
    final theme = Theme.of(context);
    const line = UnderlineInputBorder(borderSide: BorderSide(color: _line));
    return Theme(
      data: theme.copyWith(
        inputDecorationTheme: const InputDecorationTheme(
          filled: false,
          isDense: true,
          contentPadding: EdgeInsets.symmetric(horizontal: 4, vertical: 10),
          labelStyle: TextStyle(color: _muted, fontSize: 13),
          prefixIconConstraints: BoxConstraints(minWidth: 32, minHeight: 36),
          suffixIconConstraints: BoxConstraints(minWidth: 32, minHeight: 36),
          border: line,
          enabledBorder: line,
          disabledBorder: line,
          focusedBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: loackerAccent, width: 1.5),
          ),
        ),
      ),
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(
          backgroundColor: Colors.white,
          foregroundColor: _ink,
          elevation: 0,
          scrolledUnderElevation: 0,
          systemOverlayStyle: SystemUiOverlayStyle.dark,
          title: Text(
            widget.photosOnly
                ? 'Update store photos'
                : widget.row == null
                ? (travel ? 'Plan a trip' : 'Add display')
                : (travel ? 'Edit trip' : 'Edit display'),
          ),
          actions: [
            if (widget.canDelete)
              IconButton(
                tooltip: 'Delete ${travel ? 'visit' : 'display'}',
                onPressed: saving ? null : deleteSaved,
                icon: const Icon(Icons.delete_outline, color: loackerAccent),
              ),
          ],
        ),
        body: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
          child: Form(
            key: form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.photosOnly) ...[
                  Text(
                    draft['store'].toString(),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    [
                      draft['city'],
                      draft['brand'],
                      draft['displayType'],
                    ].whereType<String>().join(' / '),
                  ),
                ] else ...[
                  if (!travel) ...[
                    suggestedField(
                      'store',
                      'Outlet name',
                      stores.map((store) => store['name'].toString()),
                      160,
                    ),
                    const SizedBox(height: 4),
                  ],
                  if (!personal && widget.role != 'ASM')
                    choice(
                      'asmId',
                      'Name',
                      [
                        ...people.map(
                          (p) => DropdownMenuItem<String>(
                            value: p['id'],
                            child: Text(p['name']),
                          ),
                        ),
                        if (canEnterName)
                          const DropdownMenuItem(
                            value: '',
                            child: Text('Enter name'),
                          ),
                      ],
                      changed:
                          (v) =>
                              draft['asmName'] =
                                  v == ''
                                      ? ''
                                      : people.firstWhere(
                                        (p) => p['id'] == v,
                                      )['name'],
                    ),
                  if (canEnterName && draft['asmId'] == '')
                    field('asmName', 'Name', maxLength: 160),
                  if (!personal && widget.role == 'ASM')
                    Text(
                      'Assigned to ${draft['asmName'] ?? 'you'}',
                      style: const TextStyle(
                        color: _muted,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  const SizedBox(height: 4),
                  IndiaLocationFields(
                    value: draft['city']?.toString() ?? '',
                    existing: existingCities,
                    onChanged: (value) => draft['city'] = value,
                    zone: draft['zone']?.toString() ?? '',
                    onZoneChanged: (value) => draft['zone'] = value,
                    zoneStates: (widget.data['zoneStates'] as Map? ?? {}).map(
                      (zone, states) => MapEntry(
                        zone.toString(),
                        (states as List).cast<String>(),
                      ),
                    ),
                    compact: true,
                    allowUnchangedLocation: widget.row != null,
                  ),
                  const SizedBox(height: 4),
                  if (travel) ...[
                    field('purpose', 'Purpose of visit', maxLength: 500),
                  ] else ...[
                    Row(
                      children: [
                        Expanded(
                          child: choice(
                            'brand',
                            'Brand',
                            options(masters['brands'] as List? ?? []),
                          ),
                        ),
                        if (canEnterName)
                          IconButton(
                            tooltip: 'Add brand',
                            onPressed: saving ? null : addBrand,
                            icon: const Icon(
                              Icons.add_circle_outline,
                              color: loackerAccent,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    suggestedField('displayType', 'Visibility type', [
                      'Gondola',
                      'Window',
                      'One-way',
                      'FSU',
                    ], 80),
                    const SizedBox(height: 4),
                    choice(
                      'channel',
                      'Channel',
                      options(const ['GT', 'MT', 'Ecom']),
                    ),
                  ],
                  if (!travel && personal) ...[
                    const SizedBox(height: 12),
                    const Text(
                      'Schedule',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: dateField('start', 'Start date', 'd MMM yyyy'),
                        ),
                        const SizedBox(width: 16),
                        Expanded(child: displayDuration()),
                      ],
                    ),
                  ] else ...[
                    const SizedBox(height: 12),
                    const Text(
                      'Schedule & status',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    if (travel) ...[
                      Row(
                        children: [
                          Expanded(
                            child: dateField('start', 'Start', 'd MMM yyyy'),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: dateField('end', 'End', 'd MMM yyyy'),
                          ),
                        ],
                      ),
                    ] else ...[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: dateField(
                              'start',
                              'Start month',
                              'MMM yyyy',
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: DropdownButtonFormField<int>(
                              key: ValueKey(displayMonths),
                              initialValue: displayMonths,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Duration',
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 10,
                                ),
                              ),
                              items:
                                  ({
                                          ...List.generate(
                                            36,
                                            (index) => index + 1,
                                          ),
                                          displayMonths,
                                        }.toList()
                                        ..sort())
                                      .map(
                                        (months) => DropdownMenuItem(
                                          value: months,
                                          child: Text(
                                            '$months ${months == 1 ? 'month' : 'months'}',
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      )
                                      .toList(),
                              onChanged: (months) {
                                if (months != null)
                                  setState(
                                    () => setDisplayPeriod(
                                      DateTime.parse(draft['start']),
                                      months,
                                    ),
                                  );
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                    choice(
                      'status',
                      'Status',
                      options(
                        travel
                            ? ['Planned', 'Completed', 'Cancelled']
                            : ['Planned', 'Live', 'Completed', 'Not executed'],
                      ),
                    ),
                  ],
                ],
                if (!travel) ...[
                  const SizedBox(height: 16),
                  if (widget.row != null && photos.isEmpty && !canKeepPhotos)
                    const _PhotoWarning(),
                  if (widget.row != null &&
                      (widget.photosOnly ||
                          widget.row!['hasPhoto'] == true ||
                          widget.row!['photoUploadedAt'] != null)) ...[
                    Text(
                      _currentPhotos(widget.row!)
                          ? 'Current photo'
                          : 'Previous photo',
                      style: const TextStyle(
                        color: _muted,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    _DisplayPhoto(
                      row: widget.row!,
                      api: widget.api,
                      title: widget.row!['store'].toString(),
                      large: true,
                      previous: !_currentPhotos(widget.row!),
                    ),
                    const SizedBox(height: 12),
                  ],
                  const Text(
                    'Store photos (required)',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  if (widget.row != null)
                    TextButton.icon(
                      onPressed:
                          () => _showStorePhotos(
                            context,
                            widget.api,
                            widget.row!,
                          ),
                      icon: const Icon(Icons.history),
                      label: const Text('Photos & history'),
                    ),
                  Text(
                    canKeepPhotos
                        ? 'New photos will move the current set to history.'
                        : 'Add at least one photo. Up to 10 photos, 10 MB each.',
                    style: const TextStyle(color: _muted, fontSize: 12),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton.icon(
                        onPressed:
                            saving || picking ? null : () => addPhotos(true),
                        icon: const Icon(Icons.photo_camera_outlined),
                        label: const Text('Take photo'),
                      ),
                      TextButton.icon(
                        onPressed: saving || picking ? null : choosePhotos,
                        icon: const Icon(Icons.photo_library_outlined),
                        label: Text(
                          picking ? 'Preparing photos...' : 'Choose photos',
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final image in photos)
                        Stack(
                          children: [
                            Image.memory(
                              image,
                              width: 96,
                              height: 96,
                              fit: BoxFit.cover,
                              cacheWidth: 240,
                            ),
                            Positioned(
                              right: 0,
                              top: 0,
                              child: IconButton.filled(
                                tooltip: 'Remove photo',
                                onPressed:
                                    saving || picking
                                        ? null
                                        : () => setState(
                                          () => photos.remove(image),
                                        ),
                                icon: const Icon(Icons.close, size: 16),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ],
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: loackerAccent,
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed:
                  saving || picking || (widget.photosOnly && photos.isEmpty)
                      ? null
                      : save,
              icon: const Icon(Icons.check),
              label: Text(
                saving
                    ? 'Saving…'
                    : widget.photosOnly
                    ? 'Save photos'
                    : (travel ? 'Save trip' : 'Save display'),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
