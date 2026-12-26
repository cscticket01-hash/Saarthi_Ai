import '../windows/windows_school_image_cache.dart';
import '../windows_local_firestore.dart';
import 'dart:convert';
import 'managed_school_session.dart';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'central_school_cloud.dart';

String? schoolDriveFileId(String source) {
  final uri = Uri.tryParse(source);
  if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty || uri.host != 'drive.google.com') return null;
  final match = RegExp(r'^/file/d/([A-Za-z0-9_-]{1,200})(?:/view)?$').firstMatch(uri.path);
  final id = match?.group(1) ?? (uri.path == '/uc' ? uri.queryParameters['id'] : null);
  return id != null && RegExp(r'^[A-Za-z0-9_-]{1,200}$').hasMatch(id) ? id : null;
}
Future<Uint8List?> schoolImageBytes(String source,{bool preferCached=true}) async {
  if(source.startsWith('data:image/')) { try{return UriData.parse(source).contentAsBytes();}catch(_){return null;} }
  final origin=FirebaseFirestore.instance.activeProfileId;
  final uri = Uri.tryParse(source);
  if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) return null;
  final id = schoolDriveFileId(source);
  final connection = await CentralSchoolCloud.saved();
  if (connection.isNotEmpty && id != null) {
    if(connection['managed']==true && preferCached) {
      final cached=await WindowsSchoolImageCache.read(connection['schoolId'].toString(),id);
      if(cached!=null)return cached;
    }
    final cloud = CentralSchoolCloud(endpoint:connection['endpoint']);
    try {
      if(connection['managed']==true){
        final result=await ManagedSchoolSession.callForSchool(connection['schoolId'].toString(),'managed/file/read',{'fileId':id});
        if(result['schoolId']!=connection['schoolId']||!(result['mime']?.toString()??'').startsWith('image/'))return null;
        final bytes=Uint8List.fromList(base64Decode(result['base64']));
        await WindowsSchoolImageCache.store(connection['schoolId'].toString(),id,'data:${result['mime']};base64,${base64Encode(bytes)}',profileId:origin);
        return bytes;
      }
      final token = await cloud.googleToken(connection);
      final metadata = await cloud.send('GET',Uri.https('www.googleapis.com','/drive/v3/files/$id',
        {'fields':'id,appProperties,parents,trashed'}),token:token);
      if (metadata['trashed'] == true || metadata['appProperties']?['schoolId'] != connection['schoolId'] ||
          !(metadata['parents'] as List? ?? []).contains(connection['folderId'])) return null;
      final request = http.Request('GET',Uri.https('www.googleapis.com','/drive/v3/files/$id',{'alt':'media'}))
        ..followRedirects=false..headers['Authorization']='Bearer $token';
      final response = await http.Response.fromStream(await cloud.client.send(request).timeout(const Duration(seconds:30)));
      if ((await CentralSchoolCloud.saved())['schoolId'] != connection['schoolId']) return null;
      if (response.statusCode == 200 && (response.headers['content-type'] ?? '').startsWith('image/')) return response.bodyBytes;
    } catch (_) {} finally {cloud.close();}
    return null;
  }
  // Preserve existing external/legacy images without attaching OAuth credentials.
  try {
    final response = await http.get(uri).timeout(const Duration(seconds:15));
    if (response.statusCode == 200 && (response.headers['content-type'] ?? '').startsWith('image/')) return response.bodyBytes;
  } catch (_) {}
  return null;
}
Widget schoolNetworkImage(String source,{double? width,double? height,BoxFit? fit,ImageErrorWidgetBuilder? errorBuilder}) {
  // A parent rebuild must not restart the same private Drive download. A new
  // school or source creates a fresh state, discarding any old pending result.
  return _SchoolNetworkImage(key:ValueKey(jsonEncode([
    FirebaseFirestore.instance.activeProfileId,source])),source:source,
    width:width,height:height,fit:fit,errorBuilder:errorBuilder);
}
class _SchoolNetworkImage extends StatefulWidget {
  const _SchoolNetworkImage({super.key,required this.source,this.width,this.height,this.fit,this.errorBuilder});
  final String source;
  final double? width,height;
  final BoxFit? fit;
  final ImageErrorWidgetBuilder? errorBuilder;
  @override
  State<_SchoolNetworkImage> createState()=>_SchoolNetworkImageState();
}
class _SchoolNetworkImageState extends State<_SchoolNetworkImage> {
  late Future<Uint8List?> _bytes=schoolImageBytes(widget.source);
  @override
  void didUpdateWidget(covariant _SchoolNetworkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      _bytes = schoolImageBytes(widget.source);
    }
  }
  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(future:_bytes,builder:(context,snapshot){
    if (snapshot.connectionState == ConnectionState.done && snapshot.data != null) {
      return Image.memory(snapshot.data!,width:widget.width,height:widget.height,fit:widget.fit,gaplessPlayback:true,errorBuilder:widget.errorBuilder);
    }
    if(snapshot.connectionState!=ConnectionState.done) {
      return SizedBox(width:widget.width,height:widget.height,child:const Center(
        child:SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2))));
    }
    return Tooltip(message:'Image unavailable. Click to retry.',child:InkWell(onTap:()=>setState(()=>_bytes=schoolImageBytes(widget.source)),child:SizedBox(width:widget.width,height:widget.height,child:widget.errorBuilder?.call(context,StateError('School image unavailable'),null) ?? const Icon(Icons.image_outlined))));
  });
}
