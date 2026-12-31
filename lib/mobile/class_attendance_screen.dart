import 'dart:async';
import 'package:flutter/material.dart';
import '../sync/attendance_schedule.dart';
import '../shared/liquid_glass_theme.dart';
import 'attendance_location.dart';
import 'school_session.dart';

/// A refresh may keep unsubmitted marks only for the same verified roster.
bool canRetainClassMarks(Map<String,dynamic>? previous, Map<String,dynamic> next) =>
    previous != null &&
    ['classId','day','kind','rosterHash'].every((key) =>
      next[key] is String && (next[key] as String).isNotEmpty && previous[key] == next[key]);

bool classAttendanceMatchesSearch(Map<String,dynamic> student, String query) {
  final needle = query.trim().toLowerCase();
  return needle.isEmpty || ['name','rollNo','documentId','personId','uid','studentUid']
      .any((key) => (student[key]?.toString() ?? '').toLowerCase().contains(needle));
}

/// One teacher login. Normal teachers have no class panel; permanent and
/// today's proxy assignments use the same roster screen and local outbox.
class TeacherClassAttendanceSection extends StatelessWidget {
  const TeacherClassAttendanceSection({super.key,required this.session});
  final SchoolSession session;
  @override
  Widget build(BuildContext context) {
    final classes=session.classAttendanceAssignments;
    if(classes.isEmpty)return const SizedBox.shrink();
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const Text('My Class Attendance',style:TextStyle(fontSize:18,fontWeight:FontWeight.bold)),
      const SizedBox(height:6),
      for(final item in classes) FutureBuilder<String?>(
        future:session.classAttendanceState(item['classId'] as String),
        builder:(ctx,snapshot){
          final state=snapshot.data,cls=item['classId'] as String;
          final label=snapshot.hasError?'Status unavailable':snapshot.connectionState!=ConnectionState.done?'Checking status…':state=='completed'?'School confirmed':state=='accepted'?'Cloudflare saved • Drive pending':
            state=='needsAttention'?'School review required':state=='pending'?'Saved locally • sync pending':'Not submitted';
          return ListTile(
            leading:const Icon(Icons.groups_outlined),
            title:Text('Class $cls'),
            subtitle:Text('${item['kind']=='proxy'?'Proxy · today only':'Class Teacher'} • $label'),
            trailing:const Icon(Icons.chevron_right),
            onTap:snapshot.connectionState!=ConnectionState.done||snapshot.hasError?null:() async {
              await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>
                TeacherClassAttendanceScreen(
                  session:session,
                  classId:cls,
                  readOnlySubmitted: state != null,
                )));
            },
          );
        }),
    ]);
  }
}

class TeacherClassAttendanceScreen extends StatefulWidget {
  const TeacherClassAttendanceScreen({
    super.key,
    required this.session,
    required this.classId,
    this.readOnlySubmitted = false,
  });
  final SchoolSession session;
  final String classId;
  final bool readOnlySubmitted;
  @override State<TeacherClassAttendanceScreen> createState()=>_TeacherClassAttendanceScreenState();
}
class _TeacherClassAttendanceScreenState extends State<TeacherClassAttendanceScreen> {
  Map<String,dynamic>? _roster;
  List<Map<String,dynamic>> _students=[];
  final Map<String,String> _marks={};
  String? _error;
  bool _loading=true,_saving=false,_rosterVerified=false,_allowPop=false,_leaving=false;
  final _searchController = TextEditingController();
  String _search='',_notice='';
  Future<void> _draftWrite=Future<void>.value();
  late final SchoolLink? _origin;
  bool get _current=>mounted&&identical(_origin,widget.session.link)&&
    widget.session.classAttendanceAssignments.any((a)=>a['classId']==widget.classId);
  @override void initState(){super.initState();_origin=widget.session.link;_load();}
  @override void dispose(){_searchController.dispose();super.dispose();}
  Future<void> _load() async {
    // Finish queued local draft writes before reading the durable snapshot.
    await _draftWrite.catchError((_) {});
    if(!mounted)return;
    setState((){_loading=true;_error=null;_notice='';_rosterVerified=false;});
    try{
      final roster=await widget.session.classAttendanceRoster(widget.classId);
      if(!_current)return;
      if(roster['submissionState']!=null&&roster['submissionState']!='staging'){
        try{await widget.session.clearClassAttendanceDraft(roster);}catch(_){}
        if(!_current)return;
        setState(() {
          _roster=null; _students=[]; _marks.clear();
          _error='This class already has an accepted submission. Check with the school administrator.';
        });
        return;
      }
      final students=(roster['roster'] as List).map((r)=>Map<String,dynamic>.from(r as Map)).toList()
        ..sort((a,b){
          final ar=a['rollNo']?.toString()??'',br=b['rollNo']?.toString()??'';
          final ai=int.tryParse(ar),bi=int.tryParse(br);
          final n=ai!=null&&bi!=null?ai.compareTo(bi):ar.compareTo(br);
          return n!=0?n:(a['name']?.toString()??'').compareTo(b['name']?.toString()??'');
        });
      final sameRoster=canRetainClassMarks(_roster,roster);
      final hadOldMarks=_marks.isNotEmpty;
      final recovered=sameRoster?<String,String>{}:await widget.session.loadClassAttendanceDraft(roster);
      if(!_current)return;
      setState(() {
        if(!sameRoster){
          _marks..clear()..addAll(recovered);
          if(recovered.isNotEmpty)_notice='Recovered ${recovered.length} locally saved marks. Review the full class before submitting.';
          else if(hadOldMarks)_notice='Roster changed; old marks were not restored for safety.';
        }
        _roster=roster; _students=students; _rosterVerified=true;
      });
    }catch(e){if(mounted)setState(()=>_error=e.toString());}
    finally{if(mounted)setState(()=>_loading=false);}
  }
  int _count(String status)=>_marks.values.where((v)=>v==status).length;
  Future<void> _persistDraft() {
    final roster=_roster;
    if(!_rosterVerified||roster==null)return Future<void>.value();
    final snapshot=Map<String,String>.from(_marks);
    final previous=_draftWrite;
    final next=previous.catchError((_){}).then((_)=>widget.session.saveClassAttendanceDraft(roster,snapshot));
    _draftWrite=next;
    return next;
  }
  void _persistDraftSafely() {
    unawaited(_persistDraft().catchError((Object error){
      if(mounted)setState(()=>_notice='Local draft save needs attention. Keep this screen open and retry.');
    }));
  }
  Future<void> _leaveAfterDraftSave() async {
    if(_leaving||_saving)return;
    _leaving=true;
    try{await _draftWrite;}catch(_){
      if(mounted)setState(()=>_notice='Draft save failed. Stay on this page and retry before leaving.');
      _leaving=false;
      return;
    }
    if(!mounted)return;
    setState(()=>_allowPop=true);
    await WidgetsBinding.instance.endOfFrame;
    if(mounted)Navigator.of(context).pop();
  }
  Future<void> _submit() async {
    if(widget.readOnlySubmitted||_saving||!_rosterVerified||!_current||_roster==null||_roster?['day']!=attendanceDay(DateTime.now())||_students.isEmpty||_marks.length!=_students.length)return;
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        int secs = 20;
        Timer? timer;
        bool started = false;
        return StatefulBuilder(
          builder: (ctx, setD) {
            if (!started) {
              started = true;
              timer = Timer.periodic(const Duration(seconds: 1), (t) {
                if (!ctx.mounted) {
                  t.cancel();
                  return;
                }
                if (secs <= 1) {
                  t.cancel();
                  setD(() => secs = 0);
                } else {
                  setD(() => secs--);
                }
              });
            }
            return AlertDialog(
              title: const Text('Are you sure?'),
              content: Text(
                'Class ${widget.classId} · ${_students.length} students\n'
                'Present: ${_count('present')} • Absent: ${_count('absent')} • Leave: ${_count('leave')}\n\n'
                '${secs > 0 ? 'Please verify carefully (${secs}s remaining)...' : 'Ready to confirm.'}',
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    timer?.cancel();
                    Navigator.pop(ctx, false);
                  },
                  child: const Text('No'),
                ),
                FilledButton(
                  onPressed: secs > 0
                      ? null
                      : () {
                          timer?.cancel();
                          Navigator.pop(ctx, true);
                        },
                  child: Text(secs > 0 ? 'Yes (${secs}s)' : 'Yes'),
                ),
              ],
            );
          },
        );
      },
    );
    if(accepted!=true||!_current||!_rosterVerified||_roster?['day']!=attendanceDay(DateTime.now()))return;
    setState(()=>_saving=true);
    try{
      await _draftWrite;
      if(!_current||!_rosterVerified||_roster==null||_roster?['day']!=attendanceDay(DateTime.now()))return;
      final position=await captureSchoolAttendanceLocation();
      if(!_current)throw StateError('Class permission changed.');
      final at=DateTime.now().millisecondsSinceEpoch;
      await widget.session.saveClassAttendance(_roster!,[
        for(final p in _students)[p['documentId']?.toString() ?? '',p['personId']?.toString() ?? '',_marks[p['documentId']?.toString() ?? '']!],
      ],{'latitude':position.latitude,'longitude':position.longitude,'accuracy':position.accuracy},at);
      try{await widget.session.clearClassAttendanceDraft(_roster!);}catch(_){}
      if(mounted){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Class attendance saved locally. School confirmation pending.')));
        setState(()=>_allowPop=true);
        await WidgetsBinding.instance.endOfFrame;
        if(mounted)Navigator.of(context).pop();
      }
    }catch(e){if(mounted)setState(()=>_error=e.toString());}
    finally{if(mounted)setState(()=>_saving=false);}
  }
  @override Widget build(BuildContext context){
    final valid=_rosterVerified&&_current&&_roster?['day']==attendanceDay(DateTime.now());
    final visibleStudents=_students.where((p)=>classAttendanceMatchesSearch(p,_search)).toList();
    return PopScope(
      canPop:_allowPop,
      onPopInvokedWithResult:(didPop,result){if(!didPop)unawaited(_leaveAfterDraftSave());},
      child:LiquidGlassBackdrop(saarthiMobile:true,child:Scaffold(appBar:AppBar(title:Text('Class ${widget.classId} Attendance'),
      actions:[IconButton(onPressed:_loading||_saving?null:_load,icon:const Icon(Icons.refresh),tooltip:'Refresh roster')]),
      body:_loading?const Center(child:CircularProgressIndicator()):
      SafeArea(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        if(_error!=null)Padding(padding:const EdgeInsets.all(12),child:Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error))),
        if(_notice.isNotEmpty)Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:4),child:Text(_notice,style:TextStyle(color:Theme.of(context).colorScheme.primary))),
        if(!valid)const Padding(padding:EdgeInsets.all(12),child:Text('Class permission or date needs refresh.')),
        Padding(padding:const EdgeInsets.all(12),child:Text('${_roster?['kind']=='proxy'?'Today’s Proxy Teacher':'Class Teacher'} · ${_roster?['day']??''}')),
        Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:Wrap(spacing:12,runSpacing:8,children:[
          Text('Total: ${_students.length}'),Text('Present: ${_count('present')}'),
          Text('Absent: ${_count('absent')}'),Text('Leave: ${_count('leave')}'),
          Text('Pending: ${_students.length-_marks.length}'),
        ])),
        if(widget.readOnlySubmitted)
          Padding(
            padding:const EdgeInsets.symmetric(horizontal:12,vertical:4),
            child:Text('✓ Submitted for ${_roster?['day']??'today'}. Marking reopens tomorrow.',style:TextStyle(color:Theme.of(context).colorScheme.primary,fontWeight:FontWeight.w600)),
          ),
        if(!widget.readOnlySubmitted)
          Row(mainAxisAlignment:MainAxisAlignment.center,children:[
            TextButton(onPressed:!valid||_saving?null:(){setState((){
              for(final p in _students){final docId=p['documentId']?.toString()??'';if(docId.isNotEmpty)_marks[docId]='present';}
            });_persistDraftSafely();},child:const Text('Mark entire class present')),
            TextButton(onPressed:!valid||_saving?null:(){setState(_marks.clear);_persistDraftSafely();},child:const Text('Clear')),
          ]),
        Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:6),
          child:TextField(
            controller:_searchController,
            decoration:const InputDecoration(prefixIcon:Icon(Icons.search),labelText:'Search name / roll / ID'),
            onChanged:(value)=>setState(()=>_search=value),
          )),
        Expanded(child:_students.isEmpty?const Center(child:Text('No verified students in this class.')):
          visibleStudents.isEmpty?const Center(child:Text('No students match your search.')):
          ListView.builder(itemCount:visibleStudents.length,itemBuilder:(ctx,i){
            final p=visibleStudents[i],id=p['documentId']?.toString() ?? '';
            return Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:5),
              child:Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(
                crossAxisAlignment:CrossAxisAlignment.start,children:[
                  Text('${p['rollNo']??''} · ${p['name']??'Student'}',style:const TextStyle(fontWeight:FontWeight.bold)),
                  Wrap(spacing:7,children:[
                    for(final value in const ['present','absent','leave']) ChoiceChip(
                      label:Text(value=='present'?'Present':value=='absent'?'Absent':'Leave'),
                      selected:_marks[id]==value,onSelected:widget.readOnlySubmitted||!valid||_saving?null:(selected){setState((){
                        if(selected){_marks[id]=value;}else{_marks.remove(id);}
                      });_persistDraftSafely();}),
                  ]),
                ]))));
          })),
        if(!widget.readOnlySubmitted)
          Padding(padding:const EdgeInsets.all(12),child:FilledButton.icon(
            onPressed:valid&&!_saving&&_students.isNotEmpty&&_marks.length==_students.length?_submit:null,
            icon:_saving?const SizedBox(width:16,height:16,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.send),
            label:Text(_saving?'Saving…':'Submit Attendance (${_marks.length}/${_students.length})'))),
      ])))));
  }
}
