// The generic field-patch protocol reserves studentId and teacherId for
// person ownership. Only this settings row uses those names for layouts.
const _roles = ['studentId', 'teacherId', 'otherStaffId'];
bool isLayoutEdit(Map item, String school) {
  final data = item['data'];
  return item['collection'] == 'school_settings' &&
      item['documentId'] == 'document_templates' &&
      item['schoolId'] == school &&
      school.isNotEmpty &&
      item['operation'] == 'set' &&
      item['createIntent'] != true &&
      item['priorDeletion'] == null &&
      item['priorCloudWrite'] == null &&
      item['cloudTicketId'] == null &&
      item['atomicBundleId'] == null &&
      item['baseCloudRevision'] is String &&
      item['baseCloudRevision'] != '' &&
      data is Map &&
      (data['schoolId'] == null || data['schoolId'] == school) &&
      data['_syncDeleted'] != true &&
      data['deleted'] != true &&
      _roles.any((key) => _global(data[key]));
}

bool _global(Object? value) =>
    value is String && RegExp(r'^manifest:gid-[0-9a-f]{32}$').hasMatch(value);

/// Preserve all unrelated values from the exact authenticated base. A newer
/// revision, deletion or partial read can never authorize this write.
Map<String, dynamic>? layoutWrite(
  Map item,
  String school,
  Map reply,
  bool Function(Map, Map) same,
) {
  if (!isLayoutEdit(item, school) ||
      reply['schoolId'] != school ||
      reply['success'] != true ||
      reply['pointRead'] != true ||
      reply['syncProtocol'] != 2 ||
      reply['partial'] == true ||
      reply['partialRecords'] == true ||
      reply['unchanged'] == true ||
      (reply['missingRecords'] != null &&
          (reply['missingRecords'] is! List ||
              (reply['missingRecords'] as List).isNotEmpty)))
    return null;
  final records = reply['records'];
  if (records is! Map || records.length != 1) return null;
  final old = records['document_templates'];
  if (old is! Map ||
      old['schoolId'] != school ||
      old['id'] != null && old['id'] != 'document_templates' ||
      old['_syncRevision'] != item['baseCloudRevision'] ||
      old['_syncDeleted'] == true ||
      old['deleted'] == true)
    return null;
  final local = item['data'] as Map;
  final next = Map<String, dynamic>.from(old);
  var changed = false;
  for (final key in _roles) {
    if (local[key] == old[key]) continue;
    if (!_global(local[key])) return null;
    next[key] = local[key];
    changed = true;
  }
  if (!changed) return null;
  if (local.containsKey('updatedAt')) next['updatedAt'] = local['updatedAt'];
  if (!same(next, {...local, 'schoolId': school})) return null;
  next.removeWhere((k, _) => k == 'id' || k.startsWith('_sync'));
  return next;
}
