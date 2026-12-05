import 'package:flutter_test/flutter_test.dart';
import '../lib/mobile/attendance_summary.dart';

void main() {
  test('counts only explicit present, absent and leave records', () {
    final counts = MobileAttendanceCounts.fromRows([
      {'date': '2026-12-01', 'attendanceStatus': 'present'},
      {'date': '2026-12-02', 'attendanceStatus': 'absent', 'verifiedAbsent': true},
      {'date': '2026-12-03', 'attendanceStatus': 'leave'},
      {'date': '2026-12-04'},
      {'date': '2026-12-05', 'checkIn': 1234},
    ]);
    expect(counts.present, 2);
    expect(counts.absent, 1);
    expect(counts.leave, 1);
    expect(counts.total, 4);
  });

  test('does not infer absence from missing records or count future dates', () {
    final counts = MobileAttendanceCounts.fromRows([
      {'date': '2026-12-01', 'attendanceStatus': 'present'},
      {'date': '2026-12-02'},
      {'date': '2026-12-06', 'attendanceStatus': 'absent'},
    ], throughDay: '2026-12-05');
    expect(counts.present, 1);
    expect(counts.absent, 0);
    expect(counts.leave, 0);
  });

  test('latest duplicate record for a day wins', () {
    final counts = MobileAttendanceCounts.fromRows([
      {'date': '2026-12-01', 'attendanceStatus': 'present', 'updatedAt': 10},
      {'date': '2026-12-01', 'attendanceStatus': 'leave', 'updatedAt': 20},
    ]);
    expect(counts.present, 0);
    expect(counts.leave, 1);
    expect(counts.total, 1);
  });
}
