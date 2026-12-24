import 'dart:convert';
import 'dart:typed_data';
import 'dart:math' as math;
import 'package:image/image.dart' as img;
import 'package:printing/printing.dart';
import '../id_card/id_card_engine.dart';
import '../id_card/id_card_manifest.dart';

/// The review uses the real school card PDF renderer with fictional values.
/// No school identity, real login QR, source sample photo or credential is used.
class DeveloperGlobalIdPreview {
  static const studentId = 'ID no123456789';
  static const qr = 'SAARTHI-DEMO-NOT-A-LOGIN';
  static Map<String,dynamic> demoData(String kind) => {
    'name': kind == 'studentId' ? 'Demo Student' : 'Demo Staff',
    'schoolName':'Example School','schoolAddress':'Sample School Road',
    'schoolLocation':'Example Town','schoolEmail':'demo@example.invalid',
    'schoolContactNo':'0000000000','parentName':'Demo Guardian',
    'dob':'01/01/2010','class':'VIII','section':'A','rollNo':'012',
    'contact':'0000000000','email':'demo.staff@example.invalid','address':'Example Road, Sample Town',
    'pinCode':'000000','district':'Demo District','state':'Demo State',
    'country':'India','designation':kind=='teacherId'?'Teacher':'Office Staff',
    'subject':'Science','employeeId':'DEMO-001','session':'2026-27',
    'academicSession':'2026-27','bloodGroup':'A+','emergencyContact':'0000000000',
  };
  static Map<String,dynamic> qualityData(String kind)=>{...demoData(kind),
    'name':'Alex Morgan Williams','parentName':'Jordan Morgan Williams',
    'schoolName':'Example Public School','class':'Class VIII','rollNo':'128',
    'contact':'0000000000','address':'Example Road, Sample Town, District',
  };
  // Fictional portrait and school emblem cropped from the approved generated
  // demo mockup. No real student/school image or network dependency.
  static const _demoPhotoJpeg = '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';
  static const _demoLogoJpeg = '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';

  static Map<String,Uint8List> demoImages(){
    final result=<String,Uint8List>{};
    for(final role in ['photo','logo','signature','seal']){
      if(role=='photo'||role=='logo'){
        final decoded=img.decodeJpg(base64Decode(role=='photo'?_demoPhotoJpeg:_demoLogoJpeg));
        if(decoded==null)throw const FormatException('Invalid fictional preview image.');
        result[role]=Uint8List.fromList(img.encodePng(decoded));
        continue;
      }
      // Transparent fictional branding: no opaque white patch over artwork.
      final canvas=img.Image(width:role=='seal'?192:240,height:role=='seal'?192:96,numChannels:4);
      img.fill(canvas,color:img.ColorRgba8(0,0,0,0));
      final ink=img.ColorRgba8(30,69,126,255);
      if(role=='seal'){
        img.drawCircle(canvas,x:96,y:96,radius:87,color:ink);
        img.drawCircle(canvas,x:96,y:96,radius:83,color:ink);
        img.drawCircle(canvas,x:96,y:96,radius:62,color:ink);
        img.drawString(canvas,'DEMO',font:img.arial24,x:58,y:62,color:ink);
        img.drawString(canvas,'SCHOOL',font:img.arial24,x:45,y:92,color:ink);
        img.drawString(canvas,'SAMPLE',font:img.arial14,x:70,y:122,color:ink);
      }else{
        // Original fictional pen strokes, not a real person's signature.
        const points=[(8,72),(23,38),(39,14),(43,27),(20,67),(54,44),(72,35),
          (68,61),(86,43),(100,36),(96,61),(114,52),(129,28),(136,31),
          (129,65),(146,49),(163,36),(165,60),(184,48),(217,28)];
        for(var i=1;i<points.length;i++){
          img.drawLine(canvas,x1:points[i-1].$1,y1:points[i-1].$2,
            x2:points[i].$1,y2:points[i].$2,color:ink,thickness:3);
        }
        img.drawLine(canvas,x1:22,y1:80,x2:221,y2:69,color:ink,thickness:2);
      }
      result[role]=Uint8List.fromList(img.encodePng(canvas));
    }
    return result;
  }
  static IdCardManifest manifest(Map<String,dynamic> package) =>
    IdCardManifest.fromJson(Map<String,dynamic>.from(package['manifest'] as Map));

  /// Independently decode the printed pixels on each side that has a QR.
  /// The renderer lays out front/back in one physical PDF page, with 8mm gap.
  static void verifyRaster(Uint8List bytes,IdCardManifest m){
    final source=img.decodePng(bytes);
    if(source==null||source.width*source.height>12000000)
      throw const FormatException('Invalid demo print raster.');
    final total=m.hasBack?m.printWidth*2+8:m.printWidth;
    final expectedAspect=total/m.printHeight;
    if((source.width/source.height-expectedAspect).abs()>.035)
      throw const FormatException('Demo print size does not match the manifest.');
    final count=m.hasBack?2:1;
    final faceWidth=math.min(source.width,(source.width*m.printWidth/total).round());
    if(faceWidth<1)throw const FormatException('Invalid card width.');
    for(var i=0;i<count;i++){
      final side=i==0?'front':'back';
      if(!m.regions.any((r)=>r.side==side&&r.kind=='qr'))continue;
      final face=img.copyCrop(source,x:i==0?0:source.width-faceWidth,y:0,width:faceWidth,height:source.height);
      final actual=IdCardEngine.decodeFinalRaster(Uint8List.fromList(img.encodePng(face)));
      if(actual!=qr)throw FormatException('$side demo print QR mismatch.');
    }
  }
  static Future<Uint8List> generate(Map<String,dynamic> package,String kind,{bool validateQuality=false, bool allowTextTruncation=false}) async{
    final m=manifest(package);
    final raw=Map<String,dynamic>.from(package['backgrounds'] as Map);
    final backgrounds={for(final e in raw.entries)e.key:base64Decode(e.value as String)};
    return generateFromManifest(m,backgrounds,kind,validateQuality:validateQuality,
      allowTextTruncation:allowTextTruncation);
  }

  /// Both website and Windows template gallery render the very same fictional
  /// final print preview. Never changes the manifest or actual school data.
  static Future<Uint8List> generateFromManifest(IdCardManifest m,
      Map<String,Uint8List> backgrounds,String kind,
      {bool validateQuality=false,bool allowTextTruncation=false,
       Map<String,Uint8List>? previewImages,Map<String,dynamic>? previewData,
       bool gallerySignatureAlignment=false}) async {
    if(validateQuality){
      if(!allowTextTruncation&&m.regions.any((r)=>r.kind=='text'&&r.overflow!='error'))throw const FormatException('All text fields must use full readable content, without ellipsis.');
      await IdCardEngine.render(m,qualityData(kind),images:demoImages(),qr:qr,backgrounds:backgrounds,printOnly:true,
      demoStudentId:kind=='studentId'?studentId:null);
    }
    final pdf=await IdCardEngine.render(m,previewData??demoData(kind),images:previewImages??demoImages(),qr:qr,backgrounds:backgrounds,printOnly:true,
      demoStudentId:kind=='studentId'?studentId:null,
      gallerySignatureAlignment:gallerySignatureAlignment);
    Uint8List? result;
    await for(final page in Printing.raster(pdf,dpi:300).timeout(const Duration(seconds:45))){
      if(result!=null)throw const FormatException('Unexpected extra demo print page.');
      result=await page.toPng();
    }
    if(result==null)throw const FormatException('Demo print preview unavailable.');
    verifyRaster(result,m);
    return result;
  }
}
