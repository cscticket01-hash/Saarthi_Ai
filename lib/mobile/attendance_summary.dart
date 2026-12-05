class MobileAttendanceCounts {
  const MobileAttendanceCounts({
    required this.present,
    required this.absent,
    required this.leave,
  });

  final int present;
  final int absent;
  final int leave;

  int get total => present + absent + leave;
  int get workingDays => present + absent;

  factory MobileAttendanceCounts.fromMap(Map<dynamic, dynamic> value) {
    int read(String key) {
      final raw = value[key];
      return raw is num && raw.isFinite && raw >= 0 ? raw.toInt() : 0;
    }
    return MobileAttendanceCounts(
      present: read('present'),
      absent: read('absent'),
      leave: read('leave'),
    );
  }

  factory MobileAttendanceCounts.fromRows(
    Iterable<Map<String, dynamic>> rows, {
    String? throughDay,
  }) {
    final byDay = <String, Map<String, dynamic>>{};
    for (final row in rows) {
      final date = row['date'];
      if (date is! String ||
          !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
          (throughDay != null && date.compareTo(throughDay) > 0)) {
        continue;
      }
      final previous = byDay[date];
      final updatedAt = row['updatedAt'] is num ? (row['updatedAt'] as num).toInt() :
          row['markedAt'] is num ? (row['markedAt'] as num).toInt() : 0;
      final previousAt = previous == null ? 0 :
          previous['updatedAt'] is num ? (previous['updatedAt'] as num).toInt() :
          previous['markedAt'] is num ? (previous['markedAt'] as num).toInt() : 0;
      if (previous == null || updatedAt >= previousAt) byDay[date] = row;
    }

    var present = 0, absent = 0, leave = 0;
    for (final row in byDay.values) {
      final status = (row['attendanceStatus'] ?? row['status'] ?? '')
          .toString()
          .trim()
          .toLowerCase();
      if (status == 'present') {
        present++;
      } else if (status == 'absent' || row['verifiedAbsent'] == true) {
        absent++;
      } else if (status == 'leave') {
        leave++;
      } else if (row['checkIn'] is num &&
          (row['checkIn'] as num).isFinite &&
          (row['checkIn'] as num) > 0) {
        present++;
      }
    }
    return MobileAttendanceCounts(
      present: present,
      absent: absent,
      leave: leave,
    );
  }
}
