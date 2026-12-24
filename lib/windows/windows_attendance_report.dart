import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import '../sync/attendance_schedule.dart';

/// Periods describe recorded school attendance, not inferred absences.
String attendanceReportDay(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

/// Default to the last completed period when a month or year is selected.
DateTime attendanceReportDefaultDate(String period, DateTime now) {
  switch(period){
    case 'day': return DateTime(now.year,now.month,now.day);
    case 'month': return DateTime(now.year,now.month,0);
    case 'year': return DateTime(now.year-1,12,31);
    default: throw ArgumentError.value(period);
  }
}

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

/// Class marks are explicit statuses, not manufactured check-in timestamps.
int attendanceStatusCount(Iterable<Map<String,dynamic>> rows,String status) {
  final evidence=<String,Set<String>>{};
  for(final row in rows){
    if(row['_syncDeleted']==true||row['deleted']==true||row['_localUnrecorded']==true||row['_cloudflarePending']==true)continue;
    final id=attendanceReportIdentity(row),day=row['date'];
    if(id.isEmpty||day is! String||!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day))continue;
    final parsed=DateTime.tryParse(day);
    if(parsed==null||attendanceReportDay(parsed)!=day)continue;
    final marked=row['source']=='CLASS_TEACHER'?row['attendanceStatus']:
      row['verifiedAbsent']==true?'absent':
      row['checkIn']!=null&&row['checkIn']!=0?'present':null;
    if(marked is String&&['present','absent','leave'].contains(marked)){
      (evidence['$id/$day']??=<String>{}).add(marked);
    }
  }
  return evidence.values.where((states)=>states.length==1&&states.contains(status)).length;
}

String attendanceCsvCell(Object? value) {
  var text = value?.toString() ?? '';
  // Spreadsheet formula injection protection, including leading whitespace.
  if (RegExp(r'^\s*[=+@\-]|^[\t\r\n]').hasMatch(text)) text = "'$text";
  return '"${text.replaceAll('"', '""')}"';
}

 
/// Minimal native OOXML workbook using inline text cells, not formulas.
/// Preserves leading zeros, Unicode names and literal formula-like strings.
Uint8List attendanceXlsx(List<List<String>> rows) {
  if (rows.length > 1048576) throw ArgumentError('Excel row limit exceeded.');
  final archive = Archive();
  void add(String name, String value) {
    final bytes = utf8.encode(value);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }
  String xml(String text) => const HtmlEscape(HtmlEscapeMode.element).convert(
      text.replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), ''));
  String column(int n) {
    var name = '';
    for (var i = n + 1; i > 0; i = (i - 1) ~/ 26) {
      name = String.fromCharCode(65 + (i - 1) % 26) + name;
    }
    return name;
  }
  final sheet = StringBuffer('<?xml version="1.0" encoding="UTF-8"?>'
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews><sheetData>');
  for (var i = 0; i < rows.length; i++) {
    if (rows[i].length > 16384) throw ArgumentError('Excel column limit exceeded.');
    sheet.write('<row r="${i + 1}">');
    for (var j = 0; j < rows[i].length; j++) {
      sheet.write('<c r="${column(j)}${i + 1}" t="inlineStr"><is><t xml:space="preserve">${xml(rows[i][j])}</t></is></c>');
    }
    sheet.write('</row>');
  }
  sheet.write('</sheetData></worksheet>');
  add('xl/worksheets/sheet1.xml', sheet.toString());
  add('[Content_Types].xml', '<?xml version="1.0" encoding="UTF-8"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
      '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
      '</Types>');
  add('_rels/.rels', '<?xml version="1.0" encoding="UTF-8"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>');
  add('xl/workbook.xml', '<?xml version="1.0" encoding="UTF-8"?>'
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<sheets><sheet name="Attendance" sheetId="1" r:id="rId1"/></sheets></workbook>');
  add('xl/_rels/workbook.xml.rels', '<?xml version="1.0" encoding="UTF-8"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>');
  return Uint8List.fromList(ZipEncoder().encode(archive));
}
