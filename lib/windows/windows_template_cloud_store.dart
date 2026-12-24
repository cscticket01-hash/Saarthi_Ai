import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;

import '../documents/document_processing_engine.dart';

import '../windows_connect/central_school_cloud.dart';
import '../windows_connect/school_drive_images.dart';
import '../windows_local_firestore.dart';
import 'windows_school_image_cache.dart';
import 'windows_template_import_engine.dart';
import 'windows_template_feature_access.dart';

/// Owns only the Drive asset and small school-scoped manifest for TemplateForge.
/// Existing templates stay selected until the school explicitly chooses a new version.
class WindowsTemplateCloudStore {
  static const _engineVersion='TemplateForge-3';
  // Keep rollback history across up to five devices; do not silently remove
  // verified Drive versions during another PC's concurrent upload.
  static const maxStoredVersions=32; // active, selectable versions per kind
  static const maxRetainedVersions=64; // includes archive/deletion history

  static Future<Map<String,dynamic>> _settings() async =>
    (await FirebaseFirestore.instance.collection('school_settings')
      .doc('document_templates').get()).data()??{};

  static String _idFor(SchoolTemplateDraft draft,String contentHash) {
    if(draft.additionalPages.isNotEmpty)return SchoolTemplateImportEngine.bundleIdentity(draft,contentHash,_engineVersion);
    final fields=jsonEncode(draft.fields.map((f)=>f.toJson()).toList());
    final visuals=draft.visualSlots.isEmpty?'':':'+jsonEncode(
      draft.visualSlots.map((s)=>s.toJson()).toList());
    return sha256.convert(utf8.encode(
      '${draft.sourceHash}:$contentHash:$fields$visuals:$_engineVersion')).toString();
  }

  static List<Map<String,dynamic>> importedTemplates(
    Map<String,dynamic> settings,String kind,
  ) {
    final all=settings['templateAssets'];
    if(all is! Map)return const [];
    final raw=all[kind];
    if(raw is! Map)return const [];
    final candidates=raw['version']==1 ? [raw] : raw.values.whereType<Map>();
    final versions=candidates
      .map((v)=>Map<String,dynamic>.from(v)).toList();
    versions.removeWhere((v)=>settings[deletionKey(kind,
      (v['templateId']??v['sourceHash']).toString())]==true);
    final latest=(settings['templateAssetLatest'] is Map)
      ?(settings['templateAssetLatest'] as Map)[kind]?.toString():null;
    if(latest!=null){
      versions.sort((a,b){
        final aid=(a['templateId']??a['sourceHash']).toString();
        final bid=(b['templateId']??b['sourceHash']).toString();
        if(aid==latest)return -1;
        if(bid==latest)return 1;
        return (a['filename']??'').toString().compareTo((b['filename']??'').toString());
      });
    }
    return versions;
  }

  // Top-level independent fields survive existing field-patch synchronization.
  // Never remove manifests: a stale device must not resurrect a deleted design.
  static String deletionKey(String kind,String id)=>'templateDeleted_${kind}_$id';
  static String archiveKey(String kind,String id)=>'templateArchived_${kind}_$id';
  static String versionId(Map<String,dynamic> asset)=>
      (asset['templateId']??asset['sourceHash']).toString();
  static bool isArchived(Map<String,dynamic> settings,String kind,String id)=>
      settings[archiveKey(kind,id)]==true;

  static List<Map<String,dynamic>> archivedTemplates(Map<String,dynamic> settings,String kind,String school) =>
    importedTemplates(settings,kind).where((asset)=>asset['approved']==true &&
      asset['schoolId']==school && asset['kind']==kind &&
      isArchived(settings,kind,versionId(asset)) && settings[kind]!='imported:${versionId(asset)}').toList();

  static Map<String,dynamic> archivePatch(Map<String,dynamic> settings,String kind,
      String id,String school,{required bool archive}) {
    SchoolTemplateImportEngine.verifySchool(school);
    final asset=importedAsset(settings,kind,templateId:id);
    if(asset==null || asset['approved']!=true || asset['schoolId']!=school || asset['kind']!=kind)
      throw StateError('Only this school’s approved template can be archived or restored.');
    if(archive && settings[kind]=='imported:$id')
      throw StateError('Select a different design or Plain White before archiving this template.');
    if(!archive && isArchived(settings,kind,id) &&
      availableSchoolTemplates(settings,kind,school).length>=maxStoredVersions)
      throw StateError('Archive another inactive template before restoring this one.');
    return {archiveKey(kind,id):archive};
  }

  static Future<void> setArchived(String kind,String id,{required bool archive}) async {
    final db=FirebaseFirestore.instance,origin=db.activeProfileId;
    final school=db.activeProfileIdentity['schoolSyncId']?.toString()??'';
    final ref=db.collection('school_settings').doc('document_templates');
    final snapshot=await ref.get();
    final patch=archivePatch(snapshot.data()??{},kind,id,school,archive:archive);
    if(db.activeProfileId!=origin || db.activeProfileIdentity['schoolSyncId']!=school)
      throw StateError('School changed before archive update.');
    final batch=db.batch();
    batch.requireUnchanged(ref,snapshot.data());
    batch.set(ref,{...patch,'updatedAt':FieldValue.serverTimestamp()},const SetOptions(merge:true));
    await batch.commit();
  }

  static Map<String,dynamic> deletionPatch(Map<String,dynamic> settings,
      String kind,String id,String school) {
    SchoolTemplateImportEngine.verifySchool(school);
    final asset=importedAsset(settings,kind,templateId:id);
    if(asset==null || asset['schoolId']!=school || asset['kind']!=kind ||
        asset['approved']!=true) {
      throw StateError('Only this school’s uploaded template can be deleted.');
    }
    return {deletionKey(kind,id):true,
      if(settings[kind]=='imported:$id')kind:'plain'};
  }

  static Future<void> deleteTemplate(String kind,String id) async {
    final db=FirebaseFirestore.instance,origin=db.activeProfileId;
    final school=db.activeProfileIdentity['schoolSyncId']?.toString()??'';
    final ref=db.collection('school_settings').doc('document_templates');
    final snapshot=await ref.get();
    final patch=deletionPatch(snapshot.data()??{},kind,id,school);
    if(db.activeProfileId!=origin || db.activeProfileIdentity['schoolSyncId']!=school)
      throw StateError('School changed before template deletion.');
    final batch=db.batch();
    batch.requireUnchanged(ref,snapshot.data());
    batch.set(ref,{...patch,'updatedAt':FieldValue.serverTimestamp()},
      const SetOptions(merge:true));
    await batch.commit();
    // Existing generated receipts and shared source assets remain intact.
    // The durable school_settings outbox carries the deletion to other PCs.
  }

  /// Keep the visible/selected/printed catalog identical and school-scoped.
  static List<Map<String,dynamic>> availableSchoolTemplates(
    Map<String,dynamic> settings,String kind,String schoolId,
  ) {
    if(!RegExp(r'^vs-[a-f0-9]{32}$').hasMatch(schoolId))return const [];
    return importedTemplates(settings,kind).where((item)=>
      item['approved']==true &&
      item['schoolId']==schoolId &&
      item['kind']==kind &&
      (item['templateId']??item['sourceHash']) is String &&
      (!isArchived(settings,kind,versionId(item)) || settings[kind]=='imported:${versionId(item)}')
    ).toList(growable:false);
  }

  static Map<String,dynamic>? importedAsset(
    Map<String,dynamic> settings,String kind,{String? templateId}
  ) {
    final versions=importedTemplates(settings,kind);
    if(versions.isEmpty)return null;
    if(templateId!=null){
      for(final item in versions){
        if(item['templateId']==templateId ||
          (item['templateId']==null && item['sourceHash']==templateId)){
          return item;
        }
      }
      return null;
    }
    final selected=settings[kind]?.toString()??'';
    if(selected.startsWith('imported:')){
      return importedAsset(settings,kind,templateId:selected.substring(9));
    }
    return versions.first;
  }

  /// Pure, non-destructive manifest merge used by the real publisher and
  /// by 1/2/5-device regression tests. An existing version is immutable.
  /// Reaching the bounded catalog limit refuses a new upload: it never
  /// silently evicts the active template or the rollback target.
  static Map<String,dynamic> appendedVersionHistory(
    dynamic rawVersions,String templateId,Map<String,dynamic> manifest,
    {Set<String> inactiveIds=const {}}
  ){
    final versions=<String,dynamic>{};
    if(rawVersions is Map){
      if(rawVersions['version']==1 && rawVersions['sourceHash'] is String){
        final old=Map<String,dynamic>.from(rawVersions);
        final id=old['templateId']?.toString()??
          old['sourceHash'].toString();
        versions[id]=old;
      }else{
        for(final entry in rawVersions.entries){
          if(entry.value is Map){
            versions[entry.key.toString()]=
              Map<String,dynamic>.from(entry.value as Map);
          }
        }
      }
    }
    final prior=versions[templateId];
    if(prior is Map && (prior['sourceHash']!=manifest['sourceHash'] ||
      prior['contentHash']!=manifest['contentHash'] ||
      prior['schoolId']!=manifest['schoolId'] ||
      prior['kind']!=manifest['kind'])){
      throw StateError('Template version identity collision; existing'
        ' Drive version must not be overwritten.');
    }
    versions[templateId]=manifest;
    if(versions.length>maxRetainedVersions){
      throw StateError('Retained template history is full. No rollback versions were removed.');
    }
    if(versions.keys.where((id)=>!inactiveIds.contains(id)).length>maxStoredVersions){
      throw StateError('Active template list is full. Archive an inactive version before uploading another.');
    }
    return versions;
  }

  /// A matching PNG hash is not sufficient to borrow another school's
  /// Drive asset. Reuse is permitted only within the verified tenant/kind
  /// and when the recorded file URL resolves to its declared Drive file.
  static bool canReuseVerifiedAsset(Map<String,dynamic> asset,{
    required String schoolId,required String kind,
    required String contentHash,
  }){
    final url=asset['fileUrl']?.toString()??'';
    final id=asset['fileId']?.toString()??'';
    return asset['schoolId']==schoolId && asset['kind']==kind &&
      asset['approved']==true && asset['contentHash']==contentHash &&
      id.isNotEmpty && schoolDriveFileId(url)==id;
  }

  /// A completed upload must not report success if the last save dropped
  /// an already observed school version. This detects a concurrent writer
  /// whose manifest overtook our read-modify-write; it is not a cloud CAS.
  static bool containsExpectedVersions(
    Map<String,dynamic> settings,String kind,Iterable<String> expected,
  ){
    return expected.every((id)=>importedAsset(
      settings,kind,templateId:id)!=null || settings[deletionKey(kind,id)]==true);
  }

  static final _publishing=<String,Future<Map<String,dynamic>>>{};

  static Future<Map<String,dynamic>> publishApprovedLocalDraft(SchoolTemplateDraft draft) async {
    final db=FirebaseFirestore.instance,origin=db.activeProfileId;
    bool current()=>db.activeProfileId==origin &&
      db.activeProfileIdentity['schoolSyncId']==draft.schoolId;
    if(!current() || !await SchoolTemplateImportEngine.hasPendingPublication(draft))
      throw StateError('Approved local publication marker unavailable.');
    if(!current())throw StateError('School changed before retry.');
    final key=draft.schoolId+':'+SchoolTemplateImportEngine.localDraftIdentity(draft);
    final existing=_publishing[key];
    if(existing!=null)return existing;
    final future=() async {
      final result=await publish(draft);
      if(!current())throw StateError('School changed after publication.');
      await SchoolTemplateImportEngine.clearPendingPublication(draft);
      return result;
    }();
    _publishing[key]=future;
    try{return await future;}
    finally{if(identical(_publishing[key],future))_publishing.remove(key);}
  }

  /// Resume a bounded number of explicitly approved pending drafts when the
  /// school opens Templates. Only managed storage has stable upload keys.
  /// Do not repeatedly poll, retry unapproved drafts, or bypass Drive readback.
  static Future<int> resumeApprovedPublications() async {
    final db=FirebaseFirestore.instance,origin=db.activeProfileId;
    final school=db.activeProfileIdentity['schoolSyncId']?.toString()??'';
    bool current()=>db.activeProfileId==origin&&db.activeProfileIdentity['schoolSyncId']==school;
    if(school.isEmpty)return 0;
    final access=await WindowsTemplateFeatureAccess.read(force:true);
    if(!access.canUpload)return 0;
    final connection=await CentralSchoolCloud.saved();
    if(!current()||connection['managed']!=true||connection['schoolId']!=school)return 0;
    var attempts=0,completed=0;
    for(final kind in SchoolTemplateKind.values){
      if(!current()||attempts>=3)break;
      final drafts=await SchoolTemplateImportEngine.loadLocalDrafts(kind:kind,schoolId:school,
        pendingPublicationOnly:true);
      for(final draft in drafts){
        if(!current()||attempts>=3)break;
        attempts++;
        try{await publishApprovedLocalDraft(draft);completed++;}
        catch(_){ /* Keep marker and exact bytes for the next explicit or page-open retry. */ }
      }
    }
    return completed;
  }

  static Future<Map<String,dynamic>> publish(SchoolTemplateDraft draft) async {
    final db=FirebaseFirestore.instance;
    final origin=db.activeProfileId;
    final school=SchoolTemplateImportEngine.verifySchool(draft.schoolId);
    void ensureSchool(){
      if(db.activeProfileId!=origin ||
        db.activeProfileIdentity['schoolSyncId']!=school){
        throw StateError('School changed during template publication.');
      }
    }
    ensureSchool();
    await WindowsTemplateFeatureAccess.requireUpload();
    ensureSchool();
    SchoolTemplateImportEngine.validateDraft(draft);
    final packed=SchoolTemplateImportEngine.packedArtwork(draft);
    final dims=SchoolTemplateImportEngine.packedDimensions(draft);
    final multi=draft.additionalPages.isNotEmpty;
    if(packed.length>20*1024*1024){
      throw StateError('Template image is too large for verified Drive upload.');
    }
    // Use the existing Compression Engine in an isolate. Template artwork
    // is lossless-only: no raster text, QR, signature, or print pixels change.
    final artwork=await compute(DocumentProcessingEngine.templateArtworkUpload,
      {'bytes':packed});
    ensureSchool();
    final uploadPng=artwork['optimized'] as Uint8List;
    final contentHash=sha256.convert(uploadPng).toString();
    final templateId=_idFor(draft,contentHash);
    final settings=await _settings();
    ensureSchool();
    if(settings[deletionKey(draft.kind.name,templateId)]==true) {
      throw StateError('This uploaded template was deleted by the school.');
    }
    final existing=importedAsset(settings,draft.kind.name,templateId:templateId);
    if(existing!=null && canReuseVerifiedAsset(existing,
      schoolId:school,kind:draft.kind.name,contentHash:contentHash)){
      final bytes=await schoolImageBytes(existing['fileUrl'].toString());
      ensureSchool();
      if(bytes!=null && sha256.convert(bytes).toString()==contentHash){
        return existing;
      }
    }

    Map<String,dynamic>? reusable;
    for(final item in importedTemplates(settings,draft.kind.name)){
      if(item['sourceHash']==draft.sourceHash && canReuseVerifiedAsset(item,
        schoolId:school,kind:draft.kind.name,contentHash:contentHash)){
        final bytes=await schoolImageBytes(item['fileUrl'].toString());
        ensureSchool();
        if(bytes!=null && sha256.convert(bytes).toString()==contentHash){
          reusable=item;
          break;
        }
      }
    }

    String fileId;
    String fileUrl;
    if(reusable!=null){
      fileId=reusable['fileId'].toString();
      fileUrl=reusable['fileUrl'].toString();
    }else{
      final connection=await CentralSchoolCloud.saved();
      ensureSchool();
      if(connection['schoolId']!=school ||
        (connection['endpoint']?.toString()??'').isEmpty){
        throw StateError('Connect this school to its own Drive before publishing a template.');
      }
      final uploadKey=sha256.convert(utf8.encode(
        '$school:document-template:${draft.kind.name}:$contentHash')).toString();
      final cloud=CentralSchoolCloud(
        endpoint:connection['endpoint'],expectedSchoolId:school);
      late final Map<String,dynamic> uploaded;
      try{
        uploaded=await cloud.upload(
          'school_template_${draft.kind.name}_$contentHash.png',
          'image/png',
          'data:image/png;base64,${base64Encode(uploadPng)}',
          uploadKey:uploadKey,
        );
      }finally{cloud.close();}
      ensureSchool();
      fileId=uploaded['fileId']?.toString()??'';
      fileUrl=uploaded['fileUrl']?.toString()??'';
      if(!RegExp(r'^[A-Za-z0-9_-]{1,200}$').hasMatch(fileId) ||
        schoolDriveFileId(fileUrl)!=fileId){
        throw StateError('Drive upload returned an invalid file identity.');
      }
      final readback=await schoolImageBytes(fileUrl);
      ensureSchool();
      if(readback==null || sha256.convert(readback).toString()!=contentHash){
        throw StateError('Drive template read-back hash failed. Existing template remains selected.');
      }
    }

    final manifest=<String,dynamic>{
      'version':multi?2:1,'approved':true,'schoolId':school,
      'kind':draft.kind.name,'filename':draft.filename,
      'sourceHash':draft.sourceHash,'contentHash':contentHash,
      'templateId':templateId,'fileId':fileId,'fileUrl':fileUrl,
      'width':dims.width,'height':dims.height,
      if(multi)'pages':SchoolTemplateImportEngine.pageMetadata(draft),
      'fields':draft.fields.map((f)=>f.toJson()).toList(),
      if(draft.visualSlots.isNotEmpty)
        'visualSlots':draft.visualSlots.map((s)=>s.toJson()).toList(),
      'engine':_engineVersion,
    };
    ensureSchool();
    // A Drive upload may take seconds while another window/PC edits the
    // catalog. Re-read immediately before the write and use the EXISTING
    // serialized local-store read-dependency guard, not an unguarded set().
    // Only a true concurrent local change triggers a bounded retry.
    // Cross-device atomicity still needs verified cloud CAS acceptance.
    await WindowsTemplateFeatureAccess.requireUpload();
    ensureSchool();
    final settingsRef=db.collection('school_settings').doc('document_templates');
    Map<String,dynamic> latestSettings={};
    Map<String,dynamic> versions={};
    var written=false;
    for(var attempt=0;attempt<3;attempt++){
      final snapshot=await settingsRef.get();
      ensureSchool();
      latestSettings=snapshot.data()??<String,dynamic>{};
      if(latestSettings[deletionKey(draft.kind.name,templateId)]==true)
        throw StateError('Template deleted during publication.');
      final allAssets=latestSettings['templateAssets'] is Map
        ?Map<String,dynamic>.from(latestSettings['templateAssets'] as Map)
        :<String,dynamic>{};
      final kind=draft.kind.name;
      final old=allAssets[kind];
      final ids=old is Map
        ? (old['version']==1 ? [(old['templateId']??old['sourceHash']).toString()]
          : old.keys.map((key)=>key.toString()).toList())
        : <String>[];
      final inactiveIds=ids.where((id)=>latestSettings[deletionKey(kind,id)]==true ||
        (isArchived(latestSettings,kind,id) && latestSettings[kind]!='imported:$id')).toSet();
      versions=appendedVersionHistory(old,templateId,manifest,inactiveIds:inactiveIds);
      allAssets[draft.kind.name]=versions;
      // Keep synced metadata bounded independently of the retained Drive bytes.
      if(utf8.encode(jsonEncode(allAssets)).length>512*1024)
        throw StateError('Template catalog exceeds safe metadata size. Existing versions retained.');
      final latest=latestSettings['templateAssetLatest'] is Map
        ?Map<String,dynamic>.from(latestSettings['templateAssetLatest'] as Map)
        :<String,dynamic>{};
      latest[draft.kind.name]=templateId;
      final batch=db.batch();
      batch.requireUnchanged(settingsRef,snapshot.data());
      batch.set(settingsRef,{
        'templateAssets':allAssets,'templateAssetLatest':latest,
        'updatedAt':FieldValue.serverTimestamp(),
      },const SetOptions(merge:true));
      try{
        ensureSchool();
        await batch.commit();
        written=true;
        break;
      }on StateError catch(error){
        ensureSchool();
        if(!error.toString().contains('Record changed before commit.')){
          rethrow;
        }
        if(attempt==2){
          throw StateError('School template settings changed repeatedly. '
            'No version was intentionally removed; retry after sync settles.');
        }
      }
    }
    if(!written)throw StateError('Template manifest was not committed.');
    ensureSchool();
    final savedSettings=await _settings();
    ensureSchool();
    final verified=importedAsset(savedSettings,draft.kind.name,templateId:templateId);
    if(verified==null || verified['contentHash']!=contentHash ||
      verified['fileId']!=fileId || verified['schoolId']!=school){
      throw StateError('School template manifest read-back failed.');
    }
    if(!containsExpectedVersions(
      savedSettings,draft.kind.name,versions.keys)){
      throw StateError('Concurrent template update detected;'
        ' published version history is incomplete. Recheck before selection.');
    }
    // Selecting an imported version remains an explicit separate action.
    if(savedSettings[draft.kind.name]!=latestSettings[draft.kind.name]){
      throw StateError('Selected school template changed during upload.');
    }
    // Reuse existing tenant-scoped verified image cache.
    try { await WindowsSchoolImageCache.store(school,fileId,
      WindowsSchoolImageCache.dataUrl(uploadPng),profileId:origin); } catch (_) { /* Durable local draft still exists. */ }
    ensureSchool();
    return verified;
  }

  static void verifyRecordSchool(Map<String,dynamic> record,String schoolId){
    SchoolTemplateImportEngine.verifySchool(schoolId);
    final recordSchool=record['schoolId'];
    if(recordSchool!=null && recordSchool!=schoolId){
      throw StateError('A document record from another school cannot be printed.');
    }
  }

  /// Only fetch the image roles actually printed by this template.
  /// The existing private school image loader handles authenticated Drive
  /// access; never copy OCR sample images into another student's document.
  static Future<Map<String,Uint8List>> _visualAssets(
    SchoolTemplateDraft draft,Map<String,dynamic> record,
    void Function() ensureSchool,
  ) async {
    final result=<String,Uint8List>{};
    for(final slot in draft.pageDrafts.expand((p)=>p.visualSlots)){
      if(slot.role=='qrCode'||result.containsKey(slot.role))continue;
      final values=switch(slot.role){
        'studentPhoto'=>[record['photoUrl'],record['photoBase64']],
        'schoolLogo'=>[record['schoolLogoUrl'],record['logoUrl'],
          record['logoBase64']],
        'signature'=>[record['principalSignatureUrl'],
          record['principalSignatureBase64']],
        'seal'=>[record['sealUrl'],record['sealBase64']],
        _=>const <dynamic>[],
      };
      Uint8List? bytes;
      for(final candidate in values){
        final source=candidate?.toString().trim()??'';
        if(source.isEmpty)continue;
        try{
          if(source.startsWith('data:image/')){
            if(source.length>6*1024*1024)continue;
            bytes=Uint8List.fromList(UriData.parse(source).contentAsBytes());
          }else if(source.startsWith('https://')){
            bytes=await schoolImageBytes(source);
          }else if(!source.contains('://') && source.length<6*1024*1024 &&
              RegExp(r'^[A-Za-z0-9+/=\\s]+$').hasMatch(source)){
            bytes=Uint8List.fromList(base64Decode(source));
          }
        }catch(_){
          bytes=null;
        }
        ensureSchool();
        if(bytes!=null)break;
      }
      if(bytes!=null)result[slot.role]=bytes;
    }
    return result;
  }

  /// Preview the current school's live image assets before publishing any
  /// manifest. A broken photo/signature URL must never create a usable design.
  static Future<Map<String,Uint8List>> previewVisualAssets(
    SchoolTemplateDraft draft,Map<String,dynamic> record,
  ) async {
    final db=FirebaseFirestore.instance;
    final origin=db.activeProfileId;
    final school=db.activeProfileIdentity['schoolSyncId']?.toString()??'';
    if(school!=draft.schoolId)throw StateError('School changed before image preview.');
    verifyRecordSchool(record,school);
    void ensureSchool(){
      if(db.activeProfileId!=origin ||
        db.activeProfileIdentity['schoolSyncId']!=school){
        throw StateError('School changed during image preview.');
      }
    }
    final assets=await _visualAssets(draft,record,ensureSchool);
    ensureSchool();
    SchoolTemplateImportEngine.validateVisualAssets(draft,record,assets);
    return assets;
  }

  static Future<Uint8List> render(
    String kind,Map<String,dynamic> manifest,Map<String,dynamic> record,
  ) async {
    final parsed=SchoolTemplateKind.values.where((v)=>v.name==kind).toList();
    if(parsed.length!=1)throw StateError('Unsupported imported template type.');
    final db=FirebaseFirestore.instance;
    final school=db.activeProfileIdentity['schoolSyncId']?.toString()??'';
    SchoolTemplateImportEngine.verifySchool(school);
    verifyRecordSchool(record,school);
    if(manifest['schoolId']!=school || manifest['kind']!=kind){
      throw StateError('Imported template belongs to another school.');
    }
    final url=manifest['fileUrl']?.toString()??'';
    if(schoolDriveFileId(url)!=(manifest['fileId']?.toString()??'')){
      throw StateError('Imported template Drive identity is invalid.');
    }
    final origin=db.activeProfileId;
    final fileId=manifest['fileId']?.toString()??'';
    final hash=manifest['contentHash']?.toString()??'';
    await WindowsTemplateFeatureAccess.requireUse();
    if(db.activeProfileId!=origin||db.activeProfileIdentity['schoolSyncId']!=school)
      throw StateError('School changed during template permission check.');
    // Prefer the existing tenant-scoped verified local cache. First use
    // still requires Drive; a stale or damaged cache is never trusted.
    var bytes=await WindowsSchoolImageCache.read(school,fileId);
    if(bytes==null || sha256.convert(bytes).toString()!=hash) {
      bytes=await schoolImageBytes(url,preferCached:false);
    }
    if(bytes==null || sha256.convert(bytes).toString()!=hash)
      throw StateError('School template is unavailable or failed integrity verification. Reconnect and retry.');
    if(db.activeProfileId!=origin ||
      db.activeProfileIdentity['schoolSyncId']!=school){
      throw StateError('School changed during template download.');
    }
    final draft=SchoolTemplateImportEngine.fromPublishedManifest(
      kind:parsed.single,schoolId:school,manifest:manifest,png:bytes);
    // Cache only hash/manifest-verified artwork; this local cache never syncs.
    try { await WindowsSchoolImageCache.store(school,fileId,
      WindowsSchoolImageCache.dataUrl(bytes),profileId:origin); } catch (_) { /* Cache is optional. */ }
    void ensureSchool(){
      if(db.activeProfileId!=origin ||
        db.activeProfileIdentity['schoolSyncId']!=school){
        throw StateError('School changed during template image retrieval.');
      }
    }
    final imageAssets=await _visualAssets(draft,record,ensureSchool);
    ensureSchool();
    final output=await SchoolTemplateImportEngine.previewPdf(
      draft,record,visualAssets:imageAssets);
    if(db.activeProfileId!=origin ||
      db.activeProfileIdentity['schoolSyncId']!=school){
      throw StateError('School changed while rendering the imported template.');
    }
    return output;
  }
}
