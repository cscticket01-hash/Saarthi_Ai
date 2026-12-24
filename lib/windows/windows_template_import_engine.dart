import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'windows_template_forge_photo.dart';
import 'windows_template_office_converter.dart';

/// One school-scoped engine for fee receipts, report cards and staff payslips.
/// Raster background stays unchanged; only mapped overlay fields are editable.
/// Arbitrary raster text/table extraction is NOT claimed.
enum SchoolTemplateKind { receipt, reportCard, payslip }
extension SchoolTemplateKindInfo on SchoolTemplateKind {
  String get title => switch(this) {
    SchoolTemplateKind.receipt => 'Fee receipt',
    SchoolTemplateKind.reportCard => 'Report card',
    SchoolTemplateKind.payslip => 'Staff payslip',
  };
  List<String> get fields {
    final base=switch(this) {
    SchoolTemplateKind.receipt => const ['schoolName','receiptNo','studentName','studentUid',
      'parentName','class','rollNo','dateText','paymentMode','totalAmount',
      'installmentAmount','totalPaid','balance','academicSession','schoolAddress','principalName'],
    SchoolTemplateKind.reportCard => const ['schoolName','studentName','studentUid',
      'parentName','dob','class','rollNo','examName','academicSession','fullMarks',
      'totalMarks','percentage','grade','rank','attendance','remarks','result','dateText','schoolAddress'],
    SchoolTemplateKind.payslip => const ['schoolName','name','employeeId','role','month',
      'basicPaise','allowancePaise','bonusPaise','overtimePaise','deductionPaise','netPaise',
      'paidPaise','status','dateText'],
    };
    return [
    ...base,
    if(this==SchoolTemplateKind.receipt)
      for(var i=0;i<SchoolTemplateImportEngine.maxTableRows;i++) ...['feeName$i','feeAmount$i'],
    if(this==SchoolTemplateKind.reportCard)
      for(var i=0;i<SchoolTemplateImportEngine.maxTableRows;i++) ...['subjectName$i','subjectMarks$i'],
    ];
  }
}

class SchoolTemplateField {
  const SchoolTemplateField({required this.key,required this.x,required this.y,
    this.width=.3,this.size=.018,this.mask=false,this.ink,this.bold=false,this.alignment='left'});
  final String key;
  final double x,y,width,size;
  final bool mask,bold;
  final String? ink;
  final String alignment;
  void validate(SchoolTemplateKind kind) {
    if((ink!=null && !RegExp(r'^[0-9A-Fa-f]{6}$').hasMatch(ink!)) ||
      !const ['left','center','right'].contains(alignment))throw const FormatException('Invalid field style.');
    if (!kind.fields.contains(key)) throw const FormatException('Unknown data field.');
    if (![x,y,width,size].every((v)=>v.isFinite) ||
      x<0 || x>1 || y<0 || y>1 || width<=0 || x+width>1.001 ||
      size<.005 || size>.1) {
      throw const FormatException('Field outside template page.');
    }
  }
  SchoolTemplateField copyWith({double? x,double? y,double? width,
    double? size,bool? mask}) => SchoolTemplateField(
    key:key,x:x??this.x,y:y??this.y,width:width??this.width,
    size:size??this.size,mask:mask??this.mask,ink:ink,bold:bold,alignment:alignment);
  factory SchoolTemplateField.fromJson(Map<String,dynamic> v) {
    final field=SchoolTemplateField(
      key:v['key']?.toString()??'',
      x:(v['x'] as num).toDouble(),y:(v['y'] as num).toDouble(),
      width:(v['width'] as num).toDouble(),
      size:(v['size'] as num).toDouble(),mask:v['mask']==true,
      ink:v['ink'] as String?,bold:v['bold']==true,alignment:v['alignment']?.toString()??'left');
    return field;
  }
  Map<String,dynamic> toJson()=>{'key':key,'x':x,'y':y,
    'width':width,'size':size,'mask':mask,
    if(ink!=null)'ink':ink,if(bold)'bold':true,if(alignment!='left')'alignment':alignment};
}

/// Verified OCR/geometry evidence for an image or QR placeholder.
/// The page border is scanned; a plain OCR label is never accepted as a slot.
class ForgeVisualSlot {
  const ForgeVisualSlot({
    required this.role,required this.x,required this.y,
    required this.width,required this.height,
  });
  static const roles={'studentPhoto','schoolLogo','signature','seal','qrCode'};
  final String role;
  final double x,y,width,height;
  void validate(){
    if(!roles.contains(role) ||
      ![x,y,width,height].every((v)=>v.isFinite) ||
      x<0||y<0||width<.06||height<.04||
      x+width>1||y+height>1||width>.50||height>.48){
      throw const FormatException('Unverified visual slot geometry.');
    }
  }
  Map<String,dynamic> toJson()=>{'role':role,'x':x,'y':y,
    'width':width,'height':height};
  factory ForgeVisualSlot.fromJson(Map<String,dynamic> m){
    final slot=ForgeVisualSlot(
      role:m['role']?.toString()??'',
      x:(m['x'] as num).toDouble(),y:(m['y'] as num).toDouble(),
      width:(m['width'] as num).toDouble(),
      height:(m['height'] as num).toDouble());
    slot.validate();
    return slot;
  }
}

class SchoolTemplateDraft {
  const SchoolTemplateDraft({required this.kind,required this.schoolId,
    required this.filename,required this.sourceHash,required this.png,
    required this.width,required this.height,this.fields=const [],
    this.visualSlots=const [],this.additionalPages=const []});
  final SchoolTemplateKind kind;
  final String schoolId,filename,sourceHash;
  final Uint8List png;
  final int width,height;
  final List<SchoolTemplateField> fields;
  final List<ForgeVisualSlot> visualSlots;
  final List<SchoolTemplateDraft> additionalPages;
  List<SchoolTemplateDraft> get pageDrafts=>[this,...additionalPages];
  SchoolTemplateDraft copyWith({
    List<SchoolTemplateField>? fields,List<ForgeVisualSlot>? visualSlots,
    List<SchoolTemplateDraft>? additionalPages,
  }) =>
    SchoolTemplateDraft(kind:kind,schoolId:schoolId,filename:filename,
      sourceHash:sourceHash,png:png,width:width,height:height,
      fields:fields??this.fields,visualSlots:visualSlots??this.visualSlots,
      additionalPages:additionalPages??this.additionalPages);
}

class SchoolTemplateImportEngine {
  static const maxSourceBytes=16*1024*1024;
  static const maxSourcePages=4;
  static const maxPngBytes=18*1024*1024;
  static const maxPixels=12000000;
  static const maxTableRows=12;
  static const continuationRowsPerPage=24;
  static const maxContinuationPages=8;
  static const maxRecordRows=maxTableRows+continuationRowsPerPage*maxContinuationPages;
  static const maxFields=45;
  // US Legal = 8.5 x 14 inches (215.9 x 355.6 mm).
  static const supportedPageAspectTolerance=.045;
  static PdfPageFormat pageFormatForDimensions(int width,int height){
    if(width<=0||height<=0)throw const FormatException('Invalid page dimensions.');
    final ratio=width/height;
    final variants=<PdfPageFormat>[
      PdfPageFormat.a4,PdfPageFormat.legal,
      PdfPageFormat.a4.landscape,PdfPageFormat.legal.landscape,
    ]..sort((a,b)=>((a.width/a.height)-ratio).abs()
      .compareTo(((b.width/b.height)-ratio).abs()));
    final selected=variants.first;
    if(((selected.width/selected.height)-ratio).abs()>supportedPageAspectTolerance){
      throw const FormatException('Source must be A4 or US Legal (portrait or landscape).');
    }
    return selected;
  }
  static String pageSizeLabel(int width,int height){
    final format=pageFormatForDimensions(width,height);
    final shortSide=math.min(format.width,format.height);
    final paper=(shortSide-PdfPageFormat.legal.width).abs()<.01
      ?'Legal (8.5 × 14 in)':'A4';
    return '$paper • ${format.width>format.height?'Landscape':'Portrait'}';
  }
  static bool isSupportedPageAspect(double ratio)=>
    ratio.isFinite && ratio>0 && [
      PdfPageFormat.a4,PdfPageFormat.legal,
      PdfPageFormat.a4.landscape,PdfPageFormat.legal.landscape,
    ].any((page)=>((page.width/page.height)-ratio).abs()
      <=supportedPageAspectTolerance);
  static const requiredFields=<SchoolTemplateKind,List<String>>{
    SchoolTemplateKind.receipt:['receiptNo','studentName','totalAmount'],
    SchoolTemplateKind.reportCard:['studentName','class','examName'],
    SchoolTemplateKind.payslip:['name','month','basicPaise','allowancePaise',
      'deductionPaise','netPaise'],
  };

  static void validateFieldSet(
    SchoolTemplateKind kind,Iterable<SchoolTemplateField> fields,
  ) {
    final list=fields.toList();
    final keys=list.map((f)=>f.key).toSet();
    if(list.isEmpty || list.length>maxFields || keys.length!=list.length ||
      !(requiredFields[kind]??const <String>[]).every(keys.contains)){
      throw const FormatException('Template is missing required unique fields.');
    }
    final namePrefix=kind==SchoolTemplateKind.receipt?'feeName':
      kind==SchoolTemplateKind.reportCard?'subjectName':'';
    final valuePrefix=kind==SchoolTemplateKind.receipt?'feeAmount':
      kind==SchoolTemplateKind.reportCard?'subjectMarks':'';
    if(namePrefix.isNotEmpty){
      var sawGap=false;
      var count=0;
      for(var i=0;i<maxTableRows;i++){
        final hasName=keys.contains(namePrefix+i.toString());
        final hasValue=keys.contains(valuePrefix+i.toString());
        if(hasName!=hasValue){
          throw const FormatException('Template table row has an incomplete field pair.');
        }
        if(!hasName){
          sawGap=true;
        }else{
          if(sawGap)throw const FormatException('Template table row slots are not contiguous.');
          count++;
        }
      }
      if(count==0){
        throw const FormatException('Template has no verified table row.');
      }
    }
    for(var i=0;i<list.length;i++){
      for(var j=i+1;j<list.length;j++){
        final a=list[i],b=list[j];
        if(a.mask && b.mask &&
          a.x<b.x+b.width && b.x<a.x+a.width &&
          a.y<b.y+b.size*1.8 && b.y<a.y+a.size*1.8){
          throw const FormatException('Template has overlapping masked fields.');
        }
      }
    }
  }

  static void validateDraft(SchoolTemplateDraft draft) {
    if(draft.additionalPages.length>=maxSourcePages)
      throw const FormatException('Too many source template pages.');
    var pixels=0,bytes=0;
    for(final page in draft.pageDrafts){
      if(page.kind!=draft.kind || page.schoolId!=draft.schoolId ||
          page.sourceHash!=draft.sourceHash ||
          (!identical(page,draft) && page.additionalPages.isNotEmpty)){
        throw const FormatException('Template pages must share one source and school.');
      }
      _validateSinglePage(page);
      pixels+=page.width*page.height;
      bytes+=page.png.length;
    }
    if(pixels>maxPixels || bytes>maxPngBytes ||
      (draft.additionalPages.isNotEmpty && packedDimensions(draft).width*packedDimensions(draft).height>maxPixels))
      throw const FormatException('Combined template pages exceed safe raster limits.');
  }

  static void _validateSinglePage(SchoolTemplateDraft draft) {
    verifySchool(draft.schoolId);
    if(draft.png.isEmpty || draft.png.length>maxPngBytes ||
      draft.width<80 || draft.height<80 ||
      draft.width*draft.height>maxPixels){
      throw const FormatException('Template raster is outside safe limits.');
    }
    if(draft.filename.isEmpty || draft.filename.length>180 ||
      draft.filename.contains('/') || draft.filename.contains('\\')){
      throw const FormatException('Template filename is invalid.');
    }
    if(draft.sourceHash.length!=64 ||
      !RegExp(r'^[a-f0-9]{64}').hasMatch(draft.sourceHash)){
      throw const FormatException('Template source hash is invalid.');
    }
    final decoded=img.decodePng(draft.png);
    if(decoded==null || decoded.width!=draft.width ||
      decoded.height!=draft.height){
      throw const FormatException('Template raster dimensions do not match.');
    }
    pageFormatForDimensions(decoded.width,decoded.height);
    validateFieldSet(draft.kind,draft.fields);
    for(final field in draft.fields)field.validate(draft.kind);
    if(draft.visualSlots.length>5 ||
      draft.visualSlots.map((s)=>s.role).toSet().length!=draft.visualSlots.length){
      throw const FormatException('Ambiguous visual slots.');
    }
    for(var i=0;i<draft.visualSlots.length;i++){
      final slot=draft.visualSlots[i];
      slot.validate();
      if(slot.role=='qrCode'){
        final aspect=(slot.width*draft.width/draft.height)/slot.height;
        if(aspect<.85||aspect>1.15){
          throw const FormatException('QR placeholder must be square on the template page.');
        }
      }
      if(draft.fields.any((f)=>
        f.x<slot.x+slot.width && slot.x<f.x+f.width &&
        f.y<slot.y+slot.height && slot.y<f.y+f.size*1.8)){
        throw const FormatException('Visual slot overlaps a data field.');
      }
      for(var j=i+1;j<draft.visualSlots.length;j++){
        final other=draft.visualSlots[j];
        if(slot.x<other.x+other.width &&
          other.x<slot.x+slot.width &&
          slot.y<other.y+other.height &&
          other.y<slot.y+slot.height){
          throw const FormatException('Visual placeholders overlap.');
        }
      }
    }
  }

  static bool isPdf(Uint8List b)=>b.length>5 &&
    String.fromCharCodes(b.take(5))=='%PDF-';
  static bool isPng(Uint8List b)=>b.length>8 &&
    b[0]==137 && b[1]==80 && b[2]==78 && b[3]==71 && b[4]==13 && b[5]==10;
  static bool isJpeg(Uint8List b)=>b.length>3 &&
    b[0]==255 && b[1]==216 && b[2]==255;
  static String verifySchool(String schoolId) {
    if (!RegExp(r'^vs-[a-f0-9]{32}$').hasMatch(schoolId)) {
      throw StateError('Verified school identity required.');
    }
    return schoolId;
  }

  static Future<SchoolTemplateDraft> importBytes({
    required SchoolTemplateKind kind,required String schoolId,
    required String filename,required Uint8List bytes,
    Future<List<Uint8List>> Function(Uint8List)? pdfPagesRasterizer,
    Future<Uint8List> Function(String,Uint8List)? officePdfConverter,
  }) async {
    verifySchool(schoolId);
    if(bytes.isEmpty || bytes.length>maxSourceBytes) {
      throw const FormatException('Empty file or larger than 16 MB.');
    }
    if(filename.isEmpty || filename.length>180 ||
      filename.contains('/') || filename.contains('\\')) {
      throw const FormatException('Invalid file name.');
    }
    final ext=filename.split('.').last.toLowerCase();
    if(SchoolTemplateOfficeConverter.supports(filename)){
      // This bridge produces a PDF only. Every office source still passes
      // the SAME single-page A4/Legal raster and OCR rules as a normal PDF.
      // An injected converter is only for deterministic offline tests;
      // Office signature and ZIP safety checks are never skipped.
      SchoolTemplateOfficeConverter.validateSource(filename,bytes);
      final converted=officePdfConverter!=null
        ?await officePdfConverter(filename,bytes)
        :await SchoolTemplateOfficeConverter.convert(
          filename:filename,bytes:bytes);
      if(converted.length>maxSourceBytes ||
        !SchoolTemplateOfficeConverter.isPdf(converted)){
        throw const FormatException('Office file did not convert to a safe PDF.');
      }
      final pdfDraft=await importBytes(
        kind:kind,schoolId:schoolId,filename:'converted-office.pdf',
        bytes:converted,pdfPagesRasterizer:pdfPagesRasterizer);
      return SchoolTemplateDraft(
        kind:kind,schoolId:schoolId,filename:filename,
        // Preserve original Word/Excel bytes as the immutable identity.
        sourceHash:sha256.convert(bytes).toString(),
        png:pdfDraft.png,width:pdfDraft.width,height:pdfDraft.height);
    }
    if(!['pdf','png','jpg','jpeg'].contains(ext) ||
      (ext=='pdf'&&!isPdf(bytes)) || (ext=='png'&&!isPng(bytes)) ||
      (['jpg','jpeg'].contains(ext)&&!isJpeg(bytes))) {
      throw const FormatException(
        'Select a genuine PDF, PNG, JPG, DOC, DOCX, XLS or XLSX file.');
    }
    Uint8List imageBytes;
    if(ext=='pdf') {
      try {
        // A school template is one physical A4 or US Legal sheet. Native raster
        // plugin is unavailable in headless Flutter unit tests, so tests
        // inject a page rasterizer. Production always uses Printing.raster.
        // Read at most two pages: a second page means fail closed rather
        // than quietly dropping school marks or fee details.
        final pages=pdfPagesRasterizer!=null
          ?await pdfPagesRasterizer(bytes)
          :await Printing.raster(bytes,dpi:110)
            .take(2).asyncMap((page)=>page.toPng()).toList()
            .timeout(const Duration(seconds:30));
        if(pages.length!=1){
          throw const FormatException(
            'Upload a single-page A4 or Legal PDF template. Multi-page PDFs are not silently truncated.');
        }
        imageBytes=pages.single;
      } catch (error) {
        if(error is FormatException)rethrow;
        throw const FormatException('Cannot render the single A4 or Legal PDF page. Encrypted/damaged PDF?');
      }
    } else {
      final decoded=img.decodeImage(bytes);
      if(decoded==null) {
        throw const FormatException('Unsupported or damaged image.');
      }
      // Honour EXIF orientation. High-resolution phone photos are reduced to
      // a print-safe 12 MP raster instead of being rejected unnecessarily.
      final oriented=img.bakeOrientation(decoded);
      final pixels=oriented.width*oriented.height;
      final normalized=pixels>maxPixels
        ?img.copyResize(oriented,
          width:(oriented.width*math.sqrt(maxPixels/pixels)).round(),
          height:(oriented.height*math.sqrt(maxPixels/pixels)).round(),
          interpolation:img.Interpolation.average)
        :oriented;
      // The camera frame may itself have an A4 aspect even while the
      // actual paper occupies only its center. Rectify whenever a clearly
      // bounded A4 page is evidenced by dark surroundings; clean full-bleed
      // A4 scans keep their original pixels and orientation unchanged.
      final corrected=TemplateForgePhotoNormalizer.rectifyVerifiedA4(
        normalized);
      imageBytes=Uint8List.fromList(
        img.encodePng(corrected??normalized));
    }
    if(imageBytes.length>maxPngBytes) {
      throw const FormatException('Rendered page exceeds 18 MB.');
    }
    final decoded=img.decodePng(imageBytes);
    if(decoded==null || decoded.width<80 || decoded.height<80 ||
      decoded.width*decoded.height>maxPixels) {
      throw const FormatException('Template page too small or too large.');
    }
    pageFormatForDimensions(decoded.width,decoded.height);
    return SchoolTemplateDraft(kind:kind,schoolId:schoolId,filename:filename,
      sourceHash:sha256.convert(bytes).toString(),png:imageBytes,
      width:decoded.width,height:decoded.height);
  }

  /// The original single-page API remains strict for existing callers. The
  /// editor uses this bounded page API and OCR-verifies each returned page.
  static Future<List<SchoolTemplateDraft>> importPages({
    required SchoolTemplateKind kind,required String schoolId,
    required String filename,required Uint8List bytes,
    Future<List<Uint8List>> Function(Uint8List)? pdfPagesRasterizer,
    Future<Uint8List> Function(String,Uint8List)? officePdfConverter,
  }) async {
    verifySchool(schoolId);
    if(bytes.isEmpty || bytes.length>maxSourceBytes || filename.isEmpty ||
      filename.length>180 || filename.contains('/') || filename.contains('\\')){
      throw const FormatException('Invalid template source.');
    }
    final office=SchoolTemplateOfficeConverter.supports(filename);
    final ext=filename.split('.').last.toLowerCase();
    if(!office && ext!='pdf')return [await importBytes(kind:kind,schoolId:schoolId,
      filename:filename,bytes:bytes)];
    var pdf=bytes;
    if(office){
      SchoolTemplateOfficeConverter.validateSource(filename,bytes);
      pdf=officePdfConverter!=null?await officePdfConverter(filename,bytes):
        await SchoolTemplateOfficeConverter.convert(filename:filename,bytes:bytes);
    }
    if(pdf.length>maxSourceBytes || !isPdf(pdf))
      throw const FormatException('Source did not convert to a safe PDF.');
    final rasters=pdfPagesRasterizer!=null?await pdfPagesRasterizer(pdf):
      await Printing.raster(pdf,dpi:110).take(maxSourcePages+1)
        .asyncMap((page)=>page.toPng()).toList().timeout(const Duration(seconds:45));
    if(rasters.isEmpty || rasters.length>maxSourcePages)
      throw const FormatException('Upload one to four A4 or Legal source pages. No pages are dropped.');
    final sourceHash=sha256.convert(bytes).toString();
    final pages=<SchoolTemplateDraft>[];
    var totalBytes=0,totalPixels=0;
    for(final raster in rasters){
      totalBytes+=raster.length;
      if(totalBytes>maxPngBytes)throw const FormatException('Combined template image size exceeds limit.');
      final page=await importBytes(kind:kind,schoolId:schoolId,filename:'source.pdf',
        bytes:pdf,pdfPagesRasterizer:(_) async=>[raster]);
      totalPixels+=page.width*page.height;
      if(totalPixels>maxPixels)throw const FormatException('Combined template pixels exceed limit.');
      pages.add(SchoolTemplateDraft(kind:kind,schoolId:schoolId,filename:filename,
        sourceHash:sourceHash,png:page.png,width:page.width,height:page.height));
    }
    return pages;
  }

  static SchoolTemplateDraft joinVerifiedPages(List<SchoolTemplateDraft> pages){
    if(pages.isEmpty || pages.length>maxSourcePages ||
      pages.any((page)=>page.additionalPages.isNotEmpty))
      throw const FormatException('Invalid or nested source pages.');
    final draft=pages.first.copyWith(additionalPages:List.unmodifiable(pages.skip(1)));
    validateDraft(draft);
    return draft;
  }

  static int pageRowSlots(SchoolTemplateDraft page){
    final prefix=page.kind==SchoolTemplateKind.receipt?'feeName':
      page.kind==SchoolTemplateKind.reportCard?'subjectName':null;
    return prefix==null?0:page.fields.where((f)=>f.key.startsWith(prefix)).length;
  }

  /// Keep original totals/identity unchanged; only row lookup advances
  /// across independently verified page table slots.
  static Map<String,dynamic> recordForPage(SchoolTemplateDraft draft,
      Map<String,dynamic> record,int pageIndex){
    final key=draft.kind==SchoolTemplateKind.receipt?'feeItems':
      draft.kind==SchoolTemplateKind.reportCard?'marks':null;
    final offset=draft.pageDrafts.take(pageIndex).fold<int>(0,(n,p)=>n+pageRowSlots(p));
    final raw=key==null?null:record[key];
    if(raw is! Map || offset==0)return record;
    return {...record,key!:Map<dynamic,dynamic>.fromEntries(raw.entries.skip(offset))};
  }

  static List<Map<String,dynamic>> pageMetadata(SchoolTemplateDraft draft)=>[
    for(final page in draft.pageDrafts) {
      'width':page.width,'height':page.height,
      'fields':page.fields.map((f)=>f.toJson()).toList(),
      'visualSlots':page.visualSlots.map((v)=>v.toJson()).toList(),
    },
  ];

  // Store all independently verified pages in one lossless PNG asset using
  // the existing school Drive route. Version 2 metadata binds every crop,
  // field map and the complete artwork hash; old readers reject version 2.
  static Uint8List packedArtwork(SchoolTemplateDraft draft){
    if(draft.additionalPages.isEmpty)return draft.png;
    validateDraft(draft);
    final width=draft.pageDrafts.map((p)=>p.width).reduce(math.max);
    final height=draft.pageDrafts.fold<int>(0,(n,p)=>n+p.height);
    if(width*height>maxPixels)throw const FormatException('Combined page canvas exceeds limit.');
    final atlas=img.Image(width:width,height:height,numChannels:4);
    var y=0;
    for(final page in draft.pageDrafts){
      final source=img.decodePng(page.png)!;
      if(source.iccProfile!=null)throw const FormatException('Multi-page color profile requires a standard RGB PDF.');
      img.compositeImage(atlas,source,dstX:0,dstY:y,blend:img.BlendMode.direct);
      y+=page.height;
    }
    final bytes=Uint8List.fromList(img.encodePng(atlas));
    if(bytes.length>maxPngBytes)throw const FormatException('Combined template artwork exceeds limit.');
    return bytes;
  }

  static String bundleIdentity(SchoolTemplateDraft draft,String contentHash,String engine)=>
    sha256.convert(utf8.encode(jsonEncode([
      draft.schoolId,draft.kind.name,draft.sourceHash,contentHash,pageMetadata(draft),engine,
    ]))).toString();

  static ({int width,int height}) packedDimensions(SchoolTemplateDraft draft)=>(
    width:draft.pageDrafts.map((p)=>p.width).reduce(math.max),
    height:draft.pageDrafts.fold<int>(0,(n,p)=>n+p.height),
  );

  static SchoolTemplateDraft _unpackPages(SchoolTemplateKind kind,String schoolId,
      Map<String,dynamic> manifest,Uint8List png){
    if(png.isEmpty || png.length>maxPngBytes)throw const FormatException('Invalid combined template bytes.');
    final raw=manifest['pages'];
    if(raw is! List || raw.length<2 || raw.length>maxSourcePages)
      throw const FormatException('Invalid multi-page template manifest.');
    final atlas=img.decodePng(png);
    if(atlas==null || atlas.width!=manifest['width'] || atlas.height!=manifest['height'] ||
      atlas.width*atlas.height>maxPixels)throw const FormatException('Invalid combined template dimensions.');
    final drafts=<SchoolTemplateDraft>[];
    var y=0,maxWidth=0;
    for(final item in raw){
      if(item is! Map || item['width'] is! int || item['height'] is! int ||
          item['fields'] is! List || item['visualSlots'] is! List)
        throw const FormatException('Invalid page mapping.');
      final w=item['width'] as int,h=item['height'] as int;
      final fields=item['fields'] as List,slots=item['visualSlots'] as List;
      if(w<80||h<80||w>atlas.width||y+h>atlas.height||fields.length>maxFields||slots.length>5)
        throw const FormatException('Invalid page bounds.');
      final cropped=img.copyCrop(atlas,x:0,y:y,width:w,height:h);
      drafts.add(SchoolTemplateDraft(kind:kind,schoolId:schoolId,
        filename:manifest['filename']?.toString()??'School template',
        sourceHash:manifest['sourceHash']?.toString()??'',
        png:Uint8List.fromList(img.encodePng(cropped)),width:w,height:h,
        fields:fields.map((f)=>SchoolTemplateField.fromJson(Map<String,dynamic>.from(f as Map))).toList(),
        visualSlots:slots.map((v)=>ForgeVisualSlot.fromJson(Map<String,dynamic>.from(v as Map))).toList()));
      y+=h;maxWidth=math.max(maxWidth,w);
    }
    if(y!=atlas.height||maxWidth!=atlas.width)throw const FormatException('Unmapped source page pixels.');
    final result=joinVerifiedPages(drafts);
    final id=manifest['templateId'];
    if(id!=null && id!=bundleIdentity(result,manifest['contentHash'].toString(),manifest['engine']?.toString()??''))
      throw const FormatException('Multi-page field-map identity is invalid.');
    return result;
  }

  static String valueFor(String key,Map<String,dynamic> record) {
    final rowKey=RegExp(r'^(feeName|feeAmount|subjectName|subjectMarks)(1[01]|[0-9])$').firstMatch(key);
    if(rowKey!=null){
      final items=rowKey.group(1)!.startsWith('fee')?record['feeItems']:record['marks'];
      if(items is! Map)return '';
      final index=int.parse(rowKey.group(2)!);
      if(index>=items.length)return '';
      final entry=items.entries.elementAt(index);
      final value=rowKey.group(1)!.endsWith('Name')?entry.key:entry.value;
      if(value is! String && value is! num)return '';
      return value.toString().trim();
    }
    final fallback=<String,List<String>>{
      'studentName':['name','fullName'],
      'name':['employeeName','staffName','fullName'],
      'class':['studentClass','grade'],
      'rollNo':['roll','rollNumber'],
      'receiptNo':['receiptNumber','receiptId'],
      'totalAmount':['amount','installmentAmount','paidAmount'],
      'dateText':['date','paymentDate','createdAtText'],
      'paymentMode':['mode','method'],
      'examName':['exam','examination'],
      'academicSession':['session','year'],
      'employeeId':['staffId','teacherId'],
      'role':['designation','position'],
      'month':['salaryMonth','period'],
    };
    dynamic value=record[key];
    if(value==null){
      for(final alias in fallback[key]??const <String>[]){
        if(record[alias]!=null){value=record[alias];break;}
      }
    }
    if(value==null || value is List || value is Map) return '';
    if(key.endsWith('Paise')&&value is num) {
      return 'Rs '+(value/100).toStringAsFixed(2);
    }
    final text=value.toString().trim();
    return text.length>150?'':text;
  }

  static double fittedTextSize(
    SchoolTemplateField field,String text,{double? pageWidth,double? pageHeight}
  ) {
    if(text.isEmpty)throw FormatException('Missing field: '+field.key);
    final width=pageWidth??PdfPageFormat.a4.width;
    final height=pageHeight??PdfPageFormat.a4.height;
    final availableWidth=field.width*width;
    final maximumFont=field.size*height;
    final estimated=availableWidth/(text.runes.length*.62);
    if(estimated<5.5){
      throw FormatException('Text does not fit legibly: '+field.key);
    }
    return estimated<maximumFont?estimated:maximumFont;
  }

  /// Continuation sheets show only rows beyond the confirmed page slots.
  /// They never stretch the school's original scanned artwork.
  static List<MapEntry<dynamic,dynamic>> continuationRows(
    SchoolTemplateDraft draft,Map<String,dynamic> record,
  ){
    final isFee=draft.kind==SchoolTemplateKind.receipt;
    if(!isFee && draft.kind!=SchoolTemplateKind.reportCard)return const [];
    final raw=record[isFee?'feeItems':'marks'];
    if(raw is! Map)return const [];
    final slots=draft.pageDrafts.fold<int>(0,(n,p)=>n+pageRowSlots(p));
    if(slots==0){
      if(raw.isNotEmpty)throw const FormatException('No verified table slots.');
      return const [];
    }
    final rows=raw.entries.toList();
    if(rows.length>math.max(maxRecordRows,slots+continuationRowsPerPage*maxContinuationPages) ||
        rows.length>slots+continuationRowsPerPage*maxContinuationPages){
      throw const FormatException('Excessive continuation row count.');
    }
    for(final row in rows){
      final name=row.key.toString().trim();
      final value=row.value;
      final rendered=value?.toString().trim()??'';
      if(name.isEmpty||name.runes.length>70||rendered.isEmpty||
          rendered.runes.length>30||(value is! String && value is! num)||
          (value is num && (!value.isFinite||value<0))){
        throw const FormatException('Invalid fee or subject row.');
      }
    }
    return rows.length<=slots?const []:rows.skip(slots).toList();
  }

  /// Imported documents do not invent school data. Do not print an overlay
  /// if its matching record value is missing or cannot fit its OCR box.
  static void validatePreviewRecord(
    SchoolTemplateDraft draft,Map<String,dynamic> record,
  ) {
    for(var index=0;index<draft.pageDrafts.length;index++){
    final page=draft.pageDrafts[index];
    final pageRecord=recordForPage(draft,record,index);
    validateFieldSet(page.kind,page.fields);
    final keys=<String>{};
    for(final field in page.fields){
      field.validate(draft.kind);
      if(!keys.add(field.key)){
        throw FormatException('Ambiguous duplicate field: '+field.key);
      }
      final value=valueFor(field.key,pageRecord);
      if(value.isEmpty){
        final rowKey=RegExp(
          r'^(feeName|feeAmount|subjectName|subjectMarks)(1[01]|[0-9])$',
        ).firstMatch(field.key);
        if(rowKey!=null){
          final rows=rowKey.group(1)!.startsWith('fee')
            ?pageRecord['feeItems']:pageRecord['marks'];
          final index=int.parse(rowKey.group(2)!);
          // Unused pre-detected row slots are intentionally white-masked.
          if(rows is Map && index>=rows.length)continue;
        }
        throw FormatException('Missing record value for '+field.key);
      }
      final pageFormat=pageFormatForDimensions(page.width,page.height);
      fittedTextSize(field,value,
        pageWidth:pageFormat.width,pageHeight:pageFormat.height);
    }
    }

    // Extra record rows are printed on separately labelled matching-stock sheets.
    // No over-capacity row can disappear from a document.
    continuationRows(draft,record);

    if(draft.kind==SchoolTemplateKind.receipt && record['feeItems'] is Map){
      final fees=record['feeItems'] as Map;
      final expected=record['expectedAmount'] ?? record['totalAmount'];
      num sum=0;
      for(final amount in fees.values){
        if(amount is! num || !amount.isFinite || amount<0){
          throw const FormatException('Invalid receipt fee amount.');
        }
        sum+=amount;
      }
      final isInstallmentOnly = record['expectedAmount'] == null && record['installmentAmount'] != null;
      if(expected != null && (expected is! num || !expected.isFinite || expected < 0 ||
          (!isInstallmentOnly && fees.isNotEmpty && (sum-expected).abs()>.011))){
        throw const FormatException('Receipt assessed total does not match fee items.');
      }
      // Installments are not the full assessed fee. When saved ledger totals
      // exist, verify their own relationship rather than summing fee heads
      // against this payment. Legacy records without these fields still work.
      final installment=record['installmentAmount'], paid=record['totalPaid'], due=record['balance'];
      for(final amount in [installment,paid,due]){
        if(amount!=null && (amount is! num || !amount.isFinite || amount<0)){
          throw const FormatException('Invalid receipt payment totals.');
        }
      }
      if(installment is num && paid is num && installment-paid>.011 ||
          expected is num && paid is num && paid-expected>.011 ||
          expected is num && paid is num && due is num && (paid+due-expected).abs()>.011){
        throw const FormatException('Receipt payment totals do not reconcile.');
      }
    }

    if(draft.kind==SchoolTemplateKind.reportCard &&
      record['marks'] is Map && record['totalMarks'] is num){
      final marks=record['marks'] as Map;
      if(draft.fields.any((f)=>f.key.startsWith('subjectMarks'))){
        if(marks.values.any((v)=>v is! num || !v.isFinite || v<0)){
          throw const FormatException('Subject marks must be numeric for this scanned table.');
        }
        final total=marks.values.fold<num>(0,(sum,v)=>sum+(v as num));
        if((total-(record['totalMarks'] as num)).abs()>.01){
          throw const FormatException('Marksheet total does not match the subject marks.');
        }
        final full=record['fullMarks'];
        final percentage=double.tryParse(record['percentage']?.toString()??'');
        if(full is num && full>0 && percentage!=null && marks.isNotEmpty){
          final perSubject=(total/(full*marks.length)*100-percentage).abs();
          final overall=(total/full*100-percentage).abs();
          if(perSubject>1.0 && overall>1.0){
            throw const FormatException('Marksheet percentage does not match marks and full marks.');
          }
        }
      }
    }

    if(draft.kind==SchoolTemplateKind.payslip){
      for(final key in const ['basicPaise','allowancePaise','deductionPaise',
        'bonusPaise','overtimePaise','netPaise','paidPaise']){
        final raw=record[key];
        if(raw!=null && (raw is! int || raw<0)){
          throw FormatException('Invalid salary value: '+key);
        }
      }
      if(record['netPaise'] is int){
        final net=record['netPaise'] as int;
        final hasComponents=record['basicPaise'] is int &&
          record['allowancePaise'] is int &&
          record['deductionPaise'] is int;
        if(hasComponents){
          final expected=(record['basicPaise'] as int)+
            (record['allowancePaise'] as int)+
            (record['bonusPaise'] as int? ??0)+
            (record['overtimePaise'] as int? ??0)-
            (record['deductionPaise'] as int);
          if(expected!=net){
            throw const FormatException('Salary components do not match net pay.');
          }
        }
        if((record['paidPaise'] as int? ??0)>net){
          throw const FormatException('Paid salary exceeds net salary.');
        }
      }
    }
  }

  static pw.Widget _renderField(
    SchoolTemplateField field,Map<String,dynamic> record,
    pw.Font font,pw.Font boldFont,List<pw.Font> fontFallback,double pageWidth,double pageHeight,
  ) {
    final value=valueFor(field.key,record);
    return pw.Positioned(
      left:field.x*pageWidth,top:field.y*pageHeight,
      child:pw.Container(
        width:field.width*pageWidth,height:field.size*pageHeight*1.8,
        color:field.mask?PdfColors.white:null,
        child:value.isEmpty?null:pw.Text(value,
          maxLines:1,overflow:pw.TextOverflow.clip,
          textAlign:switch(field.alignment){'center'=>pw.TextAlign.center,'right'=>pw.TextAlign.right,_=>pw.TextAlign.left},
          style:pw.TextStyle(font:field.bold?boldFont:font,fontFallback:fontFallback,
            fontSize:fittedTextSize(field,value,pageWidth:pageWidth,pageHeight:pageHeight),
            color:field.ink==null?PdfColors.black:PdfColor.fromHex('#'+field.ink!))),
      ),
    );
  }

  /// Refuse missing/foreign image assets: a previous person's face or
  /// signature must never survive as the background of a new document.
  static void validateVisualAssets(
    SchoolTemplateDraft draft,Map<String,dynamic> record,
    Map<String,Uint8List> visualAssets,
  ){
    for(final slot in draft.pageDrafts.expand((p)=>p.visualSlots)){
      if(slot.role=='qrCode'){
        final data=(record['qr']??record['qrText'])?.toString().trim()??'';
        if(data.isEmpty||data.length>1024){
          throw const FormatException('Verified record QR value is missing.');
        }
        continue;
      }
      final bytes=visualAssets[slot.role];
      if(bytes==null||bytes.isEmpty||bytes.length>4*1024*1024){
        throw FormatException('Required school image is missing: '+slot.role);
      }
      final decoded=img.decodeImage(bytes);
      if(decoded==null||decoded.width*decoded.height>5000000){
        throw FormatException('School image is invalid or oversized: '+slot.role);
      }
    }
  }

  static pw.Widget _renderVisualSlot(
    ForgeVisualSlot slot,Map<String,dynamic> record,
    Map<String,Uint8List> visualAssets,double pageWidth,double pageHeight,
  ){
    final qr=(record['qr']??record['qrText'])?.toString().trim()??'';
    return pw.Positioned(
      left:slot.x*pageWidth+1,top:slot.y*pageHeight+1,
      child:pw.Container(
        width:slot.width*pageWidth-2,
        height:slot.height*pageHeight-2,
        color:PdfColors.white,
        child:pw.Padding(
          padding:pw.EdgeInsets.all(1),
          child:slot.role=='qrCode'
            ?pw.BarcodeWidget(barcode:pw.Barcode.qrCode(),
              data:qr,drawText:false)
            :pw.Image(pw.MemoryImage(visualAssets[slot.role]!),
              fit:pw.BoxFit.contain),
        ),
      ),
    );
  }

  static Future<Uint8List> previewPdf(
    SchoolTemplateDraft draft,Map<String,dynamic> record,{
    Map<String,Uint8List> visualAssets=const {},
  }) async {
    validateDraft(draft);
    validatePreviewRecord(draft,record);
    validateVisualAssets(draft,record,visualAssets);
    final normal=pw.Font.ttf(await rootBundle.load('assets/id_card_regular.ttf'));
    final boldFont=draft.pageDrafts.any((p)=>p.fields.any((f)=>f.bold))?pw.Font.ttf(await rootBundle.load('assets/id_card_bold.ttf')):normal;
    // The OCR engine recognises Hindi, Bengali and Assamese, and the final
    // printed overlay must also contain their glyphs. Load the already
    // bundled fonts only when the current school record needs them.
    final indic=RegExp(r'[\u0900-\u097f\u0980-\u09ff]');
    final needIndic=List.generate(draft.pageDrafts.length,(index)=>index).any((index)=>
      draft.pageDrafts[index].fields.any((field)=>indic.hasMatch(valueFor(field.key,recordForPage(draft,record,index)))));
    final fontFallback=needIndic?<pw.Font>[
      pw.Font.ttf(await rootBundle.load(
        'assets/fonts/NotoSansDevanagari[wdth,wght].ttf')),
      pw.Font.ttf(await rootBundle.load(
        'assets/fonts/NotoSansBengali[wdth,wght].ttf')),
    ]:<pw.Font>[];
    // The original imported sheet remains A4 or Legal at real paper size.
    final pageFormat=pageFormatForDimensions(draft.width,draft.height);
    final pdf=pw.Document();
    for(var index=0;index<draft.pageDrafts.length;index++){
      final source=draft.pageDrafts[index];
      final pageRecord=recordForPage(draft,record,index);
      final format=pageFormatForDimensions(source.width,source.height);
      final width=format.width,height=format.height;
      final background=pw.MemoryImage(source.png);
      pdf.addPage(pw.Page(
      pageFormat:format,margin:pw.EdgeInsets.zero,
      build:(_)=>pw.Stack(children:[
        // Give the stack the exact source page dimensions. Positioned-only
        // stacks have no intrinsic size in the PDF widget layout engine.
        pw.SizedBox(width:width,height:height),
        pw.Positioned(left:0,top:0,
          child:pw.Image(background,width:width,height:height,fit:pw.BoxFit.fill)),
        for(final f in source.fields)
          _renderField(f,pageRecord,normal,boldFont,fontFallback,width,height),
        for(final slot in source.visualSlots)
          _renderVisualSlot(slot,record,visualAssets,width,height),
      ]),
    ));
    }
    final extra=continuationRows(draft,record);
    final pages=(extra.length+continuationRowsPerPage-1)~/
      continuationRowsPerPage;
    final isFee=draft.kind==SchoolTemplateKind.receipt;
    final font=pw.TextStyle(font:normal,fontFallback:fontFallback,fontSize:10);
    for(var index=0;index<pages;index++){
      final start=index*continuationRowsPerPage;
      final rows=extra.sublist(start,
        math.min(start+continuationRowsPerPage,extra.length));
      pdf.addPage(pw.Page(
        // Keep continuation on portrait A4 or portrait Legal to match stock.
        pageFormat:pageFormat.width>pageFormat.height
          ?PdfPageFormat(pageFormat.height,pageFormat.width):pageFormat,
        margin:pw.EdgeInsets.all(36),
        build:(_)=>pw.Column(
          crossAxisAlignment:pw.CrossAxisAlignment.start,
          children:[
            pw.Text(isFee?'Fee receipt – continuation':'Report card – continuation',
              style:pw.TextStyle(font:normal,fontFallback:fontFallback,fontSize:18)),
            pw.SizedBox(height:8),
            pw.Text('Student: '+valueFor('studentName',record),style:font),
            pw.Text('Reference: '+valueFor(
              isFee?'receiptNo':'examName',record),style:font),
            pw.Text('Continuation ${index+1} / $pages – original source sheets retained',
              style:font),
            pw.SizedBox(height:12),
            pw.Divider(),
            pw.Row(children:[
              pw.Expanded(child:pw.Text(isFee?'Fee head':'Subject',style:font)),
              pw.SizedBox(width:120,child:pw.Text(
                isFee?'Amount':'Marks',style:font)),
            ]),
            pw.Divider(),
            for(final row in rows)
              pw.Container(padding:pw.EdgeInsets.symmetric(vertical:4),
                child:pw.Row(children:[
                  pw.Expanded(child:pw.Text(row.key.toString(),
                    maxLines:1,style:font)),
                  pw.SizedBox(width:120,child:pw.Text(row.value.toString(),
                    maxLines:1,style:font)),
                ])),
            pw.Spacer(),
            pw.Divider(),
            pw.Text('Extra record rows only. The full original total'
              ' remains on the original sheet.',style:font),
          ],
        ),
      ));
    }
    // Existing approved template geometry is never altered. A real salary
    // record receives its accounting identifiers on a separate audit page.
    final salaryId=record['payslipRecordId']?.toString()??'';
    if(draft.kind==SchoolTemplateKind.payslip&&salaryId.isNotEmpty){
      final payments=(record['payments'] as List? ?? []).whereType<Map>();
      final corrections=(record['paymentCorrections'] as List? ?? []).whereType<Map>();
      pdf.addPage(pw.MultiPage(
        pageFormat:PdfPageFormat.a4,margin:const pw.EdgeInsets.all(36),
        build:(_)=>[
          pw.Text('Payslip accounting reference',style:pw.TextStyle(font:normal,fontSize:18)),
          pw.SizedBox(height:12),
          pw.Text('Salary record: $salaryId',style:font),
          pw.Text('Salary month: '+valueFor('month',record),style:font),
          pw.Text('Employee ID: '+valueFor('employeeId',record),style:font),
          pw.SizedBox(height:12),
          for(final p in payments) ...[
            pw.Text("Payment ID: ${p['id']??'Not recorded'}",style:font),
            pw.Text("Amount (paise): ${p['amountPaise']??'Not recorded'} | Method: ${p['mode']??'Not recorded'}",style:font),
            pw.SizedBox(height:6),
          ],
          for(final c in corrections) ...[
            pw.Text("Correction / reversal ID: ${c['id']??'Not recorded'}",style:font),
            pw.Text("Original payment ID: ${c['paymentId']??'Not recorded'}",style:font),
            pw.Text("Adjustment (paise): ${c['differencePaise']??'Not recorded'}",style:font),
            pw.SizedBox(height:6),
          ],
          if(payments.isEmpty)pw.Text('No itemized payment identifiers recorded.',style:font),
          pw.Divider(),
          pw.Text('This audit page is a record summary, not a new payment.',style:font),
        ]));
    }
    return pdf.save();
  }

  /// Rebuild a published template only after school scope, hash, dimensions,
  /// and field manifest all pass validation.
  static SchoolTemplateDraft fromPublishedManifest({
    required SchoolTemplateKind kind,
    required String schoolId,
    required Map<String,dynamic> manifest,
    required Uint8List png,
  }) {
    verifySchool(schoolId);
    if (!const [1,2].contains(manifest['version']) || manifest['approved'] != true ||
        manifest['schoolId'] != schoolId || manifest['kind'] != kind.name ||
        manifest['contentHash'] is! String ||
        sha256.convert(png).toString() != manifest['contentHash']) {
      throw const FormatException('Published template identity or content hash is invalid.');
    }
    if (png.isEmpty || png.length > maxPngBytes) {
      throw const FormatException('Published template image exceeds safe limits.');
    }
    if(manifest['version']==2){
      if(manifest['templateId'] is! String || manifest['engine']!='TemplateForge-3')
        throw const FormatException('Multi-page template identity is missing.');
      return _unpackPages(kind,schoolId,manifest,png);
    }
    final decoded = img.decodePng(png);
    if (decoded == null || decoded.width != manifest['width'] ||
        decoded.height != manifest['height'] ||
        decoded.width * decoded.height > maxPixels) {
      throw const FormatException('Published template dimensions are invalid.');
    }
    pageFormatForDimensions(decoded.width,decoded.height);
    final raw = manifest['fields'];
    if (raw is! List || raw.isEmpty || raw.length > maxFields) {
      throw const FormatException('Published template field manifest is invalid.');
    }
    final fields = <SchoolTemplateField>[];
    final keys = <String>{};
    for (final item in raw) {
      if (item is! Map) {
        throw const FormatException('Published template field is invalid.');
      }
      final field = SchoolTemplateField.fromJson(Map<String,dynamic>.from(item));
      field.validate(kind);
      if (!keys.add(field.key)) {
        throw const FormatException('Published template has duplicate fields.');
      }
      fields.add(field);
    }
    validateFieldSet(kind,fields);
    final rawVisual=manifest['visualSlots']??const [];
    if(rawVisual is! List || rawVisual.length>5){
      throw const FormatException('Published visual slot manifest is invalid.');
    }
    final visualSlots=<ForgeVisualSlot>[];
    for(final raw in rawVisual){
      if(raw is! Map)throw const FormatException('Invalid visual slot.');
      visualSlots.add(ForgeVisualSlot.fromJson(Map<String,dynamic>.from(raw)));
    }
    final sourceHash = manifest['sourceHash']?.toString() ?? '';
    if (sourceHash.length != 64 ||
        !RegExp(r'^[a-f0-9]{64}').hasMatch(sourceHash)) {
      throw const FormatException('Published template source hash is invalid.');
    }
    final templateId = manifest['templateId']?.toString();
    if (templateId != null) {
      final engine = manifest['engine']?.toString() ?? '';
      final identity = sourceHash + ':' + manifest['contentHash'].toString() +
        ':' + jsonEncode(fields.map((f)=>f.toJson()).toList()) +
        (visualSlots.isEmpty?'':':'+jsonEncode(
          visualSlots.map((v)=>v.toJson()).toList())) + ':' + engine;
      final expected = sha256.convert(utf8.encode(identity)).toString();
      if (templateId.length != 64 ||
          !RegExp(r'^[a-f0-9]{64}').hasMatch(templateId) ||
          templateId != expected) {
        throw const FormatException('Published template field-map identity is invalid.');
      }
    }
    final published=SchoolTemplateDraft(
      kind: kind, schoolId: schoolId,
      filename: manifest['filename']?.toString() ?? 'School template',
      sourceHash: sourceHash, png: Uint8List.fromList(png),
      width: decoded.width, height: decoded.height, fields: fields,
      visualSlots:visualSlots,
    );
    validateDraft(published);
    return published;
  }

  static Future<List<SchoolTemplateDraft>> loadLocalDrafts({
    required SchoolTemplateKind kind, required String schoolId,
    bool pendingPublicationOnly=false,
  }) async {
    verifySchool(schoolId);
    final root = await getApplicationSupportDirectory();
    final scope = sha256.convert(utf8.encode(schoolId)).toString().substring(0, 32);
    final folder = Directory(root.path + Platform.pathSeparator + 'template_drafts' +
      Platform.pathSeparator + scope + Platform.pathSeparator + kind.name);
    if (!await folder.exists()) return [];
    final entries = await folder.list(followLinks: false).toList();
    final manifests = entries.whereType<File>()
      .where((f) => f.path.endsWith('.json') && (!pendingPublicationOnly ||
        File(f.path.substring(0,f.path.length-5)+'.publish-pending').existsSync())).toList()
      ..sort((a, b) => b.path.compareTo(a.path));
    final drafts = <SchoolTemplateDraft>[];
    for (final manifest in manifests.take(30)) {
      try {
        final meta = jsonDecode(await manifest.readAsString());
        if (meta is! Map<String, dynamic> || !const [1,2].contains(meta['version']) ||
            meta['approved'] != false || meta['schoolId'] != schoolId ||
            meta['kind'] != kind.name) continue;
        final hash = meta['sourceHash']?.toString() ?? '';
        if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) continue;
        final raster = File(manifest.path.substring(0, manifest.path.length - 5) + '.png');
        if (!await raster.exists()) continue;
        final imageBytes = await raster.readAsBytes();
        if (imageBytes.length > maxPngBytes) continue;
        if(meta['contentHash']!=null &&
          meta['contentHash']!=sha256.convert(imageBytes).toString())continue;
        if(meta['version']==2){
          if(meta['contentHash'] is! String || sha256.convert(imageBytes).toString()!=meta['contentHash'])continue;
          final candidate=_unpackPages(kind,schoolId,meta,imageBytes);
          if(meta['draftIdentity']!=bundleIdentity(candidate,meta['contentHash'].toString(),'local-draft'))continue;
          if(pendingPublicationOnly && !await hasPendingPublication(candidate))continue;
          drafts.add(candidate);continue;
        }
        final decoded = img.decodePng(imageBytes);
        if (decoded == null || decoded.width != meta['width'] ||
            decoded.height != meta['height'] ||
            decoded.width * decoded.height > maxPixels) continue;
        final rawFields = meta['fields'];
        if (rawFields is! List || rawFields.length > maxFields) continue;
        final fields = <SchoolTemplateField>[];
        for (final raw in rawFields) {
          if (raw is! Map<String, dynamic>) throw const FormatException('Invalid field');
          final field = SchoolTemplateField.fromJson(raw);
          field.validate(kind);
          fields.add(field);
        }
        final rawVisual=meta['visualSlots']??const [];
        if(rawVisual is! List || rawVisual.length>5)continue;
        final slots=<ForgeVisualSlot>[];
        for(final raw in rawVisual){
          if(raw is! Map)throw const FormatException('Invalid visual slot');
          slots.add(ForgeVisualSlot.fromJson(Map<String,dynamic>.from(raw)));
        }
        final candidate=SchoolTemplateDraft(kind: kind, schoolId: schoolId,
          filename: meta['filename']?.toString() ?? 'Imported template',
          sourceHash: hash, png: Uint8List.fromList(imageBytes),
          width: decoded.width, height: decoded.height, fields: fields,
          visualSlots:slots);
        validateDraft(candidate);
        if(meta['draftIdentity']!=null &&
          meta['draftIdentity']!=localDraftIdentity(candidate))continue;
        if(pendingPublicationOnly && !await hasPendingPublication(candidate))continue;
        drafts.add(candidate);
      } catch (_) {
        // A corrupt local draft must never hide other previously saved versions.
      }
    }
    return drafts;
  }

  /// Stable across retries: the same source, OCR fields and verified image
  /// geometry are one draft, not a new duplicate on every upload attempt.
  static String localDraftIdentity(SchoolTemplateDraft draft){
    if(draft.additionalPages.isNotEmpty)return bundleIdentity(draft,
      sha256.convert(packedArtwork(draft)).toString(),'local-draft');
    final digest=sha256.convert(draft.png).toString();
    final map=jsonEncode([
      draft.schoolId,draft.kind.name,draft.sourceHash,digest,
      draft.fields.map((f)=>f.toJson()).toList(),
      draft.visualSlots.map((slot)=>slot.toJson()).toList(),
    ]);
    return sha256.convert(utf8.encode(map)).toString();
  }

  static Future<File> _pendingPublicationFile(SchoolTemplateDraft draft) async {
    verifySchool(draft.schoolId);
    final root=await getApplicationSupportDirectory();
    final scope=sha256.convert(utf8.encode(draft.schoolId)).toString().substring(0,32);
    final identity=localDraftIdentity(draft);
    final sep=Platform.pathSeparator;
    return File(root.path+sep+'template_drafts'+sep+scope+sep+draft.kind.name+sep+
      draft.sourceHash+'-'+identity.substring(0,24)+'.publish-pending');
  }

  static Future<bool> hasPendingPublication(SchoolTemplateDraft draft) async {
    try{
      final marker=await _pendingPublicationFile(draft);
      return await marker.exists() && await marker.length()==64 &&
        await marker.readAsString()==localDraftIdentity(draft);
    }catch(_){return false;}
  }

  // Only the explicit approval path may create a publication marker.
  // Old drafts lacking this marker are never auto-published.
  static Future<void> markPublicationPending(SchoolTemplateDraft draft,{
    required String Function() currentSchoolId,
  }) async {
    await saveLocalDraft(draft,currentSchoolId:currentSchoolId);
    final marker=await _pendingPublicationFile(draft);
    if(currentSchoolId()!=draft.schoolId)throw StateError('School changed before approval persistence.');
    if(await hasPendingPublication(draft))return;
    final temp=File(marker.path+'.'+DateTime.now().microsecondsSinceEpoch.toString()+'.tmp');
    try{
      await temp.writeAsString(localDraftIdentity(draft),flush:true);
      if(currentSchoolId()!=draft.schoolId)throw StateError('School changed before approval persistence.');
      await temp.rename(marker.path);
    }finally{if(await temp.exists())await temp.delete();}
  }

  static Future<void> clearPendingPublication(SchoolTemplateDraft draft) async {
    final marker=await _pendingPublicationFile(draft);
    if(await hasPendingPublication(draft))await marker.delete();
  }

  /// Local school-scoped DRAFT ONLY; never replaces approved school templates.
  static Future<void> saveLocalDraft(SchoolTemplateDraft draft, {
    required String Function() currentSchoolId,
  }) async {
    verifySchool(draft.schoolId);
    validateDraft(draft);
    if (currentSchoolId() != draft.schoolId) {
      throw StateError('School changed before template save.');
    }
    final root = await getApplicationSupportDirectory();
    final scope = sha256.convert(utf8.encode(draft.schoolId)).toString().substring(0, 32);
    final folder = Directory(root.path + Platform.pathSeparator + 'template_drafts' +
      Platform.pathSeparator + scope + Platform.pathSeparator + draft.kind.name);
    await folder.create(recursive: true);
    if (currentSchoolId() != draft.schoolId) throw StateError('School changed.');
    final packed=packedArtwork(draft),dims=packedDimensions(draft);
    final contentHash=sha256.convert(packed).toString();
    final multi=draft.additionalPages.isNotEmpty;
    final identity=multi?bundleIdentity(draft,contentHash,'local-draft'):localDraftIdentity(draft);
    final base = folder.path + Platform.pathSeparator + draft.sourceHash + '-' +
      identity.substring(0,24);
    final finalPng=File('$base.png'),finalJson=File('$base.json');
    if(await finalPng.exists() && await finalJson.exists()){
      try{
        final raw=jsonDecode(await finalJson.readAsString());
        final pngHash=sha256.convert(await finalPng.readAsBytes()).toString();
        if(raw is Map && raw['draftIdentity']==identity &&
            raw['contentHash']==pngHash && pngHash==contentHash){
          return; // Verified idempotent save.
        }
      }catch(_){}
      throw StateError('Existing same-version school draft failed integrity verification.');
    }
    final attempt=DateTime.now().toUtc().microsecondsSinceEpoch.toString();
    final tmpPng = File('$base.$attempt.png.tmp');
    final tmpJson = File('$base.$attempt.json.tmp');
    final metadata = {
      'version': multi?2:1, 'approved': false, 'schoolId': draft.schoolId,
      'kind': draft.kind.name, 'filename': draft.filename,
      'sourceHash': draft.sourceHash, 'width': dims.width,
      'height': dims.height, 'contentHash':contentHash,
      if(multi)'pages':pageMetadata(draft),
      'draftIdentity':identity,
      'fields': draft.fields.map((f) => f.toJson()).toList(),
      if(draft.visualSlots.isNotEmpty)
        'visualSlots':draft.visualSlots.map((s)=>s.toJson()).toList(),
    };
    try {
      await tmpPng.writeAsBytes(packed, flush: true);
      await tmpJson.writeAsString(jsonEncode(metadata), flush: true);
      if (currentSchoolId() != draft.schoolId) {
        throw StateError('School switched before template save.');
      }
      await tmpPng.rename('$base.png');
      await tmpJson.rename('$base.json');
    } finally {
      if (await tmpPng.exists()) await tmpPng.delete();
      if (await tmpJson.exists()) await tmpJson.delete();
    }
  }
}
