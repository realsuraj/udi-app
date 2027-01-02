import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:promoter_kiosk/core/network/api_client.dart';
import 'tracker_cache.dart';
import 'display_photos.dart';

/// Web keeps the existing direct requests. Only mobile field accounts have a cache.
class TrackerData {
  TrackerData(this.api, [this.cache]);
  final ApiClient api;
  final TrackerCache? cache;
  bool online = true;
  Future<void>? _running;

  Future<Activity> addTrackerBrand(String name) => api.addTrackerBrand(name);

  Future<Activity> tracker(String kind, int year) async {
    final local = cache;
    if (local == null) return api.tracker(kind, year);
    final result = await local.read(kind, year);
    if (result == null) {
      throw StateError('Connect once to download tracker data.');
    }
    return result;
  }

  Future<void> saveTracker(
    String kind,
    Activity draft,
    Uint8List? photo,
  ) async {
    final local = cache;
    if (local == null) {
      await api.saveTracker(kind, draft, photo);
    } else {
      await local.enqueue(kind, draft, photo);
    }
  }

  Future<void> deleteTracker(String kind, Activity row) async {
    final local = cache;
    if (local == null) {
      await api.deleteTracker(kind, row['serial'], row['revision']);
    } else {
      await local.enqueue(kind, row, null, deleting: true);
    }
  }

  Future<List<Activity>> storePhotos(Activity row) async {
    final serial = row['serial'] as int;
    final pending = row['pending'];
    final bytes = pending == null ? null : await cache?.photo(pending);
    return [
      if (bytes != null)
        for (final photo in DisplayPhotos.unpack(bytes)) {'bytes': photo},
      if (serial > 0 && online)
        ...await api.storePhotos(serial, owner: cache?.owner),
    ];
  }

  Future<Uint8List> storeImage(Activity row, Activity photo) async =>
      photo['bytes'] as Uint8List? ??
      await api.trackerPhoto(
        'visibility',
        row['serial'],
        owner: cache?.owner,
        id: photo['id'],
      );

  Future<Uint8List> trackerPhoto(Activity row) async {
    final local = cache;
    if (local == null) return api.trackerPhoto('visibility', row['serial']);
    final id = local.photoId(row);
    final pending = row['pending'];
    if (pending != null) {
      final bytes = await local.photo(pending);
      if (bytes != null) return DisplayPhotos.unpack(bytes).first;
    }
    final cached = await local.photo(id);
    if (cached != null) return DisplayPhotos.unpack(cached).first;
    if (!online || row['serial'] < 0) throw StateError('Photo not downloaded');
    final bytes = await api.trackerPhoto(
      'visibility',
      row['serial'],
      owner: local.owner,
    );
    await local.db.transaction((tx) => local.writePhoto(tx, id, bytes));
    return bytes;
  }

  Future<void> refresh(Set<int> years) async {
    final local = cache!;
    for (final year in years) {
      for (final kind in ['travel', 'visibility']) {
        final snapshot = await api.tracker(kind, year, owner: local.owner);
        final rows = (snapshot['rows'] as List).cast<Activity>();
        await local.replace(kind, year, {
          ...snapshot,
          'rows': rows.where((row) => row['asmId'] == local.owner).toList(),
          'people':
              (snapshot['people'] as List? ?? [])
                  .where((p) => p['id'] == local.owner)
                  .toList(),
        });
      }
    }
  }

  Future<void> sync() =>
      _running ??= _upload().whenComplete(() => _running = null);

  Future<void> _upload() async {
    final local = cache!;
    for (final op in await local.pending()) {
      if (!online) break;
      final id = op['operation'] as String;
      if (op['problem'] != null || !await local.claim(id)) continue;
      final kind = op['kind'] as String;
      final draft = local.decode(op);
      int serial = op['serial'] as int;
      try {
        if (op['removing'] == 1) {
          await api.deleteTracker(
            kind,
            serial,
            draft['revision'],
            owner: local.owner,
            operationId: id,
          );
        } else {
          if (serial < 0) {
            draft.remove('serial');
            draft.remove('revision');
          }
          serial = await api.saveTracker(
            kind,
            draft,
            await local.photo(id),
            owner: local.owner,
            operationId: id,
          );
        }
      } on DioException catch (e) {
        final status = e.response?.statusCode;
        if (!{400, 403, 404, 409, 413, 422}.contains(status)) rethrow;
        final body = e.response?.data;
        final reason = switch (status) {
          409 => 'Changed on the server. Discard the local change and refresh.',
          403 => 'No permission to change this record.',
          413 => 'Choose a smaller photo.',
          _ =>
            body is Map && body['message'] is String
                ? body['message'] as String
                : 'Check the record and save again.',
        };
        await local.reject(id, reason);
        continue;
      }
      await local.acknowledge(op, serial);
    }
  }
}
