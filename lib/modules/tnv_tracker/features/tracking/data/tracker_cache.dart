import 'dart:convert';
import 'dart:typed_data';

import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

typedef Activity = Map<String, dynamic>;

class TrackerDatabase {
  TrackerDatabase({this.file});
  final String? file;
  late final Future<Database> database = _open();

  Future<Database> _open() async => openDatabase(
    file ?? path.join(await getDatabasesPath(), 'tnv_tracker.db'),
    version: 1,
    onCreate: (db, _) async {
      await db.execute('''CREATE TABLE catalogs (
        owner TEXT, kind TEXT, data TEXT NOT NULL, PRIMARY KEY(owner,kind))''');
      await db.execute('''CREATE TABLE activities (
        owner TEXT, kind TEXT, serial INTEGER, data TEXT NOT NULL,
        PRIMARY KEY(owner,kind,serial))''');
      await db.execute('''CREATE TABLE uploads (
        owner TEXT, kind TEXT, serial INTEGER, data TEXT NOT NULL,
        operation TEXT UNIQUE, removing INTEGER, attempted INTEGER DEFAULT 0,
        problem TEXT, PRIMARY KEY(owner,kind,serial))''');
      await db.execute('''CREATE TABLE photos (
        owner TEXT, id TEXT, part INTEGER, bytes BLOB NOT NULL,
        PRIMARY KEY(owner,id,part))''');
    },
  );
}

// Keep server data separate so a refresh can never overwrite a queued edit.
class TrackerCache {
  TrackerCache(this.db, this.owner);
  final Database db;
  final String owner;
  static const key = 'owner=? AND kind=? AND serial=?';
  static const uuid = Uuid();

  Activity decode(Map row) => jsonDecode(row['data'] as String) as Activity;
  bool overlaps(Activity row, int year) =>
      DateTime.parse(row['start']).year <= year &&
      DateTime.parse(row['end']).year >= year;

  Future<void> replace(String kind, int year, Activity response) =>
      db.transaction((tx) async {
        final meta = Map.of(response);
        final rows = (meta.remove('rows') as List).cast<Activity>();
        await tx.insert('catalogs', {
          'owner': owner,
          'kind': kind,
          'data': jsonEncode(meta),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        final previous = await tx.query(
          'activities',
          where: 'owner=? AND kind=?',
          whereArgs: [owner, kind],
        );
        final fresh = {for (final row in rows) row['serial']: row};
        final batch = tx.batch();
        for (final item in previous) {
          final old = decode(item);
          final next = fresh[item['serial']];
          if (next == null && !overlaps(old, year)) continue;
          if (next == null) {
            batch.delete(
              'activities',
              where: key,
              whereArgs: [owner, kind, item['serial']],
            );
          }
          if (kind == 'visibility' && old['revision'] != next?['revision']) {
            batch.delete(
              'photos',
              where: 'owner=? AND id=?',
              whereArgs: [owner, photoId(old)],
            );
          }
        }
        for (final row in rows) {
          batch.insert('activities', {
            'owner': owner,
            'kind': kind,
            'serial': row['serial'],
            'data': jsonEncode(row),
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await batch.commit(noResult: true);
      });

  Future<Activity?> read(String kind, int year) => db.transaction((tx) async {
    final args = [owner, kind];
    const where = 'owner=? AND kind=?';
    final catalogs = await tx.query('catalogs', where: where, whereArgs: args);
    if (catalogs.isEmpty) return null;
    final result = decode(catalogs.first);
    final rows = <int, Activity>{};
    for (final row in await tx.query(
      'activities',
      where: where,
      whereArgs: args,
    )) {
      rows[row['serial'] as int] = decode(row);
    }
    for (final op in await tx.query('uploads', where: where, whereArgs: args)) {
      final serial = op['serial'] as int;
      if (op['removing'] == 1 && op['problem'] == null) {
        rows.remove(serial);
      } else {
        rows[serial] = {
          ...decode(op),
          'pending': op['operation'],
          'problem': op['problem'],
        };
      }
    }
    result['rows'] =
        rows.values.where((row) => overlaps(row, year)).toList()
          ..sort((a, b) => a['start'].compareTo(b['start']));
    return result;
  });

  Future<List<Map<String, Object?>>> pending() => db.query(
    'uploads',
    where: 'owner=?',
    whereArgs: [owner],
    orderBy: 'rowid',
  );

  // Split photos below Android's CursorWindow size, including for large gallery images.
  String photoId(Activity row) => "photo-${row['serial']}-${row['revision']}";
  Future<void> writePhoto(
    DatabaseExecutor tx,
    String id,
    Uint8List bytes,
  ) async {
    const size = 256 * 1024;
    await removePhoto(tx, id);
    for (int i = 0; i < bytes.length; i += size) {
      await tx.insert('photos', {
        'owner': owner,
        'id': id,
        'part': i,
        'bytes': Uint8List.sublistView(
          bytes,
          i,
          (i + size).clamp(0, bytes.length),
        ),
      });
    }
  }

  Future<int> removePhoto(DatabaseExecutor tx, String id) =>
      tx.delete('photos', where: 'owner=? AND id=?', whereArgs: [owner, id]);

  Future<Uint8List?> photo(String id) async {
    final rows = await db.query(
      'photos',
      where: 'owner=? AND id=?',
      whereArgs: [owner, id],
      orderBy: 'part',
    );
    if (rows.isEmpty) return null;
    final bytes = BytesBuilder(copy: false);
    for (final row in rows) {
      bytes.add(row['bytes'] as Uint8List);
    }
    return bytes.takeBytes();
  }

  Future<void> enqueue(
    String kind,
    Activity input,
    Uint8List? photo, {
    bool deleting = false,
  }) => db.transaction((tx) async {
    final serial =
        input['serial'] as int? ?? -DateTime.now().microsecondsSinceEpoch;
    final args = [owner, kind, serial];
    final existing = await tx.query('uploads', where: key, whereArgs: args);
    final old = existing.firstOrNull;
    if (old?['operation'] != input['pending'] || old?['attempted'] == 1) {
      throw StateError(
        'Wait for the previous upload to finish, then reopen this record.',
      );
    }
    final operation = uuid.v4();
    if (old != null) {
      if (photo == null && !deleting && input['removePhoto'] != true) {
        await tx.update(
          'photos',
          {'id': operation},
          where: 'owner=? AND id=?',
          whereArgs: [owner, old['operation']],
        );
      } else {
        await removePhoto(tx, old['operation'] as String);
      }
      await tx.delete('uploads', where: key, whereArgs: args);
      if (deleting && serial < 0) return;
    }
    if (photo != null) await writePhoto(tx, operation, photo);
    final data =
        {
            ...input,
            'serial': serial,
            'revision': input['revision'] ?? 0,
            'asmId': owner,
            'canEdit': true,
            'canDelete': true,
            'hasPhoto':
                photo != null ||
                (input['hasPhoto'] == true && input['removePhoto'] != true),
          }
          ..remove('pending')
          ..remove('problem');
    await tx.insert('uploads', {
      'owner': owner,
      'kind': kind,
      'serial': serial,
      'operation': operation,
      'data': jsonEncode(data),
      'removing': deleting ? 1 : 0,
    });
  });

  Future<bool> claim(String operation) async =>
      await db.update(
        'uploads',
        {'attempted': 1},
        where: 'owner=? AND operation=? AND problem IS NULL',
        whereArgs: [owner, operation],
      ) ==
      1;

  Future<void> reject(String operation, String reason) async {
    await db.update(
      'uploads',
      {'problem': reason, 'attempted': 0},
      where: 'owner=? AND operation=?',
      whereArgs: [owner, operation],
    );
  }

  Future<void> discard(String operation) => db.transaction((tx) async {
    final count = await tx.delete(
      'uploads',
      where: 'owner=? AND operation=? AND attempted=0',
      whereArgs: [owner, operation],
    );
    if (count == 1) await removePhoto(tx, operation);
  });

  Future<void> acknowledge(Map<String, Object?> op, int serial) =>
      db.transaction((tx) async {
        final operation = op['operation'] as String;
        if (await tx.delete(
              'uploads',
              where: 'owner=? AND operation=?',
              whereArgs: [owner, operation],
            ) !=
            1) {
          return;
        }
        final kind = op['kind'];
        final data = decode(op);
        final oldPhoto = photoId(data);
        if (op['removing'] == 1) {
          await tx.delete(
            'activities',
            where: key,
            whereArgs: [owner, kind, serial],
          );
        } else {
          data['serial'] = serial;
          data['revision'] = (data['revision'] as int) + 1;
          data.remove('removePhoto');
          data.remove('createOutlet');
          data.remove('zoneLinkedCity');
          await tx.insert('activities', {
            'owner': owner,
            'kind': kind,
            'serial': serial,
            'data': jsonEncode(data),
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          if (kind == 'visibility' && data['hasPhoto'] == true) {
            final changed = await tx.update(
              'photos',
              {'id': photoId(data)},
              where: 'owner=? AND id=?',
              whereArgs: [owner, operation],
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
            if (changed == 0) {
              await tx.update(
                'photos',
                {'id': photoId(data)},
                where: 'owner=? AND id=?',
                whereArgs: [owner, oldPhoto],
                conflictAlgorithm: ConflictAlgorithm.replace,
              );
            }
          }
        }
        if (kind == 'visibility') await removePhoto(tx, oldPhoto);
        await removePhoto(tx, operation);
      });
}
