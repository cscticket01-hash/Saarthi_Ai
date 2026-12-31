import 'dart:async';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'school_session.dart';

class SchoolNotifications {
  static final _opened=StreamController<void>.broadcast();
  static Stream<void> get opened=>_opened.stream;
  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _initialized = false;
  static Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    await _plugin.initialize(const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher')),
      onDidReceiveNotificationResponse:(response){
        final session=SchoolSession.instance;
        if(session.loggedIn && response.payload==session.link?.projectId) _opened.add(null);
      });
  }
  static bool belongsToSession(Map<String, dynamic> data, String? project) {
    if (project == null || data['schoolId'] != project) return false;
    final type = data['type'];
    if (type == 'school_notice' || type == 'school_sync') return true;
    if (type != 'attendance_status') return false;
    final session = SchoolSession.instance;
    if (session.link?.role != 'student') return false;
    final personId = session.person['mobileStableId']?.toString() ?? session.link?.personId;
    return personId != null && data['personId'] == personId;
  }

  static Future<void> show(RemoteMessage message) async {
    final session = SchoolSession.instance;
    if (!session.loggedIn || !belongsToSession(message.data, session.link?.projectId)) return;
    // A sync hint is intentionally silent. Attendance messages are sent only
    // after the school has verified the class submission and target this student.
    if (message.data['type'] == 'school_sync') return;
    await initialize();
    final attendance = message.data['type'] == 'attendance_status';
    final status = (message.data['attendanceStatus'] ?? '').toString().toLowerCase();
    final statusLabel = status == 'present' ? 'PRESENT' :
        status == 'absent' ? 'ABSENT' : status == 'leave' ? 'LEAVE' : 'UPDATED';
    final date = message.data['attendanceDate']?.toString() ?? '';
    final studentName = message.data['studentName']?.toString() ?? 'Your attendance';
    await _plugin.show(
      (message.data['operationId']?.hashCode ?? message.data['noticeId']?.hashCode ?? message.hashCode) & 0x7fffffff,
      attendance ? 'Attendance updated' : 'New school notice',
      attendance
          ? '$studentName: $statusLabel on $date.'
          : 'Open Vidya Saarthi to read the notice from your school.',
      NotificationDetails(android: AndroidNotificationDetails(
        attendance ? 'student_attendance' : 'school_notices',
        attendance ? 'Student attendance' : 'School notices',
        channelDescription: attendance
            ? 'Verified daily attendance updates for this student'
            : 'Notices from your verified school',
        importance: Importance.high, priority: Priority.high)),
      payload: session.link!.projectId);
  }
  static Future<void> clear() => _plugin.cancelAll();
}
