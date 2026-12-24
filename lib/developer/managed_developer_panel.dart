import 'managed_school_live_view.dart';
import 'developer_global_id_library.dart';
import '../shared/template_loading_skeleton.dart';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../platform/managed_developer_service.dart';
import '../platform/monitor_summary.dart';
class ManagedDeveloperPanel extends StatefulWidget {
 const ManagedDeveloperPanel({super.key,required this.schools,required this.refresh,required this.legacyDelete});
 final List<Map<String,dynamic>> schools;final Future<void> Function() refresh;final Future<void> Function(Map<String,dynamic>) legacyDelete;
 @override State<ManagedDeveloperPanel> createState()=>_ManagedDeveloperPanelState();
}
class _ManagedDeveloperPanelState extends State<ManagedDeveloperPanel>{
 static final _sharedOverviews=<String,({DateTime at,Map<String,dynamic> data})>{};
 static final _inflightOverviews=<String,Future<Map<String,dynamic>>>{};
 bool busy=false;String search='',filter='all';String? message;
 final _overviews=<String,Map<String,dynamic>>{};
 final _measuring=<String>{};
 bool _measuringAll=false;
 @override
 void initState(){
  super.initState();
  for(final entry in _sharedOverviews.entries){
   if(DateTime.now().difference(entry.value.at)<const Duration(seconds:60)){
    _overviews[entry.key]=entry.value.data;
   }
  }
  WidgetsBinding.instance.addPostFrameCallback((_) {
   if(mounted) refreshVisible();
  });
 }
 @override
 void didUpdateWidget(covariant ManagedDeveloperPanel old){
  super.didUpdateWidget(old);
  if(widget.schools.map((s)=>s['id']).join('|')!=
     old.schools.map((s)=>s['id']).join('|')){
   WidgetsBinding.instance.addPostFrameCallback((_){if(mounted) refreshVisible();});
  }
 }
 Future<void> featureControl({required Map<String,dynamic> school}) async {
  if(busy)return;
  setState(()=>busy=true);
  const route='features',key='enabled';
  final scope=<String,dynamic>{'schoolId':school['id']};
  try{
   final current=await ManagedDeveloperService.call('$route/get',scope);
   if(!mounted)return;
   if(current[key] is! bool||current['revision'] is! int||
      current['schoolId']!=school['id'])throw StateError('Unverified feature status.');
   var desired=current[key]==true;
   final saved=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(
    builder:(ctx,update)=>AlertDialog(
     title:const Text('School Features'),
     content:SizedBox(width:460,child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('School: ${school['name']??school['id']}'),
      SwitchListTile(contentPadding:EdgeInsets.zero,value:desired,
       title:const Text('Custom TemplateForge'),
       subtitle:const Text('Paid Word / Excel custom templates'),
       onChanged:(value)=>update(()=>desired=value)),
      const Text('Fee Receipt, Report Card and Staff Payslip. Disabling retains saved templates and historical receipts.'),
      const SizedBox(height:8),
      Text(desired?'Status: Enabled':'Status: Disabled'),
     ])),
     actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
      FilledButton(onPressed:desired==(current[key]==true)?null:()=>Navigator.pop(ctx,true),child:const Text('Save'))],
    )));
   if(saved!=true||!mounted)return;
   final result=await ManagedDeveloperService.call('$route/set',{...scope,key:desired,'expectedRevision':current['revision']});
   if(result[key]!=desired||result['schoolId']!=school['id'])throw StateError('Feature change not verified.');
   if(mounted)setState(()=>message=desired?'Custom TemplateForge enabled for this school.':'Custom TemplateForge disabled for this school.');
  }catch(error){if(mounted)setState(()=>message='Feature control failed. Refresh and retry: $error');}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> measure(Map<String,dynamic> school,{bool force=false})async{
  final id=school['id']?.toString()??'';
  if(id.isEmpty||school['managed']!=true||_measuring.contains(id))return;
  final cached=_sharedOverviews[id];
  if(!force&&cached!=null&&DateTime.now().difference(cached.at)<const Duration(seconds:60)){
   if(mounted)setState(()=>_overviews[id]=cached.data);
   return;
  }
  _measuring.add(id);
  try {
   final pending=_inflightOverviews[id]??=(ManagedDeveloperService.call('overview',{'schoolId':id,if(force)'force':true})
      .timeout(const Duration(seconds:95)));
   final r=await pending;
   if(r['success']!=true||r['schoolId']!=id)throw StateError('School summary identity mismatch');
   _sharedOverviews[id]=(at:DateTime.now(),data:r);
   if(mounted)setState(()=>_overviews[id]=r);
  }catch(_){
   if(mounted)setState(()=>_overviews[id]={
    ...?_overviews[id], 'summaryError':'School totals are not verified',
   });
  }finally{_inflightOverviews.remove(id);_measuring.remove(id);if(mounted)setState((){});}
 }
 Future<void> refreshVisible({bool force=false})async{
  if(_measuringAll)return;
  _measuringAll=true;
  try{
   final rows=widget.schools.where((s)=>s['deletedAt']==null&&s['managed']==true).toList();
   // Bounded provider reads: sequential, maximum ten per pass. This must not
   // launch hundreds of Apps Script requests for a large multi-school tenant.
   for(final row in rows.take(10)){
    if(!mounted)break;
    final id=row['id']?.toString()??'';
    final cached=_sharedOverviews[id];
    final fresh=!force&&cached!=null&&DateTime.now().difference(cached.at)<const Duration(seconds:60);
    if(fresh){_overviews[id]=cached.data;continue;}
    if(force||!_overviews.containsKey(id))await measure(row,force:force);
   }
  }finally{_measuringAll=false;}
 }
 Future<void> changeSchoolPassword(Map<String,dynamic> school) async {
  final password=TextEditingController(),confirm=TextEditingController();
  var submitting=false,hidden=true;String? problem;
  final route=DialogRoute<void>(context:context,barrierDismissible:false,builder:(dialog)=>StatefulBuilder(builder:(dialog,update)=>PopScope(canPop:!submitting,child:AlertDialog(
   title:const Text('Change school login password'),
   content:SizedBox(width:440,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('${school['name']??school['id']}',style:Theme.of(dialog).textTheme.titleMedium),
    Text('${school['loginEmail']??''}'),const SizedBox(height:12),
    const Text('The same school account, students, fees, Drive files and settings are retained. This changes the school login password, not its local App Lock. Existing online sessions must sign in again.'),
    const SizedBox(height:16),
    TextField(key:const ValueKey('school-new-password'),controller:password,enabled:!submitting,obscureText:hidden,enableSuggestions:false,autocorrect:false,decoration:InputDecoration(labelText:'New password (12–128 characters)',suffixIcon:IconButton(tooltip:hidden?'Show password':'Hide password',onPressed:submitting?null:()=>update(()=>hidden=!hidden),icon:Icon(hidden?Icons.visibility:Icons.visibility_off)))),
    const SizedBox(height:12),TextField(key:const ValueKey('school-confirm-password'),controller:confirm,enabled:!submitting,obscureText:hidden,enableSuggestions:false,autocorrect:false,decoration:const InputDecoration(labelText:'Confirm new password')),
    if(problem!=null)Padding(padding:const EdgeInsets.only(top:12),child:Text(problem!,style:TextStyle(color:Theme.of(dialog).colorScheme.error))),
   ]))),actions:[TextButton(onPressed:submitting?null:()=>Navigator.pop(dialog),child:const Text('Cancel')),FilledButton(onPressed:submitting?null:()async{
    if(password.text.length<12||password.text.length>128||password.text!=confirm.text){update(()=>problem='Use 12–128 characters and matching passwords.');return;}
    update((){submitting=true;problem=null;});
    try{final result=await ManagedDeveloperService.call('password/change',{'schoolId':school['id'],'password':password.text});
     if(result['schoolId']!=school['id']||result['passwordChanged']!=true)throw StateError('Password change was not confirmed');
     if(dialog.mounted)Navigator.pop(dialog);
     if(mounted)setState(()=>message='School login password changed. School data is unchanged.');
    }catch(_){if(dialog.mounted)update((){submitting=false;problem='Password change could not be confirmed. Retry with the same password or check school access.';});}
   },child:Text(submitting?'Changing password…':'Change password'))]))));
  await Navigator.of(context,rootNavigator:true).push(route);
  await route.completed; // Keep controllers alive until the exit animation removes the fields.
  password.clear();confirm.clear();password.dispose();confirm.dispose();
 }
 Future<void> syncStatus(Map<String,dynamic> school)async{
  if(busy)return;setState(()=>busy=true);
  try{final r=await ManagedDeveloperService.call('sync/status',{'schoolId':school['id']}).timeout(const Duration(seconds:30));
   if(r['success']!=true||r['schoolId']!=school['id'])throw StateError('Sync monitor identity unverified');
   if(!mounted)return;final server=r['serverEvidence'],client=r['latestWindowsReport'];
   final measured=r['measuredAt'] is num?(r['measuredAt'] as num).toInt():0;
   final clientStale=client is! Map||client['receivedAt'] is! num||measured<=0||client['receivedAt']>measured||measured-(client['receivedAt'] as num)>600000;
   await showDialog<void>(context:context,builder:(c)=>AlertDialog(title:Text('${school['name']??school['id']} — Sync monitoring'),
    content:SizedBox(width:520,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
     Text('School ID: ${school['id']}'),
     Text('Last Windows contact: ${date(school['lastSeenAt'])}'),
     Text('Apps Script binding: ${school['storageReady']==true?'Previously verified':'Not reported'}'),
     Text('Drive usage: ${bytes(school)} • measured ${date(school['summaryAt'])}'),
     Text(server is Map?'Backend observed: ${server['outcome']} at ${date(server['observedAt'])}':'Backend verification: Not reported'),
     if(server is Map&&server['code']!=null)Text('Safe category: ${server['code']}'),
     const SizedBox(height:16),
     Text(client is Map?'Latest Windows report received: ${date(client['receivedAt'])}':'Windows queue: Not reported'),
     if(clientStale)const Text('Windows report is stale or unavailable; current queue state is unknown.',style:TextStyle(color:Colors.orangeAccent)),
     if(client is Map)...[Text('Reported app version: ${client['appVersion']??'Not reported'}'),Text('Reported conflicts: ${client['conflictCount']??'Not reported'} • Documents pending: ${client['documentPending']??'Not reported'}'),Text('Last complete reconciliation: ${date(client['lastReconciliationMillis'])}'),Text('Last verified local backup: ${date(client['lastLocalBackupMillis'])}'),Text('Client-reported pending: ${client['pending']} · Needs review: ${client['needsAttention']}'),Text('Client-reported durable receipts: ${client['verifiedReceiptCount']}'),Text('Client last cloud ACK: ${date(client['lastCloudAckMillis'])}'),
     Text('School Server accepted • Drive pending: ${client['cloudflareOwnedPendingDrive']??'Not reported'}'),
     Text(client['lastCloudflareHandoffMicros'] is num
       ? 'Last measured record handoff: ${(client['lastCloudflareHandoffMicros']/1000000).toStringAsFixed(2)} s'
       : 'Last measured record handoff: Not reported'),
     const Text('Cloudflare acceptance is not final Google Drive verification. Counts belong to the reported Windows device, not the whole school.')],
     const SizedBox(height:16),const Text('Reports are time-stamped observations. A stale or missing report does not prove zero pending data or lack of internet. This view does not modify school records or queues.'),
    ]))),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Close'))]));
  }catch(_){if(mounted)setState(()=>message='Sync monitoring unavailable; school data is retained.');}
  finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> exams(Map<String,dynamic> school)async{
  await showDialog<void>(context:context,builder:(_)=>ManagedSchoolLiveView(
    schoolId:school['id'] as String, schoolName:'${school['name'] ?? school['id']}',
    load:(known)=>ManagedDeveloperService.call('view',{'schoolId':school['id'],'knownRevisions':known})));
 }
 Future<void> run(String action,Map<String,dynamic> body)async{if(busy)return;setState(()=>busy=true);try{final result=await ManagedDeveloperService.call(action,body);await widget.refresh();if(!mounted)return;final output=result['key'];if(output!=null)await showDialog<void>(context:context,builder:(c)=>AlertDialog(title:const Text('School licence'),content:SelectableText('$output'),actions:[TextButton(onPressed:()=>Clipboard.setData(ClipboardData(text:'$output')),child:const Text('Copy')),TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Close'))]));if(mounted)setState(()=>message='Saved successfully');}catch(e){if(mounted)setState(()=>message='$e');}finally{if(mounted)setState(()=>busy=false);}}
 String renewalId(){final random=Random.secure();return List.generate(16,(_)=>random.nextInt(256).toRadixString(16).padLeft(2,'0')).join();}
 Future<void> form(String action,Map<String,dynamic>? school)async{
 if(action=='storage'){
  final id=school!['id'].toString();
  await showDialog<void>(context:context,builder:(c)=>AlertDialog(
   title:const Text('School ID'),content:SelectableText(id),actions:[
    TextButton(onPressed:()async{
     try{await Clipboard.setData(ClipboardData(text:id));}
     catch(_){if(c.mounted)ScaffoldMessenger.of(c).showSnackBar(const SnackBar(content:Text('Select the school ID and press Ctrl+C to copy.')));}
    },child:const Text('Copy school ID')),
    FilledButton(onPressed:()=>Navigator.pop(c),child:const Text('Close')),
   ]));
  return;
 }
 final hasHash=action=='licence'&&school!=null&&RegExp(r'^[a-f0-9]{64}$').hasMatch('${school['activeLicenseHash']??school['licenseId']??''}');
 final activeExp=school?['licenseExpiresAt'];
 final renewing=hasHash&&activeExp is num&&activeExp>DateTime.now().millisecondsSinceEpoch;
 final name=TextEditingController(),email=TextEditingController(),password=TextEditingController(),confirm=TextEditingController(),days=TextEditingController(text:'365'),amountCtrl=TextEditingController(text:'0');bool paid=true,saving=false,linkExistingGoogle=false;String? error;
 final body=await showDialog<Map<String,dynamic>>(context:context,builder:(c)=>StatefulBuilder(builder:(c,update)=>AlertDialog(title:Text(action=='create'?'Create school':action=='storage'?'Connect school Drive / GS':(renewing?'Renew existing licence':'Issue first licence')),content:SizedBox(width:440,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[if(action=='create')...[TextField(controller:name,decoration:const InputDecoration(labelText:'School Name')),TextField(controller:email,keyboardType:TextInputType.emailAddress,decoration:const InputDecoration(labelText:'School Login Email')),TextField(controller:password,obscureText:true,enableSuggestions:false,autocorrect:false,decoration:const InputDecoration(labelText:'Initial Password (12–128 characters)')),TextField(controller:confirm,obscureText:true,enableSuggestions:false,autocorrect:false,decoration:const InputDecoration(labelText:'Confirm Password')),const Text('Five-day trial. Share credentials securely; the school can change its password in Windows Settings.'),CheckboxListTile(value:linkExistingGoogle,onChanged:saving?null:(v)=>update(()=>linkExistingGoogle=v??false),title:const Text('Link an existing Google login'),subtitle:const Text('Preserves the same Google account and UID; sets the school password entered above. Accounts already assigned to a school or protected role cannot be linked.'))],if(action=='licence')...[if(renewing)const Text('Extend the SAME licence/key. School account, Drive and records remain unchanged.'),TextField(controller:days,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Licence Days (1–3650)')),TextField(controller:amountCtrl,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Amount (INR)')),CheckboxListTile(value:paid,onChanged:(v)=>update(()=>paid=v??true),title:const Text('Paid licence'))],if(error!=null)Text(error!,style:const TextStyle(color:Colors.redAccent))]))),actions:[TextButton(onPressed:saving?null:()=>Navigator.pop(c),child:const Text('Cancel')),FilledButton(onPressed:saving?null:()async{if(action=='create'&&(password.text!=confirm.text||password.text.length<12||password.text.length>128)){update(()=>error='Use 12–128 characters and matching passwords.');return;}if(action=='create'){
 if(name.text.trim().length<2||!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email.text.trim())){update(()=>error='Enter a school name and valid login email.');return;}
 update((){saving=true;error=null;});
 try{final result=await ManagedDeveloperService.call('create',{'schoolName':name.text.trim(),'email':email.text.trim(),'password':password.text,'linkExistingGoogle':linkExistingGoogle});if(c.mounted)Navigator.pop(c,{'_created':true,'schoolId':result['schoolId']});}
 catch(e){if(c.mounted)update((){saving=false;error=e.toString().replaceFirst('Bad state: ','');});}
 return;
 }
 Navigator.pop(c,{'schoolId':school?['id'],if(action=='create')...{'schoolName':name.text.trim(),'email':email.text.trim(),'password':password.text},if(action=='licence')...{'days':int.tryParse(days.text),'amount':double.tryParse(amountCtrl.text)??0,'paid':paid}});},child:Text(saving?'Creating school…':'Save'))])));
 password.clear();confirm.clear();if(body?['_created']==true){await widget.refresh();if(mounted)setState(()=>message='School created successfully. Use its login email and password in Windows.');}else if(body!=null)await run(renewing?'licence/renew':action,{...body,if(renewing)'renewalId':renewalId()});for(final c in [name,email,password,confirm,days,amountCtrl]){c.dispose();}
 }
 Future<void> remove(Map<String,dynamic> school)async{final yes=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:Text('Delete ${school['name']}?'),content:const Text('The school will be archived and access disabled. Existing student records, local data and Drive files are preserved.'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Delete school'))]));if(yes!=true)return;if(school['managed']==true)await run('delete',{'schoolId':school['id']});else await widget.legacyDelete(school);}
 String date(dynamic value){if(value is! num)return 'Not available';if(value<=0)return 'Inactive';return DateTime.fromMillisecondsSinceEpoch(value.toInt()).toLocal().toString().split('.').first;}
 String bytes(Map s){final n=s['driveBytes'];if(n is! num)return 'Not reported';const units=['B','KB','MB','GB'];double v=n.toDouble();int i=0;while(v>=1024&&i<3){v/=1024;i++;}return '${s['driveBytesPartial']==true?'At least ':''}${v.toStringAsFixed(1)} ${units[i]}';}
 Widget licenceExpiry(Map<String, dynamic> school, int now) {
  final licence = school['licenseExpiresAt'];
  final trialStart = school['trialStartedAt'];
  final expiry = licence ?? (trialStart is num ? trialStart + 5 * 86400000 : null);
  if (expiry is! num || expiry <= 0) return Text(date(expiry));
  final remaining = Duration(milliseconds: expiry.toInt() - now);
  final label = licence == null ? 'Trial' : 'Licence';
  final time = remaining.inDays > 0
      ? '${remaining.inDays}d ${remaining.inHours % 24}h left'
      : remaining.inHours > 0
          ? '${remaining.inHours}h ${remaining.inMinutes % 60}m left'
          : '${remaining.inMinutes.clamp(1, 59)}m left';
  return Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(date(expiry)),
      Text(remaining.inMilliseconds > 0 ? '$label · $time' : '$label expired',
          style: const TextStyle(fontSize: 11)),
    ],
  );
 }

 Widget syncPending(Map<String, dynamic> school, int now) {
  final report = school['syncWindowsReport'];
  if (report is! Map || report['pending'] is! num || report['receivedAt'] is! num) {
   return const Text('Not reported');
  }
  final received = report['receivedAt'] as num;
  final stale = now - received > 600000;
  return Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('${report['pending']} pending'),
      Text(stale ? 'Stale · ${date(received)}' : 'Reported · ${date(received)}',
          style: const TextStyle(fontSize: 10)),
    ],
  );
 }

 @override Widget build(BuildContext context){final now=DateTime.now().millisecondsSinceEpoch;final schools=widget.schools.map((s)=><String,dynamic>{...s,...?_overviews[s['id']?.toString()]}).where((s)=>s['deletedAt']==null&&('${s['name']} ${s['id']} ${s['loginEmail']}'.toLowerCase().contains(search.toLowerCase()))&&(filter=='all'||schoolOnline(s,now)==(filter=='online'))).toList();return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Wrap(spacing:12,runSpacing:12,children:[FilledButton.icon(onPressed:busy?null:()=>form('create',null),icon:const Icon(Icons.add),label:const Text('Create School')),SizedBox(width:300,child:TextField(onChanged:(v)=>setState(()=>search=v),decoration:const InputDecoration(labelText:'Search schools',prefixIcon:Icon(Icons.search)))),DropdownButton<String>(value:filter,items:const ['all','online','offline'].map((v)=>DropdownMenuItem(value:v,child:Text(v.toUpperCase()))).toList(),onChanged:(v)=>setState(()=>filter=v!))]),if(busy)const LinearProgressIndicator(),if(message!=null)Text(message!),const SizedBox(height:10),TextButton.icon(
 onPressed:_measuringAll?null:()=>refreshVisible(force:true),
 icon:const Icon(Icons.cloud_sync_outlined,size:16),
 label:const Text('Refresh verified school totals (up to 10)')),
 const SizedBox(height:8),SingleChildScrollView(scrollDirection:Axis.horizontal,child:DataTable(dataRowMinHeight:72,dataRowMaxHeight:110,columns:const [DataColumn(label:Text('School Name')),DataColumn(label:Text('Activity')),DataColumn(label:Text('Total Students')),DataColumn(label:Text('Licence / Trial')),DataColumn(label:Text('Sync Pending')),DataColumn(label:Text('Action')),DataColumn(label:Text('Total Data Used')),DataColumn(label:Text('Devices'))],rows:schools.map((s)=>DataRow(cells:[DataCell(Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[Text('${s['name']??s['id']}'),Text('${s['loginEmail']??s['id']}',style:const TextStyle(fontSize:11,color:Color(0xFF526681)))])),DataCell(Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[Text(s['blocked']==true?'Blocked':schoolOnline(s,now)?'Online':'Offline',style:TextStyle(color:schoolOnline(s,now)?Colors.greenAccent:Colors.orangeAccent)),Text('Last seen: ${date(s['lastSeenAt'])}',style:const TextStyle(fontSize:10)),if(s['managed']==true)Text(s['reportedAt'] is num?'Student report: ${date(s['reportedAt'])}':'Student report: Unknown',style:const TextStyle(fontSize:10))])),DataCell(Text('${s['studentCount']??'Not reported'}')),DataCell(licenceExpiry(s, now)),DataCell(syncPending(s, now)),DataCell(PopupMenuButton<String>(enabled:!busy,onSelected:(v){if(v=='refresh-totals'){measure(s);return;}if(v=='change-password'){changeSchoolPassword(s);return;}if(v=='sync-status'){syncStatus(s);return;}if(v=='exams'){exams(s);return;}if(v=='features'){featureControl(school:s);return;}if(v=='delete'){remove(s);return;}if(v=='licence'||v=='storage'){form(v,s);return;}run(v,{'schoolId':s['id'],'blocked':v=='block'?s['blocked']!=true:s['loginDisabled']!=true});},itemBuilder:(_)=>[if(s['managed']==true)...[const PopupMenuItem(value:'refresh-totals',child:Text('Refresh verified school totals')),const PopupMenuItem(value:'change-password',child:Text('Change School Password')),const PopupMenuItem(value:'sync-status',child:Text('Sync / Pending Monitor')),const PopupMenuItem(value:'exams',child:Text('Live Exams / Fees / Notices')),const PopupMenuItem(value:'features',child:Text('School Features')),PopupMenuItem(value:'licence',child:Text(RegExp(r'^[a-f0-9]{64}$').hasMatch('${s['activeLicenseHash']??s['licenseId']??''}')&&(s['licenseExpiresAt'] is num&&(s['licenseExpiresAt'] as num)>now)?'Renew Existing Licence':'Issue New Licence')),if(RegExp(r'^[a-f0-9]{64}$').hasMatch('${s['activeLicenseHash']??s['licenseId']??''}')&&(s['licenseExpiresAt'] is num&&(s['licenseExpiresAt'] as num)>now))const PopupMenuItem(value:'revoke',child:Text('Revoke Licence')),const PopupMenuItem(value:'storage',child:Text('School ID')),PopupMenuItem(value:'block',child:Text(s['blocked']==true?'Unblock':'Block')),PopupMenuItem(value:'disable',child:Text(s['loginDisabled']==true?'Enable Login':'Disable Login'))],const PopupMenuItem(value:'delete',child:Text('Delete School'))])),DataCell(Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[Text(bytes(s)),Text('School Drive • ${date(s['summaryAt'])}',style:const TextStyle(fontSize:10)),if(s['summaryError']!=null)Text('${s['summaryError']}',style:const TextStyle(fontSize:10,color:Colors.orangeAccent))])),DataCell(Text(s['deviceCount'] is num?'${s['deviceCount']}/5':'Not reported'))])).toList())),if(schools.isEmpty)const Padding(padding:EdgeInsets.all(24),child:Text('No schools found')),const Text('Online means a recent verified Windows heartbeat (90 seconds); Offline means no recent heartbeat, not proof that a PC is disconnected. Student/data totals use verified school Drive summaries; device count uses authorized registry.')]);}
}


// Permanent platform-wide feature page. Reuse the authenticated broker.
class DeveloperGlobalFeaturesCache {
 final library=DeveloperIdLibrarySessionCache();
 bool? uploadEnabled;
}
class DeveloperGlobalFeatures extends StatelessWidget {
 const DeveloperGlobalFeatures({super.key,this.cache});
 final DeveloperGlobalFeaturesCache? cache;
 @override Widget build(BuildContext context)=>Column(
  crossAxisAlignment:CrossAxisAlignment.stretch,
  children:[
   _GlobalFeatureCard(title:'Custom TemplateForge',route:'features/global',
    field:'uploadEnabled',switchLabel:'New template uploads',inactiveLabel:'Maintenance',cache:cache),
   const SizedBox(height:16),
   const _CloudflareD1MigrationCard(),
   const SizedBox(height:16),
   DeveloperGlobalIdLibrary(sessionCache:cache?.library),
  ],
 );
}
class _CloudflareD1MigrationCard extends StatefulWidget{
 const _CloudflareD1MigrationCard();
 @override State<_CloudflareD1MigrationCard> createState()=>_CloudflareD1MigrationCardState();
}
class _CloudflareD1MigrationCardState extends State<_CloudflareD1MigrationCard>{
 bool _busy=false;
 String? _status;
 Future<void> _migrate() async{
  if(_busy)return;
  setState((){_busy=true;_status='Syncing Firestore records to Cloudflare D1...';});
  try{
   final res=await ManagedDeveloperService.call('migrate-firestore-to-d1',{});
   final migrated=res['migrated'] is Map?res['migrated'] as Map:{};
   var seeded=0,skipped=0;
   for(final v in migrated.values){
    if(v is Map){seeded+=(v['seeded'] as num? ??0).toInt();skipped+=(v['skipped'] as num? ??0).toInt();}
   }
   if(mounted)setState(()=>_status='Cloudflare D1 Sync Complete: $seeded imported, $skipped already in D1.');
  }catch(e){
   if(mounted)setState(()=>_status='D1 Sync error: $e');
  }finally{if(mounted)setState(()=>_busy=false);}
 }
 @override Widget build(BuildContext context)=>Align(
  alignment:Alignment.topLeft,
  child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:620),
   child:Card(child:Padding(padding:const EdgeInsets.all(20),child:Column(
    crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
     Row(children:[
      const Icon(Icons.cloud_sync_outlined),const SizedBox(width:12),
      Expanded(child:Text('Cloudflare D1 Permanent Store',style:Theme.of(context).textTheme.titleLarge)),
      FilledButton.icon(onPressed:_busy?null:_migrate,icon:const Icon(Icons.sync),label:Text(_busy?'Syncing...':'Sync Firestore -> D1')),
     ]),
     const SizedBox(height:8),
     const Text('Copies existing schools, licences, and Drive bindings from Firebase Firestore into Cloudflare D1 without overwriting newer D1 data.'),
     if(_status!=null)Padding(padding:const EdgeInsets.only(top:8),child:Text(_status!)),
    ])))),
 );
}
class _GlobalFeatureCard extends StatefulWidget{
 const _GlobalFeatureCard({required this.title,required this.route,required this.field,
  required this.switchLabel,required this.inactiveLabel,this.cache});
 final DeveloperGlobalFeaturesCache? cache;
 final String title,route,field,switchLabel,inactiveLabel;
 @override State<_GlobalFeatureCard> createState()=>_GlobalFeatureCardState();
}
class _GlobalFeatureCardState extends State<_GlobalFeatureCard>{
 bool _busy=true;
 bool? _verified,_desired;
 int? _revision;
 String? _error;
 @override void initState(){
  super.initState();
  _verified=widget.cache?.uploadEnabled;_desired=_verified;
  _load();
 }
 Future<void> _load() async{
  if(mounted)setState(()=>_busy=true);
  try{
   final response=await ManagedDeveloperService.call('${widget.route}/get',{});
   if(response[widget.field] is! bool||response['revision'] is! int)
    throw StateError('Unverified feature status.');
   if(mounted)setState((){
    _verified=response[widget.field] as bool;_desired=_verified;
    _revision=response['revision'] as int;_error=null;
    widget.cache?.uploadEnabled=_verified;
   });
  }catch(error){
   if(mounted)setState((){_verified=null;_desired=null;_revision=null;_error='Feature status unavailable. Refresh to retry: $error';});
  }finally{if(mounted)setState(()=>_busy=false);}
 }
 Future<void> _save() async{
  if(_busy||_desired==null||_revision==null||_desired==_verified)return;
  final desired=_desired!,revision=_revision!;
  setState(()=>_busy=true);
  try{
   final response=await ManagedDeveloperService.call('${widget.route}/set',{
    widget.field:desired,'expectedRevision':revision,
   });
   if(response[widget.field]!=desired||response['revision'] is! int)
    throw StateError('Feature change not verified.');
   if(mounted)setState((){
    _verified=desired;_desired=desired;_revision=response['revision'] as int;_error=null;
    widget.cache?.uploadEnabled=_verified;
   });
  }catch(error){
   if(mounted)setState((){
    _verified=null;_desired=null;_revision=null;
    _error='Feature change could not be verified. Refresh before retrying: $error';
   });
  }finally{if(mounted)setState(()=>_busy=false);}
 }
 @override Widget build(BuildContext context)=>Align(
  alignment:Alignment.topLeft,
  child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:620),
   child:Card(child:Padding(padding:const EdgeInsets.all(20),child:Column(
    crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
     Row(children:[
      const Icon(Icons.settings_outlined),const SizedBox(width:12),
      Expanded(child:Text(widget.title,style:Theme.of(context).textTheme.titleLarge)),
      IconButton(onPressed:_busy?null:_load,tooltip:'Refresh',icon:const Icon(Icons.refresh)),
     ]),
     const Divider(),
     if(_busy&&_verified==null)const TemplateSkeleton(child:TemplateFeatureSkeleton()),
     if(_busy&&_verified!=null)const Text('Checking feature status…'),
     if(_error!=null)Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
     if(_verified!=null)...[
      SwitchListTile(contentPadding:EdgeInsets.zero,title:Text(widget.switchLabel),
       value:_desired!,onChanged:_busy?null:(value)=>setState(()=>_desired=value)),
      Text('Status: ${_verified!?'Active':widget.inactiveLabel}'),
      const SizedBox(height:8),
      const Text('Existing templates, printing and sync continue during maintenance.'),
      const SizedBox(height:16),
      Align(alignment:Alignment.centerRight,child:FilledButton(
       onPressed:_busy||_desired==_verified?null:_save,child:const Text('Save'))),
     ],
    ],
   ))),
  ),
 );
}
