import 'package:geolocator/geolocator.dart';

/// Shared by personal and class attendance. The school backend is the final
/// authority for GPS radius, accuracy, calendar and role policy.
Future<Position> captureSchoolAttendanceLocation() async {
  var permission=await Geolocator.checkPermission();
  if(permission==LocationPermission.denied) permission=await Geolocator.requestPermission();
  if(permission==LocationPermission.denied||permission==LocationPermission.deniedForever)
    throw StateError('Allow location access to verify school attendance.');
  return Geolocator.getCurrentPosition(
    desiredAccuracy:LocationAccuracy.high,timeLimit:const Duration(seconds:20));
}
