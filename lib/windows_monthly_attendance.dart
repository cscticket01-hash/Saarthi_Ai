/// Calendar-day attendance, not a repeated overall percentage for all months.
/// Duplicate QR scans/check-outs count once. Closed and future days do not count.
List<double> windowsMonthlyAttendance({
  required Iterable<Map<String, dynamic>> records,
  required Iterable<Map<String, dynamic>> calendar,
  required String role, required int people, required int startYear,
  required int rolloverMonth, required DateTime today,
  Iterable<Map<String,dynamic>> approvedLeave = const [],
  List<int> closedWeekdays = const [0],
}) {
  final result = List<double>.filled(12, 0);
  final overrides = <String, bool>{for (final d in calendar)
    if (d['date'] is String && d['isOpen'] is bool) d['date'] as String: d['isOpen'] as bool};
  String key(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  DateTime? exactDay(Object? value) {
    if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2} => overrides[key(d)] ?? !closedWeekdays.contains(d.weekday % 7);
  final days = List<int>.filled(12, 0);
  final until = DateTime(today.year, today.month, today.day);
  for (var d = DateTime(startYear, rolloverMonth); d.isBefore(DateTime(startYear + 1, rolloverMonth)) && !d.isAfter(until); d = DateTime(d.year, d.month, d.day + 1)) {
    if (open(d)) days[d.month - 1]++;
  }
  final leaveDays = <String>{};
  if (role == 'student') {
    for (final leave in approvedLeave) {
      if (leave['_syncDeleted']==true || leave['deleted']==true || leave['requestType'] != 'student_leave' || leave['status'] != 'approved') continue;
      final person = leave['personId']?.toString() ?? '';
      final from = exactDay(leave['startDate']);
      final to = exactDay(leave['endDate']);
      if (person.isEmpty || from == null || to == null || to.isBefore(from)) continue;
      final start=DateTime(startYear,rolloverMonth), end=DateTime(startYear+1,rolloverMonth);
      for (var d = from.isBefore(start)?start:from; d.isBefore(end)&&!d.isAfter(to)&&!d.isAfter(until); d=DateTime(d.year,d.month,d.day+1)) {
        if ((d.month >= rolloverMonth ? d.year : d.year - 1) == startYear && open(d)) leaveDays.add('$person/${key(d)}');
      }
    }
  }
  final present = List<Set<String>>.generate(12, (_) => <String>{});
  final halfDays = List<Set<String>>.generate(12, (_) => <String>{});
  final explicitAbsent = List<Set<String>>.generate(12, (_) => <String>{});
  final classModeMonths = <int>{};
  for (final row in records) {
    if (row['role'] != role || row['_syncDeleted'] == true || row['deleted']==true || row['_localUnrecorded']==true || row['_cloudflarePending']==true) continue;
    final day = exactDay(row['date']);
    final stable = row['personId']?.toString().trim() ?? '';
    final id = stable.isNotEmpty?stable:row['documentId']?.toString().trim()??'';
    if (day == null || id.isEmpty || day.isAfter(until) || !open(day)) continue;
    if ((day.month >= rolloverMonth ? day.year : day.year - 1) != startYear) continue;
    final personDay='$id/${key(day)}';
    if(role=='student'&&row['source']=='CLASS_TEACHER'){
      if(!['present','absent','leave'].contains(row['attendanceStatus']))continue;
      classModeMonths.add(day.month-1);
      if(row['attendanceStatus']=='leave'){leaveDays.add(personDay);continue;}
      if(row['attendanceStatus']=='absent'){explicitAbsent[day.month-1].add(personDay);continue;}
      if(row['attendanceStatus']!='present')continue;
    }else {
      if(row['verifiedAbsent']==true){explicitAbsent[day.month-1].add(personDay);continue;}
      if(row['checkIn']==null||row['checkIn']==0)continue;
    }
    present[day.month - 1].add(personDay);
    if(row['halfDayVerified']==true&&row['halfDayDecision']=='approved')halfDays[day.month-1].add(personDay);
  }
  leaveDays.removeWhere((item){
    final slash=item.indexOf('/');if(slash<0)return true;
    final day=DateTime.tryParse(item.substring(slash+1));
    return day==null||present[day.month-1].contains(item);
  });
  final leaveCounts = List<int>.filled(12,0);
  for (final item in leaveDays) { final day=DateTime.tryParse(item.substring(item.indexOf('/')+1)); if(day!=null)leaveCounts[day.month-1]++; }
  for (var i = 0; i < 12; i++) {
    // Class-mode months use recorded person-day evidence only. No missing
    // attendance, enrollment changes or unsubmitted class are counted absent.
    final conflicts=present[i].intersection(explicitAbsent[i]);
    final countedPresent=present[i].difference(conflicts);
    final countedAbsent=explicitAbsent[i].difference(conflicts);
    final possible=classModeMonths.contains(i)
      ? countedPresent.union(countedAbsent).length
      : people * days[i] - leaveCounts[i];
    final credit=countedPresent.length-halfDays[i].intersection(countedPresent).length*0.5;
    if (possible > 0) result[i] = (credit * 100 / possible).clamp(0, 100).toDouble();
  }
  return result;
}
).hasMatch(value)) return null;
    final parsed=DateTime.tryParse(value);
    return parsed!=null&&key(parsed)==value?parsed:null;
  }
  bool open(DateTime d) => overrides[key(d)] ?? !closedWeekdays.contains(d.weekday % 7);
  final days = List<int>.filled(12, 0);
  final until = DateTime(today.year, today.month, today.day);
  for (var d = DateTime(startYear, rolloverMonth); d.isBefore(DateTime(startYear + 1, rolloverMonth)) && !d.isAfter(until); d = DateTime(d.year, d.month, d.day + 1)) {
    if (open(d)) days[d.month - 1]++;
  }
  final leaveDays = <String>{};
  if (role == 'student') {
    for (final leave in approvedLeave) {
      if (leave['requestType'] != 'student_leave' || leave['status'] != 'approved') continue;
      final person = leave['personId']?.toString() ?? '';
      final from = DateTime.tryParse(leave['startDate']?.toString() ?? '');
      final to = DateTime.tryParse(leave['endDate']?.toString() ?? '');
      if (person.isEmpty || from == null || to == null || to.isBefore(from)) continue;
      for (var d = DateTime(from.year,from.month,from.day); !d.isAfter(to) && !d.isAfter(until); d = DateTime(d.year,d.month,d.day+1)) {
        if ((d.month >= rolloverMonth ? d.year : d.year - 1) == startYear && open(d)) leaveDays.add('$person/${key(d)}');
      }
    }
  }
  final present = List<Set<String>>.generate(12, (_) => <String>{});
  final halfDays = List<Set<String>>.generate(12, (_) => <String>{});
  final explicitAbsent = List<Set<String>>.generate(12, (_) => <String>{});
  final classModeMonths = <int>{};
  for (final row in records) {
    if (row['role'] != role || row['_syncDeleted'] == true) continue;
    final day = DateTime.tryParse(row['date']?.toString() ?? '');
    final id = row['personId']?.toString() ?? row['documentId']?.toString() ?? '';
    if (day == null || id.isEmpty || day.isAfter(until) || !open(day)) continue;
    if ((day.month >= rolloverMonth ? day.year : day.year - 1) != startYear) continue;
    final personDay='$id/${key(day)}';
    if(role=='student'&&row['source']=='CLASS_TEACHER'){
      classModeMonths.add(day.month-1);
      if(row['attendanceStatus']=='leave'){leaveDays.add(personDay);continue;}
      if(row['attendanceStatus']=='absent'){explicitAbsent[day.month-1].add(personDay);continue;}
      if(row['attendanceStatus']!='present')continue;
    }else {
      if(row['verifiedAbsent']==true){explicitAbsent[day.month-1].add(personDay);continue;}
      if(row['checkIn']==null||row['checkIn']==0)continue;
    }
    present[day.month - 1].add(personDay);
    if(row['halfDayVerified']==true&&row['halfDayDecision']=='approved')halfDays[day.month-1].add(personDay);
  }
  leaveDays.removeWhere((item){
    final slash=item.indexOf('/');if(slash<0)return true;
    final day=DateTime.tryParse(item.substring(slash+1));
    return day==null||present[day.month-1].contains(item);
  });
  final leaveCounts = List<int>.filled(12,0);
  for (final item in leaveDays) { final day=DateTime.tryParse(item.substring(item.indexOf('/')+1)); if(day!=null)leaveCounts[day.month-1]++; }
  for (var i = 0; i < 12; i++) {
    // Class-mode months use recorded person-day evidence only. No missing
    // attendance, enrollment changes or unsubmitted class are counted absent.
    final possible = classModeMonths.contains(i)
      ? present[i].union(explicitAbsent[i]).length
      : people * days[i] - leaveCounts[i];
    final credit = present[i].length - halfDays[i].length * 0.5;
    if (possible > 0) result[i] = (credit * 100 / possible).clamp(0, 100).toDouble();
  }
  return result;
}
