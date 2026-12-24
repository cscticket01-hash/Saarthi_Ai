import 'dart:convert';
import 'dart:math';

import '../windows_connect/central_school_cloud.dart';
import '../windows_local_firestore.dart';
import 'windows_sync_comparison.dart';

const _kinds = {'studentId', 'teacherId', 'otherStaffId'};
final _layout = RegExp(r'^manifest:gid-[0-9a-f]{32}$');
bool _selected(Object? value) => value is String && _layout.hasMatch(value);

/// Rebuild a missing upload intent from a never-published local selection.
/// Never publish a previously acknowledged design after removal, change a
/// cloud selection, or reuse an operation ID with different bytes.
Future<bool> reconcileMissingLayouts({
  required String school,
  required String profile,
  required bool Function() allowed,
  required Future<Map<String,dynamic>> Function() read,
}) async {
  final db = FirebaseFirestore.instance;
  bool current() => allowed() && db.activeProfileId == profile &&
      db.activeProfileIdentity['schoolSyncId'] == school && validSchoolId(school);
  if (!current()) return false;
  const id = 'document_templates';
  const collection = 'school_settings';
  final ref = db.collection(collection).doc(id);
  final key = base64Url.encode(utf8.encode(r'school_settings\ndocument_templates')).replaceAll('=', '');
  final queue = db.collection('_windows_firebase_outbox').doc(key);
  final baseline = db.collection('_windows_sync_baselines').doc(key);
  final local = (await ref.get()).data();
  if (!current() || local == null || local['deleted'] == true ||
      local['_syncDeleted'] == true || local['id'] != null && local['id'] != id ||
      local['schoolId'] != null && local['schoolId'] != school ||
      !_kinds.any((k) => _selected(local[k]))) return false;
  final before = (await baseline.get()).data();
  final pending = (await queue.get()).data();
  if (!current() || before?['deleted'] == true || before?['recreatedFrom'] != null ||
      local.keys.any((k) => k.startsWith('_syncRecreates'))) return false;
  final prior = before?['record'];
  // Some verified historical ACKs store just the revision. Such a cache
  // can be hydrated only from the same revision, never from a newer row.
  final revisionOnly = before != null && prior == null && before['deleted']==false &&
      before['revision'] is String && before['revision']!='';
  if (before != null && !revisionOnly && (prior is! Map || prior['schoolId'] != school ||
      prior['_syncRevision'] != before['revision'] || prior['_syncDeleted'] == true ||
      prior['deleted'] == true)) return false;
  if (pending != null && (pending['schoolId'] != school ||
      pending['collection'] != collection || pending['documentId'] != id ||
      pending['operation'] != 'set' || pending['operationId'] is! String ||
      !RegExp(r'^[a-zA-Z0-9_-]{16,100}$').hasMatch(pending['operationId']) ||
      pending['layoutRepairOf'] != null || pending['reviewedFromOperationId'] != null ||
      pending['priorCloudWrite'] != null || pending['priorDeletion'] != null ||
      pending['atomicBundleId'] != null || pending['cloudTicketId'] != null ||
      pending['wireData'] != null && pending['wireMode'] != 'fieldPatch1' &&
        !(pending['wireMode']=='snapshot2' && pending['syncState']=='conflict' &&
          pending['wireData'] is Map &&
          sameSavedRecord(collection,pending['wireData'] as Map,{...local,'schoolId':school})) ||
      !{'conflict','needsAttention','pending','retry'}.contains(pending['syncState']) ||
      pending['data'] is! Map || !sameSavedRecord(collection,local,pending['data'] as Map) ||
      pending['baseCloudRevision'] != (before?['revision'] ?? local['_syncRevision'] ?? ''))) return false;
  if (before != null && local['_syncRevision'] != null &&
      local['_syncRevision'] != before['revision']) return false;
  if (pending != null && (pending['retryAtMillis'] as num? ?? 0) > DateTime.now().millisecondsSinceEpoch) return false;
  if (pending != null && {'pending','retry'}.contains(pending['syncState']) &&
      (pending['createIntent'] == true || before != null || pending['wireData'] != null)) return false;
  final missing = _kinds.where((k) => _selected(local[k]) &&
      (prior == null || prior is Map && !prior.containsKey(k))).toList();
  if (missing.isEmpty) return false;
  final proof = await read();
  if (!current() || proof['schoolId'] != school || proof['success'] != true ||
      proof['syncProtocol'] != 2 || proof['pointRead'] != true ||
      proof['partial'] == true || proof['partialRecords'] == true ||
      proof['unchanged'] == true || (proof['missingRecords'] != null &&
      (proof['missingRecords'] is! List || (proof['missingRecords'] as List).isNotEmpty))) return false;
  final records = proof['records'];
  if (records is! Map || records.keys.any((k) => k != id)) return false;
  final remote = records[id];
  if (remote == null) {
    if (records.isNotEmpty || before != null || local['_syncRevision'] != null ||
        local.keys.any((k) => !_kinds.contains(k) && !{'id','schoolId','updatedAt'}.contains(k))) return false;
  } else if (remote is! Map || remote['schoolId'] != school ||
      remote['id'] != null && remote['id'] != id ||
      remote['_syncRevision'] is! String || remote['_syncRevision'] == '' ||
      remote['_syncDeleted'] == true || remote['deleted'] == true ||
      remote['_syncRecreatesDeletedRevision'] != null) return false;
  // On a restored PC the row can carry the original revision even when
  // the separate baseline cache is missing. Require that exact cloud row.
  if (revisionOnly && (remote is! Map || remote['_syncRevision']!=before['revision'])) return false;
  if (before == null && local['_syncRevision'] != null &&
      (remote is! Map || local['_syncRevision'] != remote['_syncRevision'])) return false;
  final next = <String,dynamic>{if (remote is Map) ...Map<String,dynamic>.from(remote),'schoolId':school};
  final stamps = next['_syncFieldRevisions'];
  if (stamps != null && stamps is! Map) return false;
  var added = false;
  for (final k in missing) {
    if (next[k] == local[k]) continue;
    if (next.containsKey(k) || stamps is Map && stamps.containsKey(k)) return false;
    next[k] = local[k];
    added = true;
  }
  if (!added) return false;
  if (local.containsKey('updatedAt')) next['updatedAt'] = local['updatedAt'];
  // Require every unrelated local business value to match. Allow additional
  // server fields (e.g. a receipt selected on another PC) only for an orphan.
  final compared = {...local,'schoolId':school};
  if (pending == null || before == null) {
    for (final entry in next.entries) {
      if (!compared.containsKey(entry.key)) compared[entry.key] = entry.value;
    }
  }
  if (!sameSavedRecord(collection,next,compared)) return false;
  next.removeWhere((k,_) => k == 'id' || k.startsWith('_sync'));
  final wire = centralSchoolData(next,school);
  if (!sameSavedRecord(collection,next,wire)) return false;
  final batch = db.batch();
  batch.requireUnchanged(ref,local);
  batch.requireUnchanged(queue,pending);
  batch.requireUnchanged(baseline,before);
  final random = Random.secure();
  final operation = base64Url.encode(List.generate(24, (_) => random.nextInt(256)));
  if (pending != null) {
    final archive = db.collection('_windows_sync_conflict_history').doc(pending['operationId'] as String);
    batch.requireUnchanged(archive,null);
    batch.set(archive,{...pending,'replacementOperationId':operation});
  }
  batch.set(queue,{
    'schoolId':school,'collection':collection,'documentId':id,'operation':'set',
    'operationId':operation,'syncState':'pending','retryCount':0,'queuedAt':Timestamp.now(),
    'layoutRepairOf':pending?['operationId'] ?? 'local-selection',
    'baseCloudRevision':remote == null ? '' : remote['_syncRevision'],
    if (remote == null) 'createIntent':true else 'updateIntent':true,
    'data':local,'wireData':wire,'wireMode':'snapshot2',
  });
  if (!current()) return false;
  await batch.commit();
  return true;
}
