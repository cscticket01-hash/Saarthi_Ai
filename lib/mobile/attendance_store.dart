import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

/// Platform storage for SchoolSession's existing sync worker, not a second engine.
/// GPS/time and original signed capture approvals are durable; raw session, QR
/// and device credentials stay out. Approval expiry never clears pending rows.
class AttendanceStore {
  AttendanceStore({this.openDatabaseOverride});
  final Future<Database> Function()? openDatabaseOverride;
  Future<Database>? _database;
  Future<Database> get database => _database ??= _open();
  Future<Database> _open() async {
    if (openDatabaseOverride != null) return openDatabaseOverride!();
    return openDatabase(
      '${await getDatabasesPath()}/vs_attendance_v2.db',
      version: 1,
      onConfigure: (db) async {
        await db.rawQuery('PRAGMA journal_mode=WAL');
        await db.execute('PRAGMA synchronous=FULL');
      },
      onCreate: (db, _) => createSchema(db),
    );
  }

  static Future<void> createSchema(Database db) async {
    await db.execute(
      'CREATE TABLE attendance (id TEXT PRIMARY KEY, owner TEXT NOT NULL, capturedAt INTEGER NOT NULL, day TEXT NOT NULL, mode TEXT NOT NULL, payload TEXT NOT NULL, state TEXT NOT NULL, operationId TEXT, attempts INTEGER NOT NULL DEFAULT 0, nextAt INTEGER NOT NULL DEFAULT 0, claim TEXT, error TEXT NOT NULL DEFAULT \'\', completedAt INTEGER)',
    );
    await db.execute(
      'CREATE INDEX attendance_due ON attendance(owner, state, nextAt)',
    );
  }

  static String owner(
    String endpoint,
    String school,
    String role,
    String person,
  ) => sha256
      .convert(utf8.encode(jsonEncode([endpoint, school, role, person])))
      .toString();
  Future<String> save(
    String owner,
    String day,
    String mode,
    int capturedAt,
    Map<String, dynamic> gps, {
    bool oncePerDay = false,
    bool oncePerMode = false,
  }) async {
    if (gps['cardIssueId'] != null &&
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(gps['cardIssueId'].toString()))
      throw StateError('Invalid attendance card identity.');
    for (final key in [
      'originalAttendancePermit',
      'originalCardOfflineLease',
    ]) {
      if (gps[key] != null &&
          (gps[key] is! String || (gps[key] as String).length > 5000))
        throw StateError('Invalid capture approval.');
    }
    if (gps['originalAttendancePermit'] != null &&
        gps['originalPermitHash'] !=
            sha256
                .convert(utf8.encode(gps['originalAttendancePermit'] as String))
                .toString())
      throw StateError('Capture approval fingerprint mismatch.');
    if (mode.startsWith('class:')) {
      final cls = mode.substring(6);
      final marks = gps['marks'];
      if (!RegExp(r'^(?:[1-9]|1[0-2])$').hasMatch(cls) ||
          gps['classId'] != cls || gps['day'] != day ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(gps['rosterHash']?.toString() ?? '') ||
          marks is! List || marks.isEmpty || marks.length > 500 ||
          utf8.encode(jsonEncode(marks)).length > 130000) {
        throw StateError('Invalid class attendance capture.');
      }
    }
    final id = sha256
        .convert(utf8.encode(jsonEncode([owner, day, mode])))
        .toString();
    await (await database).transaction((tx) async {
      if ((oncePerDay || oncePerMode) &&
          (await tx.query(
            'attendance',
            columns: ['id'],
            where: 'owner=? AND day=?${oncePerDay ? '' : ' AND mode=?'}',
            whereArgs: [owner, day, if (!oncePerDay) mode],
            limit: 1,
          )).isNotEmpty) {
        throw StateError(
          'Attendance already captured today. Original submission retained.',
        );
      }
      await tx.insert('attendance', {
        'id': id,
        'owner': owner,
        'day': day,
        'mode': mode,
        'capturedAt': capturedAt,
        'payload': jsonEncode({
          'latitude': gps['latitude'],
          'longitude': gps['longitude'],
          'accuracy': gps['accuracy'],
          'clientCapturedAt': capturedAt,
          if (mode.startsWith('class:')) ...{
            'classId': gps['classId'], 'day': day,
            'rosterHash': gps['rosterHash'], 'marks': gps['marks'],
          },
          if (gps['cardIssueId'] != null) 'cardIssueId': gps['cardIssueId'],
          for (final key in [
            'originalAttendancePermit',
            'originalPermitHash',
            'originalCardOfflineLease',
          ])
            if (gps[key] != null) key: gps[key],
        }),
        'state': 'pending',
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    });
    return id; // Only after the durable transaction commits.
  }

  Future<bool> capturedOn(String owner, String day, {String? mode}) async =>
      (await (await database).query(
        'attendance',
        columns: ['id'],
        where: 'owner=? AND day=?${mode == null ? '' : ' AND mode=?'}',
        whereArgs: [owner, day, if (mode != null) mode],
        limit: 1,
      )).isNotEmpty;
  Future<String?> classState(String owner, String day, String classId) async {
    final rows = await (await database).query('attendance',
      columns: ['state'], where: 'owner=? AND day=? AND mode=?',
      whereArgs: [owner, day, 'class:$classId'], limit: 1);
    return rows.isEmpty ? null : rows.single['state'] as String?;
  }
  Future<List<Map<String, Object?>>> pending(String owner) async =>
      (await database).query(
        'attendance',
        where: 'owner=? AND state<>?',
        whereArgs: [owner, 'completed'],
        orderBy: 'capturedAt',
        limit: 1000,
      );
  // Exit capture is durable, but first upload waits for local entry confirmation.
  // Accepted exits may still query their original receipt.
  static const _dueWhere = "owner=? AND state IN (?,?) AND nextAt<=? "
      "AND NOT (state='pending' AND (mode='exit' OR mode LIKE 'class:%') AND EXISTS "
      "(SELECT 1 FROM attendance AS entry WHERE entry.owner=attendance.owner "
      "AND entry.day=attendance.day AND entry.mode='entry' AND entry.state<>'completed'))";

  Future<Map<String, Object?>?> claim(
    String owner,
    int now,
    String lease,
  ) async => (await database).transaction((tx) async {
    final rows = await tx.query(
      'attendance',
      where: _dueWhere,
      whereArgs: [owner, 'pending', 'accepted', now],
      orderBy: 'capturedAt',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    await tx.update(
      'attendance',
      {'claim': lease, 'nextAt': now + 90000},
      where: 'id=?',
      whereArgs: [row['id']],
    );
    return row;
  });
  Future<bool> hasDue(String owner, int now) async =>
      (await (await database).query(
        'attendance',
        columns: ['id'],
        where: _dueWhere,
        whereArgs: [owner, 'pending', 'accepted', now],
        limit: 1,
      )).isNotEmpty;
  Future<Map<String, Object?>> summary(String owner) async {
    final db = await database;
    final counts = (await db.rawQuery(
      "SELECT COUNT(*) AS pending, SUM(CASE WHEN state='accepted' THEN 1 ELSE 0 END) AS accepted FROM attendance WHERE owner=? AND state<>'completed'",
      [owner],
    )).single;
    final last = (await db.rawQuery(
      "SELECT MAX(completedAt) AS ack FROM attendance WHERE owner=? AND state='completed'",
      [owner],
    )).single;
    return {...counts, ...last};
  }

  Future<void> retryReview(String owner) async {
    await (await database).rawUpdate(
      "UPDATE attendance SET state=CASE WHEN operationId IS NULL THEN 'pending' ELSE 'accepted' END, nextAt=0, error='', claim=NULL WHERE owner=? AND state='needsAttention'",
      [owner],
    );
  }

  Future<void> finish(
    String owner,
    String id,
    String lease,
    Map<String, Object?> values,
  ) async {
    await (await database).update(
      'attendance',
      {...values, 'claim': null},
      where: 'id=? AND owner=? AND claim=? AND state<>?',
      whereArgs: [id, owner, lease, 'completed'],
    );
  }

  Future<void> close() async {
    if (_database != null) await (await _database!).close();
  }
}
