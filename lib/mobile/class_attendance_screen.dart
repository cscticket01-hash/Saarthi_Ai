import 'package:flutter/material.dart';
import '../attendance_schedule.dart';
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
            onTap:snapshot.connectionState!=ConnectionState.done||snapshot.hasError||state!=null?null:() async {
              await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>
                TeacherClassAttendanceScreen(session:session,classId:cls)));
            },
          );
        }),
    ]);
  }
}

class TeacherClassAttendanceScreen extends StatefulWidget {
  const TeacherClassAttendanceScreen({super.key,required this.session,required this.classId});
  final SchoolSession session;
  final String classId;
  @override State<TeacherClassAttendanceScreen> createState()=>_TeacherClassAttendanceScreenState();
}
class _TeacherClassAttendanceScreenState extends State<TeacherClassAttendanceScreen> {
  Map<String,dynamic>? _roster;
  List<Map<String,dynamic>> _students=[];
  final Map<String,String> _marks={};
  String? _error;
  bool _loading=true,_saving=false,_rosterVerified=false;
  String _search='';
  late final SchoolLink? _origin;
  bool get _current=>mounted&&identical(_origin,widget.session.link)&&
    widget.session.classAttendanceAssignments.any((a)=>a['classId']==widget.classId);
  @override void initState(){super.initState();_origin=widget.session.link;_load();}
  Future<void> _load() async {
    setState((){_loading=true;_error=null;_rosterVerified=false;});
    try{
      final roster=await widget.session.classAttendanceRoster(widget.classId);
      if(!_current)return;
      if(roster['submissionState']!=null&&roster['submissionState']!='staging'){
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
      setState(() {
        if (!canRetainClassMarks(_roster,roster)) {
          if (_marks.isNotEmpty) _error='Roster or permission changed. Review and mark the refreshed roster again.';
          _marks.clear();
        }
        _roster=roster; _students=students; _rosterVerified=true;
      });
    }catch(e){if(mounted)setState(()=>_error=e.toString());}
    finally{if(mounted)setState(()=>_loading=false);}
  }
  int _count(String status)=>_marks.values.where((v)=>v==status).length;
  Future<void> _submit() async {
    if(_saving||!_rosterVerified||!_current||_roster==null||_roster?['day']!=attendanceDay(DateTime.now())||_students.isEmpty||_marks.length!=_students.length)return;
    final accepted=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Submit class attendance?'),
      content:Text('Class ${widget.classId} · ${_students.length} students\nPresent: ${_count('present')} • Absent: ${_count('absent')} • Leave: ${_count('leave')}\nCheck the entire list before confirming.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Review')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Confirm'))]));
    if(accepted!=true||!_current||!_rosterVerified||_roster?['day']!=attendanceDay(DateTime.now()))return;
    setState(()=>_saving=true);
    try{
      final position=await captureSchoolAttendanceLocation();
      if(!_current)throw StateError('Class permission changed.');
      final at=DateTime.now().millisecondsSinceEpoch;
      await widget.session.saveClassAttendance(_roster!,[
        for(final p in _students)[p['documentId'] as String,p['personId'] as String,_marks[p['documentId']]!],
      ],{'latitude':position.latitude,'longitude':position.longitude,'accuracy':position.accuracy},at);
      if(mounted){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Class attendance saved locally. School confirmation pending.')));
        Navigator.of(context).pop();
      }
    }catch(e){if(mounted)setState(()=>_error=e.toString());}
    finally{if(mounted)setState(()=>_saving=false);}
  }
  @override Widget build(BuildContext context){
    final valid=_rosterVerified&&_current&&_roster?['day']==attendanceDay(DateTime.now());
    final visibleStudents=_students.where((p)=>classAttendanceMatchesSearch(p,_search)).toList();
    return Scaffold(appBar:AppBar(title:Text('Class ${widget.classId} Attendance'),
      actions:[IconButton(onPressed:_loading||_saving?null:_load,icon:const Icon(Icons.refresh),tooltip:'Refresh roster')]),
      body:_loading?const Center(child:CircularProgressIndicator()):
      SafeArea(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        if(_error!=null)Padding(padding:const EdgeInsets.all(12),child:Text(_error!,style:TextStyle(color:Theme.of(context).colorScheme.error))),
        if(!valid)const Padding(padding:EdgeInsets.all(12),child:Text('Class permission or date needs refresh.')),
        Padding(padding:const EdgeInsets.all(12),child:Text('${_roster?['kind']=='proxy'?'Today’s Proxy Teacher':'Class Teacher'} · ${_roster?['day']??''}')),
        Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:Wrap(spacing:12,runSpacing:8,children:[
          Text('Total: ${_students.length}'),Text('Present: ${_count('present')}'),
          Text('Absent: ${_count('absent')}'),Text('Leave: ${_count('leave')}'),
          Text('Pending: ${_students.length-_marks.length}'),
        ])),
        Row(mainAxisAlignment:MainAxisAlignment.center,children:[
          TextButton(onPressed:!valid||_saving?null:()=>setState((){
            for(final p in _students){_marks[p['documentId'] as String]='present';}
          }),child:const Text('Mark entire class present')),
          TextButton(onPressed:_saving?null:()=>setState(_marks.clear),child:const Text('Clear')),
        ]),
        Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:6),
          child:TextField(
            decoration:const InputDecoration(prefixIcon:Icon(Icons.search),labelText:'Search name / roll / ID'),
            onChanged:(value)=>setState(()=>_search=value),
          )),
        Expanded(child:_students.isEmpty?const Center(child:Text('No verified students in this class.')):
          visibleStudents.isEmpty?const Center(child:Text('No students match your search.')):
          ListView.builder(itemCount:visibleStudents.length,itemBuilder:(ctx,i){
            final p=visibleStudents[i],id=p['documentId'] as String;
            return Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:5),
              child:Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(
                crossAxisAlignment:CrossAxisAlignment.start,children:[
                  Text('${p['rollNo']??''} · ${p['name']??'Student'}',style:const TextStyle(fontWeight:FontWeight.bold)),
                  Wrap(spacing:7,children:[
                    for(final value in const ['present','absent','leave']) ChoiceChip(
                      label:Text(value=='present'?'Present':value=='absent'?'Absent':'Leave'),
                      selected:_marks[id]==value,onSelected:!valid||_saving?null:(selected)=>setState((){
                        if(selected){_marks[id]=value;}else{_marks.remove(id);}
                      })),
                  ]),
                ]))));
          })),
        Padding(padding:const EdgeInsets.all(12),child:FilledButton.icon(
          onPressed:valid&&!_saving&&_students.isNotEmpty&&_marks.length==_students.length?_submit:null,
          icon:_saving?const SizedBox(width:16,height:16,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.send),
          label:Text(_saving?'Saving…':'Submit Attendance (${_marks.length}/${_students.length})'))),
      ])));
  }
}
