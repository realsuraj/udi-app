import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';

import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/shared/widgets/loacker_brand.dart';
import '../../sales/domain/promoter_models.dart';
import '../data/attendance_tracking_service.dart';
import 'coordinate_approval_badge.dart';

Future<void> showAssignedKioskCoordinates(
  BuildContext context,
  PromoterProfile profile,
) async {
  final latitude = profile.latitude;
  final longitude = profile.longitude;
  if (!PromoterProfile.validCoordinates(latitude, longitude)) return;

  await showDialog<void>(
    context: context,
    builder:
        (dialogContext) => AlertDialog(
          title: const Text('Kiosk location set by admin'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (profile.locationName case final name?) ...[
                Text(name, style: Theme.of(dialogContext).textTheme.titleSmall),
                const SizedBox(height: 8),
              ],
              SelectableText(
                'Latitude: ${latitude!.toStringAsFixed(6)}\n'
                'Longitude: ${longitude!.toStringAsFixed(6)}',
              ),
              const SizedBox(height: 12),
              const Text(
                'Please contact your admin to change the location target.',
              ),
            ],
          ),
          scrollable: true,
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Close'),
            ),
          ],
        ),
  );
}

Future<bool> promptForKioskCoordinates(
  BuildContext context,
  PromoterProfile profile,
) async {
  if (profile.hasAssignedKioskCoordinates) {
    await showAssignedKioskCoordinates(context, profile);
    return false;
  }
  if (profile.coordinateRequestStatus == 'PENDING') {
    _showMessage(
      context,
      'Your kiosk coordinates are awaiting admin approval.',
    );
    return false;
  }
  final send = await showDialog<bool>(
    context: context,
    builder:
        (context) => AlertDialog(
          title: const Text('Request kiosk coordinate approval'),
          content: Text(
            'Stand at ${profile.locationName ?? 'your kiosk'} and send your GPS coordinates to an administrator before punching in.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Send coordinates'),
            ),
          ],
        ),
  );
  if (send != true || !context.mounted) return false;
  return requestKioskCoordinates(context, profile);
}

Future<bool> requestKioskCoordinates(
  BuildContext context,
  PromoterProfile profile,
) async {
  if (profile.hasAssignedKioskCoordinates) {
    await showAssignedKioskCoordinates(context, profile);
    return false;
  }
  final tokens = context.read<TokenStore>();
  final attendance = context.read<AttendanceTrackingService>();
  try {
    if (await tokens.isOfflineSession()) {
      throw StateError(
        'Sign in online to send kiosk coordinates for approval.',
      );
    }
    if (!profile.hasLocationAndShift) {
      throw StateError(
        'Ask your administrator to assign a kiosk and shift first.',
      );
    }
    if (!context.mounted) return false;
    if (!await Geolocator.isLocationServiceEnabled()) {
      await Geolocator.openLocationSettings();
      throw StateError('Turn on location services, then try again.');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied && context.mounted) {
      permission = await Geolocator.requestPermission();
    }
    if (permission != LocationPermission.whileInUse &&
        permission != LocationPermission.always) {
      if (permission == LocationPermission.deniedForever) {
        await Geolocator.openAppSettings();
      }
      throw StateError(
        'Allow location access in app settings, then try again.',
      );
    }
    if (await Geolocator.getLocationAccuracy() !=
        LocationAccuracyStatus.precise) {
      throw StateError(
        'Enable precise location in app settings, then try again.',
      );
    }
    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 12),
      ),
    );
    if (!context.mounted) return false;
    await attendance.submitKioskCoordinates(profile, position);
    if (context.mounted) {
      _showMessage(context, 'Kiosk coordinates sent for admin approval.');
    }
    return true;
  } on TimeoutException {
    if (context.mounted) {
      _showMessage(
        context,
        'GPS could not get a fix. Try again while standing at the kiosk.',
      );
    }
  } on DioException catch (error) {
    if (context.mounted) {
      final body = error.response?.data;
      final message = body is Map ? body['message'] : null;
      _showMessage(
        context,
        message is String && message.isNotEmpty
            ? message
            : 'Could not send coordinates. Check your connection and try again.',
      );
    }
  } catch (error) {
    if (context.mounted) {
      _showMessage(context, error.toString().replaceFirst('Bad state: ', ''));
    }
  }
  return false;
}

void _showMessage(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

/// Opens a modal sheet to fetch and display the promoter's current GPS
/// location alongside the assigned kiosk location (and request approval if
/// kiosk coordinates are not yet assigned).
Future<bool> showCurrentLocationSheet(
  BuildContext context,
  PromoterProfile profile,
) async {
  final submitted = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    useSafeArea: true,
    backgroundColor: loackerPaper,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => _CurrentLocationSheet(profile: profile),
  );
  return submitted == true;
}

class _CurrentLocationSheet extends StatefulWidget {
  const _CurrentLocationSheet({required this.profile});

  final PromoterProfile profile;

  @override
  State<_CurrentLocationSheet> createState() => _CurrentLocationSheetState();
}

class _CurrentLocationSheetState extends State<_CurrentLocationSheet> {
  Position? _position;
  String? _error;
  bool _loading = false;
  bool _submitting = false;
  bool _openLocationSettings = false;
  bool _openAppSettings = false;
  bool _copiedCurrent = false;
  bool _copiedKiosk = false;
  Timer? _copyResetTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_fetchCurrentLocation());
  }

  @override
  void dispose() {
    _copyResetTimer?.cancel();
    super.dispose();
  }

  Future<void> _fetchCurrentLocation() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
      _openLocationSettings = false;
      _openAppSettings = false;
    });
    try {
      if (!kIsWeb && !await Geolocator.isLocationServiceEnabled()) {
        if (!mounted) return;
        setState(() {
          _openLocationSettings = true;
          _error = 'Turn on device location services to get your position.';
        });
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        if (!mounted) return;
        setState(() {
          _openAppSettings =
              !kIsWeb && permission == LocationPermission.deniedForever;
          _error =
              permission == LocationPermission.deniedForever
                  ? 'Location permission is blocked. Allow it in settings.'
                  : 'Location permission is required to read your position.';
        });
        return;
      }
      if (!kIsWeb &&
          await Geolocator.getLocationAccuracy() !=
              LocationAccuracyStatus.precise) {
        if (!mounted) return;
        setState(() {
          _openAppSettings = true;
          _error = 'Enable precise location in app settings for an accurate fix.';
        });
        return;
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      if (!mounted) return;
      setState(() => _position = position);
    } on TimeoutException {
      if (mounted) {
        setState(
          () => _error = 'GPS timed out. Move to an open area and try again.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Could not read your current location. Try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _copyCoords(
    double latitude,
    double longitude, {
    required bool current,
  }) async {
    final text =
        '${latitude.toStringAsFixed(6)}, ${longitude.toStringAsFixed(6)}';
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    _copyResetTimer?.cancel();
    setState(() {
      _copiedCurrent = current;
      _copiedKiosk = !current;
    });
    _copyResetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() {
          _copiedCurrent = false;
          _copiedKiosk = false;
        });
      }
    });
  }

  Future<void> _openSettings() async {
    if (_openLocationSettings) {
      await Geolocator.openLocationSettings();
    } else if (_openAppSettings) {
      await Geolocator.openAppSettings();
    }
  }

  Future<void> _sendForApproval() async {
    if (_submitting) return;
    if (kIsWeb) {
      _showMessage(
        context,
        'Please download the mobile application to submit kiosk coordinates.',
      );
      return;
    }
    final tokens = context.read<TokenStore>();
    final attendance = context.read<AttendanceTrackingService>();
    setState(() => _submitting = true);
    try {
      if (await tokens.isOfflineSession()) {
        throw StateError(
          'Sign in online to send kiosk coordinates for approval.',
        );
      }
      if (!widget.profile.hasLocationAndShift) {
        throw StateError(
          'Ask your administrator to assign a kiosk and shift first.',
        );
      }
      if (_position == null) {
        await _fetchCurrentLocation();
      }
      final position = _position;
      if (position == null || !mounted) return;
      await attendance.submitKioskCoordinates(widget.profile, position);
      if (!mounted) return;
      _showMessage(context, 'Kiosk coordinates sent for admin approval.');
      Navigator.of(context).pop(true);
    } on DioException catch (error) {
      if (!mounted) return;
      final body = error.response?.data;
      final message = body is Map ? body['message'] : null;
      _showMessage(
        context,
        message is String && message.isNotEmpty
            ? message
            : 'Could not send coordinates. Check your connection and try again.',
      );
    } catch (error) {
      if (mounted) {
        _showMessage(context, error.toString().replaceFirst('Bad state: ', ''));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  String _formatDistance(double meters) {
    if (meters >= 1000) return '${(meters / 1000).toStringAsFixed(2)} km';
    return '${meters.round()} m';
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    final position = _position;
    final hasKiosk = profile.hasAssignedKioskCoordinates;
    final distance =
        position != null && hasKiosk
            ? Geolocator.distanceBetween(
              position.latitude,
              position.longitude,
              profile.latitude!,
              profile.longitude!,
            )
            : null;
    final insideGeofence =
        distance != null && distance <= profile.geofenceRadiusMeters;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        16 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: const Color(0xFFDAD0CD),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFE5E0),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.my_location_rounded,
                    color: loackerRed,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Current location',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: loackerInk,
                        ),
                      ),
                      if (profile.locationName case final name?)
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            color: Color(0xFF626578),
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(false),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _SheetSectionCard(
              title: 'Your live GPS position',
              trailing:
                  position != null
                      ? _CopyCoordButton(
                        copied: _copiedCurrent,
                        onTap:
                            () => _copyCoords(
                              position.latitude,
                              position.longitude,
                              current: true,
                            ),
                      )
                      : null,
              child:
                  _loading
                      ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Getting your current GPS location…',
                                style: TextStyle(
                                  fontSize: 14,
                                  color: Color(0xFF626578),
                                ),
                              ),
                            ),
                          ],
                        ),
                      )
                      : _error != null
                      ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFF4ED),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: const Color(0xFFF3C8B2),
                              ),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Icon(
                                  Icons.location_off_outlined,
                                  color: Color(0xFFC2410C),
                                  size: 20,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    _error!,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      color: Color(0xFF7C2D12),
                                      height: 1.35,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (_openLocationSettings || _openAppSettings) ...[
                            const SizedBox(height: 10),
                            OutlinedButton.icon(
                              onPressed: _openSettings,
                              icon: const Icon(Icons.settings_outlined, size: 18),
                              label: Text(
                                _openLocationSettings
                                    ? 'Open location settings'
                                    : 'Open app settings',
                              ),
                            ),
                          ],
                        ],
                      )
                      : position != null
                      ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _CoordinatePair(
                            latitude: position.latitude,
                            longitude: position.longitude,
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              _StatusChip(
                                icon: Icons.gps_fixed_rounded,
                                label: 'Accuracy ±${position.accuracy.round()} m',
                                color: const Color(0xFF192134),
                                background: const Color(0xFFF3F1F0),
                              ),
                              _StatusChip(
                                icon: Icons.schedule_rounded,
                                label: DateFormat(
                                  'hh:mm:ss a',
                                ).format(position.timestamp.toLocal()),
                                color: const Color(0xFF192134),
                                background: const Color(0xFFF3F1F0),
                              ),
                              if (!kIsWeb && position.isMocked)
                                const _StatusChip(
                                  icon: Icons.warning_amber_rounded,
                                  label: 'Mock GPS detected',
                                  color: Color(0xFFB45309),
                                  background: Color(0xFFFEF3C7),
                                ),
                              if (distance != null)
                                _StatusChip(
                                  icon:
                                      insideGeofence
                                          ? Icons.check_circle_rounded
                                          : Icons.info_outline_rounded,
                                  label:
                                      '${_formatDistance(distance)} from kiosk · ${insideGeofence ? 'Inside area' : 'Outside area'}',
                                  color:
                                      insideGeofence
                                          ? const Color(0xFF276720)
                                          : const Color(0xFFB45309),
                                  background:
                                      insideGeofence
                                          ? const Color(0xFFEAF6E8)
                                          : const Color(0xFFFEF3C7),
                                ),
                            ],
                          ),
                        ],
                      )
                      : const SizedBox.shrink(),
            ),
            const SizedBox(height: 12),
            _SheetSectionCard(
              title: 'Assigned kiosk location',
              trailing:
                  hasKiosk
                      ? _CopyCoordButton(
                        copied: _copiedKiosk,
                        onTap:
                            () => _copyCoords(
                              profile.latitude!,
                              profile.longitude!,
                              current: false,
                            ),
                      )
                      : null,
              child:
                  hasKiosk
                      ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _CoordinatePair(
                            latitude: profile.latitude!,
                            longitude: profile.longitude!,
                          ),
                          const SizedBox(height: 10),
                          if (profile.coordinateRequestStatus == 'APPROVED')
                            const CoordinateApprovalBadge()
                          else
                            const Text(
                              'Please contact your admin to change the kiosk target.',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Color(0xFF626578),
                              ),
                            ),
                        ],
                      )
                      : profile.coordinateRequestStatus == 'PENDING'
                      ? const _StatusChip(
                        icon: Icons.hourglass_top_rounded,
                        label: 'Awaiting admin approval',
                        color: Color(0xFFB45309),
                        background: Color(0xFFFEF3C7),
                      )
                      : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'No kiosk coordinates assigned yet. Stand at your kiosk and send your current GPS position for admin approval.',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: Color(0xFF626578),
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            onPressed:
                                (_loading || _submitting)
                                    ? null
                                    : _sendForApproval,
                            icon:
                                _submitting
                                    ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                    : const Icon(
                                      Icons.send_outlined,
                                      size: 18,
                                    ),
                            label: Text(
                              _submitting
                                  ? 'Sending…'
                                  : 'Send current location for approval',
                            ),
                          ),
                        ],
                      ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _loading ? null : _fetchCurrentLocation,
              icon:
                  _loading
                      ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                      : const Icon(Icons.my_location_rounded, size: 20),
              label: Text(
                _loading
                    ? 'Getting location…'
                    : position == null
                    ? 'Get current location'
                    : 'Refresh location',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SheetSectionCard extends StatelessWidget {
  const _SheetSectionCard({
    required this.title,
    required this.child,
    this.trailing,
  });

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xFFE4DEDC)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF626578),
                ),
              ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
        const SizedBox(height: 10),
        child,
      ],
    ),
  );
}

class _CoordinatePair extends StatelessWidget {
  const _CoordinatePair({required this.latitude, required this.longitude});

  final double latitude;
  final double longitude;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: _CoordBox(label: 'Latitude', value: latitude.toStringAsFixed(6)),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: _CoordBox(
          label: 'Longitude',
          value: longitude.toStringAsFixed(6),
        ),
      ),
    ],
  );
}

class _CoordBox extends StatelessWidget {
  const _CoordBox({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: const Color(0xFFFFF8F7),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: const Color(0xFFF0DEDC)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: Color(0xFF626578),
          ),
        ),
        const SizedBox(height: 3),
        SelectableText(
          value,
          style: const TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
            color: loackerInk,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    ),
  );
}

class _CopyCoordButton extends StatelessWidget {
  const _CopyCoordButton({required this.copied, required this.onTap});

  final bool copied;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(16),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            copied ? Icons.check_rounded : Icons.copy_rounded,
            size: 14,
            color: copied ? const Color(0xFF276720) : loackerRed,
          ),
          const SizedBox(width: 4),
          Text(
            copied ? 'Copied' : 'Copy',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: copied ? const Color(0xFF276720) : loackerRed,
            ),
          ),
        ],
      ),
    ),
  );
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.icon,
    required this.label,
    required this.color,
    required this.background,
  });

  final IconData icon;
  final String label;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ),
      ],
    ),
  );
}
