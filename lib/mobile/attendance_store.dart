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
      version: 2,
      onConfigure: (db) async {
        await db.rawQuery('PRAGMA journal_mode=WAL');
        await db.execute('PRAGMA synchronous=FULL');
      },
      onCreate: (db, _) => createSchema(db),
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await createDraftSchema(db);
      },
    );
  }

  static Future<void> createSchema(Database db) async {
    await db.execute(
      'CREATE TABLE attendance (id TEXT PRIMARY KEY, owner TEXT NOT NULL, capturedAt INTEGER NOT NULL, day TEXT NOT NULL, mode TEXT NOT NULL, payload TEXT NOT NULL, state TEXT NOT NULL, operationId TEXT, attempts INTEGER NOT NULL DEFAULT 0, nextAt INTEGER NOT NULL DEFAULT 0, claim TEXT, error TEXT NOT NULL DEFAULT \'\', completedAt INTEGER)',
    );
    await db.execute(
      'CREATE INDEX attendance_due ON attendance(owner, state, nextAt)',
    );
    await createDraftSchema(db);
  }

  static Future<void> createDraftSchema(Database db) async {
    await db.execute(
      'CREATE TABLE attendance_drafts (owner TEXT NOT NULL, day TEXT NOT NULL, classId TEXT NOT NULL, rosterHash TEXT NOT NULL, updatedAt INTEGER NOT NULL, payload TEXT NOT NULL, PRIMARY KEY(owner, day, classId))',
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

  Future<void> saveClassDraft(String owner, String day, String classId,
      String rosterHash, Map<String,String> marks, int updatedAt) async {
    if (owner.isEmpty || !RegExp(r'^\d{4}-\d{2}-\d{2}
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
).hasMatch(day) ||
        !RegExp(r'^(?:[1-9]|1[0-2])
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
).hasMatch(classId) ||
        !RegExp(r'^[a-f0-9]{64}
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
).hasMatch(rosterHash) || updatedAt <= 0 ||
        marks.length > 500 || marks.entries.any((e) => e.key.isEmpty ||
          !['present','absent','leave'].contains(e.value))) {
      throw StateError('Invalid class attendance draft.');
    }
    final payload = jsonEncode(marks);
    if (utf8.encode(payload).length > 130000) {
      throw StateError('Class attendance draft is too large.');
    }
    final db = await database;
    await db.transaction((tx) async {
      final submitted = await tx.query('attendance', columns: ['id'],
        where: 'owner=? AND day=? AND mode=?',
        whereArgs: [owner, day, 'class:$classId'], limit: 1);
      if (submitted.isNotEmpty) {
        await tx.delete('attendance_drafts', where: 'owner=? AND day=? AND classId=?',
          whereArgs: [owner, day, classId]);
        throw StateError('Class attendance is already submitted.');
      }
      if (marks.isEmpty) {
        await tx.delete('attendance_drafts', where: 'owner=? AND day=? AND classId=?',
          whereArgs: [owner, day, classId]);
      } else {
        await tx.insert('attendance_drafts', {
          'owner': owner, 'day': day, 'classId': classId,
          'rosterHash': rosterHash, 'updatedAt': updatedAt, 'payload': payload,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  Future<Map<String,String>> loadClassDraft(String owner, String day,
      String classId, String rosterHash) async {
    final db = await database;
    return db.transaction((tx) async {
      final submitted = await tx.query('attendance', columns: ['id'],
        where: 'owner=? AND day=? AND mode=?',
        whereArgs: [owner, day, 'class:$classId'], limit: 1);
      if (submitted.isNotEmpty) {
        await tx.delete('attendance_drafts', where: 'owner=? AND day=? AND classId=?',
          whereArgs: [owner, day, classId]);
        return <String,String>{};
      }
      final rows = await tx.query('attendance_drafts',
        where: 'owner=? AND day=? AND classId=?',
        whereArgs: [owner, day, classId], limit: 1);
      if (rows.isEmpty) return <String,String>{};
      final row = rows.single;
      if (row['rosterHash'] != rosterHash) {
        await tx.delete('attendance_drafts', where: 'owner=? AND day=? AND classId=?',
          whereArgs: [owner, day, classId]);
        return <String,String>{};
      }
      try {
        final decoded = jsonDecode(row['payload'] as String);
        if (decoded is! Map || decoded.length > 500 || decoded.entries.any((e) =>
            e.key is! String || (e.key as String).isEmpty ||
            !['present','absent','leave'].contains(e.value))) throw const FormatException();
        return {for (final entry in decoded.entries) entry.key as String: entry.value as String};
      } catch (_) {
        await tx.delete('attendance_drafts', where: 'owner=? AND day=? AND classId=?',
          whereArgs: [owner, day, classId]);
        return <String,String>{};
      }
    });
  }

  Future<void> deleteClassDraft(String owner, String day, String classId) async {
    await (await database).delete('attendance_drafts',
      where: 'owner=? AND day=? AND classId=?', whereArgs: [owner, day, classId]);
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
