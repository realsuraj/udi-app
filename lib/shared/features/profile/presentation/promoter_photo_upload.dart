import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'promoter_photo_gallery.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image/image.dart' as images;
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import 'package:promoter_kiosk/core/network/api_client.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/shared/widgets/share_image_button.dart';
import 'package:promoter_kiosk/shared/photos/photo_compression.dart';
import 'package:promoter_kiosk/modules/pick_and_mix/features/sales/data/offline_sales_queue.dart';

const _pickerState = 'promoter_photo_picker';
const _maxPhotoBytes = 10 * 1024 * 1024;

class RecoveredPhoto {
  const RecoveredPhoto(
    this.file,
    this.source,
    this.profile, {
    this.selfie = false,
  });

  final bool selfie;
  final XFile file;
  final ImageSource source;
  final bool profile;
}

Future<RecoveredPhoto?> recoverPromoterPhoto(
  String owner, {
  String? punchId,
}) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
  final queue = await OfflineSalesQueue.open();
  final pending = await queue.readSnapshot(owner, _pickerState);
  if (pending is! Map ||
      pending['issue'] == true ||
      pending['camera'] is! bool ||
      pending['profile'] is! bool ||
      pending['punchId'] != punchId)
    return null;
  try {
    final result = await ImagePicker().retrieveLostData();
    final files = result.files;
    if (files == null || files.isEmpty) return null;
    return RecoveredPhoto(
      files.first,
      pending['camera'] == true ? ImageSource.camera : ImageSource.gallery,
      pending['profile'] == true,
      selfie: pending['selfie'] == true,
    );
  } finally {
    await queue.saveSnapshot(owner, _pickerState, const <String, bool>{});
  }
}

typedef AttendancePhoto =
    ({Uint8List bytes, String id, DateTime time, Position gps, bool selfie});

Future<String> uploadAttendancePhoto(
  ApiClient api,
  String punchId,
  AttendancePhoto shot,
) {
  return api.uploadPromoterPhoto(shot.bytes, {
    'uploadId': shot.id,
    'punchId': punchId,
    'kind': 'PUNCH_IN',
    'note': shot.selfie ? 'Selfie' : 'Kiosk photo',
    'source': 'CAMERA',
    'capturedAt': shot.time.toUtc().toIso8601String(),
    'latitude': shot.gps.latitude,
    'longitude': shot.gps.longitude,
    'accuracyMeters': shot.gps.accuracy,
    'locationAt': shot.gps.timestamp.toUtc().toIso8601String(),
  });
}

class PromoterPhotoUpload extends StatefulWidget {
  const PromoterPhotoUpload({
    super.key,
    required this.owner,
    required this.profile,
    this.recovered,
    this.issue = false,
  }) : punchId = null,
       punchPosition = null;

  const PromoterPhotoUpload.attendance({
    super.key,
    required this.owner,
    required String punchId,
    this.punchPosition,
    this.recovered,
  }) : punchId = punchId,
       profile = false,
       issue = false;

  final String owner;
  final bool profile;
  final RecoveredPhoto? recovered;
  final String? punchId;
  final Position? punchPosition;
  final bool issue;

  @override
  State<PromoterPhotoUpload> createState() => _PromoterPhotoUploadState();
}

class _PromoterPhotoUploadState extends State<PromoterPhotoUpload> {
  final _note = TextEditingController();
  Uint8List? _photo;
  String? _uploadId;
  ImageSource? _source;
  DateTime? _capturedAt;
  String? _message;
  bool _busy = false;
  String _progress = '';
  bool get _punch => widget.punchId != null;
  bool get _workPhoto => !widget.profile && !_punch && !widget.issue;
  bool _selfieSkipped = false;
  bool _promptOpen = false;
  int? _retakingIndex;
  bool? _pendingSelfie;
  CameraDevice? _selectedCamera;
  bool get _hasSelfie => _shots.any((shot) => shot.selfie);
  bool get _hasKiosk => _shots.any((shot) => !shot.selfie);
  bool get _needsSelfie => !_selfieSkipped && !_hasSelfie;
  bool get _takingSelfie =>
      _pendingSelfie ??
      (_retakingIndex != null ? _shots[_retakingIndex!].selfie : _needsSelfie);
  bool get _readyToConfirm =>
      _hasKiosk && (_hasSelfie || _selfieSkipped) && _retakingIndex == null;
  CameraDevice get _defaultCamera =>
      (_punch && _takingSelfie) || widget.profile
          ? CameraDevice.front
          : CameraDevice.rear;
  CameraDevice get _activeCamera => _selectedCamera ?? _defaultCamera;
  bool get _beforePunch => widget.punchPosition != null;
  final _shots = <AttendancePhoto>[];

  @override
  void initState() {
    super.initState();
    final recovered = widget.recovered;
    if (recovered != null) {
      _selfieSkipped = _punch && !recovered.selfie;
      _prepareImage(recovered.file, recovered.source, recovered: true);
    } else if (_punch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_busy) _promptAndPick();
      });
    }
  }

  Future<void> _promptAndPick({bool? targetSelfie}) async {
    if (!mounted || _busy || _promptOpen) return;
    if (targetSelfie != null) _pendingSelfie = targetSelfie;
    _promptOpen = true;
    final selfie = _takingSelfie;
    String? action;
    try {
      action = await showDialog<String>(
        context: context,
        barrierDismissible: true,
        builder:
            (dialogContext) => AlertDialog(
              titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
              contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              title: Text(
                selfie ? 'Selfie' : 'Kiosk photo',
                textAlign: TextAlign.center,
              ),
              content: SizedBox(
                width: 280,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: SizedBox(
                        width: double.infinity,
                        height: 260,
                        child: Image.asset(
                          selfie
                              ? 'assets/illustrations/attendance_selfie_sample.jpg'
                              : 'assets/illustrations/attendance_kiosk_sample.jpg',
                          cacheWidth: 420,
                          fit: BoxFit.cover,
                          alignment:
                              selfie ? Alignment.topCenter : Alignment.center,
                          semanticLabel:
                              selfie
                                  ? 'Example selfie standing behind the kiosk'
                                  : 'Example kiosk photo',
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 40,
                      child: Center(
                        child: Text(
                          selfie
                              ? 'Please click selfie standing behind the kiosk.'
                              : 'Please click kiosk photo.',
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          style: Theme.of(dialogContext).textTheme.bodyMedium,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                Row(
                  children: [
                    TextButton(
                      onPressed:
                          () => Navigator.of(dialogContext).pop('cancel'),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed:
                            () => Navigator.of(dialogContext).pop('open'),
                        icon: const Icon(Icons.photo_camera_outlined, size: 18),
                        label: const Text('Open camera'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
      );
    } finally {
      _promptOpen = false;
    }
    if (!mounted) return;
    if (action != 'open') {
      setState(() {
        _retakingIndex = null;
        _pendingSelfie = null;
      });
      return;
    }
    setState(() {
      _selectedCamera = selfie ? CameraDevice.front : CameraDevice.rear;
      _pendingSelfie = selfie;
    });
    await _pick(ImageSource.camera);
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _pick(ImageSource source) async {
    final selfie = _punch && _takingSelfie;
    setState(() {
      _progress = 'Opening camera…';
      _busy = true;
      _message = null;
    });
    try {
      final queue = await OfflineSalesQueue.open();
      await queue.saveSnapshot(widget.owner, _pickerState, {
        'selfie': selfie,
        'camera': source == ImageSource.camera,
        'profile': widget.profile,
        'issue': widget.issue,
        if (widget.punchId != null) 'punchId': widget.punchId,
      });
      if (!mounted) return;
      XFile? photo;
      try {
        photo = await ImagePicker().pickImage(
          source: source,
          preferredCameraDevice: _activeCamera,
          maxWidth: 1280,
          maxHeight: 1280,
          imageQuality: 65,
          requestFullMetadata: false,
        );
      } finally {
        await queue.saveSnapshot(
          widget.owner,
          _pickerState,
          const <String, bool>{},
        );
      }
      if (!mounted) return;
      if (photo != null) {
        await _prepareImage(photo, source);
      } else if (_retakingIndex != null) {
        setState(() => _retakingIndex = null);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _retakingIndex = null;
          _message = 'Could not open the selected photo source.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _prepareImage(
    XFile file,
    ImageSource source, {
    bool recovered = false,
  }) async {
    setState(() {
      _progress = 'Preparing photo and checking GPS…';
      _busy = true;
      _message = null;
    });
    try {
      final capturedAt =
          source == ImageSource.camera
              ? (recovered ? await file.lastModified() : DateTime.now())
              : null;
      if (await file.length() > _maxPhotoBytes) {
        if (mounted) {
          setState(() {
            _retakingIndex = null;
            _message = 'Choose a photo under 10 MB.';
          });
        }
        return;
      }
      if (_punch && source != ImageSource.camera)
        throw StateError('Take a new camera photo.');
      Position? location = widget.punchPosition;
      final stalePunchGps =
          _beforePunch &&
          location != null &&
          location.timestamp.difference(capturedAt!).abs() >
              const Duration(seconds: 60);
      late final Uint8List jpeg;
      await Future.wait<void>([
        if (_punch && (!_beforePunch || stalePunchGps))
          _workLocation().then<void>((value) {
            location = value;
          }),
        file.readAsBytes().then<void>((bytes) async {
          jpeg =
              _punch
                  ? await PhotoCompression.punchIn.compress(bytes)
                  : await compute(_normalizePhoto, bytes);
        }),
      ], eagerError: true);
      final selfie = _punch && _takingSelfie;
      final retaking = _retakingIndex;
      final gps = location;
      if (gps != null &&
          (gps.timestamp.difference(capturedAt!).abs() >
                  const Duration(seconds: 90) ||
              (!_beforePunch &&
                  gps.timestamp.difference(DateTime.now()).abs() >
                      const Duration(seconds: 60)))) {
        throw StateError('GPS was not current. Please take another photo.');
      }
      if (!mounted) return;
      setState(() {
        if (gps != null) {
          final shot = (
            selfie: selfie,
            bytes: jpeg,
            id: const Uuid().v4(),
            time: capturedAt!,
            gps: gps,
          );
          final existingIndex = _shots.indexWhere((s) => s.selfie == selfie);
          if (retaking != null && retaking < _shots.length) {
            _shots[retaking] = shot;
          } else if (existingIndex != -1) {
            _shots[existingIndex] = shot;
          } else {
            _shots.add(shot);
          }
          if (selfie) {
            _selfieSkipped = false;
            _selectedCamera = null;
          }
          _retakingIndex = null;
          _pendingSelfie = null;
          return;
        }
        _photo = jpeg;
        _uploadId = const Uuid().v4();
        _source = source;
        _capturedAt = capturedAt;
      });
      if (_punch && retaking == null && selfie && !_hasKiosk) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_busy) _promptAndPick(targetSelfie: false);
        });
      }
    } on StateError catch (error) {
      if (mounted) {
        setState(() {
          _retakingIndex = null;
          _message = error.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _retakingIndex = null;
          _message =
              _punch
                  ? 'Could not capture a photo with GPS. Check location and try again.'
                  : 'Choose a supported image, such as JPEG or PNG.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Position> _workLocation() async {
    final photoType = _punch ? 'an attendance photo' : 'a work photo';
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw StateError('Turn on location to upload $photoType.');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied)
      permission = await Geolocator.requestPermission();
    if (permission != LocationPermission.whileInUse &&
        permission != LocationPermission.always) {
      throw StateError(
        'Allow location in your phone settings to upload $photoType.',
      );
    }
    if (_punch && !kIsWeb) {
      // Attendance tracking may already have a recent, precise fix.
      Position? recent;
      try {
        recent = await Geolocator.getLastKnownPosition().timeout(
          const Duration(milliseconds: 500),
          onTimeout: () => null,
        );
      } catch (_) {
        // Some devices only support requesting a live fix.
      }
      if (recent != null &&
          !recent.isMocked &&
          recent.accuracy > 0 &&
          recent.accuracy <= 25 &&
          !recent.timestamp.isAfter(DateTime.now()) &&
          DateTime.now().difference(recent.timestamp) <=
              const Duration(seconds: 10)) {
        return recent;
      }
    }
    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 25),
      ),
    );
    if (position.isMocked)
      throw StateError('Turn off mock location and try again.');
    return position;
  }

  Future<void> _upload() async {
    final jpeg = _photo;
    if (_busy || (_punch ? _shots.isEmpty : jpeg == null)) return;
    if (widget.issue && _note.text.trim().isEmpty) {
      setState(() => _message = 'Describe the issue before sending.');
      return;
    }
    final api = context.read<ApiClient>();
    final tokens = context.read<TokenStore>();
    setState(() {
      _progress = 'Uploading photos…';
      _busy = true;
      _message = null;
    });
    try {
      if (_punch) {
        while (_shots.isNotEmpty) {
          final shot = _shots.first;
          if (await tokens.userId() != widget.owner ||
              await tokens.punchedPresenceId() != widget.punchId ||
              !mounted)
            return;
          if (DateTime.now().difference(shot.gps.timestamp) >
              const Duration(minutes: 5)) {
            throw StateError(
              'The first photo is more than five minutes old. Remove it and take a fresh photo.',
            );
          }
          final url = await uploadAttendancePhoto(api, widget.punchId!, shot);
          if (!mounted) return;
          setState(() {
            if (shot.selfie) _selfieSkipped = true;
            _shots.removeAt(0);
          });
          if (_shots.isEmpty) {
            Navigator.of(context).pop(url);
            return;
          }
        }
        return;
      }
      final position = _workPhoto ? await _workLocation() : null;
      if (!mounted || await tokens.userId() != widget.owner || !mounted) return;
      final url = await api.uploadPromoterPhoto(jpeg!, {
        'uploadId': _uploadId,
        'kind': widget.issue ? 'ISSUE' : (widget.profile ? 'PROFILE' : 'WORK'),
        if (widget.issue) 'note': _note.text.trim(),
        'source': _source == ImageSource.camera ? 'CAMERA' : 'GALLERY',
        if (_capturedAt != null)
          'capturedAt': _capturedAt!.toUtc().toIso8601String(),
        if (position != null) ...{
          'latitude': position.latitude,
          'longitude': position.longitude,
          'accuracyMeters': position.accuracy,
          'locationAt': position.timestamp.toUtc().toIso8601String(),
          'note': _note.text.trim(),
        },
      });
      if (mounted) Navigator.of(context).pop(url);
    } on StateError catch (error) {
      if (mounted) setState(() => _message = error.message);
    } on DioException catch (error) {
      final data = error.response?.data;
      final detail = data is Map ? data['message'] : null;
      if (mounted)
        setState(
          () =>
              _message =
                  detail?.toString() ??
                  'Could not upload photo. Check your connection and try again.',
        );
    } catch (_) {
      if (mounted)
        setState(
          () =>
              _message =
                  _workPhoto
                      ? 'Could not get a GPS fix. Try again with location turned on.'
                      : 'Could not upload photo. Try again.',
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _cameraSelector() => SegmentedButton<CameraDevice>(
    showSelectedIcon: false,
    segments: const [
      ButtonSegment(
        value: CameraDevice.front,
        icon: Icon(Icons.camera_front_outlined, size: 18),
        label: Text('Front'),
      ),
      ButtonSegment(
        value: CameraDevice.rear,
        icon: Icon(Icons.camera_rear_outlined, size: 18),
        label: Text('Back'),
      ),
    ],
    selected: {_activeCamera},
    onSelectionChanged:
        _busy ? null : (values) => setState(() => _selectedCamera = values.first),
  );

  Future<void> _previewShot(AttendancePhoto shot, String title) =>
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder:
              (_) => Scaffold(
                appBar: AppBar(
                  title: Text(title),
                  actions: [
                    ShareImageButton(
                      label: 'Share $title',
                      fileName:
                          shot.selfie
                              ? 'UDI-presenty.jpg'
                              : 'UDI-kiosk.jpg',
                      load: () async => shot.bytes,
                    ),
                  ],
                ),
                body: SafeArea(
                  child: Center(
                    child: InteractiveViewer(
                      maxScale: 5,
                      child: Image.memory(shot.bytes, fit: BoxFit.contain),
                    ),
                  ),
                ),
              ),
        ),
      );

  Widget _shotGalleryCard(BuildContext context, int index, AttendancePhoto shot) {
    final title = shot.selfie ? 'Selfie' : 'Kiosk photo';
    final time = MaterialLocalizations.of(
      context,
    ).formatTimeOfDay(TimeOfDay.fromDateTime(shot.time.toLocal()));
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: InkWell(
              onTap: _busy ? null : () => _previewShot(shot, title),
              child: Image.memory(
                shot.bytes,
                fit: BoxFit.cover,
                semanticLabel: title,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 6, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(
                  time,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    ShareImageButton(
                      label: 'Share $title',
                      fileName:
                          shot.selfie ? 'UDI-presenty.jpg' : 'UDI-kiosk.jpg',
                      load: () async => shot.bytes,
                    ),
                    IconButton(
                      tooltip: 'Retake $title',
                      visualDensity: VisualDensity.compact,
                      onPressed:
                          _busy
                              ? null
                              : () {
                                setState(() {
                                  _retakingIndex = index;
                                  _selectedCamera = null;
                                });
                                _promptAndPick();
                              },
                      icon: const Icon(Icons.refresh, size: 20),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptySlotCard(
    BuildContext context, {
    required bool selfie,
    bool skipped = false,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final title = selfie ? 'Selfie' : 'Kiosk photo';
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color:
              skipped
                  ? colors.outlineVariant
                  : colors.primary.withValues(alpha: 0.35),
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap:
            _busy
                ? null
                : () {
                  if (skipped) setState(() => _selfieSkipped = false);
                  _promptAndPick(targetSelfie: selfie);
                },
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                skipped
                    ? Icons.hide_image_outlined
                    : selfie
                    ? Icons.face_outlined
                    : Icons.storefront_outlined,
                size: 40,
                color: skipped ? colors.outline : colors.primary,
              ),
              const SizedBox(height: 10),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              Text(
                skipped ? 'Skipped' : 'Tap to click',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: skipped ? colors.outline : colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              if (skipped)
                TextButton(
                  onPressed:
                      _busy
                          ? null
                          : () {
                            setState(() => _selfieSkipped = false);
                            _promptAndPick(targetSelfie: true);
                          },
                  child: const Text('Add photo'),
                )
              else
                TextButton(
                  onPressed:
                      _busy ? null : () => _promptAndPick(targetSelfie: selfie),
                  child: const Text('Take photo'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _slotCard(BuildContext context, {required bool selfie}) {
    final index = _shots.indexWhere((shot) => shot.selfie == selfie);
    if (index != -1) {
      return _shotGalleryCard(context, index, _shots[index]);
    }
    return _emptySlotCard(
      context,
      selfie: selfie,
      skipped: selfie && _selfieSkipped,
    );
  }

  Widget _attendancePage(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    void captureNext() =>
        _promptAndPick(targetSelfie: _needsSelfie ? true : false);
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(_beforePunch ? 'Punch in photos' : 'Attendance photos'),
          actions: [
            if (!_beforePunch)
              IconButton(
                tooltip: 'View and share uploaded photos',
                icon: const Icon(Icons.photo_library_outlined),
                onPressed:
                    _busy
                        ? null
                        : () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder:
                                (_) => const PromoterPhotoGallery(
                                  attendanceOnly: true,
                                ),
                          ),
                        ),
              ),
          ],
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Row(
                children: [
                  Icon(
                    _readyToConfirm
                        ? Icons.check_circle
                        : Icons.photo_camera_outlined,
                    color:
                        _readyToConfirm ? Colors.green.shade700 : colors.primary,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _beforePunch
                          ? (_readyToConfirm
                              ? 'Review your photos before punching in'
                              : 'Select a photo slot or tap Continue')
                          : 'Punched in',
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: 2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 0.66,
                children: [
                  _slotCard(context, selfie: true),
                  _slotCard(context, selfie: false),
                ],
              ),
              const SizedBox(height: 20),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Text(_message!, style: TextStyle(color: colors.error)),
                ),
              if (_busy)
                Semantics(
                  liveRegion: true,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 12),
                      Flexible(child: Text(_progress)),
                    ],
                  ),
                )
              else if (!_readyToConfirm)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_shots.length == 1)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 18,
                              color: Colors.orange.shade800,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                'Please upload both photos (Selfie & Kiosk photo).',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: Colors.orange.shade900,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    FilledButton.icon(
                      onPressed: captureNext,
                      icon: const Icon(Icons.photo_camera_outlined),
                      label: const Text('Continue'),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed:
                          _beforePunch
                              ? () async {
                                if (_shots.length == 1) {
                                  final missing =
                                      _hasSelfie ? 'Kiosk photo' : 'Selfie';
                                  final proceed =
                                      await showDialog<bool>(
                                        context: context,
                                        builder:
                                            (dialogContext) => AlertDialog(
                                              icon: Icon(
                                                Icons.warning_amber_rounded,
                                                color: Colors.orange.shade800,
                                                size: 28,
                                              ),
                                              title: const Text(
                                                'Upload both photos',
                                              ),
                                              content: Text(
                                                'Please upload both Selfie and Kiosk photo ($missing is missing). Do you want to punch in anyway?',
                                                textAlign: TextAlign.center,
                                              ),
                                              actions: [
                                                TextButton(
                                                  onPressed:
                                                      () => Navigator.of(
                                                        dialogContext,
                                                      ).pop(false),
                                                  child: Text('Take $missing'),
                                                ),
                                                FilledButton(
                                                  onPressed:
                                                      () => Navigator.of(
                                                        dialogContext,
                                                      ).pop(true),
                                                  child: const Text(
                                                    'Punch in anyway',
                                                  ),
                                                ),
                                              ],
                                            ),
                                      ) ??
                                      false;
                                  if (!mounted) return;
                                  if (!proceed) {
                                    await _promptAndPick(
                                      targetSelfie: !_hasSelfie,
                                    );
                                    return;
                                  }
                                }
                                if (mounted) {
                                  Navigator.of(
                                    context,
                                  ).pop(List<AttendancePhoto>.of(_shots));
                                }
                              }
                              : () => Navigator.of(context).pop(),
                      child: Text(_beforePunch ? 'Skip & Punch in' : 'Cancel'),
                    ),
                  ],
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.icon(
                      onPressed:
                          _beforePunch
                              ? () => Navigator.of(
                                context,
                              ).pop(List<AttendancePhoto>.of(_shots))
                              : _upload,
                      icon: Icon(
                        _beforePunch
                            ? Icons.check_circle_outline
                            : Icons.cloud_upload_outlined,
                      ),
                      label: Text(
                        _beforePunch
                            ? 'Confirm & Punch in'
                            : 'Confirm & Upload photos',
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Cancel'),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_punch) return _attendancePage(context);
    final photo = _photo;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.issue
                ? 'Report an issue'
                : (widget.profile ? 'Profile photo' : 'Upload work photo'),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (widget.issue)
              const Text(
                'Take a photo and describe the problem. Your manager can use your registered contact details to follow up.',
              ),
            if (photo != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(
                  photo,
                  height: 290,
                  fit: BoxFit.contain,
                  semanticLabel: 'Photo preview',
                ),
              ),
            const SizedBox(height: 12),
            _cameraSelector(),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _pick(ImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Camera'),
                ),
                if (!widget.issue)
                  OutlinedButton.icon(
                    onPressed: _busy ? null : () => _pick(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('Gallery'),
                  ),
              ],
            ),
            if (_workPhoto || widget.issue) ...[
              const SizedBox(height: 16),
              if (_workPhoto)
                const Text(
                  'Your GPS location is recorded when you upload this work photo.',
                ),
              const SizedBox(height: 12),
              TextField(
                controller: _note,
                maxLength: 300,
                maxLines: 2,
                enabled: !_busy,
                decoration: InputDecoration(
                  labelText:
                      widget.issue ? 'Describe the issue' : 'Note (optional)',
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  _message!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            FilledButton(
              onPressed: _busy || photo == null ? null : _upload,
              child: Text(widget.issue ? 'Send report' : 'Upload photo'),
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(),
              ),
          ],
        ),
      ),
    );
  }
}

Uint8List _normalizePhoto(Uint8List original) {
  final decoded = images.decodeImage(original);
  if (decoded == null)
    throw const FormatException('Image could not be decoded.');
  var photo = images.bakeOrientation(decoded);
  if (photo.width > 1080 || photo.height > 1080) {
    photo =
        photo.width >= photo.height
            ? images.copyResize(photo, width: 1080)
            : images.copyResize(photo, height: 1080);
  }
  return images.encodeJpg(photo, quality: 60);
}
