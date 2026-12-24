import 'dart:typed_data';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:saarthi_ai/developer/developer_global_id_mapping_tracker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:qr/qr.dart';
import 'package:saarthi_ai/id_card/id_card_manifest.dart';
import 'package:saarthi_ai/id_card/global_id_card_review.dart';
void main(){
  test('only a decoded QR candidate gets the QR role, not its sample contents',(){
    final code=QrImage(QrCode.fromData(data:'synthetic-example',errorCorrectLevel:QrErrorCorrectLevel.M));
    final size=(code.moduleCount+8)*8;
    final source=img.Image(width:size,height:size,numChannels:4);
    img.fill(source,color:img.ColorRgba8(255,255,255,255));
    for(var y=0;y<code.moduleCount;y++)for(var x=0;x<code.moduleCount;x++)if(code.isDark(y,x)){
      img.fillRect(source,x1:(x+4)*8,y1:(y+4)*8,x2:(x+5)*8-1,y2:(y+5)*8-1,color:img.ColorRgba8(0,0,0,255));
    }
    final row=<String,dynamic>{'side':'front','key':'','kind':'image','x':0,'y':0,'width':size,'height':size};
    GlobalIdCardReview.suggestQr([{'side':'front','canvasWidth':size,'canvasHeight':size}],[row],{'front':Uint8List.fromList(img.encodePng(source))});
    expect(row['key'],'qr');expect(row.values.contains('synthetic-example'),false);
  });
  final manifest=IdCardManifest.fromJson({'version':1,'id':'gid-test','canvasWidth':200,'canvasHeight':100,
    'printWidthMm':100,'printHeightMm':50,'regions':[{'key':'name','side':'front','kind':'text','x':40,'y':20,'width':60,'height':20}]});
  test('smooth gradient cleanup is explicit and preserves exterior pixels',(){
    final source=img.Image(width:400,height:200,numChannels:4);
    for(final p in source){p..r=(p.x*.4).round()..g=(p.y*.5).round()..b=100..a=255;}
    final expected=source.getPixel(100,50).r.toInt();
    img.fillRect(source,x1:90,y1:45,x2:180,y2:70,color:img.ColorRgba8(255,255,255,255));
    final bytes=Uint8List.fromList(img.encodePng(source));
    expect(()=>GlobalIdCardReview.cleanFlatRegions(bytes,manifest,'front'),throwsFormatException);
    final cleaned=img.decodePng(GlobalIdCardReview.cleanFlatRegions(bytes,manifest,'front',allowSmoothGradient:true))!;
    expect(cleaned.getPixel(100,50).r,closeTo(expected,1));
    expect(cleaned.getPixel(5,5).r,source.getPixel(5,5).r);
    source.setPixelRgba(78,38,255,255,255,255);
    expect(()=>GlobalIdCardReview.cleanFlatRegions(Uint8List.fromList(img.encodePng(source)),manifest,'front',allowSmoothGradient:true),throwsFormatException);
  });
  test('source mask can be separate from enlarged output field',(){
    final source=img.Image(width:400,height:200,numChannels:4);
    img.fill(source,color:img.ColorRgba8(255,255,255,255));
    img.fillRect(source,x1:90,y1:45,x2:180,y2:70,color:img.ColorRgba8(20,30,40,255));
    source.setPixelRgba(250,50,90,100,110,255);
    final bytes=Uint8List.fromList(img.encodePng(source));
    final moved=IdCardManifest.fromJson({'version':1,'id':'gid-test','canvasWidth':200,'canvasHeight':100,
      'printWidthMm':100,'printHeightMm':50,'regions':[{'key':'name','side':'front','kind':'text','x':105,'y':20,'width':80,'height':20}]});
    final masks=[<String,dynamic>{'side':'front','key':'name','x':40,'y':20,'width':60,'height':20}];
    final result=img.decodePng(GlobalIdCardReview.cleanFlatRegions(bytes,moved,'front',sampleMasks:masks))!;
    expect(result.getPixel(100,50).r,255);
    expect(result.getPixel(250,50).r,90);
  });
  test('clean companion preserves complex pattern and rejects exterior artwork changes',(){
    final clean=img.Image(width:400,height:200,numChannels:4);
    for(final p in clean){p..r=(p.x%9)*20..g=(p.y%7)*30..b=100..a=255;}
    final filled=img.Image.from(clean);
    img.fillRect(filled,x1:90,y1:45,x2:180,y2:70,color:img.ColorRgba8(255,255,255,255));
    Uint8List png(img.Image v)=>Uint8List.fromList(img.encodePng(v));
    final masks=[<String,dynamic>{'side':'front','key':'name','x':40,'y':20,'width':60,'height':20}];
    final result=img.decodePng(GlobalIdCardReview.verifyCleanCompanion(png(filled),png(clean),manifest,'front',masks))!;
    expect(result.getPixel(100,50).r,clean.getPixel(100,50).r);
    expect(result.getPixel(5,5).g,filled.getPixel(5,5).g);
    expect(()=>GlobalIdCardReview.verifyCleanCompanion(png(filled),png(filled),manifest,'front',masks),throwsFormatException);
    clean.setPixelRgba(5,5,255,255,255,255);
    expect(()=>GlobalIdCardReview.verifyCleanCompanion(png(filled),png(clean),manifest,'front',masks),throwsFormatException);
  });
  test('flat sample region is removed without changing original or other artwork',(){
    final source=img.Image(width:400,height:200,numChannels:4);
    img.fill(source,color:img.ColorRgba8(255,255,255,255));
    img.fillRect(source,x1:90,y1:45,x2:180,y2:70,color:img.ColorRgba8(20,30,40,255));
    source.setPixelRgba(5,5,70,80,90,255);
    final bytes=Uint8List.fromList(img.encodePng(source)),copy=Uint8List.fromList(bytes);
    final result=img.decodePng(GlobalIdCardReview.cleanFlatRegions(bytes,manifest,'front'))!;
    expect(result.getPixel(100,50).r,255);expect(result.getPixel(5,5).r,70);expect(bytes,copy);
    source.setPixelRgba(78,38,0,0,0,255);
    expect(()=>GlobalIdCardReview.cleanFlatRegions(Uint8List.fromList(img.encodePng(source)),manifest,'front'),throwsFormatException);
  });
  test('automatic patterned repair overwrites the full mask and preserves exterior',(){
    final source=img.Image(width:400,height:200,numChannels:4);
    for(final p in source){p..r=(p.x%9)*20..g=(p.y%7)*30..b=100..a=255;}
    img.fillRect(source,x1:90,y1:45,x2:180,y2:70,color:img.ColorRgba8(255,0,255,255));
    final bytes=Uint8List.fromList(img.encodePng(source)),original=Uint8List.fromList(bytes);
    final masks=[<String,dynamic>{'side':'front','key':'name','x':40,'y':20,'width':60,'height':20}];
    final result=img.decodePng(GlobalIdCardReview.reconstructArtwork(bytes,manifest,'front',masks))!;
    for(var y=38;y<82;y++)for(var x=78;x<202;x++)expect(result.getPixel(x,y).b,100);
    expect(result.getPixel(5,5).r,source.getPixel(5,5).r);
    expect(result.getPixel(5,5).g,source.getPixel(5,5).g);
    expect(bytes,original);
  });
  test('automatic repair refuses masked borders and excessive coverage',(){
    final source=img.Image(width:400,height:200,numChannels:4);
    img.fill(source,color:img.ColorRgba8(255,255,255,255));
    final bytes=Uint8List.fromList(img.encodePng(source));
    expect(()=>GlobalIdCardReview.reconstructArtwork(bytes,manifest,'front',[
      {'side':'front','key':'photo','x':0,'y':20,'width':60,'height':20}
    ]),throwsFormatException);
    expect(()=>GlobalIdCardReview.reconstructArtwork(bytes,manifest,'front',[
      {'side':'front','key':'photo','x':10,'y':10,'width':180,'height':80}
    ]),throwsFormatException);
  });

  test('shared detection tracker keeps candidate geometry and does not mutate analysis',(){
    final pages=[<String,dynamic>{'side':'front','candidates':[{'key':'name','side':'front','x':10,'y':20,'width':30,'height':8}]}];
    final slots=GlobalIdCardReview.detectSlots(pages,{});
    expect(slots.single['key'],'name');
    expect(slots.single['sample_x'],10);
    slots.single['x']=42;
    expect((pages.single['candidates'] as List).single['x'],10);
  });

  testWidgets('tracking an approved card shows actual manifest and only a close action',(tester)async{
    final image=img.Image(width:200,height:100,numChannels:4);
    img.fill(image,color:img.ColorRgba8(255,255,255,255));
    final data=<String,dynamic>{'mode':'verified','rasters':{'front':base64Encode(img.encodePng(image))},
      'manifest':{'canvasWidth':200,'canvasHeight':100,'regions':[{'side':'front','key':'name','x':50,'y':20,'width':80,'height':15}]}};
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:DeveloperGlobalIdMappingTracker(
      name:'Synthetic ID',kind:'studentId',data:Future.value(data)))));
    await tester.pumpAndSettle();
    expect(find.text('Track Mapping Data'),findsOneWidget);
    expect(find.text('Approved template mapping • read only'),findsOneWidget);
    expect(find.text('Close'),findsOneWidget);
    expect(find.text('Publish'),findsNothing);
    expect(find.text('Delete'),findsNothing);
    expect(find.text('1 / 14 reference fields located • 0 uncertain candidates'),findsOneWidget);
  });

  testWidgets('published mapping edit has one active canvas and retains side switching',(tester)async{
    await tester.binding.setSurfaceSize(const Size(1200,1000));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    final image=img.Image(width:200,height:100,numChannels:4);
    img.fill(image,color:img.ColorRgba8(255,255,255,255));
    final front=base64Encode(img.encodePng(image));
    img.fill(image,color:img.ColorRgba8(230,240,250,255));
    final back=base64Encode(img.encodePng(image));
    for(final twoSides in [false,true]){
      final raw=<String,dynamic>{'mode':'verified','editPublished':true,
        'sourceSha256':'synthetic-hash','mappingRevision':1,
        'rasters':{'front':front,if(twoSides)'back':back},
        'manifest':{'canvasWidth':200,'canvasHeight':100,'printWidthMm':100,'printHeightMm':50,
          'regions':[{'side':'front','key':'name','kind':'text','x':50,'y':20,'width':80,'height':15},
            if(twoSides){'side':'back','key':'name','kind':'text','x':50,'y':20,'width':80,'height':15}]}};
      await tester.pumpWidget(MaterialApp(home:Scaffold(body:DeveloperGlobalIdMappingTracker(
        key:ValueKey(twoSides),name:'Synthetic',kind:'teacherId',data:Future.value(raw),
        templateId:'gid-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        save:(_)async=>{'mappingRevision':2},publishClean:(_,__,___)async{}))));
      await tester.pump();
      expect(find.text('Edit Mapping'),findsOneWidget);
      expect(find.text('Publish Changes'),findsOneWidget);
      expect(find.byKey(const ValueKey('mapping-final-demo-preview')),findsNothing);
      final artwork=find.byWidgetPredicate((widget)=>widget is Image&&widget.fit==BoxFit.fill);
      expect(artwork,findsOneWidget);
      expect((tester.widget<Image>(artwork).image as MemoryImage).bytes,orderedEquals(base64Decode(front)));
      if(twoSides){
        await tester.ensureVisible(find.widgetWithText(ChoiceChip,'Back'));
        await tester.tap(find.widgetWithText(ChoiceChip,'Back'));
        await tester.pump();
        expect(artwork,findsOneWidget);
        expect((tester.widget<Image>(artwork).image as MemoryImage).bytes,orderedEquals(base64Decode(back)));
      }else{
        expect(find.widgetWithText(ChoiceChip,'Back'),findsNothing);
      }
      // Dispose before the debounced native PDF validation timer. Rendering and
      // validation are covered by the existing engine/preview regression tests.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }
  });

  test('oval removal masks leave corner decoration untouched',(){
    final source=img.Image(width:400,height:200,numChannels:4);
    img.fill(source,color:img.ColorRgba8(255,255,255,255));
    img.fillCircle(source,x:140,y:60,radius:14,color:img.ColorRgba8(20,30,40,255));
    source.setPixelRgba(84,43,90,100,110,255);
    final masks=[<String,dynamic>{'side':'front','key':'photo','x':40,'y':20,'width':60,'height':20,'oval':true}];
    final result=img.decodePng(GlobalIdCardReview.cleanFlatRegions(Uint8List.fromList(img.encodePng(source)),manifest,'front',sampleMasks:masks))!;
    expect(result.getPixel(140,60).r,255);expect(result.getPixel(84,43).r,90);
  });

  testWidgets('draft action saves mapping and returns only after acknowledgement',(tester)async{
    await tester.binding.setSurfaceSize(const Size(1200,900));
    addTearDown(()=>tester.binding.setSurfaceSize(null));
    final image=img.Image(width:240,height:150,numChannels:4);
    img.fill(image,color:img.ColorRgba8(255,255,255,255));
    final raw=<String,dynamic>{'mode':'private_reference','sourceSha256':'synthetic-hash','mappingRevision':0,
      'rasters':{'front':base64Encode(img.encodePng(image))},
      'analysis':{'pages':[{'side':'front','canvasWidth':240,'canvasHeight':150,'candidates':[]}]}};
    Map<String,dynamic>? saved;String? action;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:Builder(builder:(context)=>TextButton(
      onPressed:()async{action=await showDialog<String>(context:context,builder:(_)=>DeveloperGlobalIdMappingTracker(
        name:'Synthetic',kind:'studentId',data:Future.value(raw),save:(payload)async{saved=payload;return {'mappingRevision':1};},publish:()async{}));},
      child:const Text('Open mapper'))))));
    await tester.tap(find.text('Open mapper'));await tester.pumpAndSettle();
    expect(find.text('Manual Mapping'),findsOneWidget);expect(find.text('Publish'),findsOneWidget);
    await tester.tap(find.text('Save Draft'));await tester.pumpAndSettle();
    expect(action,'draft');expect(saved?['mappingRevision'],0);
  });

  testWidgets('mapping size presets and custom sizes persist on draft reopen, with full demo UID', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1450));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final image=img.Image(width:240,height:150,numChannels:4);
    img.fill(image,color:img.ColorRgba8(255,255,255,255));
    final raw=<String,dynamic>{
      'mode':'private_reference','sourceSha256':'synthetic-hash','mappingRevision':0,
      'rasters':{'front':base64Encode(img.encodePng(image))},
      'analysis':{'pages':[{'side':'front','canvasWidth':240,'canvasHeight':150,'candidates':[]}]},
      'manualSlots':[
        {'key':'confirmedUniversalStudentUid','side':'front','x':12.0,'y':20.0,
          'width':12.0,'height':110.0,'rotation':-90,'fontSize':6.0},
        {'key':'name','side':'front','x':40.0,'y':30.0,'width':150.0,'height':25.0,'fontSize':8.0},
      ],
    };
    Map<String,dynamic>? saved;
    Future<void> open(Map<String,dynamic> data) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(MaterialApp(home:Scaffold(body:DeveloperGlobalIdMappingTracker(
        name:'Synthetic',kind:'studentId',data:Future.value(data),
        save:(payload)async{saved=payload;return {'mappingRevision':1};},
      ))));
      await tester.pumpAndSettle();
    }
    Future<void> select(String label) async {
      final chip=find.widgetWithText(ActionChip,label);
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pumpAndSettle();
    }
    Future<void> preset(String size) async {
      final menu=find.byTooltip('Choose text size');
      await tester.ensureVisible(menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      final item=find.text(size);
      await tester.ensureVisible(item);
      await tester.tap(item);
      await tester.pumpAndSettle();
    }
    Future<void> custom(String size) async {
      final field=find.byType(TextFormField);
      await tester.ensureVisible(field);
      await tester.enterText(field,size);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }
    await open(raw);
    final uid=find.text('ID no123456789');
    final name=find.text('Demo Student');
    expect(uid,findsOneWidget);
    expect(tester.widget<FittedBox>(find.ancestor(of:uid,matching:find.byType(FittedBox))).fit,BoxFit.scaleDown);
    final uidBefore=tester.widget<Text>(uid).style!.fontSize!;
    final nameBefore=tester.widget<Text>(name).style!.fontSize!;
    await select('Student ID');
    await preset('12');
    expect(tester.widget<Text>(uid).style!.fontSize!,closeTo(uidBefore*2,.01));
    expect(tester.widget<Text>(name).style!.fontSize!,closeTo(nameBefore,.01));
    await select('Name');
    await custom('10.5');
    expect(tester.widget<Text>(name).style!.fontSize!,closeTo(nameBefore*10.5/8,.01));
    final caseMenu=find.byTooltip('Change case');
    await tester.ensureVisible(caseMenu);
    await tester.tap(caseMenu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('UPPERCASE'));
    await tester.pumpAndSettle();
    expect(find.text('DEMO STUDENT'),findsOneWidget);
    expect(uid,findsOneWidget);
    await tester.tap(find.text('Save Mapping'));
    await tester.pumpAndSettle();
    final slots=saved!['slots'] as List;
    expect(slots[1]['textCase'],'upper');
    expect(slots[0]['fontSize'],12);
    expect(slots[1]['fontSize'],10.5);
    await open({...raw,'manualSlots':slots,'mappingRevision':1});
    expect(tester.widget<Text>(uid).style!.fontSize!,closeTo(uidBefore*2,.01));
    expect(tester.widget<Text>(find.text('DEMO STUDENT')).style!.fontSize!,closeTo(nameBefore*10.5/8,.01));
  });

  test('vertical Student ID repair expands only output and preserves the sample mask', () {
    final uid = <String, dynamic>{
      'key': 'confirmedUniversalStudentUid', 'side': 'front', 'rotation': -90,
      'x': 10.0, 'y': 84.0, 'width': 6.0, 'height': 49.5,
    };
    final pages = [
      <String, dynamic>{'side': 'front', 'canvasWidth': 246, 'canvasHeight': 150},
    ];
    final repaired = GlobalIdCardReview.fitOutputRegions(
      pages, [uid], minimumOnly: true,
    ).single;
    expect(GlobalIdCardReview.readabilityIssue(repaired), isNull);
    expect(repaired['width'], 7.6);
    expect(repaired['height'], 49.5);
    expect(repaired['sample_x'], 10.0);
    expect(repaired['sample_width'], 6.0);
    expect(uid['width'], 6.0);
  });

  test('minimum fitting repairs the live Name size and preserves neighboring fields', () {
    final name = <String, dynamic>{
      'key': 'name', 'side': 'front', 'x': 140.0, 'y': 62.0,
      'width': 94.5, 'height': 7.3,
    };
    final neighbor = <String, dynamic>{
      'key': 'parentName', 'side': 'front', 'x': 140.0, 'y': 69.5,
      'width': 94.5, 'height': 8.0,
    };
    final pages = [
      <String, dynamic>{'side': 'front', 'canvasWidth': 246, 'canvasHeight': 150},
    ];
    final fitted = GlobalIdCardReview.fitOutputRegions(
      pages, [name, neighbor], minimumOnly: true,
    );
    expect(GlobalIdCardReview.readabilityIssue(fitted.first), isNull);
    expect(fitted.first['width'], 94.5);
    expect(fitted.first['height'], 7.6);
    expect(fitted.first['sample_height'], 7.3);
    expect(fitted.first['sample_y'], 62.0);
    expect(fitted.last, neighbor);
    expect(name['height'], 7.3);
  });

  testWidgets('resize handles affect only the selected field and keep photos round', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1450));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final image = img.Image(width: 240, height: 150);
    final raw = <String, dynamic>{
      'mode': 'private_reference',
      'rasters': {'front': base64Encode(img.encodePng(image))},
      'analysis': {'pages': [
        {'side': 'front', 'canvasWidth': 240, 'canvasHeight': 150, 'candidates': []},
      ]},
      'manualSlots': [
        {'key': 'logo', 'side': 'front', 'x': 25.0, 'y': 20.0,
          'width': 35.0, 'height': 25.0, 'sample_x': 25.0, 'sample_width': 35.0},
        {'key': 'photo', 'side': 'front', 'x': 100.0, 'y': 30.0,
          'width': 30.0, 'height': 30.0, 'oval': true},
      ],
    };
    Map<String, dynamic>? saved;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DeveloperGlobalIdMappingTracker(
      name: 'Synthetic', kind: 'studentId', data: Future.value(raw),
      save: (payload) async {
        saved = payload;
        return {'mappingRevision': 1};
      },
    ))));
    await tester.pumpAndSettle();

    Offset onCard(double x, double y) {
      final artwork = find.byWidgetPredicate(
        (widget) => widget is Image && widget.fit == BoxFit.fill,
      );
      final canvas = tester.getRect(artwork);
      return canvas.topLeft + Offset(canvas.width * x / 240, canvas.height * y / 150);
    }
    Finder handle(String edge) => find.byKey(ValueKey('mapping-resize-$edge'));
    await tester.tapAt(onCard(40, 30));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resize'));
    await tester.pumpAndSettle();
    for (final edge in ['top', 'bottom', 'left', 'right']) {
      expect(handle(edge), findsOneWidget);
    }
    await tester.drag(handle('left'), const Offset(-60, 0));
    await tester.pumpAndSettle();

    await tester.tapAt(onCard(115, 45));
    await tester.pumpAndSettle();
    await tester.drag(handle('bottom'), const Offset(0, 60));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save Mapping'));
    await tester.pumpAndSettle();

    final slots = saved!['slots'] as List;
    final logo = slots[0] as Map<String, dynamic>;
    final photo = slots[1] as Map<String, dynamic>;
    expect(logo['x'], lessThan(25.0));
    expect(logo['height'], 25.0);
    expect(logo['sample_x'], 25.0);
    expect(logo['sample_width'], 35.0);
    expect(photo['width'], greaterThan(30.0));
    expect(photo['height'], photo['width']);
    expect((photo['x'] as num) + (photo['width'] as num) / 2, closeTo(115, .01));
  });

  test('oval automatic repair preserves corner artwork outside the sample', () {
    final source = img.Image(width: 400, height: 200, numChannels: 4);
    img.fill(source, color: img.ColorRgba8(255, 255, 255, 255));
    img.fillCircle(source, x: 140, y: 60, radius: 14,
      color: img.ColorRgba8(20, 30, 40, 255));
    source.setPixelRgba(80, 40, 90, 100, 110, 255);
    final repaired = img.decodePng(GlobalIdCardReview.reconstructArtwork(
      Uint8List.fromList(img.encodePng(source)), manifest, 'front',
      [{'side': 'front', 'key': 'photo', 'x': 40, 'y': 20,
        'width': 60, 'height': 20, 'oval': true}],
    ))!;
    expect(repaired.getPixel(140, 60).r, 255);
    expect(repaired.getPixel(80, 40).r, 90);
  });

  test('clean template publishes the source artwork without erasing output regions', () {
    final image = img.Image(width: 400, height: 200, numChannels: 4);
    img.fill(image, color: img.ColorRgba8(255, 255, 255, 255));
    image.setPixelRgba(110, 60, 0, 90, 120, 255);
    final png = Uint8List.fromList(img.encodePng(image));
    final pages = <Map<String,dynamic>>[
      {'side':'front','canvasWidth':200,'canvasHeight':100,
       'printWidthMm':100,'printHeightMm':50,
       'blankTextLabels':[{'key':'name','x':20,'y':30,'width':26,'rightLimit':140}]},
    ];
    final slots = GlobalIdCardReview.cleanTemplateSlots(pages);
    expect(slots.single['key'], 'name');
    slots.add({'key':'qr','side':'front','x':145,'y':45,'width':35,'height':35});
    final result = GlobalIdCardReview.package('gid-test', pages, slots,
      {'front':png}, useSourceArtwork:true);
    expect((result['backgrounds'] as Map)['front'], base64Encode(png));
  });

}
