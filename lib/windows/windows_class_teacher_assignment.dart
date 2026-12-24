import 'package:flutter/material.dart';
import '../sync/attendance_schedule.dart';
import '../windows_local_firestore.dart';
import 'windows_local_auth.dart';
import 'windows_connection_center.dart';

/// Uses the existing school_settings record transport and admin approval.
/// A proxy record is keyed by the IST date; old assignments remain evidence.
const classTeacherSettingsId = 'attendance_class_teachers';
String proxyTeacherSettingsId(String day) => 'attendance_proxy_$day';

Future<void> showWindowsClassTeacherAssignment(BuildContext context, {
  required String profileId,
  required bool proxy,
  required Future<bool> Function(String target) authorize,
}) async {
  final db = FirebaseFirestore.instance;
  final day = attendanceDay(DateTime.now());
  final id = proxy ? proxyTeacherSettingsId(day) : classTeacherSettingsId;
  bool current() => context.mounted && db.activeProfileId == profileId &&
      (!proxy || attendanceDay(DateTime.now()) == day);
  if (!current()) return;
  try {
    final ref = db.collection('school_settings').doc(id);
    final snapshot = await ref.get();
    if (!current()) return;
    final directory = await db.collection('teachers_directory').get();
    if (!current()) return;
    final teachers = <String, Map<String,dynamic>>{};
    for (final doc in directory.docs) {
      final row = doc.data();
      if (row['_syncDeleted'] == true || row['deleted'] == true ||
          row['active'] == false || row['inactive'] == true ||
          ['inactive','retired','deleted'].contains(row['status']?.toString().toLowerCase())) continue;
      final stable = row['mobileStableId']?.toString().trim() ?? '';
      teachers[doc.id] = {'documentId': doc.id,
        'personId': stable.isEmpty ? doc.id : stable,
        'name': (row['name'] ?? row['teacherName'] ?? row['teacherId'] ?? doc.id).toString()};
    }
    final prior = snapshot.data();
    final raw = prior?['assignments'];
    if (raw != null && raw is! Map) throw StateError('Existing assignment record needs review.');
    if (prior != null && (prior['version'] != 1 || (proxy && prior['day'] != day))) {
      throw StateError('Existing assignment format needs review.');
    }
    final selected = <String,String>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        if (!RegExp(r'^(?:[1-9]|1[0-2])$').hasMatch(entry.key.toString()) ||
            entry.value is! Map || entry.value['documentId'] is! String) {
          throw StateError('Existing class assignment needs review.');
        }
        selected[entry.key.toString()] = entry.value['documentId'] as String;
      }
    }
    // Current class selector in the directory uses Class 1 through Class 12.
    // No separate Section system is introduced.
    final classes = List.generate(12, (i) => '${i + 1}');
    final changed = <String>{};
    final pendingClasses = <String>{};
    String? proxyTeacher;
    final result = await showDialog<bool>(context: context, builder: (ctx) =>
      StatefulBuilder(builder: (ctx, update) => AlertDialog(
        title: Text(proxy ? 'Proxy Teacher Assignment (Today)' : 'Class Teacher Assignment'),
        content: SizedBox(width: 660, height: 480, child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(proxy
              ? 'Valid on $day only (IST). Automatically expires at midnight.'
              : 'One permanent class teacher per class. Admin approval is required.'),
            if (teachers.isEmpty) const Text('No active teachers are available.'),
            if (proxy) ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: proxyTeacher, isExpanded: true,
                decoration: const InputDecoration(labelText: 'Select any active teacher'),
                items: [for (final e in teachers.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value['name'].toString(), overflow: TextOverflow.ellipsis))],
                onChanged: (value) => update(() => proxyTeacher = value)),
              Wrap(spacing: 8, children: [
                TextButton(onPressed: () => update(() => pendingClasses.addAll(classes)), child: const Text('Select all classes')),
                TextButton(onPressed: () => update(pendingClasses.clear), child: const Text('Clear selection')),
                FilledButton(onPressed: proxyTeacher == null || pendingClasses.isEmpty ? null : () => update(() {
                  for (final cls in pendingClasses) {
                    selected[cls] = proxyTeacher!;
                    changed.add(cls);
                  }
                  pendingClasses.clear();
                }), child: const Text('Apply to selected classes')),
              ]),
              Wrap(spacing: 6, runSpacing: 4, children: [
                for (final cls in classes) FilterChip(label: Text('Class $cls'),
                  selected: pendingClasses.contains(cls), onSelected: (v) => update(() {
                    if (v) { pendingClasses.add(cls); } else { pendingClasses.remove(cls); }
                  })),
              ]),
            ],
            const SizedBox(height: 8),
            Expanded(child: ListView(children: [
              for (final cls in classes) Padding(padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  SizedBox(width: 84, child: Text('Class $cls')),
                  Expanded(child: proxy
                    ? Text(teachers[selected[cls]]?['name']?.toString() ??
                        (selected.containsKey(cls) ? 'Previously assigned — inactive / unavailable' : 'No proxy'))
                    : DropdownButtonFormField<String>(
                        value: teachers.containsKey(selected[cls]) ? selected[cls] : '',
                        isExpanded: true,
                        decoration: const InputDecoration(isDense: true),
                        items: [
                          DropdownMenuItem(value: '', child: Text(selected.containsKey(cls) && !teachers.containsKey(selected[cls])
                            ? 'Inactive assignment — review' : 'Not assigned')),
                          for (final e in teachers.entries)
                            DropdownMenuItem(value: e.key, child: Text(e.value['name'].toString(), overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (v) => update(() {
                          changed.add(cls);
                          if (v == null || v.isEmpty) { selected.remove(cls); } else { selected[cls] = v; }
                        }))),
                  IconButton(tooltip: proxy ? 'Revoke today’s proxy' : 'Remove assignment',
                    onPressed: !selected.containsKey(cls) ? null : () => update(() { selected.remove(cls); changed.add(cls); }),
                    icon: const Icon(Icons.close)),
                ])),
            ])),
            const Text('Permission becomes effective only after school sync confirms the setting.'),
          ],
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: changed.isEmpty || pendingClasses.isNotEmpty ? null : () => Navigator.pop(ctx, true),
            child: const Text('Save assignments')),
        ],
      )));
    if (result != true || !current() || changed.isEmpty) return;
    if (!await authorize('school_settings/$id') || !current()) return;
    final assignments = <String,dynamic>{
      if (raw is Map) for (final e in raw.entries) e.key.toString(): e.value,
    };
    for (final cls in changed) {
      final chosen = selected[cls];
      if (chosen == null) { assignments.remove(cls); continue; }
      final verified = await db.collection('teachers_directory').doc(chosen).get();
      if (!current()) return;
      final row = verified.data();
      if (row == null || row['_syncDeleted'] == true || row['deleted'] == true ||
          row['active'] == false || row['inactive'] == true ||
          ['inactive','retired','deleted'].contains(row['status']?.toString().toLowerCase())) {
        throw StateError('Selected teacher is no longer active.');
      }
      final stable = row['mobileStableId']?.toString().trim() ?? '';
      assignments[cls] = {'documentId': chosen, 'personId': stable.isEmpty ? chosen : stable};
    }
    if (!current()) return;
    final actor=FirebaseAuth.instance.currentUser?.email??'Admin';
    final audit=(prior?['auditHistory'] as List? ?? []).whereType<Map>().map((e)=>Map<String,dynamic>.from(e)).toList();
    if(audit.length+changed.length>1000)throw StateError('Assignment audit history limit reached; school review required.');
    for(final cls in changed){
      audit.add({'classId':cls,'action':assignments[cls]==null?'revoked':'assigned',
        'previous':raw is Map?raw[cls]:null,'next':assignments[cls],
        'by':actor,'at':DateTime.now().millisecondsSinceEpoch});
    }
    final batch = db.batch();
    batch.requireUnchanged(ref, prior);
    batch.set(ref, {
      'version': 1, 'kind': proxy ? 'attendance_proxy' : 'attendance_class_teachers',
      if (proxy) 'day': day, 'assignments': assignments,
      'auditHistory':audit,'updatedBy':actor,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    await batch.commit();
    if (!current()) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Assignment saved locally. School sync pending.')));
    await WindowsConnectionCenter.refreshProfileAndSync();
  } catch (error) {
    if (current()) ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Assignment needs attention: $error')));
  }
}
