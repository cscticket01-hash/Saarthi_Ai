import 'dart:async';
import 'dart:convert';
import 'developer_global_id_preview.dart';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show FontVariation;
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../id_card/global_id_card_review.dart';
import '../id_card/id_card_manifest.dart';
import '../id_card/id_card_layout.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// Edit mapping drafts over source or verified artwork.
class DeveloperGlobalIdMappingTracker extends StatefulWidget {
  const DeveloperGlobalIdMappingTracker({super.key,required this.name,required this.kind,required this.data,this.save,this.publish,this.publishClean,this.templateId});
  final String name,kind;
  final Future<Map<String,dynamic>> data;
  final Future<Map<String,dynamic>> Function(Map<String,dynamic>)? save;
  final Future<void> Function()? publish;
  final String? templateId;
  final Future<void> Function(Map<String,dynamic>, String, int)? publishClean;
  @override State<DeveloperGlobalIdMappingTracker> createState()=>_TrackerState();
}
enum _ResizeEdge { left, top, right, bottom }

class _TrackerState extends State<DeveloperGlobalIdMappingTracker> with SingleTickerProviderStateMixin {
  String side='front',field='logo',shape='rectangle',tool='draw',assignRole='logo';
  bool manual=false,saving=false,dirty=false,syncMask=false;
  double previewZoom=1.0;
  String? error, failedRole, failedSide;
  bool get clean => loaded?.cleanTemplate == true && widget.publishClean != null;
  Timer? validationTimer;
  final fontMenuController = MenuController();
  final fontListScroll = ScrollController(keepScrollOffset: false);
  final colourMenuController = MenuController();
  static const recentFontKey = 'global_id_card_recent_fonts_v1';
  List<String> recentFonts = [];
  Future<void> loadRecentFonts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final ids = (prefs.getStringList(recentFontKey) ?? const <String>[])
          .where(IdCardRegion.fontNames.containsKey).take(10).toList();
      if (mounted) setState(() => recentFonts = ids);
    } catch (_) { /* optional local preference */ }
  }
  Future<void> rememberFont(String id) async {
    if (!IdCardRegion.fontNames.containsKey(id)) return;
    setState(() => recentFonts = [id, ...recentFonts.where((v) => v != id)].take(10).toList());
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(recentFontKey, recentFonts);
    } catch (_) { /* formatting still saved with the mapping */ }
  }
  int validationVersion = 0;
  bool validating = false;
  List<String> textFitWarnings = [];
  Map<String,dynamic>? cleanPackage;
  Uint8List? demoPreview;
  late final AnimationController outlinePulse = AnimationController(
    vsync: this, duration: const Duration(seconds: 1),
  );

  @override
  void dispose() {
    validationTimer?.cancel();
    outlinePulse.dispose();
    fontListScroll.dispose();
    super.dispose();
  }

  bool requiresVerticalUid(Map<String,dynamic> row) =>
      row['key']=='confirmedUniversalStudentUid' && row['side']=='front'
      && n(row,'width')>0 && n(row,'height')>n(row,'width');

  void scheduleValidation() {
    if (widget.save!=null && loaded?.verified==false) {
      for (final row in slots.where(requiresVerticalUid)) {
        row['rotation']=-90;
      }
    }
    if (!clean) return;
    final version = ++validationVersion;
    validationTimer?.cancel();
    cleanPackage = null;
    demoPreview = null;
    textFitWarnings = [];
    error = null;
    failedRole = null;
    failedSide = null;
    if (!outlinePulse.isAnimating && !MediaQuery.disableAnimationsOf(context)) {
      outlinePulse.repeat();
    }
    validating = true;
    validationTimer = Timer(const Duration(milliseconds: 450), () => validate(version));
  }

  Future<void> validate(int version) async {
    try {
      if (overlaps() > 0) throw const FormatException('Keep the QR box clear of other fields.');
      final candidate = GlobalIdCardReview.package(
        widget.templateId!, loaded!.pages, copy(slots), loaded!.images,
        useSourceArtwork: true,
      );
      final regions = (candidate['manifest'] as Map)['regions'] as List;
      final warnings = <String>[];
      String? firstRole, firstSide;
      late Uint8List preview;
      while (true) {
        try {
          preview = await DeveloperGlobalIdPreview.generate(candidate, widget.kind,
            validateQuality: true, allowTextTruncation: warnings.isNotEmpty);
          break;
        } on FormatException catch (failure) {
          if (!mounted || version != validationVersion) return;
          final match = RegExp(r'^([A-Za-z]+) \((front|back)\): Text cannot fit').firstMatch(failure.message);
          if (match == null) rethrow;
          final role = match.group(1), pageSide = match.group(2);
          // A confirmed identity must never be shortened to an ambiguous UID.
          if (role == 'confirmedUniversalStudentUid') rethrow;
          final region = regions.cast<Map<String,dynamic>>().where((r) =>
              r['kind']=='text' && r['key']==role && r['side']==pageSide &&
              r['overflow']=='error').firstOrNull;
          if (region == null) rethrow;
          region['overflow'] = 'ellipsis';
          region['textFitWarningAccepted'] = true;
          firstRole ??= role;
          firstSide ??= pageSide;
          warnings.add('${label(role)} ($pageSide): ${failure.message.substring(failure.message.indexOf(':')+1).trim()}');
        }
      }
      if (!mounted || version != validationVersion) return;
      setState(() {
        cleanPackage = candidate;
        demoPreview = preview;
        failedRole = firstRole;
        failedSide = firstSide;
        textFitWarnings = warnings;
        error = warnings.firstOrNull;
        validating = false;
      });
    } catch (e) {
      if (!mounted || version != validationVersion) return;
      final message = e is FormatException ? e.message : 'Card preview unavailable. Reopen the draft to retry.';
      final fieldError = RegExp(r'^([A-Za-z]+) \((front|back)\):').firstMatch(message);
      setState(() {
        failedRole = fieldError?.group(1);
        failedSide = fieldError?.group(2);
        error = fieldError == null ? message : '${label(failedRole)}: ${message.substring(fieldError.end).trim()}';
        validating = false;
      });
    }
  }

  Rect? suggestedBox(Map<String,dynamic> row, Map<String,dynamic> page, {Size? remembered}) {
    final box = rect(row);
    final w=n(page,'canvasWidth'), h=n(page,'canvasHeight');
    final rotated = row['rotation'] == -90;
    final tooSmall = GlobalIdCardReview.readabilityIssue(row) != null;
    final growAlongText = !tooSmall || (rotated ? box.height : box.width) < 6;
    final growAcrossText = tooSmall && (rotated ? box.width : box.height) < 7.5;
    final addWidth = (rotated ? growAcrossText : growAlongText);
    final addHeight = (rotated ? growAlongText : growAcrossText);
    var width = remembered?.width ?? math.min(w, addWidth ? math.max(box.width * 1.45, 7.6) : box.width);
    var height = remembered?.height ?? math.min(h, addHeight ? math.max(box.height * 1.45, 7.6) : box.height);
    if(row['key']=='confirmedUniversalStudentUid') {
      final p=TextPainter(text:TextSpan(text:demoValues['confirmedUniversalStudentUid']!.toString(),style:demoStyle(row,6)),
        textDirection:TextDirection.ltr,maxLines:1)..layout();
      final padding=((row['padding'] as num?)??0)*2;
      final along=p.width+padding+1,across=math.max(7.5,p.height)+padding+1;
      p.dispose();
      width=math.max(width,rotated?across:along).toDouble();
      height=math.max(height,rotated?along:across).toDouble();
    }
    final obstacles = [
      for (final other in slots)
        if (!identical(other,row) && other['side']==row['side'] && other['key']!='__static') rect(other),
      for (final label in (page['blankTextLabels'] as List? ?? const []))
        rect(Map<String,dynamic>.from(label as Map)),
    ];
    final dx=width-box.width, dy=height-box.height;
    if(dx.abs()<.1&&dy.abs()<.1)return null;
    for(final x in {box.left,box.left-dx,box.left-dx/2}){
      for(final y in {box.top,box.top-dy,box.top-dy/2}){
        final candidate=Rect.fromLTWH(x,y,width,height);
        if(x>=0&&y>=0&&candidate.right<=w&&candidate.bottom<=h&&
            !obstacles.any((other)=>other.overlaps(candidate))) return candidate;
      }
    }
    return null;
  }

  Widget sizeGuide(Rect box, Object? role, BoxConstraints c, double w, double h) {
    return Positioned(
      left: box.left / w * c.maxWidth, top: box.top / h * c.maxHeight,
      width: box.width / w * c.maxWidth, height: box.height / h * c.maxHeight,
      child: IgnorePointer(child: AnimatedBuilder(
        animation: outlinePulse,
        builder: (context, child) => Opacity(
          opacity: MediaQuery.disableAnimationsOf(context) || outlinePulse.value < .55 ? 1 : .2,
          child: child,
        ),
        child: Semantics(label: 'Suggested ${label(role)} box size',
          child: DecoratedBox(decoration: BoxDecoration(
            border: Border.all(color: Colors.deepOrange, width: 3),
          ))),
      )),
    );
  }
  Map<String, Size> rememberedSizes = {};
  String get sizePreferenceKey => 'global_id_field_sizes_${widget.kind}';
  String sizeKey(Map<String,dynamic> row) => '${row['side'] ?? 'front'}:${row['key']}:${row['rotation']==-90 ? 'vertical' : 'horizontal'}';

  Future<void> loadRememberedSizes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = jsonDecode(prefs.getString(sizePreferenceKey) ?? '{}') as Map;
      final sizes = <String, Size>{};
      for (final entry in raw.entries) {
        final pair = entry.value;
        if (entry.key is String && pair is List && pair.length == 2 &&
            pair[0] is num && pair[1] is num) {
          final width = (pair[0] as num).toDouble(), height = (pair[1] as num).toDouble();
          if (width.isFinite && height.isFinite && width > 0 && height > 0) {
            sizes[entry.key as String] = Size(width,height);
          }
        }
      }
      if(mounted)setState(()=>rememberedSizes=sizes);
    } catch (_) {
      // Size suggestions are optional when browser storage is unavailable.
    }
  }

  Future<void> rememberPublishedSizes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final sizes = <String,List<double>>{
        for(final entry in rememberedSizes.entries) entry.key:[entry.value.width,entry.value.height],
        for(final row in slots)
          if(row['key']!='__static') sizeKey(row):[n(row,'width'),n(row,'height')],
      };
      await prefs.setString(sizePreferenceKey,jsonEncode(sizes));
    } catch (_) {
      // The server has already acknowledged publication.
    }
  }

  late final Future<_Mapping> mapping;
  _Mapping? loaded;
  List<Map<String,dynamic>> slots=[];
  final undo=<List<Map<String,dynamic>>>[],redo=<List<Map<String,dynamic>>>[];
  int selected=-1,revision=0;
  Offset? start,point;
  final previewKey = GlobalKey();
  Rect? original,dragRect;
  List<Map<String,dynamic>>? dragBefore;
  static const labels=<String,String>{
    'schoolName':'School Name','logo':'Logo','photo':'Photo',
    'confirmedUniversalStudentUid':'Student ID','qr':'QR','name':'Name',
    'parentName':'Father / Guardian','dob':'D.O.B','class':'Class',
    'rollNo':'Roll','contact':'Contact No.','email':'Email ID','address':'Address','schoolEmail':'School Email',
    'signature':'Principal Signature','seal':'School Seal',
    'employeeId':'Employee ID','designation':'Designation','subject':'Subject',
    'section':'Section','schoolAddress':'School Address','schoolContactNo':'School Contact',
    '__static':'Static artwork (keep)','':'Unclassified',
  };
  @override void initState(){
    super.initState();
    unawaited(loadRecentFonts());
    mapping=widget.data.then(_Mapping.fromData).then((data){
      if (mounted) {
        setState(() {
          loaded = data;
          slots = copy(data.saved ?? data.automatic);
          if (!data.verified && !clean && widget.save != null) {
            for (final row in slots.where(requiresVerticalUid)) {
              row['rotation']=-90;
            }
            slots = GlobalIdCardReview.fitOutputRegions(
              data.pages, slots, minimumOnly: true,
            );
          }
          revision = data.revision;
          manual = !data.verified && widget.save != null;
          if (data.editingPublished) {
            selected = slots.indexWhere((row)=>row['side']==side&&row['key']=='schoolName');
            if (validSelection) field = 'schoolName';
          }
          scheduleValidation();
        });
        if(clean) unawaited(loadRememberedSizes());
      }
      return data;
    });
  }
  static List<Map<String,dynamic>> copy(List<Map<String,dynamic>> input)=>input.map((r)=>Map<String,dynamic>.from(r)).toList();
  double n(Map<String,dynamic> row,String key)=>(row[key] as num?)?.toDouble()??0;
  String label(Object? key)=>labels[key]??(key==null?'Unclassified':key.toString());
  bool get validSelection=>selected>=0&&selected<slots.length&&slots[selected]['side']==side;
  Map<String,dynamic>? get selection=>validSelection?slots[selected]:null;
  Color color(Map<String,dynamic> row,bool verified)=>verified?Colors.green.shade700:
    row['key']==''||row['roleConfidence']=='low'?Colors.orange.shade800:row['manual']==true?Colors.blue.shade700:Colors.red.shade700;
  List<String> get checklist=>[
    'schoolName','logo','photo',widget.kind=='studentId'?'confirmedUniversalStudentUid':'employeeId','qr','name',
    if(widget.kind=='studentId')...['parentName','dob','class','rollNo']else...['designation',if(widget.kind=='teacherId')'subject'],
    'contact','address','signature','seal',
  ];
  void checkpoint(){
    undo.add(copy(slots));if(undo.length>40)undo.removeAt(0);redo.clear();dirty=true;
  }
  void history(bool backward){
    final from=backward?undo:redo,to=backward?redo:undo;
    if(from.isEmpty)return;
    setState((){to.add(copy(slots));slots=from.removeLast();selected=-1;dirty=true;scheduleValidation();});
  }
  void change(void Function() action){setState((){checkpoint();error=null;action();scheduleValidation();});}
  void selectField(String key){
    setState((){
      field=key;selected=slots.indexWhere((r)=>r['side']==side&&r['key']==key);
      shape = selectionShape(selection);
    });
  }
  Rect rect(Map<String,dynamic> r,{String prefix=''})=>Rect.fromLTWH(n(r,prefix+'x'),n(r,prefix+'y'),n(r,prefix+'width'),n(r,prefix+'height'));
  bool get imageRole=>GlobalIdCardReview.imageFields.contains(field);
  Offset bound(Offset p,double w,double h)=>Offset(p.dx.clamp(0,w).toDouble(),p.dy.clamp(0,h).toDouble());
  Offset design(Offset p,BoxConstraints c,double w,double h)=>bound(Offset(p.dx*w/c.maxWidth,p.dy*h/c.maxHeight),w,h);
  void setRect(Map<String,dynamic> row,Rect r,{String prefix=''}){
    row.addAll({prefix+'x':r.left,prefix+'y':r.top,prefix+'width':r.width,prefix+'height':r.height});
  }
  void hit(Offset p){
    for(var i=slots.length-1;i>=0;i--){
      if(slots[i]['side']==side&&rect(slots[i]).contains(p)){
        setState((){selected=i;field=slots[i]['key'].toString();shape = selectionShape(slots[i]);});
        return;
      }
    }
  }
  String selectionShape(Map<String, dynamic>? row) {
    if (row == null || row['oval'] != true) return 'rectangle';
    return (n(row, 'width') - n(row, 'height')).abs() < .5 ? 'circle' : 'oval';
  }

  void beginResize(Offset position) {
    if (!validSelection || saving) return;
    setState(() {
      start = position;
      original = rect(slots[selected]);
      dragBefore = copy(slots);
    });
  }

  void resize(_ResizeEdge edge, Offset position, double scaleX, double scaleY,
      double width, double height) {
    final old = original;
    final origin = start;
    if (old == null || origin == null) return;
    final delta = position - origin;
    final dx = delta.dx / scaleX;
    final dy = delta.dy / scaleY;
    final horizontal = edge == _ResizeEdge.left || edge == _ResizeEdge.right;
    final outward = switch (edge) {
      _ResizeEdge.left => -dx,
      _ResizeEdge.right => dx,
      _ResizeEdge.top => -dy,
      _ResizeEdge.bottom => dy,
    };
    final minWidth = math.min(.5, old.width);
    final minHeight = math.min(.5, old.height);
    Rect next;
    if (shape == 'circle' || shape == 'square' || field == 'qr') {
      final center = old.center;
      final maxRadius = math.min(
        math.min(center.dx, width - center.dx),
        math.min(center.dy, height - center.dy),
      );
      if (maxRadius < .25) return;
      final radius = ((horizontal ? old.width : old.height) / 2 + outward)
          .clamp(.25, maxRadius).toDouble();
      next = Rect.fromCircle(center: center, radius: radius);
    } else {
      next = switch (edge) {
        _ResizeEdge.left => Rect.fromLTRB(
          (old.left + dx).clamp(0.0, old.right - minWidth).toDouble(),
          old.top, old.right, old.bottom),
        _ResizeEdge.top => Rect.fromLTRB(old.left,
          (old.top + dy).clamp(0.0, old.bottom - minHeight).toDouble(),
          old.right, old.bottom),
        _ResizeEdge.right => Rect.fromLTRB(old.left, old.top,
          (old.right + dx).clamp(old.left + minWidth, width).toDouble(), old.bottom),
        _ResizeEdge.bottom => Rect.fromLTRB(old.left, old.top, old.right,
          (old.bottom + dy).clamp(old.top + minHeight, height).toDouble()),
      };
    }
    setState(() => dragRect = next);
  }

  Widget resizeHandle(_ResizeEdge edge, Rect bounds, BoxConstraints constraints,
      double width, double height) {
    final scaleX = constraints.maxWidth / width;
    final scaleY = constraints.maxHeight / height;
    final anchor = switch (edge) {
      _ResizeEdge.left => bounds.centerLeft,
      _ResizeEdge.top => bounds.topCenter,
      _ResizeEdge.right => bounds.centerRight,
      _ResizeEdge.bottom => bounds.bottomCenter,
    };
    final horizontal = edge == _ResizeEdge.left || edge == _ResizeEdge.right;
    final handleWidth = math.min(horizontal ? 18.0 : 30.0, constraints.maxWidth);
    final handleHeight = math.min(horizontal ? 30.0 : 18.0, constraints.maxHeight);
    void onStart(DragStartDetails event) => beginResize(event.globalPosition);
    void onUpdate(DragUpdateDetails event) =>
        resize(edge, event.globalPosition, scaleX, scaleY, width, height);
    void onEnd(DragEndDetails event) => end();
    return Positioned(
      key: ValueKey('mapping-resize-${edge.name}'),
      left: (anchor.dx * scaleX - handleWidth / 2)
          .clamp(0.0, constraints.maxWidth - handleWidth).toDouble(),
      top: (anchor.dy * scaleY - handleHeight / 2)
          .clamp(0.0, constraints.maxHeight - handleHeight).toDouble(),
      width: handleWidth,
      height: handleHeight,
      child: Semantics(
        label: 'Resize ${label(field)} from the ${edge.name}',
        child: MouseRegion(
          cursor: horizontal ? SystemMouseCursors.resizeLeftRight
              : SystemMouseCursors.resizeUpDown,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            onHorizontalDragStart: horizontal ? onStart : null,
            onHorizontalDragUpdate: horizontal ? onUpdate : null,
            onHorizontalDragEnd: horizontal ? onEnd : null,
            onHorizontalDragCancel: horizontal ? cancelDrag : null,
            onVerticalDragStart: horizontal ? null : onStart,
            onVerticalDragUpdate: horizontal ? null : onUpdate,
            onVerticalDragEnd: horizontal ? null : onEnd,
            onVerticalDragCancel: horizontal ? null : cancelDrag,
            child: Center(child: Container(
              width: horizontal ? 6 : 22,
              height: horizontal ? 22 : 6,
              decoration: BoxDecoration(
                color: Colors.red.shade700,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: Colors.white),
              ),
            )),
          ),
        ),
      ),
    );
  }

  void begin(Offset p){
    if(saving)return;
    final qrIndex=tool=='mask'?-1:slots.lastIndexWhere((row)=>
      row['side']==side&&row['key']=='qr'&&rect(row).contains(p));
    if(qrIndex>=0){
      setState((){
        selected=qrIndex;
        field='qr';
        shape=selectionShape(slots[qrIndex]);
      });
      original=rect(slots[qrIndex]);
    }else if(tool=='move'){
      if(!validSelection||!rect(slots[selected]).contains(p))hit(p);
      if(!validSelection||!rect(slots[selected]).contains(p))return;
      original=rect(slots[selected]);
    }else if(tool=='mask'){
      if(!validSelection)return;
    }
    setState((){start=p;point=p;dragRect=null;dragBefore=copy(slots);});
  }
  void update(Offset p,double w,double h){
    final origin=start;if(origin==null)return;
    setState((){
      point=p;
      if(original!=null){
        final old=original!,d=p-origin;
        dragRect=Rect.fromLTWH((old.left+d.dx).clamp(0,math.max(0,w-old.width)).toDouble(),
          (old.top+d.dy).clamp(0,math.max(0,h-old.height)).toDouble(),old.width,old.height);
      }else{
        var end=p;
        if(tool=='draw'&&(shape=='square'||shape=='circle'||field=='qr')){
          final dx=p.dx-origin.dx,dy=p.dy-origin.dy;
          final size=math.min(dx.abs(),dy.abs());
          end=Offset(origin.dx+(dx<0?-size:size),origin.dy+(dy<0?-size:size));
        }
        dragRect=Rect.fromPoints(origin,end);
      }
    });
  }
  void end(){
    final r=dragRect;
    if(r==null||r.width<.5||r.height<.5){cancelDrag();return;}
    if(!validSelection&&(tool!='draw'||slots.length>=128)){cancelDrag();return;}
    setState((){
      if(dragBefore!=null){undo.add(dragBefore!);if(undo.length>40)undo.removeAt(0);redo.clear();}
      dirty=true;error=null;
      if(tool=='draw'&&original==null){
        // Replace an existing role on this side, or draw a new role.
        final existing=field.isEmpty||field=='__static'?selected:slots.indexWhere((v)=>v['side']==side&&v['key']==field);
        if(existing>=0&&existing<slots.length&&slots[existing]['side']==side){selected=existing;}
        else{slots.add({'side':side,'key':field});selected=slots.length-1;}
        final row=slots[selected];
        final hasMask=row['sample_x']!=null&&row['sample_width']!=null;
        row['key']=field;row['kind']=GlobalIdCardReview.kind(field);row['oval']=imageRole&&(shape=='circle'||shape=='oval');
        row['manual']=true;row['roleConfidence']='medium';
        if(!hasMask||syncMask)row['sampleOval']=imageRole&&(shape=='circle'||shape=='oval');
        if(GlobalIdCardReview.textFields.contains(field)){
          if(field=='confirmedUniversalStudentUid'&&side=='front'&&r.height>r.width)row['rotation']=-90;
          row['fontSize']??=math.max(6.0,math.min(72.0,(row['rotation']==-90?r.width:r.height)*.8));
          if(field=='address')row['wrap']=true;
        }
        setRect(row,r);if(!hasMask||syncMask)setRect(row,r,prefix:'sample_');
      }else if(validSelection){
        final row=slots[selected];
        if(tool=='mask'){setRect(row,r,prefix:'sample_');row['sampleOval']=shape=='circle'||shape=='oval';}
        else{setRect(row,r);if(syncMask&&row['key']!='qr')setRect(row,r,prefix:'sample_');}
        row['manual']=true;row['roleConfidence']='medium';
      }
      start=null;point=null;original=null;dragRect=null;dragBefore=null;
      scheduleValidation();
    });
  }
  void cancelDrag(){setState((){start=null;point=null;original=null;dragRect=null;dragBefore=null;});}
  int overlaps(){
    final active=slots.where((r)=>r['key']!='__static'&&r['key']!='').toList();var count=0;
    for(var i=0;i<active.length;i++){
      for(final b in active.skip(i+1)){final a=active[i];if((a['key']=='qr'||b['key']=='qr')&&a['side']==b['side']&&rect(a).overlaps(rect(b)))count++;}
    }
    return count;
  }
  Future<void> saveMapping({bool publish=false})async{
    if(widget.save==null||saving||loaded==null)return;
    if(publish && clean && (cleanPackage == null || validating || start != null)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
        validating ? 'Checking the card preview. Try Publish when it finishes.'
          : error ?? 'Finish editing the current box before publishing.',
      )));
      return;
    }
    if(publish && !clean){
      if(!slots.any((r)=>r['key']=='name'&&r['side']=='front')||!slots.any((r)=>r['key']=='qr')){setState(()=>error='Map the front name and authentication QR before publishing.');return;}
      final fitted = GlobalIdCardReview.fitOutputRegions(
        loaded!.pages, slots, minimumOnly: true,
      );
      if (slots.asMap().entries.any((entry) =>
          GlobalIdCardReview.readabilityIssue(entry.value) != null &&
          GlobalIdCardReview.readabilityIssue(fitted[entry.key]) == null)) {
        change(() => slots = fitted);
      }
      final invalid = slots.indexWhere((r) => GlobalIdCardReview.readabilityIssue(r) != null);
      if (invalid >= 0) {
        final row = slots[invalid];
        setState(() {
          manual = true;
          tool = 'resize';
          selected = invalid;
          side = row['side'] as String;
          field = row['key'] as String;
          shape = selectionShape(row);
          error = '${label(field)}: ${GlobalIdCardReview.readabilityIssue(row)!.split(': ').last}';
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final preview = previewKey.currentContext;
          if (preview != null) Scrollable.ensureVisible(preview);
        });
        return;
      }
      if (overlaps() > 0 || slots.any((r) => r['key'] == '' || r['roleConfidence'] == 'low')) {
        setState(() => error = 'Clear QR overlaps and confirm uncertain fields before publication.');
        return;
      }
    }
    if (publish && clean) {
      final version = validationVersion;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Are you sure?'),
          content: Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('Publish "${widget.name}" as a free ID card template?'),
            if(textFitWarnings.isNotEmpty)...[
              const SizedBox(height:12),
              const Text('Long text in these boxes may be shortened with an ellipsis:'),
              for(final warning in textFitWarnings)Text(warning),
            ],
          ]),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Yes, publish'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true || saving || version != validationVersion ||
          cleanPackage == null || start != null) return;
    }
    setState((){saving=true;error=null;});
    try{
      final result=await widget.save!({'sourceSha256':loaded!.sourceSha256,'mappingRevision':revision,'slots':copy(slots)});
      if(!mounted)return;
      setState((){revision=(result['mappingRevision'] as num).toInt();dirty=false;});
      if (publish && clean) {
        await widget.publishClean!(cleanPackage!, loaded!.sourceSha256!, revision);
        await rememberPublishedSizes();
        if (mounted) Navigator.pop(context, 'published');
        return;
      }
      // Return the requested action only after durable mapping ACK. The parent
      // opens the existing clean-artwork and final print verification pipeline.
      if(widget.publish!=null||widget.publishClean!=null){setState(()=>saving=false);Navigator.pop(context,publish?'publish':'draft');return;}
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content:Text('Mapping saved. Publish still requires final review.')));
    }catch(e){if(mounted)setState(()=>error=e.toString());}
    finally{if(mounted)setState(()=>saving=false);}
  }
  Future<void> close()async{
    if(saving)return;
    if(dirty){
      final discard=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('Unsaved mapping changes'),content:const Text('Discard unsaved changes? Your last saved mapping is safe.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Keep editing')),TextButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Discard'))]));
      if(discard!=true||!mounted)return;
    }
    if(mounted)Navigator.pop(context);
  }
  Widget overlay(Map<String,dynamic> row,Rect r,BoxConstraints c,double w,double h,bool verified,{bool ghost=false}){
    final ink=ghost?Colors.blue:!verified&&GlobalIdCardReview.readabilityIssue(row)!=null?Colors.red.shade900:color(row,verified),oval=row['oval']==true;
    return Positioned(left:r.left/w*c.maxWidth,top:r.top/h*c.maxHeight,
      width:r.width/w*c.maxWidth,height:r.height/h*c.maxHeight,
      child:IgnorePointer(child:Container(decoration:BoxDecoration(
        borderRadius:oval?BorderRadius.circular(999):null,
        border:Border.all(color:ink,width:ghost?2.5:1.8),
        color:null),
        clipBehavior:Clip.hardEdge,
        child:ghost ? const SizedBox.shrink() : (GlobalIdCardReview.textFields.contains(row['key']) ||
            GlobalIdCardReview.imageFields.contains(row['key']) || row['key']=='qr')
          ? demoField(row,c.maxWidth/w)
          : Align(alignment:Alignment.topLeft,child:Text(label(row['key']),maxLines:1,overflow:TextOverflow.ellipsis,
              style:TextStyle(fontSize:10,color:ink,backgroundColor:Colors.white))))));
  }
  static const fontNames = IdCardRegion.fontNames;
  static const themeColours = [
    0xFFFFFFFF,0xFFE7E6E6,0xFFADB9CA,0xFF8497B0,0xFF44546A,0xFF222222,0xFF000000,
    0xFFDDEBF7,0xFFBDD7EE,0xFF9DC3E6,0xFF5B9BD5,0xFF2E75B6,0xFF1F4E79,0xFF17365D,
    0xFFE2EFDA,0xFFC6E0B4,0xFFA9D18E,0xFF70AD47,0xFF548235,0xFF375623,0xFF203817,
    0xFFFCE4D6,0xFFF8CBAD,0xFFF4B084,0xFFED7D31,0xFFC55A11,0xFF843C0C,0xFF522506,
  ];
  static const standardColours = [
    0xFFC00000,0xFFFF0000,0xFFFFC000,0xFFFFFF00,0xFF00B050,0xFF00B0F0,0xFF7030A0,
  ];
  late final demoImages = DeveloperGlobalIdPreview.demoImages();
  late final demoValues = {
    ...DeveloperGlobalIdPreview.demoData(widget.kind),
    'confirmedUniversalStudentUid':DeveloperGlobalIdPreview.studentId,
  };

  List<FontVariation>? fontVariations(Object? fontId, {bool bold = false}) {
    final weight = IdCardRegion.variableFontWeight(fontId, bold: bold);
    return weight == null ? null : [FontVariation.weight(weight)];
  }

  static Color _parseHexColor(String hex) {
    final cleaned = hex.startsWith('#') ? hex.substring(1) : hex;
    return Color(0xFF000000 | (int.tryParse(cleaned, radix: 16) ?? 0));
  }

  TextStyle demoStyle(Map<String,dynamic> row,double size) {
    final hex=(row['textColor']??'#000000').toString();
    return TextStyle(color:_parseHexColor(hex),
      fontFamily:IdCardRegion.fontFamilies[row['fontFamily']??'sans'],
      fontFamilyFallback:const ['VidyaNotoBengali','VidyaNotoDevanagari'],
      fontSize:size,height:1.25,
      fontWeight:row['bold']==true?FontWeight.bold:null,
      fontVariations:fontVariations(row['fontFamily'],bold:row['bold']==true),
      fontStyle:row['italic']==true?FontStyle.italic:null,
      decoration:row['underline']==true?TextDecoration.underline:null);
  }

  Widget styleControls(Map<String,dynamic> row){
    void setStyle(String key,Object value) {
      if(!saving&&identical(selection,row)&&row[key]!=value)change((){row[key]=value;row['manual']=true;});
    }
    final hex=(row['textColor']??'#000000').toString();
    final current=fontNames.containsKey(row['fontFamily'])?row['fontFamily'] as String:'sans';
    String colourHex(int value)=>'#${value.toRadixString(16).substring(2).toUpperCase()}';
    String query='';
    final menuHeight = math.min(360.0, MediaQuery.sizeOf(context).height * .6);
    final sorted=fontNames.keys.toList()..sort((a,b)=>fontNames[a]!.toLowerCase().compareTo(fontNames[b]!.toLowerCase()));
    void chooseFont(String id) {
      fontMenuController.close();
      if (!identical(selection, row) || saving) return;
      setStyle('fontFamily', id);
      unawaited(rememberFont(id));
    }
    Widget fontItem(String id)=>ListTile(dense:true,visualDensity:VisualDensity.compact,
      title:Text(fontNames[id]!,style:TextStyle(fontSize:17,fontFamily:IdCardRegion.fontFamilies[id],fontVariations:fontVariations(id))),
      trailing:id==current?const Icon(Icons.check,size:18):null,
      onTap:()=>chooseFont(id));
    Widget section(String title,List<String> ids)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:6),child:Text(title,style:const TextStyle(fontWeight:FontWeight.bold,fontSize:12))),
      for(final id in ids)fontItem(id),
    ]);
    Widget palette(String title,List<int> colours)=>Column(
      crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(title,style:const TextStyle(fontWeight:FontWeight.w600)),
        const SizedBox(height:6),
        SizedBox(width:260,child:Wrap(children:[
          for(final colour in colours) Tooltip(message:colourHex(colour),child:InkWell(
            onTap:(){colourMenuController.close();setStyle('textColor',colourHex(colour));},
            child:Container(width:24,height:24,margin:const EdgeInsets.all(1),
              decoration:BoxDecoration(color:Color(colour),border:Border.all(color:Colors.grey)),
              child:hex.toUpperCase()==colourHex(colour)
                ? Icon(Icons.check,size:16,color:Color(colour).computeLuminance()>.45?Colors.black:Colors.white)
                : null),
          )),
        ])),
      ]);
    return DecoratedBox(decoration:BoxDecoration(
      border:Border.all(color:Theme.of(context).dividerColor),borderRadius:BorderRadius.circular(8)),
      child:Padding(padding:const EdgeInsets.all(4),child:SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(
        mainAxisSize:MainAxisSize.min,children:[
          MenuAnchor(controller:fontMenuController,menuChildren:[
            SizedBox(width:300,height:menuHeight,child:StatefulBuilder(builder:(ctx,refresh){
              final filtered=sorted.where((id)=>fontNames[id]!.toLowerCase().contains(query.toLowerCase())).toList();
              return Column(children:[
                Padding(padding:const EdgeInsets.all(8),child:TextField(autofocus:true,
                  decoration:const InputDecoration(isDense:true,prefixIcon:Icon(Icons.search),hintText:'Search fonts'),
                  onChanged:(value) {
                    refresh(()=>query=value.trim());
                    if (fontListScroll.hasClients) fontListScroll.jumpTo(0);
                  },
                  onSubmitted: (_) {
                    if (query.isEmpty || filtered.isEmpty) return;
                    final match = filtered.firstWhere(
                      (id)=>fontNames[id]!.toLowerCase()==query.toLowerCase(),
                      orElse:()=>filtered.first,
                    );
                    chooseFont(match);
                  })),
                Expanded(child:Scrollbar(controller:fontListScroll,thumbVisibility:true,
                  child:ListView(controller:fontListScroll,primary:false,children:[
                  if(query.isEmpty)...[
                    section('Theme Fonts',['sans','serif','mono','noto-bengali','noto-devanagari']),
                    if(recentFonts.isNotEmpty)...[const Divider(height:1),section('Recently Used Fonts',recentFonts)],
                    const Divider(height:1),
                  ],
                  section('All Fonts',filtered),
                  if(filtered.isEmpty)const Padding(padding:EdgeInsets.all(12),child:Text('No matching fonts')),
                ]))),
              ]);
            })),
          ],builder:(ctx,controller,child)=>SizedBox(width:170,child:OutlinedButton(
            onPressed:saving?null:(){if(controller.isOpen){controller.close();}else{controller.open();}},
            child:Row(children:[Expanded(child:Text(fontNames[current]!,maxLines:1,overflow:TextOverflow.ellipsis,
              style:TextStyle(fontFamily:IdCardRegion.fontFamilies[current],fontVariations:fontVariations(current)))),const Icon(Icons.arrow_drop_down)])))),
          const SizedBox(width:6),
          SizedBox(width:64,child:TextFormField(
            key:ValueKey((identityHashCode(row), row['fontSize'])),
            initialValue:((row['fontSize'] as num?)??GlobalIdCardReview.defaultTextSize(row)).toString(),
            enabled:!saving,decoration:const InputDecoration(labelText:'Size',isDense:true),
            keyboardType:const TextInputType.numberWithOptions(decimal:true),
            validator:(value) {
              final size=double.tryParse(value??'');
              return size!=null&&size.isFinite&&size>=6&&size<=72?null:'6–72';
            },
            autovalidateMode:AutovalidateMode.onUserInteraction,
            onFieldSubmitted:(value) {
              final size=double.tryParse(value);
              if(size!=null&&size.isFinite&&size>=6&&size<=72)setStyle('fontSize',size);
            })),
          PopupMenuButton<int>(
            tooltip:'Choose text size',enabled:!saving,
            icon:const Icon(Icons.arrow_drop_down),
            constraints:const BoxConstraints(minWidth:64,maxHeight:360),
            onSelected:(size)=>setStyle('fontSize',size),
            itemBuilder:(_)=>[
              for(final size in [6,7,8,9,10,11,12,14,16,18,20,22,24,26,28,36,48,72])
                PopupMenuItem(value:size,height:32,child:Text('$size')),
            ]),
          for(final entry in {'bold':Icons.format_bold,'italic':Icons.format_italic,'underline':Icons.format_underlined}.entries)
            IconButton(isSelected:row[entry.key]==true,tooltip:entry.key,visualDensity:VisualDensity.compact,
              selectedIcon:Icon(entry.value,color:Theme.of(context).colorScheme.primary),icon:Icon(entry.value),
              onPressed:saving?null:()=>setStyle(entry.key,row[entry.key]!=true)),
          PopupMenuButton<String>(
            tooltip:'Change case',
            enabled:!saving&&IdCardRegion.canChangeCase(row['key']),
            initialValue:row['textCase'] as String? ?? 'original',
            onSelected:(value)=>setStyle('textCase',value),
            child:const Padding(padding:EdgeInsets.symmetric(horizontal:8,vertical:8),
              child:Row(mainAxisSize:MainAxisSize.min,children:[
                Text('Aa',style:TextStyle(fontWeight:FontWeight.w600,fontSize:18)),
                Icon(Icons.arrow_drop_down,size:18),
              ])),
            itemBuilder:(_)=>const [
              PopupMenuItem(value:'original',child:Text('Original case')),
              PopupMenuItem(value:'upper',child:Text('UPPERCASE')),
              PopupMenuItem(value:'lower',child:Text('lowercase')),
            ]),
          MenuAnchor(controller:colourMenuController,menuChildren:[
            Padding(padding:const EdgeInsets.all(12),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
              palette('Theme Colors',themeColours),const SizedBox(height:12),palette('Standard Colors',standardColours),
            ])),
          ],builder:(ctx,controller,child)=>OutlinedButton.icon(
            icon:Column(mainAxisSize:MainAxisSize.min,children:[const Text('A',style:TextStyle(fontWeight:FontWeight.bold,fontSize:18)),
              Container(width:20,height:4,decoration:BoxDecoration(color:_parseHexColor(hex),border:Border.all(color:Colors.grey)))]),
            label:const Row(mainAxisSize:MainAxisSize.min,children:[Text('Text Colour'),Icon(Icons.arrow_drop_down)]),
            onPressed:saving?null:(){if(controller.isOpen){controller.close();}else{controller.open();}})),
        ]))));
  }

  Widget demoField(Map<String,dynamic> row,double scale){
    final key=row['key'];
    if(key=='qr')return FittedBox(child:SizedBox.square(dimension:120,child:QrImageView(
      data:DeveloperGlobalIdPreview.qr,backgroundColor:Colors.white,
      padding:EdgeInsets.all(IdCardLayout.qrPadding(DeveloperGlobalIdPreview.qr,120)))));
    final asset=demoImages[key];
    if(asset!=null){
      final image=Image.memory(asset,fit:key=='photo'?BoxFit.cover:BoxFit.contain);
      return row['oval']==true?ClipOval(child:image):image;
    }
    final value=IdCardRegion.applyTextCase(demoValues[key]?.toString()??label(key),row['textCase'],key);
    final rotated=row['rotation']==-90;
    final padding=(row['padding'] as num?)?.toDouble()??0;
    final height=n(row,rotated?'width':'height')-2*padding;
    final wrap=key!='confirmedUniversalStudentUid'&&(row['wrap']==true||key=='address');
    final maxLines=wrap?math.min(4,math.max(2,(height/7.5).floor())):1;
    final requested=((row['fontSize'] as num?)??GlobalIdCardReview.defaultTextSize(row)).toDouble();
    final align=row['align']=='center'?TextAlign.center:row['align']=='right'?TextAlign.right:TextAlign.left;
    final alignment=align==TextAlign.center?Alignment.center:align==TextAlign.right?Alignment.centerRight:Alignment.centerLeft;
    final uid=key=='confirmedUniversalStudentUid';
    final content=Text(value,textAlign:align,maxLines:maxLines,softWrap:wrap,
      overflow:uid?TextOverflow.visible:TextOverflow.clip,style:demoStyle(row,requested*scale));
    // Never clip the demo identity in a narrow or rotated mapping box.
    // The chosen size remains the requested maximum; print validation still
    // rejects geometry that cannot fit readable text at the minimum size.
    final text=uid
        ? FittedBox(fit:BoxFit.scaleDown,alignment:alignment,child:content)
        : Align(alignment:alignment,child:content);
    return Padding(padding:EdgeInsets.all(padding*scale),child:rotated?RotatedBox(quarterTurns:3,child:text):text);
  }

  Future<void> _editExactBox(Map<String,dynamic> row) async {
    final xCtrl=TextEditingController(text:n(row,'x').toStringAsFixed(1));
    final yCtrl=TextEditingController(text:n(row,'y').toStringAsFixed(1));
    final wCtrl=TextEditingController(text:n(row,'width').toStringAsFixed(1));
    final hCtrl=TextEditingController(text:n(row,'height').toStringAsFixed(1));
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text('Set Coordinates • ${label(row['key']?.toString()??'')}'),
      content:SizedBox(width:320,child:Column(mainAxisSize:MainAxisSize.min,children:[
        Row(children:[
          Expanded(child:TextField(controller:xCtrl,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'X'))),
          const SizedBox(width:10),
          Expanded(child:TextField(controller:yCtrl,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Y'))),
        ]),
        const SizedBox(height:10),
        Row(children:[
          Expanded(child:TextField(controller:wCtrl,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Width'))),
          const SizedBox(width:10),
          Expanded(child:TextField(controller:hCtrl,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Height'))),
        ]),
      ])),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Apply')),
      ],
    ));
    final nx=double.tryParse(xCtrl.text.trim()),ny=double.tryParse(yCtrl.text.trim());
    final nw=double.tryParse(wCtrl.text.trim()),nh=double.tryParse(hCtrl.text.trim());
    xCtrl.dispose();yCtrl.dispose();wCtrl.dispose();hCtrl.dispose();
    if(ok!=true||nx==null||ny==null||nw==null||nh==null||nw<=0||nh<=0)return;
    change((){row['x']=nx;row['y']=ny;row['width']=nw;row['height']=nh;row['manual']=true;});
  }

  Widget controls(){
    final row=selection;
    final remembered=rememberedSizes[sizeKey(row??{'key':field})];
    final roles=['', '__static',...checklist,'email',...GlobalIdCardReview.textFields,...GlobalIdCardReview.imageFields,'qr'].toSet().toList();
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Wrap(spacing:8,runSpacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[
        SizedBox(width:220,child:DropdownButtonFormField<String>(value:roles.contains(field)?field:'logo',isExpanded:true,
          decoration:const InputDecoration(labelText:'Field to select',isDense:true),
          items:[for(final role in roles)DropdownMenuItem(value:role,child:Text(label(role)))],onChanged:saving?null:(v)=>selectField(v!))),
        for(final t in ['draw','move','resize',if(!clean)'mask'])ChoiceChip(label:Text({'draw':'Draw','move':'Move','resize':'Resize','mask':'Sample mask'}[t]!),
          selected:tool==t,onSelected:saving?null:(_)=>setState(()=>tool=t)),
        IconButton(tooltip:'Undo',onPressed:saving||undo.isEmpty?null:()=>history(true),icon:const Icon(Icons.undo)),
        IconButton(tooltip:'Redo',onPressed:saving||redo.isEmpty?null:()=>history(false),icon:const Icon(Icons.redo)),
        for(final z in const [1.0,1.5,2.0])ChoiceChip(
          label:Text('${z==z.toInt()?z.toInt():z}x'),
          selected:previewZoom==z,
          onSelected:saving?null:(_)=>setState(()=>previewZoom=z),
        ),
        TextButton(onPressed:saving?null:()=>change((){slots=copy(loaded!.automatic);selected=-1;}),child:const Text('Reset to automatic')),
        if(!clean) TextButton.icon(onPressed:saving?null:()=>change((){slots=GlobalIdCardReview.fitOutputRegions(loaded!.pages,slots);selected=-1;}),icon:const Icon(Icons.fit_screen),label:const Text('Fit readable text boxes')),
      ]),
      Wrap(spacing:8,runSpacing:4,crossAxisAlignment:WrapCrossAlignment.center,children:[
        for(final s in ['rectangle','square',if(imageRole)...['circle','oval']])ChoiceChip(label:Text(s[0].toUpperCase()+s.substring(1)),
          selected:shape==s,onSelected:saving?null:(_){setState(()=>shape=s);if(row!=null&&imageRole)change((){row['oval']=s=='circle'||s=='oval';row['manual']=true;});}),
        if(row!=null)...[
          TextButton.icon(onPressed:saving?null:()=>change((){row['roleConfidence']='medium';row['manual']=true;}),icon:const Icon(Icons.check),label:const Text('Confirm selection')),
          TextButton.icon(onPressed:saving?null:()=>_editExactBox(row),icon:const Icon(Icons.tune),label:const Text('Set X/Y/W/H')),
          TextButton.icon(onPressed:saving?null:(){
            final peers=slots.where((s)=>!identical(s,row)&&s['side']==side&&GlobalIdCardReview.textFields.contains(s['key'])).toList();
            if(peers.isEmpty)return;
            change((){row['x']=peers.first['x'];row['manual']=true;});
          },icon:const Icon(Icons.format_align_left),label:const Text('Align Left')),
          TextButton.icon(onPressed:saving?null:()=>change((){slots.removeAt(selected);selected=-1;}),icon:const Icon(Icons.delete_outline),label:const Text('Remove selection')),
          if(row['key']=='')...[
            DropdownButton<String>(value:assignRole,items:[for(final role in roles.where((v)=>v.isNotEmpty&&v!='__static'))DropdownMenuItem(value:role,child:Text(label(role)))],
              onChanged:saving?null:(v)=>setState(()=>assignRole=v!)),
            TextButton(onPressed:saving?null:()=>change((){
              if(slots.any((s)=>!identical(s,row)&&s['side']==side&&s['key']==assignRole)){error='That field already exists. Remove or redraw it.';return;}
              row['key']=assignRole;row['kind']=GlobalIdCardReview.kind(assignRole);row['roleConfidence']='medium';row['manual']=true;field=assignRole;
            }),child:const Text('Assign role')),
          ],
          if(row['key']=='')TextButton(onPressed:saving?null:()=>change((){row['key']='__static';row['roleConfidence']='medium';row['manual']=true;}),child:const Text('Keep as decoration')),
        ],
      ]),
      if(!clean) for(final r in slots.where((r)=>GlobalIdCardReview.readabilityIssue(r)!=null))
        Text(GlobalIdCardReview.readabilityIssue(r)!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
      if(row!=null&&tool=='mask')FilterChip(label:const Text('Oval sample removal'),selected:row['sampleOval']==true,onSelected:saving?null:(v)=>change((){row['sampleOval']=v;shape=v?'oval':'rectangle';})),
      if(!clean&&(tool=='move'||tool=='resize'))CheckboxListTile(contentPadding:EdgeInsets.zero,dense:true,value:syncMask,
        onChanged:saving?null:(v)=>setState(()=>syncMask=v==true),title:const Text('Move sample-removal mask with the selection')),
      if(row!=null&&GlobalIdCardReview.textFields.contains(row['key']))Wrap(spacing:8,runSpacing:4,crossAxisAlignment:WrapCrossAlignment.center,children:[
        FilterChip(label:const Text('Vertical text'),selected:row['rotation']==-90,onSelected:saving||requiresVerticalUid(row)?null:(v)=>change((){row['rotation']=v?-90:0;row['manual']=true;})),
        FilterChip(label:const Text('Wrap text'),selected:row['wrap']==true,onSelected:saving?null:(v)=>change((){row['wrap']=v;row['manual']=true;})),
        DropdownButton<String>(value:row['align'] as String? ?? 'left',items:[for(final v in ['left','center','right'])DropdownMenuItem(value:v,child:Text(v))],
          onChanged:saving?null:(v)=>change((){row['align']=v;row['manual']=true;})),
      ]),
      if(clean&&remembered!=null)
        Text('Last published size for ${label(field)}: ${remembered.width.toStringAsFixed(1)} × ${remembered.height.toStringAsFixed(1)} design units'),
      Text(tool=='draw'?'Choose a field and drag its area. Drag the existing QR to move it.':tool=='mask'?'Draw the original sample area to erase, independently of the output field.':tool=='move'?'Select a field and drag to move it.':'Select a field and drag one of its four edge handles to resize.'),
    ]);
  }
  @override Widget build(BuildContext context)=>PopScope(canPop:!saving&&!dirty,child:AlertDialog(
    title:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
      Text(loaded?.editingPublished==true?'Edit Mapping':'Track Mapping Data'),
      if(clean) Text(
        validating ? 'Checking the card preview…' :
        error ?? 'Review the demo card before publishing.',
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: error!=null&&!validating ? Theme.of(context).colorScheme.error : null,
        ),
      ),
    ]),
    content:SizedBox(width:860,child:FutureBuilder<_Mapping>(future:mapping,builder:(ctx,snapshot){
      if(snapshot.hasError)return const Text('Mapping data unavailable. Refresh the library and retry.');
      if(!snapshot.hasData)return const SizedBox(height:180,child:Center(child:CircularProgressIndicator()));
      final data=snapshot.data!;
      final current=data.pages.firstWhere((p)=>p['side']==side,orElse:()=>data.pages.first);
      final active=current['side'].toString(),w=n(current,'canvasWidth'),h=n(current,'canvasHeight');
      final shown=manual?slots:(data.saved??data.automatic);
      final visible=shown.where((r)=>r['side']==active&&r['key']!='__static').toList();
      final tracked=shown.where((r)=>r['key']!=''&&r['key']!='__static'&&r['roleConfidence']!='low').map((r)=>r['key']).toSet();
      final tentative=shown.where((r)=>r['roleConfidence']=='low').map((r)=>r['key']).toSet();
      final uncertain=shown.where((r)=>r['key']==''||r['roleConfidence']=='low').length;
      bool found(String key)=>tracked.contains(key);
      final image=data.images[active],editable=!data.verified&&widget.save!=null;
      final failed=visible.where((r)=>r['key']==failedRole&&r['side']==failedSide).firstOrNull;
      final errorGuide=clean&&failed!=null?suggestedBox(failed,current):null;
      final selectedRow=selection;
      final remembered=selectedRow==null?null:rememberedSizes[sizeKey(selectedRow)];
      final rememberedGuide=clean&&selectedRow!=null&&remembered!=null
          ?suggestedBox(selectedRow,current,remembered:remembered):null;
      final guide=errorGuide??rememberedGuide;
      return SingleChildScrollView(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(widget.name,style:Theme.of(context).textTheme.titleMedium),
        Text(data.verified?'Approved template mapping • read only':manual&&revision>0?'Saved draft mapping • not published':'Automatic detection candidates • not yet approved'),
        if(!data.verified&&revision>0&&!manual)const Text('Saved corrections are available in Manual Mapping.'),
        if(editable&&!clean)...[
          const SizedBox(height:8),
          Wrap(spacing:8,children:[
            ChoiceChip(label:const Text('Automatic Mapping'),selected:!manual,onSelected:saving?null:(_)=>setState(()=>manual=false)),
            ChoiceChip(label:const Text('Manual Mapping'),selected:manual,onSelected:saving?null:(_)=>setState(()=>manual=true)),
          ]),
        ],
        Text(checklist.where(found).length.toString()+' / '+checklist.length.toString()+' reference fields located • '+uncertain.toString()+' uncertain candidates'),
        if(data.category!=null)Text('Detected category: '+({'studentId':'Student','teacherId':'Teacher','otherStaffId':'Other Staff'}[data.category]??data.category!)),
        Wrap(spacing:8,children:[for(final p in data.pages)ChoiceChip(label:Text(p['side']=='front'?'Front':'Back'),selected:active==p['side'],
          onSelected:saving?null:(_)=>setState((){side=p['side'].toString();selected=-1;}))]),
        if(manual&&editable)controls(),
        const SizedBox(height:8),
        if(manual&&editable&&selectedRow!=null&&GlobalIdCardReview.textFields.contains(selectedRow['key']))...[
          styleControls(selectedRow),const SizedBox(height:8),
        ],
        if(image!=null&&w>0&&h>0)Center(child:SingleChildScrollView(
          scrollDirection:Axis.horizontal,
          child:ConstrainedBox(
          constraints:BoxConstraints(maxWidth:math.min(860.0*previewZoom,MediaQuery.sizeOf(context).height*.48*previewZoom*w/h)),
          child:AspectRatio(key:previewKey,aspectRatio:w/h,child:LayoutBuilder(builder:(ctx,c)=>GestureDetector(
          behavior:HitTestBehavior.opaque,dragStartBehavior:DragStartBehavior.down,
          onTapUp:manual&&!saving?(e)=>hit(design(e.localPosition,c,w,h)):null,
          onPanStart:manual&&!saving&&tool!='resize'?(e)=>begin(design(e.localPosition,c,w,h)):null,
          onPanUpdate:manual&&!saving&&tool!='resize'?(e)=>update(design(e.localPosition,c,w,h),w,h):null,
          onPanEnd:manual&&!saving&&tool!='resize'?(_)=>end():null,onPanCancel:manual&&!saving&&tool!='resize'?cancelDrag:null,
          child:Stack(clipBehavior:Clip.hardEdge,fit:StackFit.expand,children:[
            Image.memory(image,fit:BoxFit.fill),
            for(final row in visible.where((r)=>n(r,'width')>0&&n(r,'height')>0))
              overlay(row,
                original!=null&&tool!='resize'&&identical(row,selectedRow)?dragRect??rect(row):rect(row),
                c,w,h,data.verified),
            if(guide!=null)sizeGuide(guide,errorGuide!=null?failedRole:selectedRow?['key'],c,w,h),
            if(manual&&validSelection&&dragRect==null)overlay(slots[selected],rect(slots[selected]),c,w,h,false,ghost:true),
            if(manual&&tool=='mask'&&validSelection&&slots[selected]['sample_x']!=null)
              overlay({'key':'Sample mask','oval':slots[selected]['sampleOval']==true},rect(slots[selected],prefix:'sample_'),c,w,h,false,ghost:true),
            if(dragRect!=null&&(original==null||tool=='resize'))overlay({'key':field,'oval':shape=='circle'||shape=='oval'},dragRect!,c,w,h,false,ghost:true),
            if (manual && !saving && tool == 'resize' && validSelection)
              for (final edge in _ResizeEdge.values)
                resizeHandle(edge, dragRect ?? rect(slots[selected]), c, w, h),
          ]))))))),
        const SizedBox(height:12),
        Text('Field tracking',style:Theme.of(context).textTheme.titleSmall),
        Wrap(spacing:6,runSpacing:4,children:[for(final key in checklist)ActionChip(
          onPressed:manual&&editable&&!saving?()=>selectField(key):null,
          label:Text(label(key)+(found(key)?'':tentative.contains(key)?' · Uncertain':' · Not found')),
          avatar:Icon(found(key)?Icons.check_circle_outline:Icons.help_outline,size:17,color:found(key)?(data.verified?Colors.green.shade700:Colors.red.shade700):Colors.orange.shade800))]),
        if(manual&&overlaps()>0)Text(overlaps().toString()+' QR overlaps. Keep the QR box clear before publication.',style:TextStyle(color:Theme.of(context).colorScheme.error)),
        const Text('Red: automatic • Blue: manual • Orange: uncertain • Green: approved. Missing fields may not exist in this design.'),
        if(!clean) ExpansionTile(title:const Text('Mapping coordinates'),children:[
          for(final row in visible)ListTile(dense:true,title:Text(label(row['key'])),onTap:manual?()=>hit(rect(row).center):null,
            subtitle:Text('X '+n(row,'x').toStringAsFixed(1)+' • Y '+n(row,'y').toStringAsFixed(1)+' • W '+n(row,'width').toStringAsFixed(1)+' • H '+n(row,'height').toStringAsFixed(1))),
        ]),
        // Published edits already have the live editable card above. Keep the
        // rendered demo for validation, but do not display a second card here.
        if(clean && !data.editingPublished && demoPreview != null) ...[
          Image.memory(demoPreview!, key:const ValueKey('mapping-final-demo-preview'), fit: BoxFit.contain),
        ],
        if(!clean&&error!=null)Text(error!,style:TextStyle(color:Theme.of(context).colorScheme.error)),
        if(clean&&failed!=null&&errorGuide==null)
          Text('${label(failedRole)}: no room for the suggested size. You can resize or move the box manually.'),
        if(saving||validating)const LinearProgressIndicator(),
      ]));
    })),
    actions:[TextButton(onPressed:saving?null:close,child:const Text('Close')),
      if(widget.save!=null&&loaded?.verified==false)...[
        OutlinedButton(onPressed:saving?null:()=>saveMapping(),child:Text(widget.publish!=null||widget.publishClean!=null?'Save Draft':'Save Mapping')),
        if(widget.publish!=null||widget.publishClean!=null)
          FilledButton(
            onPressed: saving ? null : ()=>saveMapping(publish:true),
            child: Text(loaded?.editingPublished==true?'Publish Changes':'Publish'),
          ),
      ]]));
}
class _Mapping{
  _Mapping(this.verified,this.pages,this.automatic,this.images,this.category,this.saved,this.sourceSha256,this.revision,{this.cleanTemplate=false,this.editingPublished=false});
  final bool cleanTemplate,editingPublished;
  final bool verified;
  final List<Map<String,dynamic>> pages,automatic;
  final List<Map<String,dynamic>>? saved;
  final Map<String,Uint8List> images;
  final String? category,sourceSha256;
  final int revision;
  static _Mapping fromData(Map<String,dynamic> raw){
    final rasters=Map<String,dynamic>.from(raw['rasters'] as Map);
    final images=<String,Uint8List>{for(final e in rasters.entries)e.key:base64Decode(e.value as String)};
    if(raw['mode']=='verified'){
      final manifest=Map<String,dynamic>.from(raw['manifest'] as Map);
      final pages=[for(final side in images.keys)<String,dynamic>{'side':side,'canvasWidth':manifest['canvasWidth'],'canvasHeight':manifest['canvasHeight'],'printWidthMm':manifest['printWidthMm'],'printHeightMm':manifest['printHeightMm']}];
      final slots=(manifest['regions'] as List).map((r)=>Map<String,dynamic>.from(r as Map)).toList();
      for(final row in slots)row['oval']=row['shape']=='oval';
      if(raw['editPublished']==true){
        final saved=(raw['manualSlots'] as List?)?.map((r)=>Map<String,dynamic>.from(r as Map)).toList();
        return _Mapping(false,pages,slots,images,null,saved,raw['sourceSha256'] as String?,
          (raw['mappingRevision'] as num?)?.toInt()??0,cleanTemplate:true,editingPublished:true);
      }
      return _Mapping(true,pages,slots,images,null,null,null,0);
    }
    final analysis=Map<String,dynamic>.from(raw['analysis'] as Map);
    final pages=(analysis['pages'] as List).map((r)=>Map<String,dynamic>.from(r as Map)).toList();
    if(pages.isEmpty)throw const FormatException('No analyzed pages');
    final saved=(raw['manualSlots'] as List?)?.map((r)=>Map<String,dynamic>.from(r as Map)).toList();
    return _Mapping(false,pages,analysis['cleanTemplate']==true?GlobalIdCardReview.cleanTemplateSlots(pages):GlobalIdCardReview.detectSlots(pages,images),images,(analysis['category'] as Map?)?['kind']?.toString(),saved,raw['sourceSha256'] as String?,(raw['mappingRevision'] as num?)?.toInt()??0,cleanTemplate:analysis['cleanTemplate']==true);
  }
}
