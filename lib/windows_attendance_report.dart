import 'attendance_schedule.dart';

/// Periods describe recorded school attendance, not inferred absences.
String attendanceReportDay(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

String attendanceReportPeriod(DateTime day, String period) {
  final key = attendanceReportDay(day);
  switch (period) {
    case 'day': return key;
    case 'month': return key.substring(0, 7);
    case 'year': return key.substring(0, 4);
    default: throw ArgumentError.value(period);
  }
}

bool attendanceReportIncludes(Object? value, DateTime selected, String period, DateTime now) {
  if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
  final parsed = DateTime.tryParse(value);
  if (parsed == null || attendanceReportDay(parsed) != value ||
      value.compareTo(attendanceDay(now)) > 0) return false;
  return attendanceReportPeriod(parsed, period) == attendanceReportPeriod(selected, period);
}

String attendanceReportIdentity(Map<String, dynamic> row) {
  final person = row['personId']?.toString().trim() ?? '';
  final document = row['documentId']?.toString().trim() ?? '';
  return person.isNotEmpty ? person : document;
}

/// Count unique person-days, never entries/exits as two present days.
int attendanceReportCount(Iterable<Map<String, dynamic>> rows, String field,
    bool Function(dynamic) validTime) {
  final seen = <String>{};
  for (final row in rows) {
    final person = attendanceReportIdentity(row);
    final date = row['date'];
    if (person.isNotEmpty && date is String && validTime(row[field])) {
      seen.add('$person/$date');
    }
  }
  return seen.length;
}

String attendanceCsvCell(Object? value) {
  var text = value?.toString() ?? '';
  // Spreadsheet formula injection protection, including leading whitespace.
  if (RegExp(r'^\s*[=+@\-]|^[\t\r\n]').hasMatch(text)) text = "'$text";
  return '"${text.replaceAll('"', '""')}"';
}
