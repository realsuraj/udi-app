// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import '../core/network/api_client.dart';
import '../core/security/token_store.dart';
import '../core/updates/app_update_dialog.dart';
import '../core/updates/app_version.dart';
import '../core/updates/github_app_updates.dart';
import '../modules/pick_and_mix/features/attendance/data/attendance_tracking_service.dart';
import '../shared/features/authentication/data/offline_access_service.dart';
import '../shared/features/authentication/data/repositories/auth_repository_impl.dart';
import '../shared/features/authentication/presentation/bloc/auth_cubit.dart';
import '../shared/features/authentication/presentation/offline_access_dialog.dart';
import 'router/app_router.dart';
import 'theme/app_theme.dart';

class PromoterApp extends StatelessWidget {
  const PromoterApp({super.key});

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) {
      final size = MediaQuery.sizeOf(context);
      if (size.shortestSide >= 600 || size.longestSide > 1000) {
        return const MaterialApp(
          debugShowCheckedModeBanner: false,
          home: _DebugRibbonOverlay(
            child: Scaffold(
              body: Center(
                child: Text('Open this app in a phone-sized window.'),
              ),
            ),
          ),
        );
      }
    }
    return const _SessionApp();
  }
}

class _SessionApp extends StatefulWidget {
  const _SessionApp();
  @override
  State<_SessionApp> createState() => _PromoterAppState();
}

class _PromoterAppState extends State<_SessionApp> {
  late final GoRouter _router;
  late final _UpdateBackButtonDispatcher _backButtonDispatcher;
  late final AuthCubit _authCubit;
  late final StreamSubscription<AuthState> _authSubscription;
  StreamSubscription<List<SharedMediaFile>>? _shareSubscription;
  Timer? _updateCheckTimer;
  SharedMediaFile? _pendingSharedFile;
  bool _handlingSharedFile = false;
  late final GitHubAppUpdates? _updates;
  late final Future<AppVersion?> _installedVersion;
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  AppLifecycleListener? _updateLifecycle;
  DateTime? _lastUpdateCheck;
  ({AndroidAppRelease release, AppVersion? installed})? _pendingUpdate;
  bool _reportedInstalledUpdate = false;
  bool _checkingForUpdate = false;
  bool _manualVersionCheck = false;

  @override
  void initState() {
    super.initState();
    _updates = !kIsWeb && Platform.isAndroid ? GitHubAppUpdates() : null;
    _installedVersion = kIsWeb ? Future.value(null) : AppVersion.installed();
    _backButtonDispatcher = _UpdateBackButtonDispatcher(
      () => _pendingUpdate != null,
    );
    _authCubit = AuthCubit(
      AuthRepositoryImpl(
        api: context.read<ApiClient>(),
        tokens: context.read<TokenStore>(),
        offlineAccess: kIsWeb ? null : context.read<OfflineAccessService>(),
        attendance: kIsWeb ? null : context.read<AttendanceTrackingService>(),
      ),
    );
    final tokens = context.read<TokenStore>();
    unawaited(_authCubit.restoreSession());
    _router = createAppRouter(
      authCubit: _authCubit,
      tokens: tokens,
      installedVersion: _installedVersion,
      onCheckForUpdates:
          _updates == null ? null : () => _checkForUpdates(manual: true),
    );
    _authSubscription = _authCubit.stream.listen((_) {
      _router.refresh();
      unawaited(_processPendingSharedFile());
    });
    if (kIsWeb) return;
    _shareSubscription = ReceiveSharingIntent.instance.getMediaStream().listen(
      _handleSharedFiles,
    );
    unawaited(
      ReceiveSharingIntent.instance
          .getInitialMedia()
          .then(_handleSharedFiles)
          .catchError((Object _) {}),
    );
    if (_updates != null) {
      _updateLifecycle = AppLifecycleListener(onResume: _checkForUpdates);
      _updateCheckTimer = Timer.periodic(const Duration(minutes: 30), (_) {
        if (WidgetsBinding.instance.lifecycleState ==
            AppLifecycleState.resumed) {
          _checkForUpdates();
        }
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkForUpdates());
    }
  }

  @override
  void dispose() {
    _updateLifecycle?.dispose();
    _updateCheckTimer?.cancel();
    _updates?.close();
    _authSubscription.cancel();
    _shareSubscription?.cancel();
    _authCubit.close();
    _router.dispose();
    super.dispose();
  }

  Future<void> _checkForUpdates({bool manual = false}) async {
    final updates = _updates;
    if (!mounted || updates == null || _pendingUpdate != null) return;
    if (manual) _manualVersionCheck = true;
    if (_checkingForUpdate) return;
    final now = DateTime.now();
    final lastCheck = _lastUpdateCheck;
    if (!manual &&
        lastCheck != null &&
        now.difference(lastCheck) < const Duration(minutes: 30)) {
      return;
    }
    _lastUpdateCheck = now;
    _checkingForUpdate = true;
    AppVersion? installed;
    try {
      if (!_reportedInstalledUpdate) {
        _reportedInstalledUpdate = true;
        await _reportInstalledUpdate(updates);
      }
      installed = await _installedVersion;
      final build = int.tryParse(installed?.build ?? '');
      if (build == null) {
        throw StateError('Installed Android build is unavailable');
      }
      final release = await updates.check(build);
      if (!mounted) return;
      if (release.build > build) {
        setState(
          () => _pendingUpdate = (release: release, installed: installed),
        );
      } else {
        if (_manualVersionCheck) {
          await _showVersionStatus(
            installed: installed,
            latest: release.appVersion,
          );
        }
      }
    } catch (_) {
      if (mounted && _manualVersionCheck) {
        await _showVersionStatus(
          installed: installed ?? await _installedVersion,
        );
      }
    } finally {
      _checkingForUpdate = false;
      _manualVersionCheck = false;
    }
  }

  Future<void> _showVersionStatus({
    AppVersion? installed,
    AppVersion? latest,
  }) async {
    if (!mounted) return;
    final dialogContext = _router.routerDelegate.navigatorKey.currentContext;
    if (dialogContext == null) return;
    await showDialog<void>(
      context: dialogContext,
      builder:
          (context) => AlertDialog(
            title: const Text('App updates'),
            content: Text(
              'Installed version: ${installed?.label ?? 'Unavailable'}\n'
              'Latest Android version: ${latest?.label ?? 'Could not check'}\n\n'
              '${latest == null ? 'Try checking again.' : 'No newer update is available.'}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close'),
              ),
            ],
          ),
    );
  }

  Future<void> _reportInstalledUpdate(GitHubAppUpdates updates) async {
    final version = await updates.takeInstalledUpdate();
    if (mounted && version != null) {
      _messenger.currentState?.showSnackBar(
        SnackBar(content: Text('Updated to version $version.')),
      );
    }
  }

  void _handleSharedFiles(List<SharedMediaFile> files) {
    if (!mounted || _pendingSharedFile != null || _handlingSharedFile) return;
    final shared =
        files.where((file) {
          final path = file.path.toLowerCase();
          return path.endsWith('.csv');
        }).firstOrNull;
    if (shared == null) return;
    _pendingSharedFile = shared;
    unawaited(_processPendingSharedFile());
  }

  Future<void> _processPendingSharedFile() async {
    final auth = _authCubit.state;
    final shared = _pendingSharedFile;
    if (!mounted ||
        shared == null ||
        _handlingSharedFile ||
        auth.isLoading ||
        auth.status == AuthStatus.initial) {
      return;
    }
    final dialogContext = _router.routerDelegate.navigatorKey.currentContext;
    if (dialogContext == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_processPendingSharedFile());
      });
      return;
    }

    _handlingSharedFile = true;
    _pendingSharedFile = null;
    try {
      if (auth.isAuthenticated) {
        await showDialog<void>(
          context: dialogContext,
          builder:
              (dialogContext) => AlertDialog(
                title: const Text('Already logged in'),
                content: const Text(
                  'You are already logged in. Sign out before using a shared access file.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: const Text('OK'),
                  ),
                ],
              ),
        );
      } else {
        final bytes = await File(shared.path).readAsBytes();
        if (!mounted) return;
        await showDialog<void>(
          context: dialogContext,
          barrierDismissible: false,
          builder:
              (_) => OfflineAccessDialog(
                initialFile: Uint8List.fromList(bytes),
                initialFileName: shared.path.split(Platform.pathSeparator).last,
              ),
        );
      }
      await ReceiveSharingIntent.instance.reset();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(dialogContext).showSnackBar(
          SnackBar(
            content: Text('Could not open the shared access file: $error'),
          ),
        );
      }
    } finally {
      _handlingSharedFile = false;
    }
  }

  @override
  Widget build(BuildContext context) => BlocProvider.value(
    value: _authCubit,
    child: MaterialApp.router(
      title: 'UDI Emp',
      scaffoldMessengerKey: _messenger,
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      routeInformationProvider: _router.routeInformationProvider,
      routeInformationParser: _router.routeInformationParser,
      routerDelegate: _router.routerDelegate,
      backButtonDispatcher: _backButtonDispatcher,
      builder:
          (context, child) => _DebugRibbonOverlay(
            child: AppUpdateOverlay(
              child: child!,
              dialog: switch (_pendingUpdate) {
                final update? => AppUpdateDialog(
                  updates: _updates!,
                  release: update.release,
                  installedVersion: update.installed,
                ),
                null => null,
              },
            ),
          ),
    ),
  );
}

class _UpdateBackButtonDispatcher extends RootBackButtonDispatcher {
  _UpdateBackButtonDispatcher(this.updateRequired);

  final bool Function() updateRequired;

  @override
  Future<bool> didPopRoute() async =>
      updateRequired() || await super.didPopRoute();
}

bool get _showDebugRibbon =>
    kDebugMode ||
    (kIsWeb &&
        const {'localhost', '127.0.0.1', '::1'}.contains(Uri.base.host));

class _DebugRibbonOverlay extends StatelessWidget {
  const _DebugRibbonOverlay({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!_showDebugRibbon) return child;
    return Stack(
      children: [
        child,
        Positioned(
          top: 26,
          left: -58,
          child: IgnorePointer(
            child: ExcludeSemantics(
              child: Transform.rotate(
                angle: -math.pi / 4,
                child: Container(
                  width: 210,
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    color: Color.fromARGB(255, 240, 108, 7),
                    boxShadow: [
                      BoxShadow(
                        color: Color(0x47000000),
                        blurRadius: 12,
                        offset: Offset(0, 4),
                      ),
                    ],
                  ),
                  child: const DefaultTextStyle(
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 2.5,
                      decoration: TextDecoration.none,
                    ),
                    child: Text('DEBUG'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
