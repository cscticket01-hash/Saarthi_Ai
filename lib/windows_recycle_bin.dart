import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'windows_local_firestore.dart' show FirebaseFirestore, SetOptions;
import 'windows_connect/managed_school_session.dart';
import 'windows_sync_engine.dart';

typedef RecycleCall = Future<Map<String, dynamic>> Function(String school, Map<String, dynamic> body);

/// Server restore controls and read-only school-scoped retained local evidence.
class WindowsRecycleBin extends StatefulWidget {
  const WindowsRecycleBin({super.key, this.call, this.readLocal, this.readRestoreRequests});
  final RecycleCall? call;
  final Future<List<Map<String,dynamic>>> Function()? readLocal;
  final Future<List<Map<String,dynamic>>> Function()? readRestoreRequests;
  @override
  State<WindowsRecycleBin> createState() => _WindowsRecycleBinState();
}

class _WindowsRecycleBinState extends State<WindowsRecycleBin> {
  final db = FirebaseFirestore.instance;
  late final origin = db.activeProfileId;
  late final school = db.activeProfileIdentity['schoolSyncId']?.toString() ?? '';
  final clock = Stopwatch();
  Timer? timer;
  String collection = 'students_directory', message = '';
  bool busy = false, verified = false, partial = false;
  int serverNow = 0;
  String? nextAfter;
  List<Map<String, dynamic>> entries = [];
  List<Map<String, dynamic>> localEntries = [];
  bool localVerified = false;
  static const categories = ['students_directory','teachers_directory','documents','fee_payments','fee_ledger','teacher_salary','school_expenses','attendance_records','school_notices','school_calendar','exams','exam_center_results','exam_results'];
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(minutes: 1), (_) {if(mounted)setState((){});});
    unawaited(_load());
  }
  @override
  void dispose() {timer?.cancel(); super.dispose();}
  void checkOrigin() {
    if(school.isEmpty || db.activeProfileId != origin) throw StateError('School context changed');
  }
  Future<Map<String,dynamic>> call(Map<String,dynamic> body) async {
    checkOrigin();
    final result = await (widget.call != null ? widget.call!(school,body) : ManagedSchoolSession.callForSchool(school,'managed/recycle',body)).timeout(const Duration(seconds:95));
    checkOrigin();
    if(result['success'] != true || result['schoolId'] != school) throw StateError('Unverified school response');
    return result;
  }
  Future<void> _load({bool more = false}) async {
    if(busy)return;
    setState(() {busy=true; verified=false; localVerified=false;localEntries=[];message='';});
    // Local evidence remains available even when the cloud inventory is offline.
    try {
      checkOrigin();
      final snapshots = await (widget.readLocal != null ? widget.readLocal!() :
          db.collection('_windows_local_deletions').get().then((result)=>result.docs.map((row)=>row.data()).toList()))
          .timeout(const Duration(seconds:30));
      checkOrigin();
      final rows = snapshots.where((row)=>
          row['schoolId']==school && row['collection']==collection).toList();
      if(rows.any((row)=>row['version']!=1 || row['operationId'] is! String ||
          row['documentId'] is! String || row['snapshot'] is! Map || row['deletedAt'] is! int))
        throw StateError('Local deletion evidence requires review');
      final requests = await (widget.readRestoreRequests != null ? widget.readRestoreRequests!() :
          db.collection('_windows_recycle_requests').get().then((result)=>result.docs.map((row)=>row.data()).toList()))
          .timeout(const Duration(seconds:30));
      checkOrigin();
      for(final row in rows) {
        final matches=requests.where((r)=>r['schoolId']==school && r['deletionOperationId']==row['operationId']);
        if(matches.isNotEmpty)row['restoreState']=matches.first['state'];
      }
      if(mounted)setState(() {localEntries=rows;localVerified=true;});
    } catch (_) {
      if(mounted)setState(() {localEntries=[];localVerified=false;});
    }
    try {
      final result = await call({'operation':'list','collection':collection,'after':more ? nextAfter ?? '' : ''});
      if(result['recycleVersion'] != 1 || result['serverNow'] is! int || result['entries'] is! List || result['partial'] is! bool)
        throw StateError('Unsupported recycle inventory');
      final rows = (result['entries'] as List).map((r)=>Map<String,dynamic>.from(r as Map)).toList();
      if(rows.length>25 || rows.any((r)=>r['collection']!=collection || r['id'] is! String || r['fileId'] is! String || r['deletedRevision'] is! String || !{'recoverable','expired','needsReview'}.contains(r['status']) ||
          (r['status']!='needsReview' && (r['recoverUntil'] is! int || r['deletedAt'] is! int)))) throw StateError('Invalid recycle inventory');
      if(result['partial']==true && (result['nextAfter'] is! String || (result['nextAfter'] as String).isEmpty)) throw StateError('Incomplete recycle cursor');
      if(!mounted)return;
      setState(() {
        entries = more ? [...entries,...rows] : rows;
        serverNow=result['serverNow'];clock.reset();clock.start();
        partial=result['partial'];nextAfter=result['nextAfter'] as String?;verified=true;
      });
    } catch (_) {
      if(mounted)setState(() => message='Recycle inventory unavailable or unverified. Existing records are retained. The school must have the verified recycle capability enabled.');
    } finally {if(mounted)setState(()=>busy=false);}
  }
  int remaining(Map<String,dynamic> row) => row['recoverUntil'] is int ? (row['recoverUntil'] as int) - serverNow - clock.elapsedMilliseconds : 0;
  Future<void> restore(Map<String,dynamic> row) async {
    final approved = await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
      title:const Text('Administrator restore approval'),
      content:const Text('Restore this exact verified deletion snapshot? Financial and document records require administrator review. Newer cloud versions and pending local edits must be retained. No permanent purge is performed.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('Approve restore'))]));
    if(approved!=true || !mounted || busy)return;
    setState(() {busy=true; message='';});
    try {
      checkOrigin();
      for(final queue in ['_windows_firebase_outbox','_windows_document_outbox']) {
        final pending = await db.collection(queue).get();
        checkOrigin();
        if(pending.docs.any((d)=>d.data()['documentId']==row['id'] && (queue=='_windows_document_outbox'||d.data()['collection']==row['collection']))) throw StateError('Pending local version requires review');
      }
      final operationId=sha256.convert(utf8.encode('$school/${row['fileId']}/${row['deletedRevision']}/restore')).toString();
      final intent=db.collection('_windows_recycle_requests').doc(operationId);
      final body={'operation':'restore','fileId':row['fileId'],'operationId':operationId,'expectedRecordRevision':row['deletedRevision']};
      await intent.set({'schoolId':school,'collection':row['collection'],'documentId':row['id'],'body':body,'state':'pending'},SetOptions(merge:true));
      final result=await call(body);
      if(result['restored']!=true || result['syncProtocol']!=2 || result['recordRevision'] is! String || (result['recordRevision'] as String).isEmpty || result['recordRevision']==row['deletedRevision']) throw StateError('Durable restore ACK required');
      await intent.set({'state':'verified','recordRevision':result['recordRevision'],'verifiedAt':DateTime.now().millisecondsSinceEpoch},SetOptions(merge:true));
      if(mounted)setState(() {row['status']='restored'; message='Cloud restore verified. Refresh Sync to reconcile the local view.';});
      unawaited(WindowsSyncEngine.instance.requestSync());
      unawaited(_load());
    } catch (_) {
      if(mounted)setState(()=>message='Restore not verified. Snapshot and any pending intent are retained; review conflicts or retry the same item.');
    } finally {if(mounted)setState(()=>busy=false);}
  }
  Future<void> restoreLocal(Map<String,dynamic> row) async {
    final approved = await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
      title:const Text('Offline administrator restore approval'),
      content:const Text('Retain the original deletion and request this exact snapshot restore? The deletion must receive its real cloud ACK before protected revision-checked restore. Financial and document records remain hidden until cloud approval. Other records show a locally verified pending view; editing waits for coordination.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(context,true),child:const Text('Approve restore'))]));
    if(approved!=true || !mounted || busy)return;
    setState(() {busy=true;message='';});
    try {
      checkOrigin();
      await db.requestLocalRestore(row['operationId'].toString(),approved:true).timeout(const Duration(seconds:30));
      checkOrigin();
      if(mounted)setState(()=>message='Local restore request durably retained. Original deletion remains queued until verified ACK; cloud restore is pending.');
      unawaited(WindowsSyncEngine.instance.requestSync());
    } catch(_) {
      if(mounted)setState(()=>message='Restore requires review, current school administrator authorization, or an existing request retry. Deletion, snapshots and pending records are retained.');
    } finally {if(mounted)setState(()=>busy=false);}
  }
  String stamp(dynamic value)=>value is int ? DateTime.fromMillisecondsSinceEpoch(value).toLocal().toString() : 'Unknown';
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Protected Recycle Bin')),
    body:ListView(padding:const EdgeInsets.all(24),children:[
      const Text('Deleted records stay recoverable for 30 days. Select a category below to view or restore deleted items.'),
      const SizedBox(height: 8),
      DropdownButton<String>(value:collection,items:[for(final c in categories)DropdownMenuItem(value:c,child:Text(c))],onChanged:busy?null:(value){if(value!=null){setState(() {collection=value;entries=[];});unawaited(_load());}}),
      Wrap(spacing:12,children:[OutlinedButton(onPressed:busy?null:()=>_load(),child:const Text('Refresh Recycle Bin')),if(partial)OutlinedButton(onPressed:busy?null:()=>_load(more:true),child:const Text('Load more'))]),
      if(busy)const LinearProgressIndicator(),if(message.isNotEmpty)Padding(padding:const EdgeInsets.symmetric(vertical:8),child:SelectableText(message)),
      const SizedBox(height: 12),
      const Text('Offline Deletion Snapshots',style:TextStyle(fontFamily: 'Segoe UI', fontSize:18,fontWeight:FontWeight.w600)),
      Text(localVerified && db.activeProfileId==origin ? '${localEntries.length} local snapshot(s) in $collection.' : 'Local snapshot inventory unverified.'),
      if(db.activeProfileId==origin)for(final row in localEntries) ...[
        Builder(builder: (_) {
          final snap = row['snapshot'] as Map;
          final title = snap['name'] ?? snap['studentName'] ?? snap['teacherName'] ?? snap['title'] ?? snap['receiptNo'] ?? row['documentId'];
          final restoreState = row['restoreState']?.toString();
          final alreadyRequested = restoreState == 'verified' || restoreState == 'pending';
          return Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('$title',style:const TextStyle(fontWeight:FontWeight.bold)),
            const SizedBox(height: 4),
            Text('Category: ${row['collection']} • Deleted: ${stamp(row['deletedAt'])}\nRecovery deadline: ${stamp(row['recoverUntil'])}\nStatus: ${restoreState ?? 'Not requested'}'),
            const SizedBox(height: 8),
            FilledButton.tonal(
              onPressed: busy || !localVerified || alreadyRequested ? null : () => restoreLocal(row),
              child: Text(restoreState == 'verified' ? 'Restored' : restoreState == 'pending' ? 'Restore queued' : 'Restore offline'),
            ),
          ])));
        }),
      ],
      const Divider(height: 28),
      Text(verified ? 'Cloud Recycle Bin (${entries.length} items${partial ? ', more available' : ''})' : 'Cloud Recycle Bin unverified.'),
      if(verified && entries.isEmpty)const Padding(padding:EdgeInsets.only(top:8),child:Text('No deleted items in this category.')),
      for(final row in entries)Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text('${row['name'] ?? row['id']} • ${row['collection']}',style:const TextStyle(fontWeight:FontWeight.bold)),
        const SizedBox(height: 4),
        Text('Deleted: ${stamp(row['deletedAt'])} • By: ${row['deletedBy'] ?? 'Unknown'}\nRecovery deadline: ${stamp(row['recoverUntil'])}\nEligibility: ${row['status']} • ${remaining(row)>0 ? '${(remaining(row)/60000).ceil()} min remaining' : 'Expired'}'),
        const SizedBox(height: 8),
        FilledButton.tonal(
          onPressed: busy || !verified || row['status'] != 'recoverable' || remaining(row) <= 0 ? null : () => restore(row),
          child: const Text('Restore'),
        ),
      ]))),
    ]));
}
