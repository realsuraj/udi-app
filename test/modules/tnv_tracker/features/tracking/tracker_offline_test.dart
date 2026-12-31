import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:promoter_kiosk/core/network/api_client.dart';
import 'package:promoter_kiosk/core/security/token_store.dart';
import 'package:promoter_kiosk/modules/tnv_tracker/features/tracking/data/tracker_cache.dart';
import 'package:promoter_kiosk/modules/tnv_tracker/features/tracking/data/tracker_data.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class Remote extends ApiClient {
  Remote() : super(TokenStore(const FlutterSecureStorage()));
  final calls = <String?>[];
  final photos = <Uint8List?>[];
  final payloads = <Activity>[];
  int? failure;
  int deletes = 0;

  @override
  Future<Activity> tracker(String tracker, int year, {String? owner}) async => {
    'rows': [
      {
        'asmId': 'other',
        'serial': 19,
        'start': '2026-01-01',
        'end': '2026-12-31',
      },
    ],
    'people': [
      {'id': owner, 'name': 'Owner'},
    ],
    'zoneStates': {
      'WEST01': ['MH'],
    },
    'masters': {
      'brands': ['Brand'],
    },
  };

  @override
  Future<int> saveTracker(
    String kind,
    Activity row,
    Uint8List? photo, {
    String? owner,
    String? operationId,
  }) async {
    expect(owner, operationId == null ? null : 'a');
    calls.add(operationId);
    photos.add(photo);
    payloads.add(row);
    if (failure != null) {
      final request = RequestOptions(path: kind);
      throw DioException(
        requestOptions: request,
        response: Response(requestOptions: request, statusCode: failure),
      );
    }
    return row['serial'] ?? 42;
  }

  @override
  Future<void> deleteTracker(
    String kind,
    int serial,
    int revision, {
    String? owner,
    String? operationId,
  }) async {
    expect(owner, 'a');
    expect(operationId, isNotNull);
    expect(serial, 42);
    deletes++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  late String file;
  late Database db;
  late TrackerData repo;
  late Remote remote;
  const trip = {
    'asmId': 'a',
    'start': '2026-12-31',
    'end': '2027-01-06',
    'purpose': 'Visit',
    'city': 'Mumbai',
    'status': 'Planned',
  };
  Future<void> reopen() async {
    db = await TrackerDatabase(file: file).database;
    repo = TrackerData(remote, TrackerCache(db, 'a'))..online = false;
  }

  Future<List<Activity>> rows(String kind, [int year = 2026]) async =>
      ((await repo.tracker(kind, year))['rows'] as List).cast<Activity>();

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('tracker-offline-');
    file = '${dir.path}/tracker.db';
    remote = Remote();
    await reopen();
    await repo.refresh({2026});
    addTearDown(() async {
      await db.close();
      await dir.delete(recursive: true);
    });
  });

  test(
    'offline trip survives restart and year rollover, updates and deletes sync once',
    () async {
      await repo.saveTracker('travel', trip, null);
      await repo.sync();
      expect(remote.calls, isEmpty);
      await db.close();
      await reopen();
      final row = (await rows('travel', 2027)).single;
      expect(row['serial'], isNegative);
      expect(await TrackerCache(db, 'b').pending(), isEmpty);
      expect(await TrackerCache(db, 'b').read('travel', 2026), isNull);
      await repo.saveTracker('travel', {...row, 'purpose': 'Revised'}, null);
      await repo.refresh({2026});
      expect((await rows('travel')).single['purpose'], 'Revised');
      repo.online = true;
      await Future.wait([repo.sync(), repo.sync()]);
      expect(remote.calls.single, isNotNull);
      expect(remote.payloads.single.containsKey('serial'), isFalse);
      final saved = (await rows('travel')).single;
      expect(saved['serial'], 42);
      expect(saved['revision'], 1);
      await repo.saveTracker('travel', {...saved, 'status': 'Completed'}, null);
      await repo.sync();
      expect(remote.payloads.last['revision'], 1);
      await repo.deleteTracker('travel', (await rows('travel')).single);
      expect(await rows('travel'), isEmpty);
      await repo.sync();
      expect(remote.deletes, 1);
      expect(await repo.cache!.pending(), isEmpty);
    },
  );

  test(
    'display retains photo through restart, metadata edit and lost response',
    () async {
      final photo = Uint8List(2300000)..last = 42;
      await repo.saveTracker('visibility', {
        ...trip,
        'store': 'Store',
        'brand': 'Brand',
      }, photo);
      await db.close();
      await reopen();
      final row = (await rows('visibility')).single;
      expect((await repo.trackerPhoto(row)).last, 42);
      expect((await repo.tracker('visibility', 2026))['masters']['brands'], [
        'Brand',
      ]);
      await repo.saveTracker('visibility', {...row, 'store': 'Edited'}, null);
      repo.online = true;
      remote.failure = 503;
      await expectLater(repo.sync(), throwsA(isA<DioException>()));
      remote.failure = null;
      await repo.sync();
      expect(remote.calls.first, remote.calls.last);
      expect(remote.photos.last!.length, photo.length);
      expect(remote.photos.last!.last, 42);
      expect(
        (await repo.trackerPhoto((await rows('visibility')).single)).last,
        42,
      );
    },
  );

  test(
    'cancel an offline create, retain rejected changes and allow discard',
    () async {
      await repo.saveTracker('travel', trip, null);
      await repo.deleteTracker('travel', (await rows('travel')).single);
      expect(await repo.cache!.pending(), isEmpty);
      await repo.saveTracker('travel', trip, null);
      remote.failure = 409;
      repo.online = true;
      await repo.sync();
      await repo.sync();
      expect(remote.calls.length, 1);
      final row = (await rows('travel')).single;
      expect(row['problem'], isNotNull);
      await repo.cache!.discard(row['pending']);
      expect(await rows('travel'), isEmpty);
    },
  );

  test('direct web path never queues failed writes', () async {
    remote.failure = 503;
    final web = TrackerData(remote);
    await expectLater(
      web.saveTracker('travel', trip, null),
      throwsA(isA<DioException>()),
    );
    expect(remote.calls.single, isNull);
    expect(await repo.cache!.pending(), isEmpty);
  });
}
