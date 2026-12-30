import 'dart:async';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
// ignore_for_file: deprecated_member_use

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/core/network/api_client.dart';
import 'package:promoter_kiosk/shared/widgets/kiosk_icon.dart';
import 'package:promoter_kiosk/shared/widgets/loacker_brand.dart';
import 'package:promoter_kiosk/shared/widgets/loacker_dashboard.dart';
import 'package:promoter_kiosk/shared/widgets/loacker_page.dart';
import 'package:promoter_kiosk/shared/widgets/shimmer_loading.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/attendance/data/attendance_tracking_service.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/attendance/presentation/attendance_break_controls.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/attendance/presentation/kiosk_coordinates_dialog.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/attendance/presentation/kiosk_presence_timers.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/attendance/presentation/location_setup_screen.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/inventory/data/inventory_sync.dart';
import 'package:promoter_kiosk/app/shell/promoter_navigation.dart';
import 'package:promoter_kiosk/shared/features/profile/presentation/promoter_photo_upload.dart';
import 'package:promoter_kiosk/shared/features/profile/presentation/promoter_photo_gallery.dart';
import 'package:promoter_kiosk/shared/widgets/share_image_button.dart';
import '../../daily_sales_image.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/sales/data/offline_sales_queue.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/sales/data/return_export_service.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/sales/data/sales_orders.dart';
import '../../return_export_dialog.dart';
import 'package:promoter_kiosk/shared/features/authentication/presentation/bloc/auth_cubit.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/sales/domain/models.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/sales/domain/promoter_models.dart';
import '../../order_card.dart';
import '../../products_revision.dart';
import '../../pack_sale_sheet.dart';

class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key});

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> with WidgetsBindingObserver {
  late final ApiClient _api;
  late final TokenStore _tokens;
  late final StreamSubscription<int> _productsRevisionSubscription;
  late Future<SalesSummary> _summary;
  late final SalesOrders _orders;
  late final Stream<SalesOrdersSnapshot> _homeRecentOrders;

  late Future<List<Product>> _products;
  late Future<PromoterProfile> _profile;
  late final Future<OfflineSalesQueue> _offlineQueue;
  late final Future<String?> _ownerId;
  late final StreamSubscription<List<ConnectivityResult>>
  _connectivitySubscription;
  List<QueuedSale> _queuedSales = const [];
  bool _hasNetwork = true;
  bool? _serverReachable;
  bool _syncing = false;
  bool _isOfflineMode = false;
  Future<void>? _refreshing;
  Future<PromoterProfile>? _profileRefresh;
  Timer? _onlineRetryTimer;
  DateTime? _punchedInAt;
  DateTime? _punchedShiftEnd;
  String? _punchedPresenceId;
  bool _attendancePhotoDone = false;
  bool _checkingAttendancePhoto = false;
  bool _punchBusy = false;
  bool _attendanceBackgroundRestricted = false;
  List<Map<String, Object>> _cartItems = [];

  static const _notificationsChannel = MethodChannel(
    'promoter_kiosk/notifications',
  );
  bool _punchOutPromptOpen = false;

  @override
  void initState() {
    super.initState();
    _api = context.read<ApiClient>();
    _tokens = context.read<TokenStore>();
    unawaited(_loadPunchState());
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      _notificationsChannel.setMethodCallHandler((call) async {
        if (call.method == 'punchOutRequested') {
          unawaited(_consumePendingPunchOut());
        }
      });
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_consumePendingPunchOut()),
      );
    }
    _productsRevisionSubscription = context
        .read<ProductsRevisionCubit>()
        .stream
        .listen((_) => _onProductsRevision());
    _orders = context.read<SalesOrders>();
    _offlineQueue = _orders.queue;
    _ownerId = _tokens.userId();
    _homeRecentOrders = _orders.watch(_ownerId);
    WidgetsBinding.instance.addObserver(this);
    _connectivitySubscription = Connectivity().onConnectivityChanged.listen(
      _onConnectivityChanged,
    );
    _products = _loadLocalProducts();

    _summary = _loadLocalSummary();
    _profile = _loadLocalProfile();
    _onlineRetryTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_isOfflineMode ||
          !_hasNetwork ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
        return;
      _retryAttendanceUploads();
      if (_serverReachable != true || _hasUnsyncedSales) {
        unawaited(_refreshAndSync());
      } else {
        unawaited(_checkCoordinateApproval());
        if (mounted) {
          setState(() {
            _summary = _loadLocalSummary();
          });
        }
      }
    });
    unawaited(_checkConnectivity().then((_) => _initializeScreen()));
    unawaited(_loadQueuedSales());
  }

  Widget _attendancePunchCard({double tileHeight = 104, bool compact = false}) {
    final punchedIn = _isPunchedIn;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_attendanceBackgroundRestricted) ...[
          const Text(
            'Android is restricting background GPS. In App info, open Battery and allow background use to keep tracking when the app closes.',
          ),
          const Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: Geolocator.openAppSettings,
              child: Text('Open app settings'),
            ),
          ),
        ],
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
                  color:
                      punchedIn
                          ? const Color(0xFFE5F3E7)
                          : const Color(0xFFF0F1F3),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _punchBusy
                      ? 'Processing…'
                      : punchedIn
                      ? 'Shift active'
                      : 'Ready to punch in',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color:
                        punchedIn
                            ? const Color(0xFF276720)
                            : const Color(0xFF686E7C),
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
                  label:
                      _punchBusy && !punchedIn ? 'Punching in…' : 'Punch In',
                  subtitle: '00:00:00',
                  subtitleWidget:
                      punchedIn
                          ? Semantics(
                            label: 'Time on shift',
                            child: _PunchElapsedTime(
                              startedAt: _punchedInAt!,
                              shiftEnd: _punchedShiftEnd!,
                              onShiftExpired: () {
                                if (mounted) setState(() {});
                              },
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                fontFamily: 'Roboto',
                              ),
                            ),
                          )
                          : null,
                  onPressed: _punchBusy || punchedIn ? null : _punchIn,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: LoackerPunchTile(
                  height: tileHeight,
                  filled: false,
                  label:
                      _punchBusy && punchedIn ? 'Punching out…' : 'Punch Out',
                  subtitle: '00:00:00',
                  onPressed: _punchBusy || !punchedIn ? null : _punchOut,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _attendanceCardActions() {
    if (_isPunchedIn && _punchedPresenceId != null && !_isOfflineMode) {
      return AttendanceBreakControls(
        key: ValueKey(_punchedPresenceId),
        api: _api,
        presenceId: _punchedPresenceId!,
        online: _hasNetwork,
        punchBusy: _punchBusy,
        trailingActions: _attendanceShortcuts(),
      );
    }
    return LoackerShortcutRow(
      actions: [
        const LoackerShortcut(
          icon: Icons.coffee_outlined,
          label: 'Take Break',
          description: 'Punch in online to take a break',
          onPressed: null,
        ),
        ..._attendanceShortcuts(),
      ],
    );
  }

  List<Widget> _attendanceShortcuts() => [
    LoackerShortcut(
      icon: Icons.warning_amber_rounded,
      label: 'Report Issue',
      onPressed: _reportIssue,
    ),
    LoackerShortcut(
      icon: Icons.add_a_photo_outlined,
      label: 'Attendance Photo',
      done: _isPunchedIn && _attendancePhotoDone,
      description:
          _isPunchedIn && _attendancePhotoDone
              ? 'Attendance photo uploaded'
              : 'Capture or share attendance photos',
      onPressed:
          _isPunchedIn &&
                  !_isOfflineMode &&
                  !_punchBusy &&
                  !_attendancePhotoDone
              ? () => PunchInNotification(
                onUploaded: () {
                  if (mounted) {
                    setState(() => _attendancePhotoDone = true);
                  }
                },
              ).dispatch(context)
              : _isOfflineMode ||
                  _punchBusy ||
                  (_isPunchedIn && _attendancePhotoDone)
              ? null
              : () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder:
                      (_) => const PromoterPhotoGallery(attendanceOnly: true),
                ),
              ),
    ),
  ];

  void _onProductsRevision() {
    if (mounted)
      setState(() {
        _products = _loadLocalProducts();
      });
  }

  Future<void> _initializeScreen() async {
    final offline = await _tokens.isOfflineSession();
    if (!mounted) return;
    setState(() {
      _isOfflineMode = offline;
    });
    if (!_isOfflineMode && _hasNetwork) await _refreshAndSync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_loadPunchState());
      unawaited(_consumePendingPunchOut());
      unawaited(_checkConnectivity().then((_) => _initializeScreen()));
    }
  }

  Future<void> _consumePendingPunchOut() async {
    if (kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        _punchOutPromptOpen) {
      return;
    }
    try {
      final pending =
          await _notificationsChannel.invokeMethod<bool>(
            'consumePendingPunchOut',
          ) ??
          false;
      if (!pending || !mounted) return;
      await _loadPunchState(reconcile: false);
      if (!mounted || !_isPunchedIn || _punchBusy) return;
      _punchOutPromptOpen = true;
      final confirm =
          await showDialog<bool>(
            context: context,
            builder:
                (context) => AlertDialog(
                  title: const Text('Punch out?'),
                  content: const Text(
                    'Do you want to end your current shift and punch out now?',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Punch out'),
                    ),
                  ],
                ),
          ) ??
          false;
      _punchOutPromptOpen = false;
      if (confirm && mounted && _isPunchedIn) {
        await _punchOut();
      }
    } catch (_) {
      _punchOutPromptOpen = false;
    }
  }

  @override
  void dispose() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      _notificationsChannel.setMethodCallHandler(null);
    }
    _onlineRetryTimer?.cancel();
    unawaited(_productsRevisionSubscription.cancel());
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_connectivitySubscription.cancel());
    super.dispose();
  }

  Future<void> _loadPunchState({bool reconcile = true}) async {
    if (!mounted) return;
    if (reconcile) {
      try {
        await context
            .read<AttendanceTrackingService>()
            .reconcileAttendanceResets();
      } catch (_) {
        // Keep locally recorded punch state when the server is unavailable.
      }
    }
    final punchedInAt = await _tokens.punchedInAt();
    final shiftEnd = await _tokens.punchedInShiftEnd();
    final presenceId = await _tokens.punchedPresenceId();
    final photoDone =
        presenceId != null && await _tokens.hasAttendancePhotoFor(presenceId);
    final backgroundRestricted =
        await AttendanceTrackingService.isBackgroundRestricted();
    if (!mounted) return;
    setState(() {
      _punchedInAt = punchedInAt;
      _punchedShiftEnd = shiftEnd;
      _punchedPresenceId = presenceId;
      _attendancePhotoDone = photoDone;
      _attendanceBackgroundRestricted = backgroundRestricted;
    });
    if (presenceId != null && !photoDone && _isPunchedIn) {
      unawaited(_syncAttendancePhotoStatus(presenceId));
    }
  }

  Future<void> _syncAttendancePhotoStatus(String presenceId) async {
    if (_checkingAttendancePhoto || _isOfflineMode || !_hasNetwork) return;
    _checkingAttendancePhoto = true;
    try {
      final owner = await _ownerId;
      if (owner == null || await _tokens.userId() != owner) return;
      final page = await _api.getMyPhotos(kind: 'PUNCH_IN');
      final hasPhoto = page.items.any((photo) => photo.punchId == presenceId);
      if (!hasPhoto) return;
      if (await _tokens.userId() != owner ||
          await _tokens.punchedPresenceId() != presenceId) {
        return;
      }
      await _tokens.markAttendancePhotoDone(presenceId);
      if (mounted && _punchedPresenceId == presenceId) {
        setState(() => _attendancePhotoDone = true);
      }
    } catch (_) {
      // Retry on the next refresh or resume when online.
    } finally {
      _checkingAttendancePhoto = false;
    }
  }

  bool get _isPunchedIn {
    final start = _punchedInAt;
    final end = _punchedShiftEnd;
    final now = DateTime.now().toUtc();
    return start != null &&
        end != null &&
        start.isBefore(now) &&
        now.isBefore(end);
  }

  Future<void> _punchIn() async {
    if (_punchBusy || _isPunchedIn) return;
    setState(() => _punchBusy = true);
    try {
      final attendance = context.read<AttendanceTrackingService>();
      List<AttendancePhoto>? photos;
      String? photoOwner;
      String? photoPunchId;
      try {
        await attendance.punchIn(
          beforePunch: (owner, punchId, position) async {
            if (!mounted) return false;
            if (await _tokens.isOfflineSession()) {
              if (!mounted) return false;
              return _confirmTimeOnly(
                'Photo upload requires an online account. Start the timer without photos?',
              );
            }
            if (!mounted) return false;
            if (position == null) {
              return _confirmTimeOnly(
                'Location could not be captured. Start the timer without a GPS fix or photos?',
              );
            }
            photoOwner = owner;
            photoPunchId = punchId;
            while (mounted) {
              photos = await Navigator.of(
                context,
                rootNavigator: true,
              ).push<List<AttendancePhoto>>(
                MaterialPageRoute(
                  builder:
                      (_) => PromoterPhotoUpload.attendance(
                        owner: owner,
                        punchId: punchId,
                        punchPosition: position,
                      ),
                ),
              );
              if (!mounted) return false;
              if (photos != null) return true;
              final choice = await _confirmInterruptedPhotos();
              if (choice == 'retry') continue;
              return choice == 'start';
            }
            return false;
          },
          requestAccess:
              () async =>
                  mounted &&
                  await ensureAttendanceLocationAccess(context) &&
                  mounted,
        );
      } finally {
        await _loadPunchState(reconcile: false);
        if (mounted && _isPunchedIn) {
          setState(() {
            _profile = _loadLocalProfile();
          });
          if (photos != null && photoPunchId == _punchedPresenceId) {
            unawaited(_uploadPunchPhotos(photoOwner!, photoPunchId!, photos!));
          }
        }
      }
    } on MissingKioskCoordinates catch (error) {
      if (mounted) {
        final sent = await promptForKioskCoordinates(context, error.profile);
        if (sent && mounted) {
          await _reloadLocationProfile(afterSubmission: true);
        }
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(error.toString().replaceFirst('Bad state: ', '')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _punchBusy = false);
    }
  }

  Future<String?> _confirmInterruptedPhotos() => showDialog<String>(
    context: context,
    builder:
        (context) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          iconPadding: const EdgeInsets.only(top: 24, bottom: 8),
          titlePadding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          contentPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          icon: Container(
            width: 52,
            height: 52,
            decoration: const BoxDecoration(
              color: Color(0xFFFFEEEB),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.photo_camera_outlined,
              color: loackerRed,
              size: 26,
            ),
          ),
          title: const Text(
            'Start punch-in?',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
          content: const Text(
            'Photo capture was interrupted. Retry taking photos or start your shift without photos.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, height: 1.4),
          ),
          actions: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FilledButton.icon(
                  onPressed: () => Navigator.pop(context, 'retry'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Retry photos'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(context, 'start'),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 44),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text('Punch in anyway'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextButton(
                        onPressed: () => Navigator.pop(context, 'cancel'),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 44),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text('Cancel'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
  );

  Future<bool> _confirmTimeOnly(String message) async {
    return await showDialog<bool>(
          context: context,
          builder:
              (context) => AlertDialog(
                title: const Text('Start punch-in?'),
                content: Text(message),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('Start punch-in'),
                  ),
                ],
              ),
        ) ??
        false;
  }

  Future<void> _uploadPunchPhotos(
    String owner,
    String punchId,
    List<AttendancePhoto> photos,
  ) async {
    if (photos.isEmpty) return;
    try {
      for (final photo in photos) {
        if (await _tokens.userId() != owner) return;
        await uploadAttendancePhoto(_api, punchId, photo);
      }
      if (await _tokens.userId() == owner &&
          await _tokens.punchedPresenceId() == punchId) {
        await _tokens.markAttendancePhotoDone(punchId);
        if (mounted && _punchedPresenceId == punchId) {
          setState(() => _attendancePhotoDone = true);
        }
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Timer started. Photo upload failed. Use Attendance Photo to try again.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _punchOut() async {
    if (_punchBusy || !_isPunchedIn) return;
    setState(() => _punchBusy = true);
    try {
      await context.read<AttendanceTrackingService>().punchOut();
      if (mounted) {
        setState(() {
          _punchedInAt = null;
          _punchedShiftEnd = null;
          _punchedPresenceId = null;
          _attendancePhotoDone = false;
        });
      }
    } catch (error) {
      if (mounted) {
        await _loadPunchState();
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not punch out: $error')));
      }
    } finally {
      if (mounted) setState(() => _punchBusy = false);
    }
  }

  Future<void> _checkConnectivity() async {
    try {
      _onConnectivityChanged(await Connectivity().checkConnectivity());
    } catch (_) {
      _onConnectivityChanged(const [ConnectivityResult.none]);
    }
  }

  void _onConnectivityChanged(List<ConnectivityResult> results) {
    final connected = results.any(
      (result) => result != ConnectivityResult.none,
    );
    if (mounted && connected != _hasNetwork) {
      setState(() => _hasNetwork = connected);
      if (connected) {
        unawaited(_initializeScreen());
        _retryAttendanceUploads();
      }
    }
  }

  void _retryAttendanceUploads() {
    unawaited(
      context
          .read<AttendanceTrackingService>()
          .retryPendingUploads()
          .then((_) => _loadPunchState())
          .catchError(
            (Object error) =>
                debugPrint('Attendance upload retry failed: $error'),
          ),
    );
  }

  Future<void> _loadQueuedSales() async {
    try {
      final queue = await _offlineQueue;
      final ownerId = await _ownerId;
      final sales =
          ownerId == null ? <QueuedSale>[] : await queue.recent(ownerId);
      if (mounted) setState(() => _queuedSales = sales);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Local sales storage could not be opened. Sales cannot be saved offline.',
            ),
          ),
        );
      }
    }
  }

  Future<SalesSummary> _loadLocalSummary({Future<void>? afterOrders}) async {
    await afterOrders;
    final ownerId = await _ownerId;
    if (ownerId == null) {
      return const SalesSummary(todayRevenue: 0, unitsSold: 0);
    }
    final queue = await _offlineQueue;
    final summary = await queue.todaySummary(ownerId);
    double? incentive;
    double? todayIncentive;
    double? previousIncentive;
    if (_hasNetwork && !_isOfflineMode) {
      try {
        final breakdown = await _api.getIncentiveSummary().timeout(
          const Duration(seconds: 5),
        );
        incentive = breakdown.total;
        todayIncentive = breakdown.today;
        previousIncentive = breakdown.previous;
      } catch (_) {
        // Incentives require confirmed server sales.
      }
    }
    return SalesSummary(
      todayRevenue: summary.todayRevenue,
      unitsSold: summary.unitsSold,
      incentiveAmount: incentive,
      todayIncentiveAmount: todayIncentive,
      previousIncentiveAmount: previousIncentive,
    );
  }

  Future<void> _syncQueuedSales() async {
    if (_syncing || !_hasNetwork || !mounted) {
      return;
    }
    _syncing = true;
    try {
      if (await _tokens.isOfflineSession()) {
        return;
      }
      final queue = await _offlineQueue;
      final ownerId = await _ownerId;
      if (ownerId == null) return;
      final authenticatedOwner = await _tokens.authenticatedUserId();
      if (authenticatedOwner != ownerId) return;
      var stockChanged = false;
      for (final sale in await queue.pending(ownerId)) {
        if (!mounted ||
            !_hasNetwork ||
            await _tokens.authenticatedUserId() != ownerId) {
          break;
        }
        try {
          final serverTransactionId = await _api.recordSaleItems(
            items: _serverItems(sale.items),
            idempotencyKey: sale.idempotencyKey,
            createdAt: sale.createdAt,
          );
          await queue.markSynced(
            sale.idempotencyKey,
            serverTransactionId: serverTransactionId,
          );
          stockChanged = true;
        } on DioException catch (error) {
          if (error.type == DioExceptionType.cancel) break;
          await _recordSyncFailure(queue, sale.idempotencyKey, error);
          final status = error.response?.statusCode;
          if (status == null || status == 401 || status >= 500) break;
        } catch (error) {
          await queue.recordFailure(sale.idempotencyKey, error.toString());
        }
      }
      if (stockChanged && mounted) {
        final inventory = context.read<InventorySync?>();
        if (inventory != null) {
          unawaited(inventory.synchronize().catchError((Object _) {}));
        }
      }
      await _loadQueuedSales();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Saved sales remain on this device. Sync could not run: $error',
            ),
          ),
        );
      }
    } finally {
      _syncing = false;
    }
  }

  Future<void> _syncNow() async {
    if (!_hasNetwork) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No network connection. Sales stay saved locally.'),
        ),
      );
      return;
    }
    await _refreshAndSync();
    if (!mounted) return;
    setState(() {
      _summary = _loadLocalSummary();
    });
    final pending =
        _queuedSales
            .where((sale) => sale.status == 'PENDING' && sale.syncEligible)
            .length;
    final selectedOwner = await _ownerId;
    final signedInOwner = await _tokens.authenticatedUserId();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          pending == 0
              ? (_queuedSales.any((sale) => !sale.syncEligible)
                  ? 'Local-only sales are saved on this device. Export the CSV to share them.'
                  : 'All saved sales are synchronized.')
              : selectedOwner != signedInOwner
              ? '$pending sale(s) remain local. Sign in as the selected promoter to sync them, or export the CSV.'
              : '$pending sale(s) remain saved on this device. Check the service or connection, or export the CSV.',
        ),
      ),
    );
  }

  Future<void> _exportLocalData(ExportDataType type) =>
      showReturnExport(context, _ownerId, type);

  List<Map<String, Object>> _serverItems(List<Map<String, Object>> items) =>
      items
          .map(
            (item) => <String, Object>{
              'productId': item['productId']!,
              'quantity': item['quantity']!,
              'children': item['children'] ?? <Map<String, Object>>[],
            },
          )
          .toList(growable: false);

  Future<void> _saveSales(List<Map<String, Object>> items) async {
    final queue = await _offlineQueue;
    final ownerId = await _ownerId;
    if (ownerId == null) {
      throw StateError(
        'This session could not be linked to the promoter account.',
      );
    }
    final offlineSession = await _tokens.isOfflineSession();
    await queue.enqueuePacks(
      ownerId: ownerId,
      items: items,
      useServerCatalog:
          !offlineSession && await _tokens.authenticatedUserId() == ownerId,
    );
    if (!mounted) return;
    setState(() {
      _cartItems = [];
      _products = _loadLocalProducts();
      _summary = _loadLocalSummary();
    });
    final message =
        items.length == 1
            ? 'Sale saved.'
            : '${items.length} sales saved separately.';
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
    unawaited(_loadQueuedSales());
    if (!offlineSession && _hasNetwork) unawaited(_syncAfterSave());
  }

  Future<void> _syncAfterSave() async {
    try {
      // An in-flight sync may have read the queue before these sales were saved.
      await _refreshing;
    } catch (error) {
      debugPrint('Sales refresh failed: $error');
    }
    if (!mounted) return;
    try {
      await _refreshAndSync();
    } catch (error) {
      debugPrint('Sales refresh after saving failed: $error');
    }
  }

  Future<void> _recordSyncFailure(
    OfflineSalesQueue queue,
    String key,
    DioException error,
  ) async {
    final status = error.response?.statusCode;
    final message = _serverMessage(error);
    if (status == 409) {
      await queue.markForReview(key, message);
    } else if (status != null &&
        status >= 400 &&
        status < 500 &&
        status != 401) {
      await queue.markRejected(key, message);
    } else {
      await queue.recordFailure(key, message);
    }
  }

  String _serverMessage(DioException error) {
    final body = error.response?.data;
    if (body is Map<String, dynamic>) {
      final detail = body['detail'] ?? body['message'];
      if (detail is String && detail.isNotEmpty) return detail;
    }
    return error.message ?? 'Sale synchronization failed.';
  }

  bool get _hasUnsyncedSales =>
      _queuedSales.any((sale) => sale.status != 'SYNCED');

  Future<void> _refresh() {
    final orders = _orders.refresh(_ownerId);
    final products = _refreshProductsFromServer();
    final summary = _loadLocalSummary(afterOrders: orders);
    final profile = _reloadLocationProfile();
    setState(() {
      _summary = summary;
      _products = products;
    });
    return Future.wait<void>([
      orders,
      products.then((_) {}),
      // The location header displays profile failures separately.
      profile.then<void>((_) {}, onError: (Object _) {}),
    ]);
  }

  Future<void> _refreshAndSync() {
    return _refreshing ??= () async {
      await _syncQueuedSales();
      if (mounted) await _refresh();
    }().whenComplete(() => _refreshing = null);
  }

  Future<PromoterProfile> _loadProfile() async {
    final tokens = _tokens;
    final ownerId = await tokens.userId();
    final queue = await _offlineQueue;
    if ((await tokens.isOfflineSession()) && ownerId != null) {
      final saved = await queue.localProfile(ownerId);
      if (saved != null) return PromoterProfile.fromJson(saved);
    }
    try {
      final profile = await _api.getPromoterProfile();
      if (ownerId != null && await tokens.userId() == ownerId) {
        await queue.saveProfile(ownerId, profile.toJson());
      }
      return profile;
    } catch (_) {
      if (ownerId != null) {
        final saved = await queue.localProfile(ownerId);
        if (saved != null) return PromoterProfile.fromJson(saved);
      }
      rethrow;
    }
  }

  Future<PromoterProfile> _reloadLocationProfile({
    bool afterSubmission = false,
  }) async {
    final pending = _profileRefresh;
    if (pending != null) {
      if (!afterSubmission) return pending;
      // A fetch started before the submission may still have the old status.
      try {
        await pending;
      } catch (_) {}
      if (!mounted) return pending;
      return _reloadLocationProfile();
    }
    final profile = _loadProfile().whenComplete(() => _profileRefresh = null);
    _profileRefresh = profile;
    setState(() {
      _profile = profile;
    });
    return profile;
  }

  Future<void> _checkCoordinateApproval() async {
    if (_isOfflineMode ||
        !_hasNetwork ||
        _profileRefresh != null ||
        !TickerMode.of(context) ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    final current = _profile;
    try {
      final profile = await current;
      if (mounted &&
          current == _profile &&
          profile.coordinateRequestStatus == 'PENDING') {
        await _reloadLocationProfile();
      }
    } catch (_) {
      // The profile loader uses the saved status if the server is unavailable.
    }
  }

  Future<PromoterProfile> _loadLocalProfile() async {
    final ownerId = await _ownerId;
    if (ownerId == null) throw StateError('No local promoter account.');
    final queue = await _offlineQueue;
    final saved = await queue.localProfile(ownerId);
    if (saved == null) throw StateError('No saved promoter profile.');
    return PromoterProfile.fromJson(saved);
  }

  Future<List<Product>> _loadLocalProducts() async {
    final ownerId = await _ownerId;
    if (ownerId == null) return const <Product>[];
    final queue = await _offlineQueue;
    final saved = await queue.products(ownerId);
    return saved.map(_productFromDatabase).toList();
  }

  Product _productFromDatabase(Map<String, Object?> product) =>
      Product.fromDatabase(product);

  Future<List<Product>> _refreshProductsFromServer() async {
    try {
      final tokens = _tokens;
      if (await tokens.isOfflineSession()) {
        return await _loadLocalProducts();
      }
      final products = await _api.getProducts();
      final ownerId = await _ownerId;
      if (ownerId != null && await tokens.userId() == ownerId) {
        final queue = await _offlineQueue;
        await queue.saveProducts(
          ownerId,
          products.map((product) => product.toCatalogJson()).toList(),
        );
      }
      final allProducts = await _loadLocalProducts();
      if (mounted) {
        setState(() => _serverReachable = true);
        context.read<ProductsRevisionCubit>().increment();
      }
      return allProducts;
    } catch (_) {
      if (mounted) setState(() => _serverReachable = false);
      return await _loadLocalProducts();
    }
  }

  Future<Uint8List> _loadDailySalesImage() async {
    final owner = await _ownerId;
    if (owner == null || await _tokens.userId() != owner) {
      throw StateError('Sign in to share sales.');
    }
    final queue = await _offlineQueue;
    return dailySalesImage(
      await queue.todaySales(owner),
      await queue.products(owner),
    );
  }

  Future<String> _loadDailySalesText() async {
    final owner = await _ownerId;
    if (owner == null || await _tokens.userId() != owner) {
      throw StateError('Sign in to share sales.');
    }
    final queue = await _offlineQueue;
    return dailySalesLines(
      await queue.todaySales(owner),
      await queue.products(owner),
    ).join('\n');
  }

  bool _isToday(DateTime value) {
    final local = value.toLocal();
    final now = DateTime.now();
    return local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
  }

  @override
  Widget build(BuildContext context) {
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
        PopupMenuButton<String>(
          tooltip: 'More options',
          onSelected: (action) {
            switch (action) {
              case 'details':
                _showSalesDetails(_orders.watch(_ownerId, limit: 5));
              case 'presence':
                _exportLocalData(ExportDataType.presence);
              case 'export-all':
                _exportLocalData(ExportDataType.all);
              case 'logout':
                context.read<AuthCubit>().logout();
            }
          },
          itemBuilder:
              (_) => const [
                PopupMenuItem(
                  value: 'details',
                  child: Text('Saved sales & recent sales'),
                ),
                PopupMenuItem(
                  value: 'presence',
                  child: Text('Export presence'),
                ),
                PopupMenuItem(value: 'export-all', child: Text('Export all')),
                PopupMenuItem(value: 'logout', child: Text('Sign out')),
              ],
        ),
      ],
      child: RefreshIndicator(
        onRefresh: _refreshAndSync,
        child: LoackerHomeLayout(
          headerBuilder:
              (compact) => _LocationHeader(
                profile: _profile,
                refreshProfile: _reloadLocationProfile,
                compact: compact,
                actions: _attendanceCardActions(),
                timers:
                    _isPunchedIn
                        ? KioskPresenceTimers(
                          key: ValueKey((_punchedInAt, _punchedPresenceId)),
                          queue: _offlineQueue,
                          ownerId: _ownerId,
                          presenceId: _punchedPresenceId,
                          punchedAt: _punchedInAt!,
                          punchEnd: _punchedShiftEnd!,
                        )
                        : const KioskTimerRow(),
              ),
          punchBuilder:
              (height, compact) =>
                  _attendancePunchCard(tileHeight: height, compact: compact),
          summary: FutureBuilder<SalesSummary>(
            future: _summary,
            builder: (context, snapshot) {
              if (snapshot.hasError) return _LoadError(onRetry: _refresh);
              if (!snapshot.hasData) {
                return const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                  child: ShimmerLoading(
                    label: 'Loading sales summary',
                    child: ShimmerBar(height: 56, radius: 16),
                  ),
                );
              }
              return _SummarySection(summary: snapshot.data!);
            },
          ),
          action: _ActionButton(
            icon: const KioskIcon('plus', size: 22, color: Colors.white),
            label:
                _cartItemCount == 0
                    ? 'Record Sales'
                    : 'Record Sales \u00B7 $_cartItemCount item' +
                        (_cartItemCount == 1 ? '' : 's'),
            onPressed: _showSaleSheet,
          ),
          recentSales: _homeRecentSales(),
        ),
      ),
    );
  }

  Widget _homeRecentSales() => Column(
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
      StreamBuilder<SalesOrdersSnapshot>(
        stream: _homeRecentOrders,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const LoackerCard(
              child: Text('Could not load recent sales.'),
            );
          }
          final orders = snapshot.data?.orders;
          if (orders == null) {
            return const ShimmerCardRows(
              label: "Loading today's sales",
              count: 2,
            );
          }
          final todayOrders =
              orders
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
                      _RecentSaleRow(sale: shownOrders[i]),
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

  Future<void> _reportIssue() async {
    final owner = await _ownerId;
    final offline = await _tokens.isOfflineSession();
    if (!mounted || owner == null) return;
    if (offline) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sign in online to send an issue report.'),
        ),
      );
      return;
    }
    final sent = await Navigator.of(context, rootNavigator: true).push<String>(
      MaterialPageRoute(
        builder:
            (_) =>
                PromoterPhotoUpload(owner: owner, profile: false, issue: true),
      ),
    );
    if (mounted && sent != null)
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Issue sent to your manager.')),
      );
  }

  Future<void> _showSalesDetails(
    Stream<SalesOrdersSnapshot> orders,
  ) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder:
        (sheetContext) => StatefulBuilder(
          builder:
              (_, updateSheet) => ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(sheetContext).height * .82,
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Recent sales',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () {
                              Navigator.of(sheetContext).pop();
                              context.go('/history');
                            },
                            child: const Text('Show more'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      _recentSalesList(orders),
                      if (!_isOfflineMode &&
                              (!_hasNetwork || _serverReachable == false) ||
                          _hasUnsyncedSales) ...[
                        const SizedBox(height: 16),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Expanded(
                                      child: Text(
                                        'Saved sales',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      _isOfflineMode
                                          ? 'Access file session'
                                          : !_hasNetwork
                                          ? 'Offline'
                                          : _syncing
                                          ? 'Syncing'
                                          : _serverReachable == true
                                          ? 'Online'
                                          : 'Server unavailable',
                                    ),
                                  ],
                                ),
                                if (_queuedSales.isEmpty)
                                  const Padding(
                                    padding: EdgeInsets.only(top: 8),
                                    child: Text(
                                      'New sales will be saved on this device until connected.',
                                    ),
                                  ),
                                if (_hasUnsyncedSales)
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      top: 8,
                                      bottom: 8,
                                    ),
                                    child: Wrap(
                                      spacing: 8,
                                      children: [
                                        if (_queuedSales.any(
                                          (sale) =>
                                              sale.status == 'PENDING' &&
                                              sale.syncEligible,
                                        ))
                                          OutlinedButton.icon(
                                            onPressed:
                                                _syncing
                                                    ? null
                                                    : () async {
                                                      await _syncNow();
                                                      if (sheetContext.mounted)
                                                        updateSheet(() {});
                                                    },
                                            icon: const Icon(Icons.sync),
                                            label: const Text('Sync now'),
                                          ),
                                        OutlinedButton.icon(
                                          onPressed:
                                              () => _exportLocalData(
                                                ExportDataType.sales,
                                              ),
                                          icon: const Icon(
                                            Icons.point_of_sale_outlined,
                                          ),
                                          label: const Text('Export sales'),
                                        ),
                                        OutlinedButton.icon(
                                          onPressed:
                                              () => _exportLocalData(
                                                ExportDataType.presence,
                                              ),
                                          icon: const Icon(
                                            Icons.location_on_outlined,
                                          ),
                                          label: const Text('Export presence'),
                                        ),
                                        OutlinedButton.icon(
                                          onPressed:
                                              () => _exportLocalData(
                                                ExportDataType.all,
                                              ),
                                          icon: const Icon(
                                            Icons.archive_outlined,
                                          ),
                                          label: const Text('Export all'),
                                        ),
                                      ],
                                    ),
                                  ),
                                if (_hasUnsyncedSales)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: Text(
                                      '${_queuedSales.where((sale) => sale.status != 'SYNCED').length} order(s) saved on this device.',
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
        ),
  );

  Widget _recentSalesList(
    Stream<SalesOrdersSnapshot> orders,
  ) => StreamBuilder<SalesOrdersSnapshot>(
    stream: orders,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const LoackerCard(child: Text('Could not load saved orders.'));
      }
      final data = snapshot.data;
      if (data == null) {
        return const ShimmerCardRows(label: 'Loading recent orders', count: 2);
      }
      if (data.orders.isEmpty) {
        return const LoackerCard(child: Text('No sales recorded yet.'));
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final sale in data.orders)
            OrderCard(
              key: ValueKey('recent-order-${sale.transactionId}'),
              sale: sale,
              productImages: data.productImages,
            ),
        ],
      );
    },
  );

  int get _cartItemCount => _cartItems.length;

  Future<void> _showSaleSheet() async {
    List<Product> products;
    try {
      products = await _products;
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Product list could not be opened.')),
        );
      return;
    }
    if (!mounted) return;
    if (!products.any((product) => !product.isChild)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No parent products available. Import an updated access file.',
          ),
        ),
      );
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      useSafeArea: true,
      builder:
          (_) => PackSaleSheet(
            products: products,
            initialItems: _cartItems,
            onChanged: (items) {
              if (!mounted) return;
              setState(() => _cartItems = items);
            },
            onSave: _saveSales,
          ),
    );
  }
}

class _PunchElapsedTime extends StatefulWidget {
  const _PunchElapsedTime({
    required this.startedAt,
    required this.shiftEnd,
    required this.onShiftExpired,
    required this.style,
  });

  final DateTime startedAt;
  final DateTime shiftEnd;
  final VoidCallback onShiftExpired;
  final TextStyle style;

  @override
  State<_PunchElapsedTime> createState() => _PunchElapsedTimeState();
}

class _PunchElapsedTimeState extends State<_PunchElapsedTime> {
  Timer? _timer;
  bool _expired = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void didUpdateWidget(covariant _PunchElapsedTime oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.startedAt != widget.startedAt ||
        oldWidget.shiftEnd != widget.shiftEnd) {
      _expired = false;
    }
  }

  void _tick() {
    final now = DateTime.now().toUtc();
    if (!now.isBefore(widget.shiftEnd)) {
      _timer?.cancel();
      if (!_expired) {
        _expired = true;
        widget.onShiftExpired();
      }
      return;
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final elapsed = DateTime.now().toUtc().difference(widget.startedAt);
    final hours = elapsed.inHours.toString().padLeft(2, '0');
    final minutes = (elapsed.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (elapsed.inSeconds % 60).toString().padLeft(2, '0');
    return Text('$hours:$minutes:$seconds', style: widget.style);
  }
}

class _LocationHeader extends StatefulWidget {
  const _LocationHeader({
    required this.profile,
    required this.refreshProfile,
    required this.timers,
    required this.actions,
    this.compact = false,
  });
  final Future<PromoterProfile> profile;
  final Future<PromoterProfile> Function({required bool afterSubmission})
  refreshProfile;
  final bool compact;
  final Widget timers;
  final Widget actions;

  @override
  State<_LocationHeader> createState() => _LocationHeaderState();
}

class _LocationHeaderState extends State<_LocationHeader> {
  bool _findingCoordinates = false;

  Future<void> _openKioskLocation() async {
    if (_findingCoordinates) return;
    setState(() => _findingCoordinates = true);
    try {
      final profile = await widget.refreshProfile(afterSubmission: false);
      if (!mounted) return;
      final submitted = await showCurrentLocationSheet(context, profile);
      if (submitted && mounted) {
        await widget.refreshProfile(afterSubmission: true);
      }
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
                padding: EdgeInsets.all(widget.compact ? 12 : 16),
                child: _buildIdentity(),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: Color(0xFFF0DEDC))),
          ),
          child: widget.actions,
        ),
        Container(
          padding: EdgeInsets.symmetric(
            horizontal: 10,
            vertical: widget.compact ? 8 : 11,
          ),
          decoration: const BoxDecoration(
            color: Color(0xFFFFF5F4),
            border: Border(top: BorderSide(color: Color(0xFFF0DEDC))),
          ),
          child: widget.timers,
        ),
      ],
    ),
  );

  Widget _buildIdentity() => FutureBuilder<PromoterProfile>(
    future: widget.profile,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const LoackerLocationRow(
          icon: Icons.location_on_outlined,
          label: 'Working location',
          value: 'Unavailable',
        );
      }
      if (!snapshot.hasData) {
        return ShimmerLoading(
          label: 'Loading working location',
          child: Row(
            children: [
              ShimmerBar(
                width: widget.compact ? 62 : 78,
                height: widget.compact ? 80 : 100,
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
      final profile = snapshot.data!;
      return LoackerGreeting(
        name: profile.fullName,
        profilePhotoUrl: profile.profilePhotoUrl,
        compact: widget.compact,
        trailing: const SizedBox.shrink(),
        details: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LoackerLocationRow(
              icon: Icons.location_on_outlined,
              label: 'Working Location',
              value:
                  profile.locationCity?.trim().isNotEmpty == true
                      ? profile.locationCity!.trim()
                      : profile.locationName ?? 'No kiosk assigned',
            ),
            SizedBox(height: widget.compact ? 5 : 7),
            Row(
              children: [
                SizedBox(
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
                    _shiftLabel(profile),
                    semanticsLabel: 'Shift: ${_shiftLabel(profile)}',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (profile.hasAssignedKioskCoordinates &&
                    profile.coordinateRequestStatus == 'APPROVED')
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
            SizedBox(height: widget.compact ? 7 : 9),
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
                  onTap: _findingCoordinates ? null : _openKioskLocation,
                  borderRadius: BorderRadius.circular(20),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: widget.compact ? 9 : 11,
                      vertical: widget.compact ? 4 : 5,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_findingCoordinates)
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
                            _findingCoordinates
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
    },
  );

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
}

class _RecentSaleRow extends StatelessWidget {
  const _RecentSaleRow({required this.sale});

  final SaleHistory sale;

  @override
  Widget build(BuildContext context) {
    final title =
        sale.items.isEmpty
            ? 'Sale'
            : sale.items.length == 1
            ? sale.items.first.productName
            : '${sale.items.first.productName} +${sale.items.length - 1} more';
    final quantity = sale.items.fold<int>(
      0,
      (total, item) => total + item.quantity,
    );
    final amount = NumberFormat.currency(
      locale: 'en_IN',
      symbol: '₹',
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
                  '${DateFormat('dd MMM, hh:mm a').format(sale.createdAt.toLocal())} · $quantity ${quantity == 1 ? 'unit' : 'units'}',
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

class _SummarySection extends StatelessWidget {
  const _SummarySection({required this.summary});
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
    final hasToday = today > 0;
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
                            hasToday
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

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });
  final Widget icon;
  final String label;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 48),
    child: FilledButton.icon(
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      onPressed: onPressed,
      icon: icon,
      label: Text(label),
    ),
  );
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.onRetry});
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
