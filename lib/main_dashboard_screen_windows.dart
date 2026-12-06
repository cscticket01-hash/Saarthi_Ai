import 'windows_person_fields.dart';
import 'notice_time.dart';
import 'windows_notice_action_menu.dart';
import 'windows_payment_confirmation.dart';
import 'windows_person_avatar.dart';
import 'india_address_fields.dart';
import 'windows_inactivity_timer.dart';
import 'windows_student_excel.dart';
import 'package:file_selector/file_selector.dart' as excel_file;
import 'windows_appearance.dart';
import 'liquid_glass_theme.dart';
import 'windows_fee_settings_design.dart';
import 'windows_admin_settings_design.dart';
import 'windows_admin_security.dart';
import 'windows_settings_design.dart';
import 'school_profile_policy.dart';
import 'student_inventory_policy.dart';
import 'windows_fee_unpaid_filter.dart';
import 'windows_fee_structure.dart';
import 'promotion_session_policy.dart';
import 'windows_fee_receipt_preview.dart';
import 'fitted_document_preview.dart';
import 'document_upload_dialog.dart';
import 'document_processing_engine.dart';
import 'qr_authentication_engine.dart';
import 'windows_admin_avatar.dart';
import 'windows_profile_image_policy.dart';
import 'windows_other_staff.dart';
import 'windows_school_image_cache.dart';
import 'school_qr_link.dart';
import 'windows_school_profile_store.dart';
import 'windows_browser_print.dart';
import 'windows_connect/central_school_cloud.dart';
import 'windows_connect/managed_school_session.dart';
import 'windows_mobile_login_codes.dart';
import 'windows_school_map.dart';
import 'windows_school_map_dialog.dart';
import 'windows_connect/school_drive_images.dart';
import 'dart:async';
import 'windows_admin_sidebar.dart';
import 'windows_monthly_attendance.dart';
import 'windows_analytics_identity.dart';
import 'windows_expense_intent.dart';
import 'windows_expense_history.dart';
import 'windows_expense_receipt_preview.dart';
import 'windows_school_expense_sync.dart';
import 'windows_exam_service.dart';
import 'windows_exam_promotion_center.dart';
import 'windows_exam_policy.dart';
import 'windows_exam_history_screen.dart';
import 'windows_ui_localization.dart';
import 'windows_preferences_reset.dart';
import 'windows_school_operations.dart';
import 'windows_developer_notifications.dart';
import 'windows_staff_payroll.dart';
import 'windows_employment_salary_profile.dart';
import 'windows_school_identity.dart';
import 'windows_document_templates.dart';
import 'windows_save_pdf.dart';
import 'windows_platform_client.dart';
import 'dart:io';
import 'dart:math';
import 'windows_settings_panel.dart';
import 'windows_local_session.dart';
import 'windows_local_settings.dart';
import 'windows_connection_center.dart';
import 'windows_service_status.dart';
import 'windows_backend_bridge.dart';
import 'windows_sync_engine.dart';
import 'windows_app_restart.dart';
import 'dart:convert';
import 'package:crypto/crypto.dart' as security_crypto;
import 'windows_html_shim.dart' as html;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf/pdf.dart';
import 'windows_local_firestore.dart';
import 'windows_test_school_local_demo_seed.dart';
import 'windows_local_auth.dart';
import 'package:flutter/material.dart' hide Text, InputDecoration;
import 'windows_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'windows_mobile_scanner_shim.dart';



// ============================================================
// WINDOWS LANGUAGE / SCHOOL IDENTITY / QR HELPERS
// ============================================================

/// Single source of truth for the Google Apps Script connection on Windows.
/// Advanced Settings saves Google connection in WindowsExternalConnections,
/// so Windows feature screens must NOT read the old Firestore
/// school_config/google_drive_account document.
Future<String> _windowsGoogleScriptUrl({bool required = true}) {
  return WindowsConnectionCenter.googleScriptUrl(required: required);
}

/// Directory mutations commit locally; Drive readiness is needed only for sync.
Future<String> _windowsDirectoryMutationUrl() async {
  final saved=await CentralSchoolCloud.saved();
  if(saved['managed']==true) {
    if(FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId']!=saved['schoolId']) throw StateError('School changed. Reopen the directory.');
    return _windowsGoogleScriptUrl(required:false);
  }
  return _windowsGoogleScriptUrl();
}

String _windowsLanguage() => WindowsUiLanguage.current;
void _setWindowsLanguage(String value) => WindowsUiLanguage.change(value);
String windowsTr(String key) => WindowsUiLanguage.translate(const {
  'dashboard': 'Dashboard', 'students': 'Student Records', 'fees': 'Fees Collection',
  'exam': 'Exam Center', 'teachers': 'Teachers', 'expenses': 'School Expenses',
  'attendance': 'Attendance', 'templates': 'Templates', 'settings': 'Settings',
  'schoolSettings': 'School Settings', 'entry': 'Entry', 'exit': 'Exit',
}[key] ?? key);

String _windowsStableHash(String input) {
  var hash = 0xcbf29ce484222325;
  for (final unit in utf8.encode(input)) {
    hash ^= unit;
    hash = (hash * 0x100000001b3) & 0x7fffffffffffffff;
  }
  return hash.toRadixString(16).padLeft(16, '0');
}

Future<String> _windowsActiveSchoolProfileId() async {
  final active = FirebaseFirestore.instance.activeProfileId.trim();
  if (active.isNotEmpty && active != 'unbound') {
    return active;
  }

  final snapshot = await WindowsConnectionCenter.reload();
  return 'VS-${_windowsStableHash('${snapshot.firebaseProjectId}|${snapshot.googleScriptUrl}')}';
}

Future<Map<String, dynamic>> _windowsSchoolLocationData() async {
  try {
    final doc = await FirebaseFirestore.instance
        .collection('school_settings')
        .doc('school_location')
        .get();
    return doc.data() ?? <String, dynamic>{};
  } catch (_) {
    return <String, dynamic>{};
  }
}

Future<String> _windowsEnsurePersonLinkToken({
  required String collection,
  required String documentId,
  required Map<String, dynamic> data,
}) async {
  final person = await SchoolPersonIdentity.ensure(collection,documentId);
  if(data['name']!=null && data['name']!=person['name'])throw StateError('School record changed. Refresh the directory.');
  return person['mobileLinkToken'].toString();
}

Future<String> _windowsBuildPersonQrPayload({
  required String type,
  required String collection,
  required String documentId,
  required Map<String, dynamic> person,
}) async {
  final origin=FirebaseFirestore.instance.activeProfileId;
  final connections = await WindowsConnectionCenter.reload();
  final firebaseLink = connections.firebaseLink;
  final googleScriptUrl = connections.googleScriptUrl;
  final profileId = await _windowsActiveSchoolProfileId();
  final location = await _windowsSchoolLocationData();
  final token = await _windowsEnsurePersonLinkToken(
    collection: collection,
    documentId: documentId,
    data: person,
  );
  final managed = await CentralSchoolCloud.saved();
  if (managed['managed'] == true) {
    if (FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId'] != managed['schoolId']) throw StateError('School changed before QR creation.');
    WindowsSyncEngine.instance.scheduleSoon();
  }
  if(FirebaseFirestore.instance.activeProfileId != origin) throw StateError('School changed before QR creation.');
  final payload = <String, dynamic>{
    'app': 'VIDYA_SAARTHI',
    'v': 2,
    if(managed['managed']==true)...{'managed':true,'schoolId':managed['schoolId'],'centralEndpoint':managed['endpoint']},
    'type': type,
    'schoolProfileId': profileId,
    'firebaseProjectId': connections.firebaseProjectId,
    'firebaseLink': firebaseLink,
    'googleScriptUrl': googleScriptUrl,
    'personId': documentId,
    'linkToken': token,
    'name': person['name']?.toString() ?? '',
    'class': person['class']?.toString() ?? '',
    'rollNo': person['rollNo']?.toString() ?? '',
    'teacherId': person['teacherId']?.toString() ?? '',
    'studentUid': person[_testStudentUidField]?.toString() ?? '',
    'schoolLat': location['latitude'],
    'schoolLng': location['longitude'],
    'attendanceRadiusMeters': location['radiusMeters'] ?? 200,
  };
  return SchoolLink.encodeCompact(payload);
}

Map<String, dynamic>? _windowsParsePersonQr(String raw) {
  final clean = raw.trim();
  if (clean.isEmpty) return null;
  try {
    // Use the same version-aware identity codec as Android. A compact QR is
    // never JSON, and malformed credentials must not escape the UI callback.
    final link = SchoolLink.parse(clean);
    final metadata = clean.startsWith('{')
        ? Map<String,dynamic>.from(jsonDecode(clean) as Map)
        : <String,dynamic>{};
    return {...metadata,'app':'VIDYA_SAARTHI','v':2,'managed':link.managed,
      'schoolId':link.schoolId,'firebaseProjectId':link.projectId,
      'type':link.role,'personId':link.personId,'linkToken':link.linkToken};
  } on FormatException { return null; }


}

Future<({double latitude, double longitude, double accuracy})> _windowsCurrentPosition() async {
  const script = r'''$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Runtime.WindowsRuntime
[Windows.Devices.Geolocation.Geolocator,Windows.Devices.Geolocation,ContentType=WindowsRuntime] | Out-Null
$locator = New-Object Windows.Devices.Geolocation.Geolocator
$locator.DesiredAccuracyInMeters = 20
$op = $locator.GetGeopositionAsync()
$asTaskMethod = [System.WindowsRuntimeSystemExtensions].GetMethods() |
  Where-Object {
    $_.Name -eq 'AsTask' -and
    $_.IsGenericMethodDefinition -and
    $_.GetGenericArguments().Count -eq 1 -and
    $_.GetParameters().Count -eq 1 -and
    $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
  } |
  Select-Object -First 1
if ($null -eq $asTaskMethod) {
  throw 'Windows Runtime AsTask method unavailable.'
}
$task = $asTaskMethod.MakeGenericMethod([Windows.Devices.Geolocation.Geoposition]).Invoke($null, [object[]]@($op))
$coordinate = $task.GetAwaiter().GetResult().Coordinate
$pos = $coordinate.Point.Position
Write-Output ($pos.Latitude.ToString([System.Globalization.CultureInfo]::InvariantCulture) + "," + $pos.Longitude.ToString([System.Globalization.CultureInfo]::InvariantCulture) + "," + $coordinate.Accuracy.ToString([System.Globalization.CultureInfo]::InvariantCulture))''';
  final result = await Process.run(
    'powershell.exe',
    const ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', script],
  ).timeout(const Duration(seconds: 20));
  if (result.exitCode != 0) {
    throw StateError('Windows Location access fail: ${result.stderr}');
  }
  final parts = result.stdout.toString().trim().split(',');
  if (parts.length != 3) throw StateError('Windows GPS response invalid hai.');
  final lat = double.tryParse(parts[0]);
  final lng = double.tryParse(parts[1]);
  final accuracy = double.tryParse(parts[2]);
  if (lat == null || lng == null || accuracy == null ||
      !SchoolMapPin(lat, lng).valid || !accuracy.isFinite || accuracy < 0) {
    throw StateError('Windows GPS coordinates/accuracy invalid hain.');
  }
  return (latitude: lat, longitude: lng, accuracy: accuracy);
}

// ============================================================
// WINDOWS SECTION PASSWORD LOCKS
// These passwords are independent from the Firebase app-login password and
// from the existing Local Settings Lock.
// ============================================================

const String _windowsAdminSectionLock = 'admin_section';
const String _windowsStudentRecordsLock = 'student_records';
const String _windowsFeesCollectionLock = 'fees_collection';
const String _windowsSchoolExpensesLock = 'school_expenses';
const String _windowsAttendanceLock = 'attendance';
const String _windowsExamCenterLock = 'exam_center';
const String _windowsDeviceManagementLock = 'device_management';

class _WindowsSectionLockDefinition {
  const _WindowsSectionLockDefinition({
    required this.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
  });

  final String key;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
}

List<_WindowsSectionLockDefinition> get _windowsSectionLockDefinitions => [
  _WindowsSectionLockDefinition(
    key: _windowsStudentRecordsLock,
    title: 'Student Records',
    subtitle: 'Students, profiles aur ID cards ko protect karein.',
    icon: Icons.people_alt_rounded,
    color: WindowsAppearance.foreground(Color(0xFF00A884)),
  ),
  _WindowsSectionLockDefinition(
    key: _windowsFeesCollectionLock,
    title: 'Fees Collection',
    subtitle: 'Fee collection, receipts aur dues ko protect karein.',
    icon: Icons.payments_rounded,
    color: WindowsAppearance.foreground(Colors.greenAccent),
  ),
  _WindowsSectionLockDefinition(
    key: _windowsSchoolExpensesLock,
    title: 'School Expenses',
    subtitle: 'Expense entry, ledger aur reports ko protect karein.',
    icon: Icons.account_balance_wallet_rounded,
    color: WindowsAppearance.foreground(Colors.amberAccent),
  ),
  _WindowsSectionLockDefinition(
    key: _windowsAttendanceLock,
    title: 'Attendance',
    subtitle: 'Student/Teacher QR attendance ko protect karein.',
    icon: Icons.fact_check_rounded,
    color: WindowsAppearance.foreground(Color(0xFF69C2FF)),
  ),
  _WindowsSectionLockDefinition(
    key: _windowsExamCenterLock,
    title: 'Exam Center',
    subtitle: 'Exams, marks, results aur report cards ko protect karein.',
    icon: Icons.assignment_turned_in_rounded,
    color: WindowsAppearance.foreground(Colors.orangeAccent),
  ),
  _WindowsSectionLockDefinition(
    key: _windowsDeviceManagementLock,
    title: 'Device Management',
    subtitle: 'Authorized PCs aur device management ko protect karein.',
    icon: Icons.desktop_windows_outlined,
    color: WindowsAppearance.foreground(Color(0xFF69C2FF)),
  ),
];

/// Central school authentication and the separate App Lock guard the app.
/// Existing legacy Admin-section preferences no longer add another password.
class WindowsAdminAccessGate extends StatelessWidget {
  const WindowsAdminAccessGate({super.key,required this.child});
  final Widget child;
  @override Widget build(BuildContext context){ WindowsAppearance.watch(context); return WindowsAdminSecurityGate(child:child); }
}

// PBKDF2-HMAC-SHA256 runs off the UI isolate. Existing section passwords
// migrate after successful verification without changing the user's secret.
String _deriveSectionLockPassword(Map<String,String> input) {
  final key=utf8.encode(input['password']!);
  final salt=base64Url.decode(base64Url.normalize(input['salt']!));
  final mac=security_crypto.Hmac(security_crypto.sha256,key);
  var previous=mac.convert([...salt,0,0,0,1]).bytes;
  final derived=List<int>.from(previous);
  for(var iteration=1;iteration<120000;iteration++){
    previous=mac.convert(previous).bytes;
    for(var i=0;i<derived.length;i++)derived[i]^=previous[i];
  }
  return base64Url.encode(derived).replaceAll('=','');
}

class WindowsSectionLocks {
  WindowsSectionLocks._();

  static const WindowsSecureStorage _secure = WindowsSecureStorage();
  static const String _hashPrefix='pbkdf2-sha256-v1';

  static Future<String> _passwordKey(String sectionKey) async {
    final saved=await CentralSchoolCloud.saved();
    final suffix=saved['managed']==true?'_${saved['schoolId']}':'';
    return 'vidya_saarthi_windows_section_password_v1_$sectionKey$suffix';
  }

  static Future<String> _enabledKey(String sectionKey) async {
    final saved=await CentralSchoolCloud.saved();
    final suffix=saved['managed']==true?'_${saved['schoolId']}':'';
    return 'vidya_saarthi_windows_section_password_enabled_v1_$sectionKey$suffix';
  }

  static Future<String> _hashPassword(String password) async {
    final secureRandom=Random.secure();
    final salt=base64Url.encode(List<int>.generate(16,
      (_)=>secureRandom.nextInt(256))).replaceAll('=','');
    final value=await compute(_deriveSectionLockPassword,
      {'password':password,'salt':salt});
    return '$_hashPrefix:$salt:$value';
  }

  static bool _constantTimeEquals(String a,String b) {
    if(a.length!=b.length)return false;
    var bits=0;
    for(var i=0;i<a.length;i++)bits |= a.codeUnitAt(i)^b.codeUnitAt(i);
    return bits==0;
  }

  static Future<bool> configured(String sectionKey) async {
    final value=await _secure.read(key:await _passwordKey(sectionKey));
    return value?.isNotEmpty ?? false;
  }

  static Future<bool> enabled(String sectionKey) async {
    if (!await configured(sectionKey))return false;
    final value=await _secure.read(key:await _enabledKey(sectionKey));
    return value == null || value == 'true';
  }

  static Future<bool> verify({
    required String sectionKey,
    required String password,
  }) async {
    if(password.isEmpty||password.length>128)return false;
    final storageKey=await _passwordKey(sectionKey);
    final stored=await _secure.read(key:storageKey);
    if(stored==null||stored.isEmpty)return false;
    if(stored.startsWith('$_hashPrefix:')) {
      final segments=stored.split(':');
      if(segments.length!=3||
          !RegExp(r'^[A-Za-z0-9_-]{22}$').hasMatch(segments[1])||
          !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(segments[2]))return false;
      final candidate=await compute(_deriveSectionLockPassword,
        {'password':password,'salt':segments[1]});
      return _constantTimeEquals(candidate,segments[2]);
    }
    if(!_constantTimeEquals(stored,password))return false;
    // A previously saved six-character lock still unlocks; only new
    // passwords must meet the current minimum length.
    try {
      await _secure.write(key:storageKey,value:await _hashPassword(password));
    } catch (_) {/* Do not lock out a valid legacy credential on migration. */}
    return true;
  }

  static Future<void> addPassword({
    required String sectionKey,
    required String password,
  }) async {
    _validatePassword(sectionKey,password);
    final secret=await _hashPassword(password);
    await _secure.write(key:await _passwordKey(sectionKey),value:secret);
    await _secure.write(key:await _enabledKey(sectionKey),value:'true');
  }

  static Future<void> changePassword({
    required String sectionKey,
    required String currentPassword,
    required String newPassword,
  }) async {
    if(!await configured(sectionKey))
      throw StateError('Pehle section password add karein.');
    if(!await verify(sectionKey:sectionKey,password:currentPassword))
      throw StateError('Current section password galat hai.');
    _validatePassword(sectionKey,newPassword);
    final secret=await _hashPassword(newPassword);
    await _secure.write(key:await _passwordKey(sectionKey),value:secret);
    await _secure.write(key:await _enabledKey(sectionKey),value:'true');
  }

  static Future<void> setEnabled({
    required String sectionKey,
    required bool value,
  }) async {
    if(value && !await configured(sectionKey))
      throw StateError('Pehle section password add karein.');
    await _secure.write(key:await _enabledKey(sectionKey),
      value:value?'true':'false');
  }

  static String newPasswordRange(String sectionKey) =>
      sectionKey==_windowsDeviceManagementLock?'4â€“10':'8â€“128';

  static bool validNewPassword(String sectionKey,String password) {
    final device=sectionKey==_windowsDeviceManagementLock;
    return password.length>=(device?4:8)&&password.length<=(device?10:128)&&
        password.trim()==password;
  }

  static void _validatePassword(String sectionKey,String password) {
    if(!validNewPassword(sectionKey,password))
      throw FormatException(
        'New section password must contain ${newPasswordRange(sectionKey)} characters without surrounding spaces.');
  }
}

/// A single-use admission for the named Device Management route. It is
/// issued only after the current Admin session and optional section lock
/// have been checked on the preceding screen. No credentials are carried.
class _DeviceManagementAdmission {
  _DeviceManagementAdmission(this.profile,this.school,this.sessionGeneration);
  final String profile;
  final Object? school;
  final int sessionGeneration;
  final DateTime expires=DateTime.now().add(const Duration(seconds:5));
  bool _used=false;
  bool consume(){
    final db=FirebaseFirestore.instance;
    final ok=!_used&&DateTime.now().isBefore(expires)&&
        db.activeProfileId==profile&&db.activeProfileIdentity['schoolSyncId']==school&&
        WindowsAdminSecurity.panelSessionIsCurrent(sessionGeneration);
    _used=true;
    return ok;
  }
}

/// Direct navigation still requires the original independent Admin gate and
/// section gate. A pre-authorized click never renders those loading screens.
class WindowsDeviceManagementRoute extends StatefulWidget {
  const WindowsDeviceManagementRoute({super.key,required this.child});
  final Widget child;
  @override State<WindowsDeviceManagementRoute> createState()=>_WindowsDeviceManagementRouteState();
}
class _WindowsDeviceManagementRouteState extends State<WindowsDeviceManagementRoute>{
  bool? _admitted;
  @override void initState(){
    super.initState();
    WindowsAdminSecurity.revision.addListener(_invalidate);
    ManagedSchoolSession.changed.addListener(_invalidate);
  }
  @override void didChangeDependencies(){
    super.didChangeDependencies();
    if(_admitted!=null)return;
    final admission=ModalRoute.of(context)?.settings.arguments;
    _admitted=admission is _DeviceManagementAdmission&&admission.consume();
  }
  void _invalidate(){
    if(mounted&&_admitted==true)setState(()=>_admitted=false);
  }
  @override void dispose(){
    WindowsAdminSecurity.revision.removeListener(_invalidate);
    ManagedSchoolSession.changed.removeListener(_invalidate);
    super.dispose();
  }
  @override Widget build(BuildContext context)=>_admitted==true?widget.child:
      WindowsAdminSecurityGate(requireConfigured:true,
        child:WindowsDeviceManagementSectionGate(child:widget.child));
}

/// Optional, per-PC section lock, reached only after the independent Admin
/// Panel gate. Failure to read the lock must never reveal the directory.
class WindowsDeviceManagementSectionGate extends StatefulWidget {
  const WindowsDeviceManagementSectionGate({super.key,required this.child});
  final Widget child;
  @override State<WindowsDeviceManagementSectionGate> createState()=>_WindowsDeviceManagementSectionGateState();
}
class _WindowsDeviceManagementSectionGateState extends State<WindowsDeviceManagementSectionGate>{
  bool _opened=false,_checking=true;
  String? _error;
  @override void initState(){
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)_check();});
  }
  Future<void> _check()async{
    if(!mounted)return;
    final db=FirebaseFirestore.instance,profile=db.activeProfileId;
    final school=db.activeProfileIdentity['schoolSyncId'];
    setState((){_checking=true;_opened=false;_error=null;});
    try{
      // Never allow the optional section password to replace Admin access.
      if(!await WindowsAdminSecurity.hasPanelSession())throw StateError('Admin session expired. Reopen Admin Panel.');
      if(!mounted)return;
      final allowed=await _requireWindowsSectionPassword(context,_windowsDeviceManagementLock,'Device Management');
      if(!mounted)return;
      if(db.activeProfileId!=profile||db.activeProfileIdentity['schoolSyncId']!=school||
          !await WindowsAdminSecurity.hasPanelSession())throw StateError('Admin or school session changed. Reopen Admin Panel.');
      if(mounted)setState(()=>_opened=allowed);
    }catch(_){
      if(mounted)setState(()=>_error='Device Management access could not be verified. Reopen Admin Panel or retry.');
    }finally{if(mounted)setState(()=>_checking=false);}
  }
  @override Widget build(BuildContext context){
    if(_opened)return widget.child;
    return Scaffold(appBar:AppBar(title:const Text('Device Management')),
      body:Center(child:_checking?const CircularProgressIndicator():Column(
        mainAxisSize:MainAxisSize.min,children:[
          Text(_error??'Device Management is locked.'),
          const SizedBox(height:12),
          FilledButton(onPressed:_check,child:const Text('Unlock')),
        ])));
  }
}

const String _windowsAcademicYearRolloverMonthKey =
    'vidya_saarthi_windows_academic_year_rollover_month_v1';

class WindowsAcademicYearSettings {
  WindowsAcademicYearSettings._();

  static const WindowsSecureStorage _secure = WindowsSecureStorage();

  static int _normalizeMonth(int month) => month == 4 ? 4 : 1;

  static Future<int> load() async {
    try {
      final raw = await _secure.read(
        key: _windowsAcademicYearRolloverMonthKey,
      );
      return _normalizeMonth(int.tryParse(raw ?? '') ?? 1);
    } catch (_) {
      return 1;
    }
  }

  static Future<void> save(int month) async {
    await _secure.write(
      key: _windowsAcademicYearRolloverMonthKey,
      value: _normalizeMonth(month).toString(),
    );
  }

  static int startYear(DateTime date, int rolloverMonth) {
    return date.month >= _normalizeMonth(rolloverMonth)
        ? date.year
        : date.year - 1;
  }

  static String format(DateTime date, int rolloverMonth) {
    final start = startYear(date, rolloverMonth);
    final next = ((start + 1) % 100).toString().padLeft(2, '0');
    return '$start-$next';
  }
}

const String _windowsLicenseKeyStorageKey =
    'vidya_saarthi_windows_license_key_v1';
const String _windowsLicenseStatusStorageKey =
    'vidya_saarthi_windows_license_status_v1';
const String _windowsLicenseSavedAtStorageKey =
    'vidya_saarthi_windows_license_saved_at_v1';

/// Local license-key store for the Windows-only licensing module.
///
/// The key is kept in secure storage. Live central-Firebase/website
/// verification is intentionally a separate next step so a school Firebase
/// connection is never treated as the product-license server.
class WindowsLicenseStore {
  WindowsLicenseStore._();

  static const WindowsSecureStorage _secure = WindowsSecureStorage();

  static Future<Map<String, String>> load() async {
    try {
      return <String, String>{
        'key': (await _secure.read(key: _windowsLicenseKeyStorageKey) ?? '')
            .trim(),
        'status':
            (await _secure.read(key: _windowsLicenseStatusStorageKey) ?? '')
                .trim(),
        'savedAt':
            (await _secure.read(key: _windowsLicenseSavedAtStorageKey) ?? '')
                .trim(),
      };
    } catch (_) {
      return const <String, String>{};
    }
  }

  static Future<void> save(String key) async {
    final normalized = key.trim();
    final managed = (await CentralSchoolCloud.saved())['managed'] == true;
    if(managed){
      await ManagedSchoolSession.call('managed/licence/activate',{'key':normalized});
      // Refresh the full signed school/device session before signalling reload;
      // an old cached unactivated session must not undo the newly verified lock.
      final verified = await ManagedSchoolSession.call('managed/session');
      await WindowsPlatformClient.instance.applyManagedActivation(verified);
    }
    else {await WindowsPlatformClient.instance.refresh();await WindowsPlatformClient.instance.activate(normalized);}
    await _secure.write(key: _windowsLicenseKeyStorageKey, value: normalized);
    await _secure.write(
      key: _windowsLicenseStatusStorageKey,
      value: 'active',
    );
    await _secure.write(
      key: _windowsLicenseSavedAtStorageKey,
      value: DateTime.now().toIso8601String(),
    );
    if (managed) ManagedSchoolSession.changed.value++;
  }

  static Future<void> clear() async {
    await _secure.delete(key: _windowsLicenseKeyStorageKey);
    await _secure.delete(key: _windowsLicenseStatusStorageKey);
    await _secure.delete(key: _windowsLicenseSavedAtStorageKey);
  }
}

class WindowsLicenseSettingsPanel extends StatefulWidget {
  const WindowsLicenseSettingsPanel({super.key});

  @override
  State<WindowsLicenseSettingsPanel> createState() =>
      _WindowsLicenseSettingsPanelState();
}

class _WindowsLicenseSettingsPanelState
    extends State<WindowsLicenseSettingsPanel> {
  final _licenseKey = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  String _savedKey = '';
  String _status = '';
  String _savedAt = '';
  bool _centralManaged=false;

  @override
  void initState() {
    super.initState();
    WindowsPlatformClient.instance.state.addListener(_licenseChanged);
    _load();
  }

  void _licenseChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WindowsPlatformClient.instance.state.removeListener(_licenseChanged);
    _licenseKey.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final data = await WindowsLicenseStore.load();
    _centralManaged=(await CentralSchoolCloud.saved())['managed']==true;
    if (!mounted) return;
    setState(() {
      _savedKey = data['key'] ?? '';
      _status = data['status'] ?? '';
      _savedAt = data['savedAt'] ?? '';
      _loading = false;
    });
  }

  bool get _licenceLocked {
    final licence = WindowsPlatformClient.instance.state.value;
    return licence.allowed && licence.status == 'licensed' &&
        (!_centralManaged || licence.activated) &&
        licence.expiresAt.isAfter(DateTime.now());
  }

  bool get _renewalRequired {
    final licence = WindowsPlatformClient.instance.state.value;
    return licence.status == 'expired' || licence.status == 'licensed' &&
        !licence.expiresAt.isAfter(DateTime.now());
  }

  String _maskedKey(String key) {
    if (key.length <= 8) return key;
    return '${key.substring(0, 4)}â€¢â€¢â€¢â€¢${key.substring(key.length - 4)}';
  }

  String _statusText() {
    final real=WindowsPlatformClient.instance.state.value;
    if (_centralManaged) return real.status=='licensed' && real.allowed && real.activated ? 'License Activated âœ“' : real.status=='trial' ? 'Trial active' : real.allowed && !real.activated ? 'License activation required' : 'License ${real.status}';
    final state = WindowsPlatformClient.instance.state.value;
    if (state.allowed && state.status == 'licensed') return 'License Active';
    if (_savedKey.isEmpty) return 'License Key not added';
    if (!state.allowed) return 'License Expired';
    return 'Key saved â€” online verification pending';
  }

  Color _statusColor() {
    if (_centralManaged) return WindowsPlatformClient.instance.state.value.allowed?WindowsAppearance.foreground(const Color(0xFF00D9A5)):WindowsAppearance.foreground(Colors.redAccent);
    final state = WindowsPlatformClient.instance.state.value;
    if (state.allowed && state.status == 'licensed') return WindowsAppearance.foreground(const Color(0xFF00D9A5));
    if (_savedKey.isEmpty) return WindowsAppearance.foreground(Colors.white54);
    if (!state.allowed) return WindowsAppearance.foreground(Colors.redAccent);
    return WindowsAppearance.foreground(Colors.orangeAccent);
  }

  Future<void> _save() async {
    if (_saving || _licenceLocked) return;
    final key = _licenseKey.text.trim();
    if (key.length < 8) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.redAccent),
          content: Text('Valid Licensing Key daalein.'),
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      await WindowsLicenseStore.save(key);
      if (!mounted) return;
      setState(() {
        _savedKey = key;
        _status = 'active';
        _savedAt = DateTime.now().toIso8601String();
        _saving = false;
        _licenseKey.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Color(0xFF00A884)),
          content: Text('Licensing Key secure storage me save ho gayi.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.redAccent),
          content: Text('Licensing Key save error: $e'),
        ),
      );
    }
  }

  Future<void> _clear() async {
    if (_saving || _licenceLocked) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) { WindowsAppearance.watch(dialogContext); return  AlertDialog(
        backgroundColor: WindowsAppearance.background(const Color(0xFF172229)),
        title: const Text('Remove Licensing Key'),
        content: const Text(
          'Saved key is device se remove ho jayegi. Website verification record delete nahi hoga.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Remove'),
          ),
        ],
      ); },
    );
    if (confirm != true || _licenceLocked) return;

    if (!mounted) return;
    setState(() => _saving = true);
    try {
      await WindowsLicenseStore.clear();
      if (!mounted) return;
      setState(() {
        _savedKey = '';
        _status = '';
        _savedAt = '';
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('No saved key remains on this device. Online licence unchanged.'),
      ));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Saved key could not be removed. Please retry.'),
      ));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _licenceDate(DateTime d) {const months=['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];final v=d.toLocal();return '${v.day.toString().padLeft(2,'0')} ${months[v.month-1]} ${v.year}';}

  String _savedAtText() {
    final date = DateTime.tryParse(_savedAt);
    if (date == null) return 'Not saved yet';
    return date.toLocal().toString().split('.').first;
  }

  @override
  Widget build(BuildContext context) {WindowsAppearance.watch(context);
    if (_loading) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(22),
          child: CircularProgressIndicator(color: WindowsAppearance.foreground(Color(0xFF00A884))),
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: WindowsAppearance.background(const Color(0xFF172229)),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: WindowsAppearance.outline(Colors.white10)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.vpn_key_rounded, color: WindowsAppearance.foreground(Colors.orangeAccent)),
              const SizedBox(width: 10),
               Expanded(
                child: Text(
                  'Licensing Key',
                  style: TextStyle(fontFamily: 'Segoe UI', 
                    color: WindowsAppearance.foreground(Colors.white),
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                _statusText(),
                style: TextStyle(fontFamily: 'Segoe UI', 
                  color: _statusColor(),
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: WindowsAppearance.background(const Color(0xFF0F191F)),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: WindowsAppearance.outline(Colors.white12)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const Icon(Icons.verified_outlined, size: 20),
                  const SizedBox(width: 12),
                  Expanded(child: Text('Activation state',
                    style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white70)))),
                  Text(_licenceLocked ? 'Active âœ“' : _statusText(),
                    key: const ValueKey('school-activation-state'),
                    style: TextStyle(fontFamily: 'Segoe UI',
                      color: _statusColor(), fontWeight: FontWeight.w800)),
                  if (_licenceLocked) Icon(Icons.lock_rounded,
                    key: const ValueKey('windows-licence-locked'),
                    size: 15, color: _statusColor()),
                ]),
                if (_centralManaged) ...[
                  const Divider(height: 22),
                  Text('Renewal date: ${_licenceDate(WindowsPlatformClient.instance.state.value.expiresAt)}',
                    key: const ValueKey('school-license-renewal-date')),
                  const SizedBox(height: 8),
                  Text('Remaining days: ${WindowsPlatformClient.instance.state.value.daysLeft}',
                    key: const ValueKey('school-license-days-left')),
                ],
              ],
            ),
          ),
          if (!_licenceLocked) const SizedBox(height: 14),
          if (!_licenceLocked) ...[
          if (_renewalRequired) const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text('Licence expired. Enter the new renewal key issued by the developer.'),
          ),
          TextField(
            controller: _licenseKey,
            textCapitalization: TextCapitalization.characters,
            style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
            decoration: InputDecoration(
              labelText: _renewalRequired ? 'New renewal licence key' : 'Enter Licensing Key',
              prefixIcon: const Icon(Icons.key_rounded),
              filled: true,
              fillColor: WindowsAppearance.background(const Color(0xFF0F191F)),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _saving ? null : _save,
              style: ElevatedButton.styleFrom(
                backgroundColor: WindowsAppearance.primary,
                foregroundColor: WindowsAppearance.onPrimary,
              ),
              icon: _saving
                  ?  SizedBox(
                      width: 17,
                      height: 17,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: WindowsAppearance.foreground(Colors.white)),
                    )
                  : const Icon(Icons.verified_user_rounded),
              label: Text(_saving ? 'Saving...' : 'Save Licensing Key'),
            ),
          ),
          ],
 
        ],
      ),
    );
  }
}

Future<bool> _requireWindowsSectionPassword(
  BuildContext context,
  String sectionKey,
  String sectionTitle,
) async {
  if (sectionKey == _windowsAdminSectionLock) {
    // Legacy web portal already signs in through Firebase; Windows App
    // admin section requires its independent password after the App Lock.
    // Never call Windows-only secure storage from the web portal.
    if(kIsWeb)return true;
    if(await WindowsAdminSecurity.hasPanelSession()) return true;
    if(!context.mounted)return false;
    final approval=await requestWindowsAdminApproval(context,
      scope:'protected-settings',target:'admin_section_access');
    if(approval==null)return false;
    try {
      await WindowsAdminSecurity.consumeApproval(
        token:approval,scope:'protected-settings',
        target:'admin_section_access');
      await WindowsAdminSecurity.grantPanelSession();
      return true;
    } catch (_) { return false; }
  }
  if (!await WindowsSectionLocks.enabled(sectionKey)) return true;
  if (!context.mounted) return false;

  final controller = TextEditingController();
  String? error;
  bool verifying = false;

  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) {WindowsAppearance.watch(dialogContext);
      return StatefulBuilder(
        builder: (context, setDialogState) {WindowsAppearance.watch(context);
          Future<void> verifyPassword() async {
            if (verifying) return;

            final password = controller.text;
            if (password.isEmpty) {
              setDialogState(() => error = 'Password required hai.');
              return;
            }

            setDialogState(() {
              verifying = true;
              error = null;
            });

            final valid = await WindowsSectionLocks.verify(
              sectionKey: sectionKey,
              password: password,
            );

            if (!dialogContext.mounted) return;
            if (valid) {
              Navigator.of(dialogContext).pop(true);
              return;
            }

            setDialogState(() {
              verifying = false;
              error = 'Galat $sectionTitle password.';
            });
          }

          return AlertDialog(
            backgroundColor: WindowsAppearance.background(const Color(0xFF172229)),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
            title: Row(
              children: [
                Icon(
                  Icons.lock_rounded,
                  color: WindowsAppearance.foreground(Color(0xFF00D9A5)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '$sectionTitle Password',
                    style:  TextStyle(fontFamily: 'Segoe UI', 
                      color: WindowsAppearance.foreground(Colors.white),
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 420,
              child: TextField(
                controller: controller,
                autofocus: true,
                obscureText: true,
                enabled: !verifying,
                onSubmitted: (_) => verifyPassword(),
                style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
                decoration: InputDecoration(
                  labelText: 'Enter $sectionTitle Password',
                  labelStyle:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white54)),
                  errorText: error,
                  prefixIcon: Icon(
                    Icons.password_rounded,
                    color: WindowsAppearance.foreground(Color(0xFF00A884)),
                  ),
                  filled: true,
                  fillColor: WindowsAppearance.background(const Color(0xFF0F191F)),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: verifying
                    ? null
                    : () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
                onPressed: verifying ? null : verifyPassword,
                icon: verifying
                    ?  SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: WindowsAppearance.foreground(Colors.white),
                        ),
                      )
                    : const Icon(Icons.lock_open_rounded, size: 17),
                label: const Text('Unlock'),
              ),
            ],
          );
        },
      );
    },
  );

  controller.dispose();
  return result == true;
}


// ============================================================
// VIDYA SAARTHI WEB BOOTSTRAP BACKGROUND
// ============================================================
final bool _vidyaWebBootstrapBackgroundApplied = (() {
  try {
    html.document.documentElement?.style.backgroundColor = '#06171D';
    html.document.body?.style.backgroundColor = '#06171D';
  } catch (_) {}
  return true;
})();


// ============================================================
// WINDOWS PORTAL SESSION + FOREGROUND APP LOCK
// Only mouse clicks inside the Windows app renew the one-hour lock.
// ============================================================
const Duration _portalInactivityLimit = windowsIdleTimeout;
const String _portalSessionRoleKey = 'saarthi_portal_role_v1';
const String _portalSessionStudentIdKey = 'saarthi_portal_student_id_v1';
const String _portalSessionStudentClassKey = 'saarthi_portal_student_class_v1';
const String _portalSessionExpiryKey = 'saarthi_portal_expiry_v1';

void _savePortalSession({
  required String role,
  String? studentId,
  String? studentClass,
}) {
  try {
    final storage = html.window.localStorage;
    storage[_portalSessionRoleKey] = role;

    if (role == 'student') {
      storage[_portalSessionStudentIdKey] = studentId?.trim() ?? '';
      storage[_portalSessionStudentClassKey] = studentClass?.trim() ?? '';
    } else {
      storage.remove(_portalSessionStudentIdKey);
      storage.remove(_portalSessionStudentClassKey);
    }

    storage[_portalSessionExpiryKey] =
        DateTime.now().add(_portalInactivityLimit).millisecondsSinceEpoch.toString();
  } catch (e) {
    debugPrint('Portal session save error: $e');
  }
}

void _touchPortalSession({Duration? remaining}) {
  try {
    final storage = html.window.localStorage;
    final role = storage[_portalSessionRoleKey]?.trim() ?? '';
    if (role.isEmpty) return;

    storage[_portalSessionExpiryKey] =
        DateTime.now().add(remaining ?? _portalInactivityLimit).millisecondsSinceEpoch.toString();
  } catch (e) {
    debugPrint('Portal session refresh error: $e');
  }
}

void _clearPortalSession() {
  WindowsAdminSecurity.clearPanelSession();
  try {
    final storage = html.window.localStorage;
    storage.remove(_portalSessionRoleKey);
    storage.remove(_portalSessionStudentIdKey);
    storage.remove(_portalSessionStudentClassKey);
    storage.remove(_portalSessionExpiryKey);
  } catch (e) {
    debugPrint('Portal session clear error: $e');
  }
}

String _savedPortalRole() {
  try {
    return html.window.localStorage[_portalSessionRoleKey]?.trim() ?? '';
  } catch (_) {
    return '';
  }
}

String _savedPortalStudentId() {
  try {
    return html.window.localStorage[_portalSessionStudentIdKey]?.trim() ?? '';
  } catch (_) {
    return '';
  }
}

String _savedPortalStudentClass() {
  try {
    return html.window.localStorage[_portalSessionStudentClassKey]?.trim() ?? '';
  } catch (_) {
    return '';
  }
}

int _portalSessionRemainingSeconds() {
  try {
    final raw = html.window.localStorage[_portalSessionExpiryKey]?.trim() ?? '';
    final expiryMs = int.tryParse(raw);
    if (expiryMs == null) return 0;

    final remainingMs =
        expiryMs - DateTime.now().millisecondsSinceEpoch;
    if (remainingMs <= 0) return 0;

    final seconds = (remainingMs / 1000).ceil();
    return seconds.clamp(0, _portalInactivityLimit.inSeconds).toInt();
  } catch (_) {
    return 0;
  }
}

String _formatPortalTimer(int totalSeconds) {
  final safe = totalSeconds.clamp(0, _portalInactivityLimit.inSeconds).toInt();
  final hours = safe ~/ 3600;
  final minutes = (safe % 3600) ~/ 60;
  final seconds = safe % 60;
  return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
}

Widget _buildPortalSessionTimer(ValueNotifier<int> secondsListenable) {
  return Tooltip(
    message: 'App Lock after 1 hour without a mouse click in this app',
    child: ValueListenableBuilder<int>(
      valueListenable: secondsListenable,
      builder: (context, seconds, _) {WindowsAppearance.watch(context);
        final isLow = seconds <= 300;
        final color = isLow ? Colors.orangeAccent : const Color(0xFF00D9A5);

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
          decoration: BoxDecoration(
            color: color.withOpacity(0.10),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: color.withOpacity(0.24)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.timer_outlined, size: 12, color: WindowsAppearance.foreground(color)),
              const SizedBox(width: 4),
              Text(
                _formatPortalTimer(seconds),
                style: TextStyle(fontFamily: 'Segoe UI', 
                  color: WindowsAppearance.foreground(color),
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.2,
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}


// ============================================================
// STUDENT NOTICE NOTIFICATION (WEB / PWA)
// Student portal requires notification permission before access.
// New Firestore notices show as browser/device notifications while
// the site/PWA session is available. Existing notices are not re-spammed.
// ============================================================
bool _browserNotificationSupported() {
  try {
    return html.Notification.supported;
  } catch (_) {
    return false;
  }
}

bool _browserNotificationGranted() {
  try {
    return html.Notification.supported &&
        html.Notification.permission == 'granted';
  } catch (_) {
    return false;
  }
}

Future<bool> _requestBrowserNotificationPermission() async {
  try {
    if (!html.Notification.supported) return false;

    final current = html.Notification.permission ?? 'default';
    if (current == 'granted') return true;
    if (current == 'denied') return false;

    final result = await html.Notification.requestPermission();
    return result == 'granted';
  } catch (e) {
    debugPrint('Notification permission error: $e');
    return false;
  }
}

String _studentNoticeStorageKey(String studentClass, String studentId) {
  final raw = '${studentClass}_$studentId'
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '_');
  return 'vidya_saarthi_notice_last_$raw';
}

int _readLastStudentNoticeTimestamp(String studentClass, String studentId) {
  try {
    final raw = html.window.localStorage[
          _studentNoticeStorageKey(studentClass, studentId)
        ] ??
        '';
    return int.tryParse(raw) ?? 0;
  } catch (_) {
    return 0;
  }
}

void _writeLastStudentNoticeTimestamp(
  String studentClass,
  String studentId,
  int timestamp,
) {
  try {
    html.window.localStorage[
      _studentNoticeStorageKey(studentClass, studentId)
    ] = timestamp.toString();
  } catch (e) {
    debugPrint('Notice timestamp save error: $e');
  }
}

void _showStudentBrowserNotification({
  required String noticeId,
  required String title,
  required String description,
  required String category,
}) {
  try {
    if (!_browserNotificationGranted()) return;

    final body = description.trim().isEmpty
        ? 'School notice open karke details dekhein.'
        : description.trim();

    final notification = html.Notification(
      'Vidya Saarthi â€¢ ${category.trim().isEmpty ? 'Notice' : category.trim()}',
      body: '$title\n$body',
      tag: 'vidya_saarthi_notice_$noticeId',
    );

    notification.onClick.listen((_) {
      notification.close();
    });
  } catch (e) {
    debugPrint('Browser notification show error: $e');
  }
}


// ============================================================
// TEST STUDENT UID HELPERS
// Test-only fields/config. Final production UID can be promoted later.
// ============================================================
const String _testStudentUidField = 'studentUidTest';
const String _testStudentUidConfigDocId = 'student_uid_test_config';

DocumentReference<Map<String, dynamic>> _testStudentUidConfigRef() {
  return FirebaseFirestore.instance
      .collection('fee_settings')
      .doc(_testStudentUidConfigDocId);
}

String _normalizeIdentityPart(dynamic value) {
  return (value?.toString() ?? '')
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), ' ');
}

Map<String, dynamic> _parseTestUidPattern(String input) {
  final value = input.trim();
  final match = RegExp(r'^(.*?)(\d+)$').firstMatch(value);

  if (match == null) {
    throw const FormatException(
      'UID format ke end me number hona chahiye. Example: TEST-000001',
    );
  }

  final prefix = match.group(1) ?? '';
  final numberText = match.group(2) ?? '';

  if (prefix.trim().isEmpty || numberText.isEmpty) {
    throw const FormatException(
      'UID format sahi nahi hai. Example: TEST-000001',
    );
  }

  final startNumber = int.tryParse(numberText);
  if (startNumber == null || startNumber < 0) {
    throw const FormatException('UID starting number invalid hai.');
  }

  return {
    'prefix': prefix,
    'padding': numberText.length,
    'startNumber': startNumber,
  };
}

String _formatTestStudentUid(String prefix, int padding, int number) {
  return '$prefix${number.toString().padLeft(padding, '0')}';
}

Future<Map<String, dynamic>> _loadTestStudentUidConfig() async {
  final doc = await _testStudentUidConfigRef().get();
  return doc.data() ?? <String, dynamic>{};
}

String _compositeStudentFeeIdentity(Map<String, dynamic> student) {
  final raw = [
    _normalizeIdentityPart(student['name']),
    _normalizeIdentityPart(student['parentName']),
    _normalizeIdentityPart(student['dateOfBirth']),
    _normalizeIdentityPart(student['rollNo']),
    _normalizeIdentityPart(student['parentContact']),
  ].join('|');

  final encoded = base64UrlEncode(utf8.encode(raw)).replaceAll('=', '');
  return 'CMP-$encoded';
}

String _feeIdentityForStudent(
  Map<String, dynamic> student,
  Map<String, dynamic> uidConfig,
) {
  final uid = student[_testStudentUidField]?.toString().trim() ?? '';
  final useUid = uidConfig['masterEnabled'] == true &&
      uidConfig['feesEnabled'] == true &&
      uid.isNotEmpty;

  if (useUid) return 'UID-$uid';
  // An immutable person generation survives edits to name, roll and contact.
  // Keep the composite key only for not-yet-migrated student records.
  final stable = student['mobileStableId']?.toString().trim() ?? '';
  if (stable.startsWith('p-') && stable.length > 20) return 'PERSON-$stable';
  return _compositeStudentFeeIdentity(student);
}

// ============================================================
// SCHOOL PROFILE / BRANDING CACHE
// Master copy is saved in Google Drive through Apps Script.
// Firestore keeps a fast admin-side cache so dashboard/PDF UI is instant.
// ============================================================

const String _schoolProfileCacheDocId = 'school_profile_cache';

// Memory cache keeps School Settings / branding instant inside the current session.
Map<String, dynamic>? _schoolProfileMemoryValue;
String? _schoolProfileMemoryTenant;
String? _schoolProfileScriptUrlMemoryCache;
void _ensureSchoolProfileMemoryTenant(){
  final tenant=FirebaseFirestore.instance.activeProfileId;
  if(_schoolProfileMemoryTenant!=tenant){_schoolProfileMemoryValue=null;_schoolProfileScriptUrlMemoryCache=null;_schoolProfileMemoryTenant=tenant;}
}
Map<String,dynamic>? get _schoolProfileMemoryCache{_ensureSchoolProfileMemoryTenant();return _schoolProfileMemoryValue;}
set _schoolProfileMemoryCache(Map<String,dynamic>? value){_ensureSchoolProfileMemoryTenant();_schoolProfileMemoryValue=value;}

Map<String, dynamic> _defaultSchoolProfile() => <String, dynamic>{
      // Fresh installations must start unbound. The school identity is filled
      // only after the administrator saves the selected school's profile.
      'schoolName': '',
      'principalName': '',
      'schoolContactNo': '',
      'logoUrl': '',
      'logoFileId': '',
      'sealUrl': '',
      'sealFileId': '',
      'principalSignatureUrl': '',
      'principalSignatureFileId': '',
    };

DocumentReference<Map<String, dynamic>> _schoolProfileCacheRef() {
  return FirebaseFirestore.instance
      .collection('school_config')
      .doc(_schoolProfileCacheDocId);
}

Map<String, dynamic> _mergeSchoolProfile(Map<String, dynamic>? raw) {
  return <String, dynamic>{
    ..._defaultSchoolProfile(),
    ...?raw,
    for (final prefix in ['logo', 'seal', 'principalSignature'])
      '${prefix}Url': schoolProfileImageSource(raw ?? {}, prefix),
  };
}

Future<String> _schoolProfileScriptUrl() async {
  _ensureSchoolProfileMemoryTenant();
  final tenant=FirebaseFirestore.instance.activeProfileId;
  final cachedUrl = _schoolProfileScriptUrlMemoryCache?.trim() ?? '';
  if (cachedUrl.isNotEmpty) return cachedUrl;

  final url = await _windowsGoogleScriptUrl();

  if(FirebaseFirestore.instance.activeProfileId!=tenant)throw StateError('School changed while loading its storage connection.');
  _schoolProfileScriptUrlMemoryCache = url;
  return url;
}

Future<Map<String, dynamic>> _schoolProfileBackendPost(
  Map<String, dynamic> body,
) async {
  final response = await WindowsBackendBridge.post(
    Uri.parse(await _schoolProfileScriptUrl()),
    headers: const {'Content-Type': 'text/plain;charset=utf-8'},
    body: jsonEncode(body),
  );

  if (response.statusCode != 200) {
    throw Exception('Google backend error: ${response.statusCode}');
  }

  final decoded = jsonDecode(response.body);
  if (decoded is! Map) {
    throw Exception('Google backend response invalid hai.');
  }

  final result = Map<String, dynamic>.from(decoded);
  if (result['success'] != true) {
    throw Exception(result['message'] ?? 'Google backend operation failed');
  }

  return result;
}

Future<Map<String, dynamic>> _loadSchoolProfileCache() async {
  _ensureSchoolProfileMemoryTenant();
  final tenant=FirebaseFirestore.instance.activeProfileId;
  try {
    final doc = await _schoolProfileCacheRef().get();
    if(FirebaseFirestore.instance.activeProfileId!=tenant)throw StateError('School changed while loading its profile.');
    final profile = _mergeSchoolProfile(doc.data());
    _schoolProfileMemoryCache = Map<String, dynamic>.from(profile);
    return profile;
  } catch (_) {
    if(FirebaseFirestore.instance.activeProfileId!=tenant)rethrow;
    final profile = _mergeSchoolProfile(_schoolProfileMemoryCache);
    _schoolProfileMemoryCache = Map<String, dynamic>.from(profile);
    return profile;
  }
}

Future<Map<String, dynamic>> _refreshSchoolProfileFromDrive() async {
  final reference=_schoolProfileCacheRef();
  final result = await _schoolProfileBackendPost(
    const {'action': 'get_school_profile'},
  );

  reference.requireOriginProfile();
  final raw = result['profile'];
  final profile = raw is Map
      ? _mergeSchoolProfile(Map<String, dynamic>.from(raw))
      : _defaultSchoolProfile();

  // The storage owner checks pending edits under its serialized write lock.
  // Cache refreshes must not generate outbox work or race a settings save.
  final previous = (await reference.get()).data() ?? <String,dynamic>{};
  reference.requireOriginProfile();
  if (!blankSchoolProfile(profile)) {
    await FirebaseFirestore.instance.applySyncedDocument(reference, {
      ...mergeSchoolProfileSafely(previous, profile),
      'cachedAt': FieldValue.serverTimestamp(),
    });
  }
  final saved = (await reference.get()).data();
  reference.requireOriginProfile();
  final safe = saved == null ? mergeSchoolProfileSafely(previous, profile) : _mergeSchoolProfile(saved);
  _schoolProfileMemoryCache = Map<String,dynamic>.from(safe);
  return safe;
}

Future<Map<String, dynamic>> _loadSchoolProfile({
  bool refreshFromDrive = false,
}) async {
  if (refreshFromDrive) {
    try {
      return await _refreshSchoolProfileFromDrive();
    } catch (e) {
      debugPrint('School profile Drive refresh warning: $e');
    }
  }
  return _loadSchoolProfileCache();
}

String _schoolName(Map<String, dynamic> profile) {
  final value = profile['schoolName']?.toString().trim() ?? '';
  return value;
}

String _principalName(Map<String, dynamic> profile) {
  final value = profile['principalName']?.toString().trim() ?? '';
  return value;
}

Future<Uint8List?> _downloadImageBytes(String url) async {
  final clean = url.trim();
  if (clean.isEmpty) return null;

  try {
    if (clean.startsWith('data:image/')) {
      return Uint8List.fromList(UriData.parse(clean).contentAsBytes());
    }
    return await schoolImageBytes(clean);
  } catch (e) {
    debugPrint('Image download warning: $e');
  }
  return null;
}


Widget _windowsSchoolProfileImage(String source, {BoxFit fit = BoxFit.contain, required Widget fallback}) {
  if (source.startsWith('data:image/')) {
    try {
      return Image.memory(Uint8List.fromList(UriData.parse(source).contentAsBytes()),
          fit: fit, errorBuilder: (_, __, ___) => fallback);
    } catch (_) { return fallback; }
  }
  return schoolNetworkImage(source, fit: fit, errorBuilder: (_, __, ___) => fallback);
}

// ============================================================
// EXAM CENTER MEMORY CACHE / PREFETCH
// Opens the page immediately while refreshing in background.
// ============================================================

Widget _windowsAdminModule(WindowsAdminPage page) => switch (page) {
  WindowsAdminPage.students => const AllStudentsListScreen(),
  WindowsAdminPage.fees => const FeesCollectionScreen(),
  WindowsAdminPage.exams => const ExamCenterScreen(),
  WindowsAdminPage.teachers => const SchoolStaffDirectory(teachers:TeachersDirectoryScreen(embedded: true)),
  WindowsAdminPage.salary => const StaffSalaryScreen(),
  WindowsAdminPage.support => const WindowsSupportScreen(),
  WindowsAdminPage.expenses => const WindowsSchoolExpensesScreen(),
  WindowsAdminPage.attendance => const SchoolAttendanceOverview(),
  WindowsAdminPage.templates => const SchoolDocumentTemplatesScreen(),
  WindowsAdminPage.mobileLoginCodes => const WindowsMobileLoginCodes(),
  WindowsAdminPage.dashboard => const AdminDashboardScreen(),
};
String? _windowsAdminModuleLock(WindowsAdminPage page) => switch (page) {
  WindowsAdminPage.students => _windowsStudentRecordsLock,
  WindowsAdminPage.fees => _windowsFeesCollectionLock,
  WindowsAdminPage.expenses => _windowsSchoolExpensesLock,
  WindowsAdminPage.attendance => _windowsAttendanceLock,
  WindowsAdminPage.exams => _windowsExamCenterLock,
  _ => null,
};
String _windowsAdminModuleTitle(WindowsAdminPage page) => WindowsAdminSidebar.entries.firstWhere((e) => e.$1 == page).$2;
Widget _windowsSharedAdminSidebar(BuildContext context, {required ValueChanged<WindowsAdminPage> onSelected,
  required VoidCallback onLogout, VoidCallback? onAnalytics}) => WindowsAdminSidebar(
    onSelected: onSelected, onLogout: onLogout,
    header: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _schoolProfileCacheRef().snapshots(), builder: (ctx, snapshot) {WindowsAppearance.watch(ctx);
        final profile = _mergeSchoolProfile(snapshot.data?.data());
        final logo = profile['logoUrl']?.toString() ?? '';
        return Padding(padding: const EdgeInsets.all(12), child: Material(
          color: WindowsAppearance.background(const Color(0xFF123D38)), borderRadius: BorderRadius.circular(18),
          child: ListTile(onTap: onAnalytics,
            leading: SizedBox(width: 50, height: 50, child: logo.isEmpty
              ? Icon(Icons.school_rounded, color: WindowsAppearance.foreground(Color(0xFF00D9A5)), size: 34)
              : _windowsSchoolProfileImage(logo, fallback: const Icon(Icons.school_rounded))),
            title: Text(_schoolName(profile), translate: false, maxLines: 2),
            subtitle: Text('ADMIN PANEL', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Color(0xFF00D9A5)), fontSize: 10)),
          )));
      }));

// Both windows use one modal route, one size, one theme and one animation.
enum _WindowsAdminDrawerAction { analytics, logout }

Future<Object?> _showWindowsAdminDrawer(BuildContext context, {
  required bool allowAnalytics,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = RawDialogRoute<Object>(
    barrierDismissible: true,
    barrierLabel: 'Admin navigation',
    barrierColor: Colors.black.withOpacity(0.62),
    transitionDuration: const Duration(milliseconds: 280),
    pageBuilder: (dialogContext, animation, secondaryAnimation) => SafeArea(
      child: Align(
        alignment: Alignment.centerLeft,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(-1, 0), end: Offset.zero,
          ).animate(CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          )),
          child: Drawer(
          width: WindowsAdminSidebar.width,
          backgroundColor: WindowsAppearance.presetId == 'midnight-glass'
              ? Colors.transparent : null,
          child: _windowsSharedAdminSidebar(dialogContext,
            onAnalytics: allowAnalytics
                ? () => navigator.pop(_WindowsAdminDrawerAction.analytics)
                : null,
            onLogout: () => navigator.pop(_WindowsAdminDrawerAction.logout),
            onSelected: (page) => navigator.pop(page)),
          ),
        ),
      ),
    ),
    transitionBuilder: (context, animation, secondaryAnimation, child) => child,
  );
  final selection = await navigator.push(route);
  // Finish closing the drawer before opening another route or password dialog.
  await route.completed;
  return selection;
}

Widget _windowsAdminMenuButton(VoidCallback onPressed) =>
  Material(
              color: WindowsAppearance.background(Colors.transparent),
              child: InkWell(
                borderRadius: BorderRadius.circular(13),
                onTap: onPressed,
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: WindowsAppearance.gradientColors([Color(0xFF00A884), Color(0xFF00C896)]),
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(13),
                    boxShadow: [
                      BoxShadow(
                        color: WindowsAppearance.shadow(const Color(0xFF00A884).withOpacity(0.22)),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child:  Icon(
                    Icons.menu_rounded,
                    color: WindowsAppearance.foreground(Colors.white),
                    size: 25,
                  ),
                ),
              ),
            );

Future<void> _windowsConfirmLogout(BuildContext context) async {
  final confirmed = await showDialog<bool>(context: context, builder: (ctx) { WindowsAppearance.watch(ctx); return  AlertDialog(
    title: const Text('Logout Admin?'), content: const Text('Logout karne ke baad App Lock dikhega.'),
    actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Logout'))]); });
  if (confirmed != true) return;
  _clearPortalSession();
  await WindowsLocalSession.logout();
  await FirebaseAuth.instance.signOut();
  if (context.mounted) Navigator.of(context).pushNamedAndRemoveUntil('/local-login', (_) => false);
}

class _ExamCenterSnapshot {
  const _ExamCenterSnapshot({
    required this.exams,
    required this.results,
    required this.studentCounts,
    required this.loadedAt,
  });

  final List<Map<String, dynamic>> exams;
  final List<Map<String, dynamic>> results;
  final Map<String, int> studentCounts;
  final DateTime loadedAt;
}

class _ExamCenterDataCache {
  static _ExamCenterSnapshot? snapshot;
  static Future<_ExamCenterSnapshot>? _inFlight;
  static String _profile = '';
  static String _school = '';

  static String get _currentSchool =>
      FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId']
          ?.toString() ?? '';

  static void _invalidateOnSchoolChange() {
    final profile = FirebaseFirestore.instance.activeProfileId;
    final school = _currentSchool;
    if (_profile != profile || _school != school) {
      snapshot = null;
      _inFlight = null;
      _profile = profile;
      _school = school;
    }
  }

  static _ExamCenterSnapshot? get snapshotForCurrentSchool {
    _invalidateOnSchoolChange();
    return snapshot;
  }

  static void invalidateAfterMutation() {
    snapshot = null;
    _inFlight = null;
  }

  static Future<_ExamCenterSnapshot> refresh({bool force = false}) async {
    _invalidateOnSchoolChange();
    final profile = FirebaseFirestore.instance.activeProfileId;
    final school = _currentSchool;
    final cached = snapshot;
    if (!force && cached != null) {
      final age = DateTime.now().difference(cached.loadedAt);
      if (age < const Duration(seconds: 45)) {
        return cached;
      }
    }

    if (_inFlight != null) return _inFlight!;

    final future = _fetch();
    _inFlight = future;

    try {
      final value = await future;
      if (_profile != profile || _school != school) {
        throw StateError('School changed. Refresh the exam screen.');
      }
      if (!identical(_inFlight, future)) {
        return refresh(force: true);
      }
      snapshot = value;
      return value;
    } finally {
      if (identical(_inFlight, future)) _inFlight = null;
    }
  }

  static Future<_ExamCenterSnapshot> _fetch() async {
    final result = await WindowsExamService.request({'action': 'list_exam_center'});
    if (result['success'] != true) {
      throw Exception(result['message'] ?? 'Exam Center load failed');
    }

    List<Map<String, dynamic>> convert(dynamic raw) => raw is List
        ? raw
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : <Map<String, dynamic>>[];

    final exams = convert(result['exams']);
    final results = convert(result['results']);

    final classes = exams
        .map((e) => e['studentClass']?.toString().trim() ?? '')
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();

    final countEntries = await Future.wait<MapEntry<String, int>>(
      classes.map((className) async {
        try {
          final snapshot = await FirebaseFirestore.instance
              .collection('students_directory')
              .where('class', isEqualTo: className)
              .get();
          return MapEntry(className, snapshot.docs.where((doc) => WindowsExamPolicy.activeStudent(doc.data())).length);
        } catch (_) {
          return MapEntry(className, 0);
        }
      }),
    );

    return _ExamCenterSnapshot(
      exams: exams,
      results: results,
      studentCounts: Map<String, int>.fromEntries(countEntries),
      loadedAt: DateTime.now(),
    );
  }
}


// ============================================================
// MAIN DASHBOARD
// Opens directly to School Portal.
// AI Chat / Chat history / AI navigation removed completely.
// ============================================================
class MainDashboardScreen extends StatelessWidget {
  const MainDashboardScreen({super.key});

  @override
  Widget build(BuildContext context) {WindowsAppearance.watch(context);
    return const SchoolAdminLoginScreen();
  }
}

// ============================================================
// SCHOOL ADMIN / STUDENT LOGIN
// ============================================================
class SchoolAdminLoginScreen extends StatefulWidget {
  const SchoolAdminLoginScreen({super.key});

  @override
  State<SchoolAdminLoginScreen> createState() => _SchoolAdminLoginScreenState();
}

class _SchoolAdminLoginScreenState extends State<SchoolAdminLoginScreen> {
  bool _isAdminMode = true;
  bool _isRestoringSession = true;
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _obscurePassword = true;
  bool _isLoggingIn = false;

  // QR scanner state - Student mode only.
  bool _showInlineScanner = false;
  bool _scanHandled = false;
  bool _isQrVerifying = false;
  String? _scanError;
  Map<String, dynamic>? _scannedStudentData;

  String _selectedClass = 'Class 1';

  final List<String> _classList =
      List.generate(12, (index) => 'Class ${index + 1}');

  @override
  void initState() {
    super.initState();
    _restoreSavedPortalSession();
  }

  Future<void> _restoreSavedPortalSession() async {
    final role = _savedPortalRole();
    final remaining = _portalSessionRemainingSeconds();

    if (role.isEmpty || remaining <= 0) {
      _clearPortalSession();
      if (mounted) {
        setState(() => _isRestoringSession = false);
      }
      return;
    }

    if (role == 'admin') {
      User? user = FirebaseAuth.instance.currentUser;

      if (user == null) {
        try {
          user = await FirebaseAuth.instance
              .authStateChanges()
              .firstWhere((value) => value != null)
              .timeout(const Duration(seconds: 3));
        } catch (_) {
          user = FirebaseAuth.instance.currentUser;
        }
      }

      if (user == null) {
        _clearPortalSession();
        if (mounted) {
          setState(() => _isRestoringSession = false);
        }
        return;
      }

      if (!mounted) return;

      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;

        final adminSectionUnlocked = await _requireWindowsSectionPassword(
          context,
          _windowsAdminSectionLock,
          'Admin Section',
        );
        if (!adminSectionUnlocked) {
          _clearPortalSession();
          await FirebaseAuth.instance.signOut();
          if (mounted) {
            setState(() => _isRestoringSession = false);
          }
          return;
        }

        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (appearanceContext) { WindowsAppearance.watch(appearanceContext); return  const AdminDashboardScreen(); },
          ),
        );

        if (mounted) {
          setState(() => _isRestoringSession = false);
        }
      });
      return;
    }

    if (role == 'student') {
      final studentId = _savedPortalStudentId();
      final studentClass = _savedPortalStudentClass();

      if (studentId.isEmpty || studentClass.isEmpty) {
        _clearPortalSession();
        if (mounted) {
          setState(() => _isRestoringSession = false);
        }
        return;
      }

      if (!mounted) return;

      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;

        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (appearanceContext) { WindowsAppearance.watch(appearanceContext); return  StudentPortalScreen(
              studentId: studentId,
              studentClass: studentClass,
            ); },
          ),
        );

        if (mounted) {
          setState(() => _isRestoringSession = false);
        }
      });
      return;
    }

    _clearPortalSession();
    if (mounted) {
      setState(() => _isRestoringSession = false);
    }
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _switchRole(bool isAdmin) {
    setState(() {
      _isAdminMode = true;
      _usernameController.clear();
      _passwordController.clear();

      // Scanner should never remain active when changing role.
      _showInlineScanner = false;
      _scanHandled = false;
      _isQrVerifying = false;
      _scanError = null;
      _scannedStudentData = null;
    });
  }

  String _normalizeDob(String value) {
    final cleaned = value
        .trim()
        .replaceAll('-', '/')
        .replaceAll('.', '/')
        .replaceAll(RegExp(r'\s+'), '');
    final parts = cleaned.split('/');
    if (parts.length != 3) return '';
    final day = parts[0].padLeft(2, '0');
    final month = parts[1].padLeft(2, '0');
    final year = parts[2];
    if (year.length != 4) return '';
    return '$day/$month/$year';
  }

  // ============================================================
  // MOBILE-ONLY INLINE STUDENT ID SCANNER
  // Scanner stays on THIS login page. Desktop is hidden.
  // ============================================================

  bool _isMobileScannerDevice() {
    final userAgent = html.window.navigator.userAgent.toLowerCase();

    return userAgent.contains('android') ||
        userAgent.contains('iphone') ||
        userAgent.contains('ipad') ||
        userAgent.contains('ipod') ||
        userAgent.contains('mobile');
  }

void _startInlineScanner() {
  if (_isAdminMode) return;

  setState(() {
    _showInlineScanner = true;
    _scanHandled = false;
    _isQrVerifying = false;
    _scanError = null;
    _scannedStudentData = null;
    _passwordController.clear();
  });
}

  void _closeInlineScanner() {
    setState(() {
      _showInlineScanner = false;
      _scanHandled = false;
      _isQrVerifying = false;
      _scanError = null;
    });
  }

  void _clearScannedStudent() {
    setState(() {
      _showInlineScanner = false;
      _scanHandled = false;
      _isQrVerifying = false;
      _scanError = null;
      _scannedStudentData = null;
      _usernameController.clear();
      _passwordController.clear();
    });
  }

  String? _extractRecordIdFromQr(String qrValue) {
    final value = qrValue.trim();

    // New secure card format.
    final isNewCard = value.contains('VIDYA_SAARTHI_STUDENT_CARD') ||
        value.contains('SVN_STUDENT_CARD');

    // Temporary support for previously printed cards.
    final isOldCard = value.contains('STUDENT VERIFICATION') &&
        value.contains('SARASWATI VIDYA NIKETAN');

    if (!isNewCard && !isOldCard) return null;

    final lines = value.split(RegExp(r'\r?\n'));

    for (final line in lines) {
      final cleaned = line.trim();

      if (cleaned.toLowerCase().startsWith('record id:')) {
        final recordId =
            cleaned.substring('record id:'.length).trim();

        if (recordId.isNotEmpty) return recordId;
      }
    }

    return null;
  }

  void _onInlineQrDetected(BarcodeCapture capture) {
    if (_scanHandled ||
        _isQrVerifying ||
        capture.barcodes.isEmpty) {
      return;
    }

    final rawValue = capture.barcodes.first.rawValue?.trim();

    if (rawValue == null || rawValue.isEmpty) return;

    _scanHandled = true;
    _verifyScannedStudent(rawValue);
  }

  Future<void> _verifyScannedStudent(String qrValue) async {
    final recordId = _extractRecordIdFromQr(qrValue);

    if (recordId == null || recordId.isEmpty) {
      if (!mounted) return;

      setState(() {
        _scanHandled = false;
        _scanError =
            'Invalid School ID Card QR. Sahi student card scan karein.';
      });
      return;
    }

    if (mounted) {
      setState(() {
        _isQrVerifying = true;
        _scanError = null;
      });
    }

    try {
      final studentDoc = await FirebaseFirestore.instance
          .collection('students_directory')
          .doc(recordId)
          .get();

      if (!studentDoc.exists) {
        if (!mounted) return;

        setState(() {
          _isQrVerifying = false;
          _scanHandled = false;
          _scanError =
              'Is ID Card ka student record database me nahi mila.';
        });
        return;
      }

      final data = studentDoc.data() as Map<String, dynamic>;
      final studentClass = data['class']?.toString().trim() ?? '';
      final roll = data['rollNo']?.toString().trim() ?? '';
      final status = data['status']?.toString().trim().toLowerCase();

      if (status != null &&
          status.isNotEmpty &&
          status != 'active') {
        if (!mounted) return;

        setState(() {
          _isQrVerifying = false;
          _scanHandled = false;
          _scanError = 'Yeh Student ID Card Active nahi hai.';
        });
        return;
      }

      if (studentClass.isEmpty || roll.isEmpty) {
        if (!mounted) return;

        setState(() {
          _isQrVerifying = false;
          _scanHandled = false;
          _scanError =
              'Student ke Class / Roll details database me missing hain.';
        });
        return;
      }

      if (!mounted) return;

      setState(() {
        _selectedClass = studentClass;
        _usernameController.text = roll;
        _passwordController.clear();

        _scannedStudentData = data;
        _showInlineScanner = false;
        _scanHandled = false;
        _isQrVerifying = false;
        _scanError = null;
      });
    } catch (e) {
      debugPrint('Student QR verification error: $e');

      if (!mounted) return;

      setState(() {
        _isQrVerifying = false;
        _scanHandled = false;
        _scanError = 'QR verify nahi ho paya. Dobara try karein.';
      });
    }
  }

  Widget _buildInlineScannerPanel() {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: WindowsAppearance.background(const Color(0xFF0C171D)),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: WindowsAppearance.outline(const Color(0xFF00A884).withOpacity(0.45)),
        ),
        boxShadow: [
          BoxShadow(
            color: WindowsAppearance.shadow(const Color(0xFF00A884).withOpacity(0.08)),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 10),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: WindowsAppearance.background(const Color(0xFF00A884).withOpacity(0.14)),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    Icons.qr_code_scanner_rounded,
                    color: WindowsAppearance.foreground(Color(0xFF00D9A5)),
                    size: 22,
                  ),
                ),
                const SizedBox(width: 10),
                 Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'SCAN STUDENT ID CARD',
                        style: TextStyle(fontFamily: 'Segoe UI', 
                          color: WindowsAppearance.foreground(Colors.white),
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.4,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'ID card ka QR frame ke andar rakhein',
                        style: TextStyle(fontFamily: 'Segoe UI', 
                          color: WindowsAppearance.foreground(Colors.white54),
                          fontSize: 10.5,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: WindowsUiLanguage.translate('Close scanner'),
                  onPressed: _closeInlineScanner,
                  icon:  Icon(
                    Icons.close_rounded,
                    color: WindowsAppearance.foreground(Colors.white60),
                  ),
                ),
              ],
            ),
          ),
          AspectRatio(
            aspectRatio: 1.15,
            child: Stack(
              fit: StackFit.expand,
              children: [
                MobileScanner(
                  fit: BoxFit.cover,
                  onDetect: _onInlineQrDetected,
                ),

                // Dark focus overlay.
                Container(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      radius: 0.78,
                      colors: [
                        Colors.transparent,
                        Colors.black.withOpacity(0.42),
                      ],
                      stops: const [0.56, 1],
                    ),
                  ),
                ),

                Center(
                  child: Container(
                    width: 220,
                    height: 220,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: WindowsAppearance.outline(const Color(0xFF00E8B5)),
                        width: 2.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: WindowsAppearance.shadow(const Color(0xFF00E8B5))
                              .withOpacity(0.18),
                          blurRadius: 18,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: Stack(
                      children: [
                        Center(
                          child: Container(
                            margin:
                                const EdgeInsets.symmetric(horizontal: 16),
                            height: 2,
                            decoration: BoxDecoration(
                              color: WindowsAppearance.background(const Color(0xFF00E8B5)),
                              borderRadius: BorderRadius.circular(20),
                              boxShadow: [
                                BoxShadow(
                                  color: WindowsAppearance.shadow(const Color(0xFF00E8B5))
                                      .withOpacity(0.7),
                                  blurRadius: 10,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                if (_isQrVerifying)
                  Container(
                    color: WindowsAppearance.background(Colors.black.withOpacity(0.55)),
                    child:  Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(
                            color: WindowsAppearance.foreground(Color(0xFF00E8B5)),
                            strokeWidth: 3,
                          ),
                          SizedBox(height: 12),
                          Text(
                            'Student verify ho raha hai...',
                            style: TextStyle(fontFamily: 'Segoe UI', 
                              color: WindowsAppearance.foreground(Colors.white),
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (_scanError != null)
            Container(
              width: double.infinity,
              color: WindowsAppearance.background(Colors.redAccent.withOpacity(0.12)),
              padding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 10,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.error_outline_rounded,
                    color: WindowsAppearance.foreground(Colors.redAccent),
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _scanError!,
                      style: TextStyle(fontFamily: 'Segoe UI', 
                        color: WindowsAppearance.foreground(Colors.redAccent),
                        fontSize: 11,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildScanLaunchCard() {
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: _startInlineScanner,
      child: Ink(
        width: double.infinity,
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
          gradient:  LinearGradient(
            colors: [
              WindowsAppearance.resolve(Color(0xFF153A3A)),
              WindowsAppearance.resolve(Color(0xFF12313A)),
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: WindowsAppearance.outline(const Color(0xFF00A884).withOpacity(0.42)),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: WindowsAppearance.background(const Color(0xFF00A884).withOpacity(0.14)),
                borderRadius: BorderRadius.circular(15),
              ),
              child: Icon(
                Icons.qr_code_scanner_rounded,
                color: WindowsAppearance.foreground(Color(0xFF00E8B5)),
                size: 29,
              ),
            ),
            const SizedBox(width: 13),
             Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Scan Student ID Card',
                    style: TextStyle(fontFamily: 'Segoe UI', 
                      color: WindowsAppearance.foreground(Colors.white),
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Camera se ID card ka QR scan karein',
                    style: TextStyle(fontFamily: 'Segoe UI', 
                      color: WindowsAppearance.foreground(Colors.white54),
                      fontSize: 10.5,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_forward_ios_rounded,
              color: WindowsAppearance.foreground(Color(0xFF00D9A5)),
              size: 17,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVerifiedStudentCard() {
    final data = _scannedStudentData ?? {};
    final name = data['name']?.toString().trim() ?? 'Student';
    final studentClass = data['class']?.toString().trim() ?? _selectedClass;
    final roll = data['rollNo']?.toString().trim() ??
        _usernameController.text.trim();
    final photoUrl = data['photoUrl']?.toString().trim() ?? '';
    final parentName =
        data['parentName']?.toString().trim() ?? 'N/A';

    final initial = name.isEmpty
        ? 'S'
        : name.substring(0, 1).toUpperCase();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient:  LinearGradient(
          colors: [
            WindowsAppearance.resolve(Color(0xFF143A35)),
            WindowsAppearance.resolve(Color(0xFF162A30)),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: WindowsAppearance.outline(const Color(0xFF00A884).withOpacity(0.46)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 68,
            height: 76,
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              border: Border.all(
                color: WindowsAppearance.outline(const Color(0xFF00D9A5)),
                width: 1.6,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: photoUrl.isNotEmpty
                  ? schoolNetworkImage(
                      photoUrl,
                      fit: BoxFit.cover,
errorBuilder: (context, error, stackTrace) {
                        return _scannerPhotoFallback(initial);
                      },
                    )
                  : _scannerPhotoFallback(initial),
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.verified_rounded,
                      color: WindowsAppearance.foreground(Color(0xFF00D9A5)),
                      size: 16,
                    ),
                    SizedBox(width: 5),
                    Text(
                      'STUDENT VERIFIED',
                      style: TextStyle(fontFamily: 'Segoe UI', 
                        color: WindowsAppearance.foreground(Color(0xFF00D9A5)),
                        fontSize: 9.5,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:  TextStyle(fontFamily: 'Segoe UI', 
                    color: WindowsAppearance.foreground(Colors.white),
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '$studentClass  â€¢  Roll $roll',
                  style:  TextStyle(fontFamily: 'Segoe UI', 
                    color: WindowsAppearance.foreground(Colors.white60),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Guardian: $parentName',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:  TextStyle(fontFamily: 'Segoe UI', 
                    color: WindowsAppearance.foreground(Colors.white38),
                    fontSize: 9.5,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: WindowsUiLanguage.translate('Scan another card'),
            onPressed: _clearScannedStudent,
            icon:  Icon(
              Icons.refresh_rounded,
              color: WindowsAppearance.foreground(Colors.white54),
            ),
          ),
        ],
      ),
    );
  }

  Widget _scannerPhotoFallback(String initial) {
    return Container(
      color: WindowsAppearance.background(const Color(0xFF0E171C)),
      child: Center(
        child: Text(
          initial,
          style: TextStyle(fontFamily: 'Segoe UI', 
            color: WindowsAppearance.foreground(Color(0xFF00A884)),
            fontSize: 28,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
    );
  }

  Widget _buildManualLoginDivider() {
    return Row(
      children: [
        Expanded(
          child: Container(
            height: 1,
            color: WindowsAppearance.background(Colors.white12),
          ),
        ),
         Padding(
          padding: EdgeInsets.symmetric(horizontal: 10),
          child: Text(
            'OR LOGIN MANUALLY',
            style: TextStyle(fontFamily: 'Segoe UI', 
              color: WindowsAppearance.foreground(Colors.white30),
              fontSize: 9,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.7,
            ),
          ),
        ),
        Expanded(
          child: Container(
            height: 1,
            color: WindowsAppearance.background(Colors.white12),
          ),
        ),
      ],
    );
  }

  // ============================================================
  // EXISTING LOGIN LOGIC - KEPT INTACT
  // ============================================================

  Future<void> _handleLogin() async {
    final idText = _usernameController.text.trim();
    final password = _passwordController.text.trim();

    if (idText.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.redAccent),
          content: Text(
            _isAdminMode
                ? 'Admin Email bharein.'
                : 'Student Roll No bharein.',
          ),
        ),
      );
      return;
    }

    if (password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.redAccent),
          content: Text(
            'Password / Date of Birth bharein.',
          ),
        ),
      );
      return;
    }

    if (!_isAdminMode) {
      final notificationAllowed =
          await _requestBrowserNotificationPermission();

      if (!notificationAllowed) {
        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: Duration(seconds: 5),
            backgroundColor: WindowsAppearance.background(Colors.orangeAccent),
            content: Text(
              'Student Portal use karne ke liye Notifications Allow karna zaroori hai. Browser/site settings me Notifications Allow karke dobara Login karein.',
            ),
          ),
        );
        return;
      }
    }

    setState(() => _isLoggingIn = true);

    try {
      if (_isAdminMode) {
        await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: idText,
          password: password,
        );

        final adminSectionUnlocked = await _requireWindowsSectionPassword(
          context,
          _windowsAdminSectionLock,
          'Admin Section',
        );
        if (!adminSectionUnlocked) {
          _clearPortalSession();
          await FirebaseAuth.instance.signOut();
          return;
        }

        _savePortalSession(role: 'admin');

        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: WindowsAppearance.background(Color(0xFF00A884)),
            content: Text('Admin Login Safal hua!'),
          ),
        );

        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) { WindowsAppearance.watch(context); return
                const AdminDashboardScreen(); },
          ),
        );
        return;
      }

      final studentRoll = idText;
      final docId =
          '${_selectedClass}_Roll_$studentRoll';

      final studentDoc =
          await FirebaseFirestore.instance
              .collection('students_directory')
              .doc(docId)
              .get();

      if (!studentDoc.exists) {
        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: WindowsAppearance.background(Colors.redAccent),
            content: Text(
              'Student record nahi mila! Class aur Roll No check karein.',
            ),
          ),
        );
        return;
      }

      final studentData =
          studentDoc.data() as Map<String, dynamic>;

      final storedDob =
          studentData['dateOfBirth']
                  ?.toString()
                  .trim() ??
              '';

      if (storedDob.isEmpty) {
        if (!mounted) return;

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: WindowsAppearance.background(Colors.orangeAccent),
            content: Text(
              'Is student ka Date of Birth database mein set nahi hai.',
            ),
          ),
        );
        return;
      }

      final enteredPassword =
          password.replaceAll(RegExp(r'[\s-]'), '/');

      final normalizedStoredDob =
          _normalizeDob(storedDob);

      final normalizedEnteredDob =
          _normalizeDob(enteredPassword);

      final passwordMatched =
          normalizedStoredDob.isNotEmpty &&
              normalizedEnteredDob.isNotEmpty &&
              normalizedStoredDob ==
                  normalizedEnteredDob;

if (!passwordMatched) {
  if (!mounted) return;

  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      backgroundColor: WindowsAppearance.background(Colors.redAccent),
      content: Text(
        'Galat Password! Apna Date of Birth sahi format mein enter karein.',
      ),
    ),
  );
  return;
}

      _savePortalSession(
        role: 'student',
        studentId: studentRoll,
        studentClass: _selectedClass,
      );

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Color(0xFF00A884)),
          content: Text('Student Login Safal hua!'),
        ),
      );

      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) { WindowsAppearance.watch(context); return  StudentPortalScreen(
            studentId: studentRoll,
            studentClass: _selectedClass,
          ); },
        ),
      );
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;

      String errorMessage = 'Login details galat hain.';

      switch (e.code) {
        case 'user-not-found':
          errorMessage =
              'Yeh Admin account registered nahi hai.';
          break;
        case 'wrong-password':
        case 'invalid-credential':
          errorMessage =
              'Galat Admin Email ya Password.';
          break;
        case 'invalid-email':
          errorMessage = 'Invalid Admin Email.';
          break;
        case 'user-disabled':
          errorMessage =
              'Admin account disabled hai.';
          break;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.redAccent),
          content: Text(errorMessage),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.redAccent),
          content: Text('Login error: $e'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isLoggingIn = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {WindowsAppearance.watch(context);
    if (_isRestoringSession) {
      return Scaffold(
        backgroundColor: WindowsAppearance.background(const Color(0xFF06171D)),
        body: Container(
          width: double.infinity,
          height: double.infinity,
          decoration:  BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0, -0.25),
              radius: 1.15,
              colors: [
                WindowsAppearance.resolve(Color(0xFF0B3B3A)),
                WindowsAppearance.resolve(Color(0xFF08262D)),
                WindowsAppearance.resolve(Color(0xFF06171D)),
                WindowsAppearance.resolve(Color(0xFF041116)),
              ],
              stops: [0.0, 0.34, 0.72, 1.0],
            ),
          ),
          child:  Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.auto_stories_rounded,
                    color: WindowsAppearance.foreground(Color(0xFF00E8D0)), size: 54),
                SizedBox(height: 14),
                Text(
                  'Vidya Saarthi',
                  style: TextStyle(fontFamily: 'Segoe UI', 
                    color: WindowsAppearance.foreground(Colors.white),
                    fontSize: 24,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                SizedBox(height: 5),
                Text(
                  'SMART SCHOOL MANAGEMENT SUITE',
                  style: TextStyle(fontFamily: 'Segoe UI', 
                    color: WindowsAppearance.foreground(Color(0xFFBCE8E5)),
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.7,
                  ),
                ),
                SizedBox(height: 20),
                SizedBox(
                  width: 26,
                  height: 26,
                  child: CircularProgressIndicator(
                    color: WindowsAppearance.foreground(Color(0xFF00D9A5)),
                    strokeWidth: 2.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final media = MediaQuery.of(context);
    final screenWidth = media.size.width;
    final screenHeight = media.size.height;
    final isCompact = screenWidth < 700;
    final showMobileScanner = !_isAdminMode && screenWidth <= 700;

    Widget decorationIcon(
      IconData icon, {
      double size = 120,
      double opacity = 0.16,
    }) {
      return Icon(
        icon,
        size: size,
        color: WindowsAppearance.foreground(const Color(0xFF00E8D0)).withOpacity(opacity),
      );
    }

    Widget brandHeader() {
      final logo = Container(
        width: isCompact ? 68 : 82,
        height: isCompact ? 68 : 82,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: WindowsAppearance.gradientColors([
              Color(0xFF33E9D0),
              Color(0xFF00A8FF),
            ]),
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: WindowsAppearance.shadow(const Color(0xFF00E8D0).withOpacity(0.25)),
              blurRadius: 28,
              spreadRadius: 2,
            ),
          ],
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(
              Icons.auto_stories_rounded,
              color: WindowsAppearance.foreground(Colors.white),
              size: isCompact ? 38 : 46,
            ),
            Positioned(
              top: 5,
              right: 7,
              child: Icon(
                Icons.star_rounded,
                color: WindowsAppearance.foreground(Colors.amberAccent),
                size: isCompact ? 16 : 19,
              ),
            ),
          ],
        ),
      );

      final title = Column(
        crossAxisAlignment:
            isCompact ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          RichText(
            textAlign: isCompact ? TextAlign.center : TextAlign.left,
            text: TextSpan(
              children: [
                TextSpan(
                  text: 'Vidya ',
                  style: TextStyle(fontFamily: 'Segoe UI', 
                    color: WindowsAppearance.foreground(Colors.white),
                    fontSize: isCompact ? 36 : 52,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -1.0,
                  ),
                ),
                TextSpan(
                  text: 'Saarthi',
                  style: TextStyle(fontFamily: 'Segoe UI', 
                    color: WindowsAppearance.foreground(const Color(0xFF00E8D0)),
                    fontSize: isCompact ? 36 : 52,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -1.0,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 5),
          Text(
            'SMART SCHOOL MANAGEMENT SUITE',
            textAlign: isCompact ? TextAlign.center : TextAlign.left,
            style: TextStyle(fontFamily: 'Segoe UI', 
              color: WindowsAppearance.foreground(const Color(0xFFBCE8E5)).withOpacity(0.82),
              fontSize: isCompact ? 10.5 : 13,
              fontWeight: FontWeight.w700,
              letterSpacing: isCompact ? 2.0 : 3.2,
            ),
          ),
        ],
      );

      return Column(
        children: [
          if (isCompact)
            Column(
              children: [
                logo,
                const SizedBox(height: 14),
                title,
              ],
            )
          else
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                logo,
                const SizedBox(width: 22),
                title,
              ],
            ),
          SizedBox(height: isCompact ? 14 : 18),
          Container(
            width: isCompact ? 300 : 560,
            height: 1,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Colors.transparent,
                  const Color(0xFF00E8D0).withOpacity(0.95),
                  Colors.transparent,
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            isCompact
                ? 'EMPOWERING SCHOOLS  â€¢  ENABLING EDUCATION'
                : 'EMPOWERING SCHOOLS   â€¢   ENABLING EDUCATION   â€¢   BUILDING BRIGHTER TOMORROWS',
            textAlign: TextAlign.center,
            style: TextStyle(fontFamily: 'Segoe UI', 
              color: WindowsAppearance.foreground(Colors.white).withOpacity(0.64),
              fontSize: isCompact ? 8.5 : 10,
              fontWeight: FontWeight.w700,
              letterSpacing: isCompact ? 1.0 : 2.3,
            ),
          ),
        ],
      );
    }

    Widget loginPanel() {
      return Container(
        width: double.infinity,
        padding: EdgeInsets.all(isCompact ? 18 : 28),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              WindowsAppearance.resolve(const Color(0xFF0C2A30)).withOpacity(0.97),
              WindowsAppearance.resolve(const Color(0xFF0A1E26)).withOpacity(0.98),
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(26),
          border: Border.all(
            color: WindowsAppearance.outline(const Color(0xFF00E8D0).withOpacity(0.72)),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: WindowsAppearance.shadow(const Color(0xFF00D7C0).withOpacity(0.14)),
              blurRadius: 35,
              spreadRadius: 2,
            ),
            BoxShadow(
              color: WindowsAppearance.shadow(Colors.black.withOpacity(0.40)),
              blurRadius: 35,
              offset: const Offset(0, 18),
            ),
          ],
        ),
        child: Column(
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: WindowsAppearance.background(const Color(0xFF00A884).withOpacity(0.13)),
                shape: BoxShape.circle,
                border: Border.all(
                  color: WindowsAppearance.outline(const Color(0xFF00E8D0).withOpacity(0.25)),
                ),
              ),
              child: Icon(
                _isAdminMode
                    ? Icons.admin_panel_settings_rounded
                    : Icons.school_rounded,
                size: 35,
                color: WindowsAppearance.foreground(const Color(0xFF00D9A5)),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              _isAdminMode ? 'ADMIN LOGIN' : 'STUDENT LOGIN',
              style: TextStyle(fontFamily: 'Segoe UI', 
                color: WindowsAppearance.foreground(Colors.white),
                fontSize: isCompact ? 21 : 24,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.3,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              _isAdminMode
                  ? 'Access your school management dashboard'
                  : 'Access your student portal securely',
              textAlign: TextAlign.center,
              style:  TextStyle(fontFamily: 'Segoe UI', 
                color: WindowsAppearance.foreground(Colors.white54),
                fontSize: 11.5,
              ),
            ),
            const SizedBox(height: 20),

            // Existing Admin / Student switching behaviour kept intact.
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: WindowsAppearance.background(const Color(0xFF142832)),
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: WindowsAppearance.outline(Colors.white10)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: () => _switchRole(true),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        decoration: BoxDecoration(
                          gradient: _isAdminMode
                              ? LinearGradient(
                                  colors: WindowsAppearance.gradientColors([
                                    Color(0xFF00A884),
                                    Color(0xFF00D9A5),
                                  ]),
                                )
                              : null,
                          color: _isAdminMode ? null : Colors.transparent,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child:  Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.security, size: 16, color: WindowsAppearance.foreground(Colors.white)),
                            SizedBox(width: 6),
                            Text(
                              'Admin',
                              style: TextStyle(fontFamily: 'Segoe UI', 
                                color: WindowsAppearance.foreground(Colors.white),
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: GestureDetector(
                      onTap: () => _switchRole(false),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        decoration: BoxDecoration(
                          gradient: !_isAdminMode
                              ? LinearGradient(
                                  colors: WindowsAppearance.gradientColors([
                                    Color(0xFF00A884),
                                    Color(0xFF00D9A5),
                                  ]),
                                )
                              : null,
                          color: !_isAdminMode ? null : Colors.transparent,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child:  Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.person, size: 16, color: WindowsAppearance.foreground(Colors.white)),
                            SizedBox(width: 6),
                            Text(
                              'Student',
                              style: TextStyle(fontFamily: 'Segoe UI', 
                                color: WindowsAppearance.foreground(Colors.white),
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 18),

            // Existing mobile student QR flow kept intact.
            if (showMobileScanner) ...[
              if (_showInlineScanner)
                _buildInlineScannerPanel()
              else if (_scannedStudentData != null)
                _buildVerifiedStudentCard()
              else
                _buildScanLaunchCard(),
              const SizedBox(height: 16),
              if (_scannedStudentData == null) ...[
                _buildManualLoginDivider(),
                const SizedBox(height: 16),
              ],
            ],

            // Existing manual student class selector kept intact.
            if (!_isAdminMode && _scannedStudentData == null) ...[
              DropdownButtonFormField<String>(
                value: _selectedClass,
                dropdownColor: WindowsAppearance.resolve(const Color(0xFF162A32)),
                style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
                decoration: _inputDecoration('Class'),
                items: _classList
                    .map(
                      (value) => DropdownMenuItem<String>(
                        value: value,
                        child: Text(value),
                      ),
                    )
                    .toList(),
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _selectedClass = value);
                  }
                },
              ),
              const SizedBox(height: 16),
            ],

            if (_isAdminMode || _scannedStudentData == null)
              TextField(
                controller: _usernameController,
                style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
                decoration: _inputDecoration(
                  _isAdminMode ? 'Admin Email' : 'Student ID / Roll No',
                  icon: _isAdminMode
                      ? Icons.person_outline
                      : Icons.badge_outlined,
                ),
              ),

            if (_isAdminMode || _scannedStudentData == null)
              const SizedBox(height: 16),

            TextField(
              controller: _passwordController,
              obscureText: _obscurePassword,
              style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
              decoration: _inputDecoration(
                _isAdminMode
                    ? 'Password'
                    : _scannedStudentData != null
                        ? 'Confirm Date of Birth (DD/MM/YYYY)'
                        : 'Date of Birth (DD/MM/YYYY)',
                icon: Icons.lock_outline,
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscurePassword
                        ? Icons.visibility_off
                        : Icons.visibility,
                    color: WindowsAppearance.foreground(Colors.grey),
                  ),
                  onPressed: () => setState(
                    () => _obscurePassword = !_obscurePassword,
                  ),
                ),
              ),
            ),

            const SizedBox(height: 22),

            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: WindowsAppearance.primary,
                  foregroundColor: WindowsAppearance.onPrimary,
                  elevation: 0,
                  shadowColor: WindowsAppearance.primary,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(13),
                  ),
                ),
                onPressed: _isLoggingIn ? null : _handleLogin,
                child: _isLoggingIn
                    ?  SizedBox(
                        width: 21,
                        height: 21,
                        child: CircularProgressIndicator(
                          color: WindowsAppearance.foreground(Colors.white),
                          strokeWidth: 2,
                        ),
                      )
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            _isAdminMode
                                ? 'LOGIN AS ADMIN'
                                : _scannedStudentData != null
                                    ? 'VERIFY DOB & ENTER PORTAL'
                                    : 'LOGIN AS STUDENT',
                            style: const TextStyle(fontFamily: 'Segoe UI', 
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.2,
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Icon(Icons.arrow_forward_rounded, size: 20),
                        ],
                      ),
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: WindowsAppearance.background(const Color(0xFF06171D)),
      body: Stack(
        children: [
          Positioned.fill(
            child: Container(
              decoration:  BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(0, -0.35),
                  radius: 1.25,
                  colors: [
                    WindowsAppearance.resolve(Color(0xFF0B3B3A)),
                    WindowsAppearance.resolve(Color(0xFF08262D)),
                    WindowsAppearance.resolve(Color(0xFF06171D)),
                    WindowsAppearance.resolve(Color(0xFF041116)),
                  ],
                  stops: [0.0, 0.34, 0.72, 1.0],
                ),
              ),
            ),
          ),

          // Decorative school visuals. They never receive clicks.
          Positioned.fill(
            child: IgnorePointer(
              child: Stack(
                children: [
                  if (!isCompact) ...[
                    Positioned(
                      left: -8,
                      top: screenHeight * 0.18,
                      child: decorationIcon(
                        Icons.account_balance_rounded,
                        size: 190,
                        opacity: 0.14,
                      ),
                    ),
                    Positioned(
                      right: 38,
                      top: screenHeight * 0.13,
                      child: decorationIcon(
                        Icons.school_rounded,
                        size: 145,
                        opacity: 0.16,
                      ),
                    ),
                    Positioned(
                      right: -16,
                      top: screenHeight * 0.35,
                      child: decorationIcon(
                        Icons.public_rounded,
                        size: 185,
                        opacity: 0.12,
                      ),
                    ),
                    Positioned(
                      right: 170,
                      top: screenHeight * 0.38,
                      child: decorationIcon(
                        Icons.menu_book_rounded,
                        size: 105,
                        opacity: 0.10,
                      ),
                    ),
                  ],
                  Positioned(
                    left: -screenWidth * 0.12,
                    bottom: screenHeight * 0.11,
                    child: Transform.rotate(
                      angle: -0.08,
                      child: Container(
                        width: screenWidth * 0.72,
                        height: 2,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Colors.transparent,
                              const Color(0xFF00E8D0).withOpacity(0.62),
                              Colors.transparent,
                            ],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: WindowsAppearance.shadow(const Color(0xFF00E8D0).withOpacity(0.28)),
                              blurRadius: 16,
                              spreadRadius: 2,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: -screenWidth * 0.13,
                    bottom: screenHeight * 0.22,
                    child: Transform.rotate(
                      angle: 0.07,
                      child: Container(
                        width: screenWidth * 0.68,
                        height: 2,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Colors.transparent,
                              const Color(0xFF00B6FF).withOpacity(0.56),
                              Colors.transparent,
                            ],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: WindowsAppearance.shadow(const Color(0xFF00B6FF).withOpacity(0.22)),
                              blurRadius: 14,
                              spreadRadius: 2,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          Positioned.fill(
            child: SafeArea(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: isCompact ? 14 : 28,
                  vertical: isCompact ? 22 : 34,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: screenHeight - (isCompact ? 44 : 68),
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1180),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          brandHeader(),
                          SizedBox(height: isCompact ? 24 : 34),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 530),
                            child: loginPanel(),
                          ),
                          SizedBox(height: isCompact ? 18 : 28),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  InputDecoration _inputDecoration(
    String hint, {
    IconData? icon,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      hintText: hint,
      hintStyle:  TextStyle(fontFamily: 'Segoe UI', 
        color: WindowsAppearance.foreground(Colors.grey),
        fontSize: 13,
      ),
      prefixIcon: icon == null
          ? null
          : Icon(
              icon,
              color: WindowsAppearance.foreground(const Color(0xFF00A884)),
            ),
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: WindowsAppearance.background(const Color(0xFF1F2C34)),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
    );
  }
}

// ============================================================
// STUDENT PORTAL SCREEN
// ============================================================
class StudentPortalScreen extends StatefulWidget {
  final String studentId;
  final String studentClass;

  const StudentPortalScreen({
    super.key,
    required this.studentId,
    required this.studentClass,
  });

  @override
  State<StudentPortalScreen> createState() => _StudentPortalScreenState();
}

class _StudentPortalScreenState extends State<StudentPortalScreen> {
  int _loginBackPressCount = 0;
int _loginBackResetToken = 0;

  Timer? _sessionTimer;
  StreamSubscription<html.MouseEvent>? _sessionClickSubscription;
  final ValueNotifier<int> _sessionSecondsRemaining =
      ValueNotifier<int>(_portalInactivityLimit.inSeconds);
  bool _autoLogoutInProgress = false;

  bool _notificationPermissionGranted = false;
  bool _requestingNotificationPermission = false;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>?
      _noticeNotificationSubscription;

void _handleLoginBack(bool didPop) {
  if (didPop) {
    _loginBackPressCount = 0;
    _loginBackResetToken++;
    _clearPortalSession();
    return;
  }

  setState(() {
    _loginBackPressCount++;
  });

  final remaining = 3 - _loginBackPressCount;

  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 1),
        backgroundColor: WindowsAppearance.background(const Color(0xFF1F2C34)),
        content: Text(
          remaining == 1
              ? 'Login page par jaane ke liye Back 1 baar aur dabayein.'
              : 'Login page par jaane ke liye Back $remaining baar aur dabayein.',
        ),
      ),
    );

  final token = ++_loginBackResetToken;

  Future<void>.delayed(const Duration(seconds: 4), () {
    if (!mounted || token != _loginBackResetToken) return;

    if (_loginBackPressCount != 0) {
      setState(() {
        _loginBackPressCount = 0;
      });
    }
  });
}

  void _startPortalInactivityTimer() {
    final initialRemaining = _portalSessionRemainingSeconds();
    _sessionSecondsRemaining.value = initialRemaining;

    _sessionClickSubscription = html.document.onClick.listen((_) {
      if (!mounted || _autoLogoutInProgress) return;
      _touchPortalSession();
      _sessionSecondsRemaining.value = _portalInactivityLimit.inSeconds;
    });

    _sessionTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _autoLogoutInProgress) return;

      final remaining = _portalSessionRemainingSeconds();
      _sessionSecondsRemaining.value = remaining;

      if (remaining <= 0) {
        _autoLogoutStudent();
      }
    });

    if (initialRemaining <= 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _autoLogoutStudent();
      });
    }
  }

  Future<void> _autoLogoutStudent() async {
    if (_autoLogoutInProgress) return;
    _autoLogoutInProgress = true;
    _clearPortalSession();

    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  void _logoutStudent() {
    _clearPortalSession();
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  void _initializeStudentNotifications() {
    _notificationPermissionGranted = _browserNotificationGranted();

    if (_notificationPermissionGranted) {
      _startStudentNoticeNotifications();
    }
  }

  Future<void> _requestNotificationFromGate() async {
    if (_requestingNotificationPermission) return;

    setState(() => _requestingNotificationPermission = true);

    final granted = await _requestBrowserNotificationPermission();

    if (!mounted) return;

    setState(() {
      _requestingNotificationPermission = false;
      _notificationPermissionGranted = granted;
    });

    if (granted) {
      _startStudentNoticeNotifications();
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: Duration(seconds: 5),
        backgroundColor: WindowsAppearance.background(Colors.orangeAccent),
        content: Text(
          'Notification permission blocked hai. Browser ke Site Settings / App Settings me Notifications Allow karein.',
        ),
      ),
    );
  }

  void _startStudentNoticeNotifications() {
    _noticeNotificationSubscription?.cancel();

    final storageTimestamp = _readLastStudentNoticeTimestamp(
      widget.studentClass,
      widget.studentId,
    );

    var lastTimestamp = storageTimestamp;
    var firstSnapshot = true;

    _noticeNotificationSubscription = FirebaseFirestore.instance
        .collection('school_notices')
        .orderBy('timestamp', descending: true)
        .limit(25)
        .snapshots()
        .listen(
      (snapshot) {
        if (!mounted || !_notificationPermissionGranted) return;

        final docs = snapshot.docs.toList()
          ..sort((a, b) {
            final at = (a.data()['timestamp'] as num?)?.toInt() ?? 0;
            final bt = (b.data()['timestamp'] as num?)?.toInt() ?? 0;
            return at.compareTo(bt);
          });

        if (docs.isEmpty) {
          firstSnapshot = false;
          return;
        }

        final newestTimestamp = docs.fold<int>(0, (current, doc) {
          final ts = (doc.data()['timestamp'] as num?)?.toInt() ?? 0;
          return ts > current ? ts : current;
        });

        // First ever notification setup: old notices ko spam nahi karna.
        if (firstSnapshot && lastTimestamp <= 0) {
          firstSnapshot = false;
          lastTimestamp = newestTimestamp;
          if (newestTimestamp > 0) {
            _writeLastStudentNoticeTimestamp(
              widget.studentClass,
              widget.studentId,
              newestTimestamp,
            );
          }
          return;
        }

        firstSnapshot = false;

        for (final doc in docs) {
          final data = doc.data();
          final ts = (data['timestamp'] as num?)?.toInt() ?? 0;

          if (ts <= lastTimestamp) continue;

          _showStudentBrowserNotification(
            noticeId: doc.id,
            title: data['title']?.toString().trim().isNotEmpty == true
                ? data['title'].toString().trim()
                : 'New School Notice',
            description: data['description']?.toString() ?? '',
            category: data['category']?.toString() ?? 'Notice',
          );
        }

        if (newestTimestamp > lastTimestamp) {
          lastTimestamp = newestTimestamp;
          _writeLastStudentNoticeTimestamp(
            widget.studentClass,
            widget.studentId,
            newestTimestamp,
          );
        }
      },
      onError: (error) {
        debugPrint('Student notice notification stream error: $error');
      },
    );
  }

  Widget _buildNotificationPermissionGate() {
    final supported = _browserNotificationSupported();
    final denied = supported && html.Notification.permission == 'denied';

    return Scaffold(
      backgroundColor: WindowsAppearance.background(const Color(0xFF0F171D)),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 470),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: WindowsAppearance.background(const Color(0xFF172229)),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: WindowsAppearance.outline(const Color(0xFF00A884).withOpacity(0.28)),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: WindowsAppearance.background(const Color(0xFF00A884).withOpacity(0.12)),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.notifications_active_rounded,
                      color: WindowsAppearance.foreground(Color(0xFF00D9A5)),
                      size: 31,
                    ),
                  ),
                  const SizedBox(height: 16),
                   Text(
                    'Notifications Required',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontFamily: 'Segoe UI', 
                      color: WindowsAppearance.foreground(Colors.white),
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 9),
                  Text(
                    !supported
                        ? 'Is browser/device me web notifications supported nahi hain. Student Portal ke liye notification-supported browser use karein.'
                        : denied
                            ? 'Notifications browser/site settings se blocked hain. Pehle Site Settings me Notifications ko Allow karein, phir neeche button dabayein.'
                            : 'School ke notices mobile/browser par paane ke liye Notifications Allow karna zaroori hai. Permission ke bina Student Portal open nahi hoga.',
                    textAlign: TextAlign.center,
                    style:  TextStyle(fontFamily: 'Segoe UI', 
                      color: WindowsAppearance.foreground(Colors.white60),
                      fontSize: 12.5,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: WindowsAppearance.primary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: !supported || _requestingNotificationPermission
                          ? null
                          : _requestNotificationFromGate,
                      icon: _requestingNotificationPermission
                          ?  SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: WindowsAppearance.foreground(Colors.white),
                              ),
                            )
                          :  Icon(
                              Icons.notifications_rounded,
                              color: null,
                              size: 19,
                            ),
                      label: Text(
                        _requestingNotificationPermission
                            ? 'Checking...'
                            : denied
                                ? 'I Enabled It â€” Check Again'
                                : 'Allow Notifications',
                        style:  TextStyle(fontFamily: 'Segoe UI', 
                          color: null,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextButton.icon(
                    onPressed: _logoutStudent,
                    icon: Icon(
                      Icons.logout_rounded,
                      color: WindowsAppearance.foreground(Colors.redAccent),
                      size: 17,
                    ),
                    label: Text(
                      'Logout',
                      style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.redAccent)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Map<String, dynamic>? studentData;
  bool isLoadingProfile = true;
  String? profileError;

  @override
  void initState() {
    super.initState();
    _initializeStudentNotifications();
    _fetchStudentProfile();
    // Windows local-first: browser inactivity auto-logout disabled.
  }

  @override
  void dispose() {
    _sessionTimer?.cancel();
    _sessionClickSubscription?.cancel();
    _noticeNotificationSubscription?.cancel();
    _sessionSecondsRemaining.dispose();
    super.dispose();
  }

  Future<void> _fetchStudentProfile() async {
    try {
      final docId = '${widget.studentClass}_Roll_${widget.studentId}';
      final doc = await FirebaseFirestore.instance.collection('students_directory').doc(docId).get();
      if (!mounted) return;
      if (doc.exists) {
        setState(() {
          studentData = doc.data();
          isLoadingProfile = false;
          profileError = null;
        });
      } else {
        setState(() {
          studentData = null;
          isLoadingProfile = false;
          profileError = 'Student profile nahi mila.';
        });
      }
    } catch (e) {
      debugPrint('Profile load error: $e');
      if (!mounted) return;
      setState(() {
        isLoadingProfile = false;
        profileError = 'Profile load nahi ho paya.';
      });
    }
  }

  Color _categoryColor(String category) {
    switch (category.toLowerCase()) {
      case 'holiday': return WindowsAppearance.foreground(Colors.orangeAccent);
      case 'exam': return WindowsAppearance.foreground(Colors.redAccent);
      case 'event': return WindowsAppearance.foreground(Colors.blueAccent);
      case 'general':
      default: return WindowsAppearance.foreground(const Color(0xFF00A884));
    }
  }

  IconData _categoryIcon(String category) {
    switch (category.toLowerCase()) {
      case 'holiday': return Icons.beach_access_rounded;
      case 'exam': return Icons.menu_book_rounded;
      case 'event': return Icons.event_rounded;
      case 'general':
      default: return Icons.campaign_rounded;
    }
  }

  String _studentInitial(String? value) {
    if (value == null || value.trim().isEmpty) return 'S';
    return value.trim().substring(0, 1).toUpperCase();
  }

  Future<void> _updateMobileNumber(String newMobile) async {
    final mobile = newMobile.trim();
    if (mobile.isEmpty) throw Exception('Mobile number bharna zaroori hai.');
    if (!RegExp(r'^[0-9]{10}$').hasMatch(mobile)) throw Exception('10 digit mobile number daalein.');

    final docId = '${widget.studentClass}_Roll_${widget.studentId}';
    await FirebaseFirestore.instance.collection('students_directory').doc(docId).update({
      'parentContact': mobile,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  void _showMobileUpdateDialog() {
    final mobileController = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) {WindowsAppearance.watch(ctx);
        bool isSaving = false;
        return StatefulBuilder(
          builder: (context, setDialogState) {WindowsAppearance.watch(context);
            return AlertDialog(
              backgroundColor: WindowsAppearance.background(const Color(0xFF1F2C34)),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title:  Row(
                children: [
                  Icon(Icons.phone_android_rounded, color: WindowsAppearance.foreground(Color(0xFF00A884))),
                  SizedBox(width: 10),
                  Text('Update Mobile Number', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white), fontSize: 17, fontWeight: FontWeight.bold)),
                ],
              ),
              content: TextField(
                controller: mobileController,
                keyboardType: TextInputType.phone,
                maxLength: 10,
                style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
                decoration: InputDecoration(
                  hintText: 'Enter 10 digit mobile number',
                  hintStyle:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.grey)),
                  prefixIcon: Icon(Icons.phone_outlined, color: WindowsAppearance.foreground(Color(0xFF00A884))),
                  filled: true,
                  fillColor: WindowsAppearance.background(const Color(0xFF121B22)),
                  counterStyle:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.grey)),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.pop(ctx),
                  child:  Text('Cancel', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.grey))),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: WindowsAppearance.primary),
                  onPressed: isSaving
                      ? null
                      : () async {
                          setDialogState(() => isSaving = true);
                          try {
                            await _updateMobileNumber(mobileController.text);
                            if (!mounted) return;
                            Navigator.pop(ctx);
                            _fetchStudentProfile();
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(backgroundColor: WindowsAppearance.background(Color(0xFF00A884)), content: Text('Mobile number successfully update ho gaya!')),
                            );
                          } catch (e) {
                            setDialogState(() => isSaving = false);
                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: WindowsAppearance.background(Colors.redAccent), content: Text('Update error: $e')));
                          }
                        },
                  child: isSaving
                      ?  SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: WindowsAppearance.foreground(Colors.white)))
                      :  Text('Save', style: TextStyle(fontFamily: 'Segoe UI', color: null)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildProfileTop() {
    final photoUrl = studentData?['photoUrl']?.toString().trim() ?? '';
    final studentName = studentData?['name']?.toString().trim().isNotEmpty == true ? studentData!['name'].toString().trim() : 'Student Profile';
    final studentInitial = _studentInitial(studentName);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 24, 18, 20),
      decoration:  BoxDecoration(
        gradient: LinearGradient(
          colors: [WindowsAppearance.resolve(Color(0xFF193A38)), WindowsAppearance.resolve(Color(0xFF172229))],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.only(topLeft: Radius.circular(20), topRight: Radius.circular(20)),
      ),
      child: Column(
        children: [
          Stack(
            alignment: Alignment.bottomRight,
            children: [
              Container(
                width: 108,
                height: 108,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: WindowsAppearance.outline(const Color(0xFF00A884)), width: 2),
                  boxShadow: [
                    BoxShadow(color: WindowsAppearance.shadow(const Color(0xFF00A884).withOpacity(0.18)), blurRadius: 22, spreadRadius: 2),
                  ],
                ),
                child: ClipOval(
                  child: isLoadingProfile
                      ?  ColoredBox(
                          color: WindowsAppearance.background(Color(0xFF0F171D)),
                          child: Center(child: SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5, color: WindowsAppearance.foreground(Color(0xFF00A884))))),
                        )
                      : photoUrl.isNotEmpty
                          ? schoolNetworkImage(
                              photoUrl,
                              fit: BoxFit.cover,
errorBuilder: (context, error, stackTrace) {
                                return ColoredBox(
                                  color: WindowsAppearance.background(const Color(0xFF0F171D)),
                                  child: Center(child: Text(studentInitial, style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Color(0xFF00A884)), fontSize: 38, fontWeight: FontWeight.bold))),
                                );
                              },
                            )
                          : ColoredBox(
                              color: WindowsAppearance.background(const Color(0xFF0F171D)),
                              child: Center(child: Text(studentInitial, style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Color(0xFF00A884)), fontSize: 38, fontWeight: FontWeight.bold))),
                            ),
                ),
              ),
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(color: WindowsAppearance.background(const Color(0xFF00A884)), shape: BoxShape.circle, border: Border.all(color: WindowsAppearance.outline(const Color(0xFF172229)), width: 3)),
                child:  Icon(Icons.check_rounded, size: 15, color: WindowsAppearance.foreground(Colors.white)),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(studentName, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white), fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 5),
           Text('Vidya Saarthi Student Portal', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white54), fontSize: 12)),
          const SizedBox(height: 13),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: WindowsAppearance.background(const Color(0xFF00A884).withOpacity(0.12)),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: WindowsAppearance.outline(const Color(0xFF00A884).withOpacity(0.28))),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.verified_rounded, color: WindowsAppearance.foreground(Color(0xFF00A884)), size: 15),
                SizedBox(width: 6),
                Text('Active / Enrolled', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Color(0xFF00A884)), fontSize: 11, fontWeight: FontWeight.w700)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProfileDetails() {
    if (isLoadingProfile) {
      return Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator(color: WindowsAppearance.foreground(Color(0xFF00A884)))));
    }
    if (studentData == null) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
             Icon(Icons.person_off_outlined, color: WindowsAppearance.foreground(Colors.white38), size: 38),
            const SizedBox(height: 10),
            Text(profileError ?? 'Profile unavailable', textAlign: TextAlign.center, style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white54), fontSize: 12)),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _fetchStudentProfile,
              style: OutlinedButton.styleFrom(foregroundColor: WindowsAppearance.primary, side: BorderSide(color: WindowsAppearance.outline(Color(0xFF00A884)))),
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    final parentName = studentData?['parentName']?.toString().trim() ?? 'N/A';
    final dob = studentData?['dateOfBirth']?.toString().trim() ?? 'N/A';
    final contact = studentData?['parentContact']?.toString().trim() ?? 'N/A';
    final address = studentData?['address']?.toString().trim() ?? '';
    final district = studentData?['district']?.toString().trim() ?? '';
    final state = studentData?['state']?.toString().trim() ?? '';
    final pinCode = studentData?['pinCode']?.toString().trim() ?? '';
    final hostel = studentData?['hostelFacility']?.toString().trim() ?? 'No';

    String fullAddress = [address, district, state].where((e) => e.isNotEmpty).join(', ');
    if (pinCode.isNotEmpty) fullAddress = fullAddress.isEmpty ? pinCode : '$fullAddress - $pinCode';
    if (fullAddress.isEmpty) fullAddress = 'Not Available';

    return Column(
      children: [
        _profileInfoTile(icon: Icons.badge_outlined, label: 'Student ID / Roll', value: widget.studentId),
        const SizedBox(height: 9),
        _profileInfoTile(icon: Icons.school_outlined, label: 'Assigned Class', value: widget.studentClass),
        const SizedBox(height: 9),
        _profileInfoTile(icon: Icons.person_outline_rounded, label: "Father's / Guardian Name", value: parentName.isEmpty ? 'N/A' : parentName),
        const SizedBox(height: 9),
        _profileInfoTile(icon: Icons.cake_outlined, label: 'Date of Birth', value: dob.isEmpty ? 'N/A' : dob),
        const SizedBox(height: 9),
        _profileInfoTile(icon: Icons.phone_outlined, label: 'Contact Number', value: contact.isEmpty ? 'N/A' : contact),
        const SizedBox(height: 9),
        _profileInfoTile(icon: Icons.home_outlined, label: 'Address', value: fullAddress),
        const SizedBox(height: 9),
        _profileInfoTile(icon: Icons.hotel_outlined, label: 'Hostel Facility', value: hostel.isEmpty ? 'No' : hostel),
        const SizedBox(height: 9),
        _profileInfoTile(icon: Icons.verified_user_outlined, label: 'Status', value: 'Active', valueColor: WindowsAppearance.primary),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _showMobileUpdateDialog,
            style: OutlinedButton.styleFrom(
              side: BorderSide(color: WindowsAppearance.outline(Color(0xFF00A884))),
              foregroundColor: WindowsAppearance.primary,
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            icon: const Icon(Icons.phone_android_rounded, size: 18),
            label: const Text('Update Mobile Number', style: TextStyle(fontFamily: 'Segoe UI', fontWeight: FontWeight.bold)),
          ),
        ),
        const SizedBox(height: 14),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(color: WindowsAppearance.background(const Color(0xFF0F171D)), borderRadius: BorderRadius.circular(13), border: Border.all(color: WindowsAppearance.outline(Colors.white).withOpacity(0.05))),
          child:  Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lock_outline_rounded, color: WindowsAppearance.foreground(Colors.white38), size: 17),
              SizedBox(width: 9),
              Expanded(
                child: Text(
                  'Profile details school database se linked hain. Student sirf apna mobile number update kar sakta hai.',
                  style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white54), fontSize: 11.5, height: 1.45),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _profileInfoTile({required IconData icon, required String label, required String value, Color valueColor = Colors.white}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: WindowsAppearance.background(const Color(0xFF1D2A31)),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: WindowsAppearance.outline(Colors.white).withOpacity(0.035)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 35,
            height: 35,
            decoration: BoxDecoration(color: WindowsAppearance.background(const Color(0xFF0F171D)), borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, color: WindowsAppearance.foreground(const Color(0xFF00A884)), size: 18),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white38), fontSize: 9.5)),
                const SizedBox(height: 3),
                Text(value, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: 'Segoe UI', color: valueColor, fontSize: 12.5, fontWeight: FontWeight.w700, height: 1.25)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNoticeBoard(BuildContext context, {double? height}) {
    return Container(
      width: double.infinity,
      height: height,
      decoration: BoxDecoration(
        color: WindowsAppearance.background(const Color(0xFF172229)),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: WindowsAppearance.outline(Colors.white).withOpacity(0.07)),
        boxShadow: [BoxShadow(color: WindowsAppearance.shadow(Colors.black.withOpacity(0.18)), blurRadius: 25, offset: const Offset(0, 10))],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance.collection('school_notices').snapshots(),
              builder: (context, snapshot) {WindowsAppearance.watch(context);
                final count = snapshot.hasData ? snapshot.data!.docs.length : 0;
                return Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(color: WindowsAppearance.background(const Color(0xFF00A884).withOpacity(0.13)), borderRadius: BorderRadius.circular(12)),
                      child: Icon(Icons.campaign_rounded, color: WindowsAppearance.foreground(Color(0xFF00A884)), size: 21),
                    ),
                    const SizedBox(width: 11),
                     Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('School Notice Board', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white), fontSize: 18, fontWeight: FontWeight.w700)),
                          SizedBox(height: 2),
                          Text('Latest announcements & updates', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white38), fontSize: 11)),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        color: WindowsAppearance.background(const Color(0xFF0F171D)),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: WindowsAppearance.outline(Colors.white).withOpacity(0.05)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                           Icon(Icons.notifications_none_rounded, color: WindowsAppearance.foreground(Colors.white54), size: 15),
                          const SizedBox(width: 5),
                          Text('$count', style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white70), fontSize: 11, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 15),
            Container(height: 1, color: WindowsAppearance.background(Colors.white).withOpacity(0.06)),
            const SizedBox(height: 14),
            Expanded(
              child: StreamBuilder<QuerySnapshot>(
                stream: FirebaseFirestore.instance.collection('school_notices').orderBy('timestamp', descending: true).snapshots(),
                builder: (context, snapshot) {WindowsAppearance.watch(context);
                  if (snapshot.connectionState == ConnectionState.waiting) return Center(child: CircularProgressIndicator(color: WindowsAppearance.foreground(Color(0xFF00A884)), strokeWidth: 2.5));
                  if (snapshot.hasError) return Center(child: _emptyNoticeState(icon: Icons.error_outline_rounded, title: 'Notice load nahi ho paya', subtitle: 'Internet ya Firebase check karein.'));
                  if (!snapshot.hasData || snapshot.data!.docs.isEmpty) return Center(child: _emptyNoticeState(icon: Icons.notifications_none_rounded, title: 'Abhi koi notice nahi hai', subtitle: 'School jab notice publish karega, yahan dikhega.'));
                  final docs = snapshot.data!.docs;
                  return ListView.builder(
                    padding: const EdgeInsets.only(bottom: 8),
                    itemCount: docs.length,
                    itemBuilder: (context, index) {
                      final notice = docs[index].data() as Map<String, dynamic>;
                      return _buildNoticeCard(
                        title: notice['title']?.toString() ?? 'Notice',
                        description: notice['description']?.toString() ?? '',
                        category: notice['category']?.toString() ?? 'General',
                        date: noticeDateLabel(notice),
                        edited: noticeEditLabel(notice),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNoticeCard({required String title, required String description, required String category, required String date, String? edited}) {
    final accent = _categoryColor(category);
    final categoryIcon = _categoryIcon(category);
    return Container(
      margin: const EdgeInsets.only(bottom: 11),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: WindowsAppearance.background(const Color(0xFF10181E)), borderRadius: BorderRadius.circular(15), border: Border.all(color: WindowsAppearance.preset==null?WindowsAppearance.outline(Colors.white).withOpacity(0.055):WindowsAppearance.accent.withValues(alpha:.38))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(color: accent.withOpacity(0.12), borderRadius: BorderRadius.circular(12)),
            child: Icon(categoryIcon, color: WindowsAppearance.foreground(accent), size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 7,
                  runSpacing: 5,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(color: accent.withOpacity(0.11), borderRadius: BorderRadius.circular(20)),
                      child: Text(category, style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(accent), fontSize: 9.5, fontWeight: FontWeight.w800)),
                    ),
                    if (date.isNotEmpty)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                           Icon(Icons.calendar_today_rounded, size: 11, color: WindowsAppearance.foreground(Colors.white30)),
                          const SizedBox(width: 4),
                          Flexible(child: Text(date, translate: false, style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white60), fontSize: 10))),
                        ],
                      ),
                  ],
                ),
                if (edited != null) Text(edited, translate: false, style: TextStyle(fontSize: 10, color: WindowsAppearance.foreground(Colors.white54))),
                const SizedBox(height: 7),
                Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white), fontSize: 14, fontWeight: FontWeight.w700, height: 1.25)),
                if (description.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(description, maxLines: 4, overflow: TextOverflow.ellipsis, style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white60), fontSize: 11.5, height: 1.45)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyNoticeState({required IconData icon, required String title, required String subtitle}) {
    return Container(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(color: WindowsAppearance.background(const Color(0xFF00A884).withOpacity(0.08)), shape: BoxShape.circle),
            child: Icon(icon, color: WindowsAppearance.foreground(const Color(0xFF00A884)), size: 30),
          ),
          const SizedBox(height: 14),
          Text(title, textAlign: TextAlign.center, style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white70), fontSize: 14, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(subtitle, textAlign: TextAlign.center, style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white30), fontSize: 11, height: 1.4)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {WindowsAppearance.watch(context);
    if (!_notificationPermissionGranted) {
      return _buildNotificationPermissionGate();
    }

    return Scaffold(
      backgroundColor: WindowsAppearance.background(const Color(0xFF0F171D)),
      appBar: AppBar(
        elevation: 0,
        backgroundColor: WindowsAppearance.background(const Color(0xFF172229)),
        titleSpacing: 18,
        title: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: WindowsAppearance.background(const Color(0xFF00A884).withOpacity(0.15)),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: WindowsAppearance.outline(const Color(0xFF00A884).withOpacity(0.35))),
              ),
              child: Icon(Icons.school_rounded, color: WindowsAppearance.foreground(Color(0xFF00A884)), size: 21),
            ),
            const SizedBox(width: 11),
             Expanded(
              child: Text('Student Portal', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white), fontSize: 17, fontWeight: FontWeight.w700, letterSpacing: 0.2)),
            ),
          ],
        ),
        actions: [
          _buildPortalSessionTimer(_sessionSecondsRemaining),
          const SizedBox(width: 7),
          IconButton(
            tooltip: WindowsUiLanguage.translate('Logout'),
            icon: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: WindowsAppearance.background(Colors.redAccent.withOpacity(0.10)), borderRadius: BorderRadius.circular(11)),
              child: Icon(Icons.logout_rounded, color: WindowsAppearance.foreground(Colors.redAccent), size: 19),
            ),
            onPressed: _logoutStudent,
          ),
          const SizedBox(width: 8),
        ],
      ),
body: PopScope(
  canPop: _loginBackPressCount >= 2,
  onPopInvokedWithResult: (didPop, result) {
    _handleLoginBack(didPop);
  },
  child: LayoutBuilder(
        builder: (context, constraints) {WindowsAppearance.watch(context);
          final isMobile = constraints.maxWidth < 800;
          if (isMobile) {
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 20),
              child: Column(
                children: [
                  _buildMobileProfileCard(),
                  const SizedBox(height: 14),
                  _buildNoticeBoard(context, height: null),
                ],
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 330, child: SingleChildScrollView(child: _buildDesktopProfileCard())),
                const SizedBox(width: 18),
                Expanded(child: _buildNoticeBoard(context, height: constraints.maxHeight - 36)),
              ],
            ),
          );
        },
      ),
    ),
  );
}

  Widget _buildDesktopProfileCard() {
    return Container(
      decoration: BoxDecoration(
        color: WindowsAppearance.background(const Color(0xFF172229)),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: WindowsAppearance.outline(Colors.white).withOpacity(0.07)),
        boxShadow: [BoxShadow(color: WindowsAppearance.shadow(Colors.black.withOpacity(0.20)), blurRadius: 25, offset: const Offset(0, 10))],
      ),
      child: Column(
        children: [
          _buildProfileTop(),
          Padding(padding: const EdgeInsets.all(18), child: _buildProfileDetails()),
        ],
      ),
    );
  }

  Widget _buildMobileProfileCard() {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: WindowsAppearance.background(const Color(0xFF172229)),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: WindowsAppearance.outline(Colors.white).withOpacity(0.07)),
        boxShadow: [BoxShadow(color: WindowsAppearance.shadow(Colors.black.withOpacity(0.18)), blurRadius: 22, offset: const Offset(0, 9))],
      ),
      child: Column(
        children: [
          _buildProfileTop(),
          Padding(padding: const EdgeInsets.all(16), child: _buildProfileDetails()),
        ],
      ),
    );
  }
}


// ============================================================
// VIDYA SAARTHI BRAND HEADER BACKGROUND
// Decorative only. No existing dashboard logic depends on this painter.
// ============================================================
class _VidyaSaarthiWavePainter extends CustomPainter {
  _VidyaSaarthiWavePainter() : paletteKey=(WindowsAppearance.mode.value, WindowsAppearance.brand.value.toARGB32());
  final (ThemeMode,int) paletteKey;

  @override
  void paint(Canvas canvas, Size size) {
    final teal = WindowsAppearance.primary;
    final cyan = WindowsAppearance.accent;

    final softGlow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.15
      ..color = teal.withOpacity(0.20);

    final brightGlow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.8
      ..color = cyan.withOpacity(0.30);

    final wave1 = Path()
      ..moveTo(-30, size.height * 0.70)
      ..cubicTo(
        size.width * 0.14,
        size.height * 0.48,
        size.width * 0.25,
        size.height * 0.92,
        size.width * 0.40,
        size.height * 0.72,
      )
      ..cubicTo(
        size.width * 0.55,
        size.height * 0.52,
        size.width * 0.69,
        size.height * 0.88,
        size.width * 0.82,
        size.height * 0.64,
      )
      ..cubicTo(
        size.width * 0.90,
        size.height * 0.50,
        size.width * 0.97,
        size.height * 0.72,
        size.width + 30,
        size.height * 0.58,
      );

    final wave2 = Path()
      ..moveTo(-20, size.height * 0.82)
      ..cubicTo(
        size.width * 0.18,
        size.height * 0.62,
        size.width * 0.30,
        size.height * 1.02,
        size.width * 0.47,
        size.height * 0.74,
      )
      ..cubicTo(
        size.width * 0.61,
        size.height * 0.52,
        size.width * 0.76,
        size.height * 0.92,
        size.width + 20,
        size.height * 0.69,
      );

    final wave3 = Path()
      ..moveTo(size.width * 0.58, size.height * 0.18)
      ..cubicTo(
        size.width * 0.69,
        size.height * 0.02,
        size.width * 0.79,
        size.height * 0.30,
        size.width * 0.88,
        size.height * 0.17,
      )
      ..cubicTo(
        size.width * 0.93,
        size.height * 0.09,
        size.width * 0.97,
        size.height * 0.26,
        size.width + 10,
        size.height * 0.13,
      );

    canvas.drawPath(wave1, brightGlow);
    canvas.drawPath(wave2, softGlow);
    canvas.drawPath(wave3, softGlow);

    // Extra faint wave layers make the header feel deeper without using images.
    for (var i = 0; i < 4; i++) {
      final yShift = i * 6.0;
      final p = Path()
        ..moveTo(-20, size.height * 0.73 + yShift)
        ..cubicTo(
          size.width * 0.20,
          size.height * 0.55 + yShift,
          size.width * 0.33,
          size.height * 0.88 + yShift,
          size.width * 0.50,
          size.height * 0.70 + yShift,
        )
        ..cubicTo(
          size.width * 0.67,
          size.height * 0.53 + yShift,
          size.width * 0.81,
          size.height * 0.82 + yShift,
          size.width + 20,
          size.height * 0.62 + yShift,
        );

      canvas.drawPath(
        p,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.7
          ..color = teal.withOpacity(0.08),
      );
    }

    final particlePaint = Paint()..color = const Color(0xFF7DF9E7).withOpacity(0.60);
    const particles = <Offset>[
      Offset(0.08, 0.39),
      Offset(0.13, 0.24),
      Offset(0.19, 0.48),
      Offset(0.29, 0.30),
      Offset(0.36, 0.18),
      Offset(0.43, 0.40),
      Offset(0.53, 0.20),
      Offset(0.64, 0.32),
      Offset(0.72, 0.17),
      Offset(0.82, 0.37),
      Offset(0.90, 0.23),
      Offset(0.96, 0.45),
    ];

    for (var i = 0; i < particles.length; i++) {
      final p = particles[i];
      canvas.drawCircle(
        Offset(size.width * p.dx, size.height * p.dy),
        i % 3 == 0 ? 1.8 : 1.1,
        particlePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _VidyaSaarthiWavePainter oldDelegate) => oldDelegate.paletteKey != paletteKey;
}

// ============================================================
// ADMIN DASHBOARD
// ============================================================
class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key});

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  final GlobalKey<ScaffoldState> _adminScaffoldKey = GlobalKey<ScaffoldState>();
  final _developerInbox = DeveloperInbox();
  Timer? _supportPoll;

int _loginBackPressCount = 0;
int _loginBackResetToken = 0;

void _handleLoginBack(bool didPop) {
  if (didPop) {
    _loginBackPressCount = 0;
    _loginBackResetToken++;

    _clearPortalSession();
    FirebaseAuth.instance.signOut();
    return;
  }

  setState(() {
    _loginBackPressCount++;
  });

  final remaining = 3 - _loginBackPressCount;

  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 1),
        backgroundColor: WindowsAppearance.background(const Color(0xFF1F2C34)),
        content: Text(
          remaining == 1
              ? 'Login page par jaane ke liye Back 1 baar aur dabayein.'
              : 'Login page par jaane ke liye Back $remaining baar aur dabayein.',
        ),
      ),
    );

  final token = ++_loginBackResetToken;

  Future<void>.delayed(const Duration(seconds: 4), () {
    if (!mounted || token != _loginBackResetToken) return;

    if (_loginBackPressCount != 0) {
      setState(() {
        _loginBackPressCount = 0;
      });
    }
  });
}

  late final _idleLock = WindowsInactivityTimer(onTimeout: () => unawaited(_autoLogoutAdmin()));
  Timer? _sessionTimer;
  StreamSubscription<html.MouseEvent>? _sessionClickSubscription;
  final ValueNotifier<int> _sessionSecondsRemaining =
      ValueNotifier<int>(_portalInactivityLimit.inSeconds);
  bool _autoLogoutInProgress = false;

  int get _idleSecondsRemaining =>
      (_idleLock.remaining.inMilliseconds / 1000)
          .ceil()
          .clamp(0, _portalInactivityLimit.inSeconds)
          .toInt();

  void _startPortalInactivityTimer() {
    _idleLock.reset();
    _touchPortalSession(remaining: _idleLock.remaining);
    _sessionSecondsRemaining.value = _idleSecondsRemaining;

    // A shared Windows mouse-click event renews both the real lock deadline
    // and the visible countdown. No keyboard/move/scroll activity is emitted.
    _sessionClickSubscription = html.document.onClick.listen((_) {
      if (!mounted || _autoLogoutInProgress) return;
      _idleLock.reset();
      _touchPortalSession(remaining: _idleLock.remaining);
      _sessionSecondsRemaining.value = _idleSecondsRemaining;
    });

    _sessionTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _autoLogoutInProgress) return;
      _sessionSecondsRemaining.value = _idleSecondsRemaining;
    });

  }

  Future<void> _autoLogoutAdmin() async {
    if (_autoLogoutInProgress) return;
    _autoLogoutInProgress = true;
    _idleLock.dispose();
    // Managed identity persists; inactivity uses only explicitly enabled local locks.
    try {
      if((await CentralSchoolCloud.saved())['managed']==true){
        await WindowsLocalSecurity.initialize();
        _sessionTimer?.cancel();await _sessionClickSubscription?.cancel();_clearPortalSession();
        if(mounted)Navigator.of(context).pushNamedAndRemoveUntil(WindowsLocalSecurity.configured?'/local-login':'/',(route)=>false);
        return;
      }
    }catch(e){debugPrint('Local idle lock verification failed: $e');}
    _sessionTimer?.cancel();
    await _sessionClickSubscription?.cancel();
    _clearPortalSession();

    try {
      await WindowsLocalSession.logout();
      await FirebaseAuth.instance.signOut();
    } catch (e) {
      debugPrint('Auto logout sign-out error: $e');
    }

    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil(
      '/local-login',
      (route) => false,
    );
  }

  final TextEditingController _noticeTitleController = TextEditingController();
  final TextEditingController _noticeDescController = TextEditingController();
  String _noticeCategory = 'Holiday';
  final List<String> _noticeCategories = ['Holiday', 'Exam', 'Event', 'General'];
  String? _editingNoticeId;
  bool _isSavingNotice = false;

  String _directoryClass = 'Class 1';
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _rollController = TextEditingController();
  final TextEditingController _parentContactController = TextEditingController();
  String? _studentPhotoUrl;
  bool _isSearchingStudent = false;

  final List<String> _classList = List.generate(12, (index) => 'Class ${index + 1}');

  final List<Map<String, String>> _teachersList = [
    {'name': 'Ramesh Sharma', 'subject': 'Mathematics', 'phone': '+91 9876543210'},
    {'name': 'Priya Sen', 'subject': 'Bengali & English', 'phone': '+91 9876543211'},
    {'name': 'Amit Paul', 'subject': 'Science', 'phone': '+91 9876543212'},
  ];

  @override
  void initState() {
    super.initState();
    _startPortalInactivityTimer();
    unawaited(_developerInbox.initialize());
    unawaited(_developerInbox.flushSupport());
    _supportPoll = Timer.periodic(const Duration(seconds: 15), (_) => unawaited(_developerInbox.tick()));

    // Preload heavy/remote Admin data while dashboard is already visible.
    // Exam Center then opens immediately with warm data.
    Future<void>.microtask(() async {
      try {
        await Future.wait([
          _ExamCenterDataCache.refresh(force: true),
          _refreshSchoolProfileFromDrive(),
        ]);
        if (mounted) setState(() {});
      } catch (e) {
        debugPrint('Admin background preload warning: $e');
      }
    });
  }

  @override
  void dispose() {
    _supportPoll?.cancel();
    _developerInbox.dispose();
    _idleLock.dispose();
    _sessionTimer?.cancel();
    _sessionClickSubscription?.cancel();
    _sessionSecondsRemaining.dispose();
    _noticeTitleController.dispose();
    _noticeDescController.dispose();
    _nameController.dispose();
    _rollController.dispose();
    _parentContactController.dispose();
    super.dispose();
  }

  Future<void> _saveNotice() async {
    final title = _noticeTitleController.text.trim();
    final description = _noticeDescController.text.trim();
    if (title.isEmpty || description.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: WindowsAppearance.background(Colors.redAccent), content: Text('Title aur details bharna zaroori hai.')));
      return;
    }
    setState(() => _isSavingNotice = true);
    try {

      final id = _editingNoticeId ?? 'NOTICE-${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 30)}';
      // An edited announcement is a new notification, avoiding old FCM-job dedupe.
      final result = await WindowsPlatformClient.instance.publishNotice(id, {
        'title': title, 'description': description, 'category': _noticeCategory,
      });

      if (!mounted) return;
      _cancelNoticeEdit();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        backgroundColor: WindowsAppearance.background(result.notificationSent || result.schoolPublished ? const Color(0xFF00A884) : Colors.orange),
        content: Text(result.notificationSent
          ? 'Published to the school student app. Notification accepted for ${result.recipients} registered students.'
          : result.schoolPublished ? 'Notice published to this school dashboard.\n${result.info}${result.error}' : 'Notice saved locally. Background sync queued. ${result.error}')));
    } catch (e) {
      if (mounted) {
        setState(() => _isSavingNotice = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: WindowsAppearance.background(Colors.redAccent), content: Text('Notice save error: $e')));
      }
    }
  }

  void _startEditNotice(String id, Map<String, dynamic> data) {
    setState(() {
      _editingNoticeId = id;
      _noticeTitleController.text = data['title']?.toString() ?? '';
      _noticeDescController.text = data['description']?.toString() ?? '';
      final category = data['category']?.toString();
      _noticeCategory = _noticeCategories.contains(category) ? category! : 'General';
    });
  }

  void _cancelNoticeEdit() {
    setState(() {
      _editingNoticeId = null;
      _noticeTitleController.clear();
      _noticeDescController.clear();
      _noticeCategory = 'Holiday';
      _isSavingNotice = false;
    });
  }

  Future<void> _deleteNotice(String id) async {
    try {
      await FirebaseFirestore.instance.collection('school_notices').doc(id).delete();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: WindowsAppearance.background(Colors.redAccent), content: Text('Notice delete ho gaya!')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: WindowsAppearance.background(Colors.redAccent), content: Text('Delete error: $e')));
    }
  }

  String _normalizeDirectoryRoll(String value) {
    final raw = value.trim();
    if (raw.isEmpty) return '';

    if (RegExp(r'^\d+$').hasMatch(raw)) {
      final normalized = raw.replaceFirst(RegExp(r'^0+(?=\d)'), '');
      return normalized.isEmpty ? '0' : normalized;
    }

    return raw.toLowerCase();
  }

  Future<void> _searchStudent() async {
    final enteredRoll = _rollController.text.trim();
    final requestedRoll = _normalizeDirectoryRoll(enteredRoll);

    if (requestedRoll.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Kripya Roll Number bharein')),
      );
      return;
    }

    setState(() => _isSearchingStudent = true);

    try {
      Map<String, dynamic>? studentData;

      // Fast exact lookup first for the most common stored document IDs.
      final candidateIds = <String>{
        '${_directoryClass}_Roll_$enteredRoll',
        '${_directoryClass}_Roll_$requestedRoll',
      };

      for (final docId in candidateIds) {
        final doc = await FirebaseFirestore.instance
            .collection('students_directory')
            .doc(docId)
            .get();
        if (doc.exists) {
          final data = doc.data();
          if (data != null &&
              _normalizeDirectoryRoll(data['rollNo']?.toString() ?? '') ==
                  requestedRoll) {
            studentData = data;
            break;
          }
        }
      }

      // Fallback handles legacy IDs like Roll_01 / Roll_001 / Roll_0001.
      if (studentData == null) {
        final classSnapshot = await FirebaseFirestore.instance
            .collection('students_directory')
            .where('class', isEqualTo: _directoryClass)
            .get();

        for (final doc in classSnapshot.docs) {
          final data = doc.data();
          final storedRoll =
              _normalizeDirectoryRoll(data['rollNo']?.toString() ?? '');
          if (storedRoll == requestedRoll) {
            studentData = data;
            break;
          }
        }
      }

      if (studentData != null) {
        _nameController.text = studentData['name']?.toString() ?? '';
        _parentContactController.text =
            studentData['parentContact']?.toString() ?? '';
        _studentPhotoUrl = studentData['photoUrl']?.toString();

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: WindowsAppearance.background(Color(0xFF00A884)),
              content: Text('Student mil gaya!'),
            ),
          );
        }
      } else {
        _nameController.clear();
        _parentContactController.clear();
        _studentPhotoUrl = null;

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: WindowsAppearance.background(Colors.redAccent),
              content: Text('Is Roll No ka koi student nahi mila!'),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: WindowsAppearance.background(Colors.redAccent),
            content: Text('Search error: $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSearchingStudent = false);
    }
  }

  void _openAddTeacherDialog() {
    showDialog(
      context: context,
      builder: (ctx) { WindowsAppearance.watch(ctx); return  AlertDialog(
        backgroundColor: WindowsAppearance.background(const Color(0xFF1F2C34)),
        title:  Text('Add Teacher', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white))),
        content:  Text('Teacher database fields baad mein connect kiye ja sakte hain.', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.grey))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Close', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Color(0xFF00A884))))),
        ],
      ); },
    );
  }

  void _showProfileDialog() {
    final user = FirebaseAuth.instance.currentUser;
    showDialog(
      context: context,
      builder: (ctx) { WindowsAppearance.watch(ctx); return  AlertDialog(
        backgroundColor: WindowsAppearance.background(const Color(0xFF1F2C34)),
        title:  Text('Admin Profile', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white))),
        content: Text(user?.email ?? 'Admin', style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white70))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Close', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Color(0xFF00A884))))),
        ],
      ); },
    );
  }

// ============================================================
// MODERN STUDENT ID CARD - FRONT SIDE
// Preview + QR + Print + PDF Download
// ============================================================

Future<Map<String, dynamic>> _getIdCardStudentData() async {
  final name = _nameController.text.trim().isEmpty
      ? 'Student Name'
      : _nameController.text.trim();

  final roll = _rollController.text.trim().isEmpty
      ? '01'
      : _rollController.text.trim();

  final contact = _parentContactController.text.trim().isEmpty
      ? 'Not Available'
      : _parentContactController.text.trim();

  String parentName = 'N/A';
  String address = 'N/A';
  String district = '';
  String state = '';
  String pinCode = '';
  String admissionDate = 'N/A';
  String dob = 'N/A';
  String studentUid = '';
  bool showStudentUid = false;
  String? photoUrl = _studentPhotoUrl;

  try {
    final docId = '${_directoryClass}_Roll_$roll';

    final doc = await FirebaseFirestore.instance
        .collection('students_directory')
        .doc(docId)
        .get();

    if (doc.exists) {
      final data = doc.data()!;

      parentName =
          data['parentName']?.toString().trim() ?? 'N/A';

      address =
          data['address']?.toString().trim() ?? 'N/A';

      district =
          data['district']?.toString().trim() ?? '';

      state =
          data['state']?.toString().trim() ?? '';

      pinCode =
          data['pinCode']?.toString().trim() ?? '';

      admissionDate =
          data['joiningDate']?.toString().trim() ?? 'N/A';

      dob =
          data['dateOfBirth']?.toString().trim() ?? 'N/A';

      final dbPhoto =
          data['photoUrl']?.toString().trim();

      if (dbPhoto != null && dbPhoto.isNotEmpty) {
        photoUrl = dbPhoto;
      }

      final uidConfig = await _loadTestStudentUidConfig();
      showStudentUid = uidConfig['masterEnabled'] == true &&
          uidConfig['idCardEnabled'] == true;

      if (showStudentUid) {
        studentUid = data[_testStudentUidField]?.toString().trim() ?? '';

        // Preview reads assigned UIDs only. Allocation belongs to saving or activation.
      }
    }
  } catch (e) {
    debugPrint('ID card data fetch error: $e');
  }

  String fullAddress = [
    address,
    district,
    state,
  ].where((e) {
    final value = e.trim();
    return value.isNotEmpty &&
        value.toLowerCase() != 'n/a';
  }).join(', ');

  if (pinCode.isNotEmpty &&
      pinCode.toLowerCase() != 'n/a') {
    fullAddress = fullAddress.isEmpty
        ? pinCode
        : '$fullAddress - $pinCode';
  }

  if (fullAddress.isEmpty) {
    fullAddress = 'Not Available';
  }

  final classNumber = _directoryClass
      .replaceAll(RegExp(r'[^0-9]'), '');

  final numericRoll = int.tryParse(roll);

  final displayRoll = numericRoll != null
      ? numericRoll.toString().padLeft(3, '0')
      : roll.toUpperCase();

  final studentId =
      'VS-${classNumber.isEmpty ? 'X' : classNumber}-$displayRoll';

  final docId = '${_directoryClass}_Roll_$roll';

  final existingStudentDoc = await FirebaseFirestore.instance
      .collection('students_directory')
      .doc(docId)
      .get();

  final qrData = await _windowsBuildPersonQrPayload(
    type: 'student',
    collection: 'students_directory',
    documentId: docId,
    person: <String, dynamic>{
      ...?existingStudentDoc.data(),
      'name': name,
      'class': _directoryClass,
      'rollNo': roll,
      _testStudentUidField: studentUid,
      'studentCardId': studentId,
    },
  );

  final schoolProfile = await _loadSchoolProfileCache();

  return {
    'name': name,
    'roll': roll,
    'displayRoll': displayRoll,
    'contact': contact,
    'parentName': parentName,
    'address': fullAddress,
    'streetAddress': address,
    'district': district,
    'state': state,
    'pinCode': pinCode,
    'admissionDate': admissionDate,
    'dob': dob,
    'photoUrl': photoUrl,
    'studentId': studentId,
    'mobileStableId': existingStudentDoc.data()?['mobileStableId'],
    'schoolId': existingStudentDoc.data()?['schoolId'],
    'studentUid': studentUid,
    'showStudentUid': showStudentUid,
    'qrData': qrData,
    'class': _directoryClass,
    'schoolName': _schoolName(schoolProfile),
    'schoolAddress': schoolProfile['address']?.toString() ?? '',
    'principalName': _principalName(schoolProfile),
    'schoolLogoUrl': schoolProfile['logoUrl']?.toString() ?? '',
    'schoolSealUrl': schoolProfile['sealUrl']?.toString() ?? '',
    'principalSignatureUrl':
        schoolProfile['principalSignatureUrl']?.toString() ?? '',
  };
}

// ============================================================
// ID CARD PREVIEW
// ============================================================

Future<void> _showIdCardPreview() async {
  try {
    final data = await _getIdCardStudentData();
    if (!mounted) return;
    await WindowsDocumentTemplates.previewNativePerson(context,'studentId',data,
      qr:data['qrData'].toString(),filename:'student-id.pdf');
  } catch (e) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('ID card preview unavailable: $e')));
  }
}

Future<Uint8List> _buildIdCardPdf() async {
  final data = await _getIdCardStudentData();
  final bytes=await WindowsDocumentTemplates.selected('studentId', data,
      qr: data['qrData'].toString(),previewOnly:true);
  if(bytes==null)throw StateError('ID card preview unavailable. Verify the student photo.');
  return bytes;
}

Future<void> _downloadIdCard() async {
  try {
    final data =
        await _getIdCardStudentData();

    final pdfBytes = await WindowsDocumentTemplates.downloadStudentIdPdf(
      data, qr: data['qrData'].toString());

    final name =
        data['name'].toString();

    final roll =
        data['roll'].toString();

    final safeName = name
        .replaceAll(
          RegExp(r'[\\/:*?"<>|]'),
          '_',
        )
        .replaceAll(
          RegExp(r'\s+'),
          '_',
        );

    final savedPath = await WindowsSavePdf.save(
      pdfBytes, 'Vidya_Saarthi_ID_Card_${safeName}_Roll_$roll.pdf');
    if (savedPath == null) return;

    if (!mounted) return;

    ScaffoldMessenger.of(context)
        .showSnackBar(
      SnackBar(
        backgroundColor:
            WindowsAppearance.background(Color(0xFF00A884)),
        content: Text(
          'Student ID Card PDF saved: $savedPath',
        ),
      ),
    );
  } catch (e) {
    debugPrint(
        'ID Card download error: $e');

    if (!mounted) return;

    ScaffoldMessenger.of(context)
        .showSnackBar(
      SnackBar(
        backgroundColor:
            WindowsAppearance.background(Colors.redAccent),
        content: Text(
          'ID Card download error: $e',
        ),
      ),
    );
  }
}

// ============================================================
// PRINT ID CARD
// ============================================================

Future<void> _printIdCard() async {
  try {
    final pdfBytes =
        await _buildIdCardPdf();

    if (!mounted) return;
    await WindowsBrowserPrint.open(context, pdfBytes, title:'ID card');

  } catch (e) {
    debugPrint(
        'ID Card print error: $e');

    if (!mounted) return;

    ScaffoldMessenger.of(context)
        .showSnackBar(
      SnackBar(
        backgroundColor:
            WindowsAppearance.background(Colors.redAccent),
        content: Text(
          'ID Card print error: $e',
        ),
      ),
    );
  }
}

  Future<void> _confirmAdminLogoutFromHeader() async {
    final shouldLogout = await showDialog<bool>(
      context: context,
      builder: (ctx) { WindowsAppearance.watch(ctx); return  AlertDialog(
        backgroundColor: WindowsAppearance.background(const Color(0xFF172229)),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
        ),
        title:  Row(
          children: [
            Icon(Icons.logout_rounded, color: WindowsAppearance.foreground(Colors.redAccent)),
            SizedBox(width: 10),
            Text(
              'Logout Admin?',
              style: TextStyle(fontFamily: 'Segoe UI', 
                color: WindowsAppearance.foreground(Colors.white),
                fontSize: 17,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        content:  Text(
          'Logout karne ke baad App Lock dikhega.',
          style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white70)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child:  Text(
              'Cancel',
              style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.grey)),
            ),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: WindowsAppearance.primary,
              foregroundColor: WindowsAppearance.onPrimary,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.logout_rounded, size: 18),
            label: const Text('Logout'),
          ),
        ],
      ); },
    );

    if (shouldLogout != true) return;

    _clearPortalSession();
    try {
      await WindowsLocalSession.logout();
      await FirebaseAuth.instance.signOut();
    } catch (e) {
      debugPrint('Admin header logout sign-out warning: $e');
    }

    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil(
      '/local-login',
      (route) => false,
    );
  }

  /// Opens the protected Analytics page only after the currently signed-in
  /// Firebase Admin re-authenticates successfully. No password is stored.
  Future<void> _openAdminAnalyticsGate() async {
    WindowsAdminSecurity.clearPanelSession();
    try {
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => const WindowsAdminAccessGate(child: AdminAnalyticsScreen()),
      ));
    } finally {
      WindowsAdminSecurity.clearPanelSession();
    }
  }

  Future<void> _openAdminDrawer() async {
    final selection = await _showWindowsAdminDrawer(context, allowAnalytics: true);
    if (!mounted) return;
    if (selection == _WindowsAdminDrawerAction.analytics) {
      await _openAdminAnalyticsGate();
    } else if (selection == _WindowsAdminDrawerAction.logout) {
      await _confirmAdminLogoutFromHeader();
    } else if (selection is WindowsAdminPage &&
        selection != WindowsAdminPage.dashboard) {
      final lock = _windowsAdminModuleLock(selection);
      if (lock != null) {
        await _openAdminModule(_windowsAdminModule(selection),
          sectionKey: lock, sectionTitle: _windowsAdminModuleTitle(selection));
      } else {
        final module = selection == WindowsAdminPage.support
            ? WindowsSupportScreen(inbox: _developerInbox) : _windowsAdminModule(selection);
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (appearanceContext) {
            WindowsAppearance.watch(appearanceContext);
            return module;
          }));
      }
    }
  }

  Future<void> _openAdminModule(
    Widget page, {
    required String sectionKey,
    required String sectionTitle,
  }) async {
    final unlocked = await _requireWindowsSectionPassword(
      context,
      sectionKey,
      sectionTitle,
    );
    if (!unlocked || !mounted) return;

    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (appearanceContext) { WindowsAppearance.watch(appearanceContext); return  page; }),
    );
  }

  @override
  Widget build(BuildContext context) {WindowsAppearance.watch(context);
    final adminEmail = FirebaseAuth.instance.currentUser?.email ?? 'School Administrator';

    return Scaffold(
      key: _adminScaffoldKey,
      backgroundColor: WindowsAppearance.background(const Color(0xFF0B141A)),
      appBar: AppBar(
        automaticallyImplyLeading: false,
        toolbarHeight: 72,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: WindowsAppearance.background(const Color(0xFF111B21)),
        surfaceTintColor: Colors.transparent,
        titleSpacing: 18,
        title: Row(
          children: [
            _windowsAdminMenuButton(_openAdminDrawer),
            const SizedBox(width: 12),
             Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'School Admin Console',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontFamily: 'Segoe UI', 
                      color: WindowsAppearance.foreground(Colors.white),
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.1,
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Vidya Saarthi â€¢ School Management',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontFamily: 'Segoe UI', 
                      color: WindowsAppearance.foreground(Colors.white38),
                      fontSize: 10.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          _buildPortalSessionTimer(_sessionSecondsRemaining),
          const SizedBox(width: 8),

          AnimatedBuilder(animation: _developerInbox, builder: (context, _) => IconButton(
            tooltip: WindowsUiLanguage.translate('Notifications'),
            icon: Badge(isLabelVisible: _developerInbox.unread > 0,
              label: Text('${_developerInbox.unread}'), child: const Icon(Icons.notifications_outlined)),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => DeveloperInboxScreen(inbox: _developerInbox))),
          )),
          // Settings icon opens the Settings screen directly.
          IconButton(
            tooltip: WindowsUiLanguage.translate('Settings'),
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (appearanceContext) { WindowsAppearance.watch(appearanceContext); return  const SettingsScreen(); },
                ),
              );
              if (mounted) setState(() {});
            },
            icon: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: WindowsAppearance.background(const Color(0xFF00A884).withOpacity(0.12)),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: WindowsAppearance.outline(const Color(0xFF00A884).withOpacity(0.28)),
                ),
              ),
              child: Icon(
                Icons.settings_rounded,
                color: WindowsAppearance.foreground(Color(0xFF00A884)),
                size: 21,
              ),
            ),
          ),
          const SizedBox(width: 10),
        ],
      ),
      body: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop || !mounted) return;
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
               SnackBar(
                duration: Duration(seconds: 2),
                backgroundColor: WindowsAppearance.background(Color(0xFF1F2C34)),
                content: Text(
                  'Login screen par jaane ke liye Settings se Logout karein.',
                ),
              ),
            );
        },
        child: LayoutBuilder(
        builder: (context, constraints) {WindowsAppearance.watch(context);
          final isWide = constraints.maxWidth >= 1080;

          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              constraints.maxWidth < 600 ? 12 : 18,
              18,
              constraints.maxWidth < 600 ? 12 : 18,
              28,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1450),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildVidyaSaarthiBrandHeader(),
                    const SizedBox(height: 16),
                    _buildAdminHero(adminEmail),
                    const SizedBox(height: 22),
                    if (isWide)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 11,
                            child: _buildLeftColumn(),
                          ),
                          const SizedBox(width: 18),
                          Expanded(
                            flex: 9,
                            child: _buildRightColumn(),
                          ),
                        ],
                      )
                    else
                      Column(
                        children: [
                          _buildLeftColumn(),
                          const SizedBox(height: 20),
                          _buildRightColumn(),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}


  Widget _buildVidyaSaarthiBrandHeader() {
    return LayoutBuilder(
      builder: (context, constraints) {WindowsAppearance.watch(context);
        final width = constraints.maxWidth;
        final isPhone = width < 600;
        final isTablet = width >= 600 && width < 900;

        final headerHeight = isPhone ? 148.0 : (isTablet ? 165.0 : 178.0);
        final panelWidth = isPhone
            ? width * 0.92
            : (isTablet ? width * 0.72 : 560.0);

        final brandFontSize = isPhone ? 25.0 : (isTablet ? 31.0 : 39.0);
        final subtitleFontSize = isPhone ? 8.5 : (isTablet ? 10.0 : 11.5);
        final logoSize = isPhone ? 54.0 : (isTablet ? 66.0 : 76.0);

        return Container(
          width: double.infinity,
          height: headerHeight,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            gradient:  LinearGradient(
              colors: [
                WindowsAppearance.resolve(Color(0xFF071820)),
                WindowsAppearance.resolve(Color(0xFF08262B)),
                WindowsAppearance.resolve(Color(0xFF07171E)),
              ],
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
            ),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: WindowsAppearance.outline(const Color(0xFF00A884).withOpacity(0.16)),
            ),
            boxShadow: [
              BoxShadow(
                color: WindowsAppearance.shadow(Colors.black.withOpacity(0.22)),
                blurRadius: 28,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if(WindowsAppearance.waveAsset!=null)
                Image.asset(WindowsAppearance.waveAsset!,fit:BoxFit.fill,excludeFromSemantics:true)
              else CustomPaint(painter: _VidyaSaarthiWavePainter()),

              // Very subtle center glow behind the floating brand card.
              Center(
                child: Container(
                  width: isPhone ? width * 0.72 : 500,
                  height: headerHeight * 0.86,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    gradient: RadialGradient(
                      colors: [
                        const Color(0xFF00D9A5).withOpacity(0.13),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),

              Center(
                child: Container(
                  width: panelWidth,
                  padding: EdgeInsets.symmetric(
                    horizontal: isPhone ? 15 : 24,
                    vertical: isPhone ? 13 : 17,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        WindowsAppearance.resolve(const Color(0xFF123D3A)).withOpacity(0.88),
                        WindowsAppearance.resolve(const Color(0xFF123238)).withOpacity(0.82),
                        WindowsAppearance.resolve(const Color(0xFF0E242C)).withOpacity(0.88),
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(21),
                    border: Border.all(
                      color: WindowsAppearance.outline(const Color(0xFF23E4BD).withOpacity(0.66)),
                      width: 1.2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: WindowsAppearance.shadow(const Color(0xFF00D9A5).withOpacity(0.16)),
                        blurRadius: 28,
                        spreadRadius: 1,
                      ),
                      BoxShadow(
                        color: WindowsAppearance.shadow(Colors.black.withOpacity(0.25)),
                        blurRadius: 18,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildVidyaSaarthiBrandMark(size: logoSize),
                      SizedBox(width: isPhone ? 12 : 18),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: RichText(
                                text: TextSpan(
                                  style: TextStyle(fontFamily: 'Segoe UI', 
                                    fontSize: brandFontSize,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: -0.8,
                                    height: 1,
                                  ),
                                  children:  [
                                    TextSpan(
                                      text: 'Vidya ',
                                      style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
                                    ),
                                    TextSpan(
                                      text: 'Saarthi',
                                      style: TextStyle(fontFamily: 'Segoe UI', 
                                        color: WindowsAppearance.foreground(Color(0xFF17DFC0)),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            SizedBox(height: isPhone ? 6 : 8),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                'D I G I T A L   S C H O O L   C O N T R O L   H U B',
                                maxLines: 1,
                                style: TextStyle(fontFamily: 'Segoe UI', 
                                  color: WindowsAppearance.foreground(Colors.white70),
                                  fontSize: subtitleFontSize,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: isPhone ? 0.6 : 1.25,
                                ),
                              ),
                            ),
                            SizedBox(height: isPhone ? 9 : 12),
                            Row(
                              children: [
                                Expanded(
                                  child: Container(
                                    height: 1.2,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(10),
                                      gradient: LinearGradient(
                                        colors: [
                                          const Color(0xFF3EA6FF).withOpacity(0.85),
                                          const Color(0xFF00E6B8).withOpacity(0.15),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 11),
                                  child: Icon(
                                    Icons.school_rounded,
                                    size: 17,
                                    color: WindowsAppearance.foreground(Color(0xFF00E6B8)),
                                  ),
                                ),
                                Expanded(
                                  child: Container(
                                    height: 1.2,
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(10),
                                      gradient: LinearGradient(
                                        colors: [
                                          const Color(0xFF00E6B8).withOpacity(0.15),
                                          const Color(0xFF00E6B8).withOpacity(0.85),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildVidyaSaarthiBrandMark({required double size}) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  const Color(0xFF00D9A5).withOpacity(0.22),
                  const Color(0xFF00A884).withOpacity(0.07),
                  Colors.transparent,
                ],
              ),
              border: Border.all(
                color: WindowsAppearance.outline(const Color(0xFF00E6C0).withOpacity(0.35)),
              ),
            ),
          ),
          Transform.translate(
            offset: Offset(0, size * 0.08),
            child: Icon(
              Icons.auto_stories_rounded,
              size: size * 0.66,
              color: WindowsAppearance.foreground(const Color(0xFF2BDCC1)),
            ),
          ),
          Positioned(
            top: size * 0.08,
            child: Container(
              width: size * 0.18,
              height: size * 0.18,
              decoration: BoxDecoration(
                color: WindowsAppearance.background(Color(0xFFFFC857)),
                shape: BoxShape.circle,
              ),
            ),
          ),
          Positioned(
            right: 0,
            top: size * 0.17,
            child: Container(
              width: size * 0.34,
              height: size * 0.34,
              decoration: BoxDecoration(
                color: WindowsAppearance.background(const Color(0xFF0A2429)),
                shape: BoxShape.circle,
                border: Border.all(
                  color: WindowsAppearance.outline(const Color(0xFF00E6C0).withOpacity(0.60)),
                ),
              ),
              child: Icon(
                Icons.school_rounded,
                size: size * 0.20,
                color: WindowsAppearance.foreground(const Color(0xFF00E6C0)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAdminHero(String adminEmail) {
    final now = DateTime.now();
    final months = const [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final dateText = '${now.day} ${months[now.month - 1]} ${now.year}';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient:  LinearGradient(
          colors: [
            WindowsAppearance.resolve(Color(0xFF173A36)),
            WindowsAppearance.resolve(Color(0xFF13262A)),
            WindowsAppearance.resolve(Color(0xFF111B21)),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: WindowsAppearance.outline(const Color(0xFF00A884).withOpacity(0.16)),
        ),
        boxShadow: [
          BoxShadow(
            color: WindowsAppearance.shadow(Colors.black.withOpacity(0.22)),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: WindowsAppearance.background(const Color(0xFF00A884).withOpacity(0.13)),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: WindowsAppearance.outline(const Color(0xFF00A884).withOpacity(0.20)),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.verified_user_rounded,
                  color: WindowsAppearance.foreground(Color(0xFF00D9A5)),
                  size: 14,
                ),
                SizedBox(width: 6),
                Text(
                  'ADMIN ACCESS',
                  style: TextStyle(fontFamily: 'Segoe UI', 
                    color: WindowsAppearance.foreground(Color(0xFF00D9A5)),
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.7,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 13),
          StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: _schoolProfileCacheRef().snapshots(),
            builder: (context, snapshot) {WindowsAppearance.watch(context);
              final profile = _mergeSchoolProfile(snapshot.data?.data());
              final schoolName = _schoolName(profile);
              return Text(
                schoolName.isEmpty ? 'Welcome' : 'Welcome to $schoolName',
                style:  TextStyle(fontFamily: 'Segoe UI', 
                  color: WindowsAppearance.foreground(Colors.white),
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  height: 1.2,
                ),
              );
            },
          ),
          const SizedBox(height: 7),
          Text(
            adminEmail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style:  TextStyle(fontFamily: 'Segoe UI', 
              color: WindowsAppearance.foreground(Colors.white60),
              fontSize: 12,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            dateText,
            style:  TextStyle(fontFamily: 'Segoe UI', 
              color: WindowsAppearance.foreground(Colors.white38),
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

Widget _buildOverviewCards() {
  return LayoutBuilder(
    builder: (context, constraints) {WindowsAppearance.watch(context);
      final maxWidth = constraints.maxWidth;
      final columns = maxWidth >= 1000 ? 4 : (maxWidth >= 620 ? 2 : 1);
      final spacing = 12.0;

      final itemWidth = columns == 1
          ? maxWidth
          : (maxWidth - (spacing * (columns - 1))) / columns;

      return Wrap(
        spacing: spacing,
        runSpacing: spacing,
        children: [
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance
                .collection('students_directory')
                .snapshots(),
            builder: (context, snapshot) {WindowsAppearance.watch(context);
              final count = snapshot.data?.docs.length;

              return _overviewCard(
                width: itemWidth,
                icon: Icons.people_alt_rounded,
                title: count == null
                    ? 'Student Records'
                    : 'Student Records â€¢ $count',
                subtitle: count == null
                    ? 'Loading student count...'
                    : 'Total Students: $count',
                accent: const Color(0xFF00A884),
                onTap: () => _openAdminModule(
                  const AllStudentsListScreen(),
                  sectionKey: _windowsStudentRecordsLock,
                  sectionTitle: 'Student Records',
                ),
              );
            },
          ),

          _overviewCard(
            width: itemWidth,
            icon: Icons.payments_rounded,
            title: windowsTr('fees'),
            subtitle: 'Collect fees, receipts & dues',
            accent: Colors.greenAccent,
            onTap: () => _openAdminModule(
              const FeesCollectionScreen(),
              sectionKey: _windowsFeesCollectionLock,
              sectionTitle: 'Fees Collection',
            ),
          ),

          _overviewCard(
            width: itemWidth,
            icon: Icons.fact_check_rounded,
            title: windowsTr('exam'),
            subtitle: 'Marks, results & report cards',
            accent: Colors.orangeAccent,
            onTap: () => _openAdminModule(
              const ExamCenterScreen(),
              sectionKey: _windowsExamCenterLock,
              sectionTitle: 'Exam Center',
            ),
          ),

          _overviewCard(
            width: itemWidth,
            icon: Icons.school_rounded,
            title: windowsTr('teachers'),
            subtitle: 'Directory, profiles & schedules',
            accent: Colors.purpleAccent,
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) { WindowsAppearance.watch(context); return  const SchoolStaffDirectory(teachers:TeachersDirectoryScreen(embedded: true)); },
                ),
              );
            },
          ),
        ],
      );
    },
  );
}

  Widget _overviewCard({
    required double width,
    required IconData icon,
    required String title,
    required String subtitle,
    required Color accent,
    VoidCallback? onTap,
  }) {
    final card = Container(
      width: width,
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: WindowsAppearance.background(const Color(0xFF111B21)),
        borderRadius: BorderRadius.circular(17),
        border: Border.all(
          color: onTap != null
              ? accent.withOpacity(0.28)
              : WindowsAppearance.outline(Colors.white).withOpacity(0.055),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 43,
            height: 43,
            decoration: BoxDecoration(
              color: accent.withOpacity(0.11),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: accent.withOpacity(0.18)),
            ),
            child: Icon(icon, color: WindowsAppearance.foreground(accent), size: 21),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:  TextStyle(fontFamily: 'Segoe UI', 
                    color: WindowsAppearance.foreground(Colors.white),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:  TextStyle(fontFamily: 'Segoe UI', 
                    color: WindowsAppearance.foreground(Colors.white38),
                    fontSize: 9.8,
                  ),
                ),
              ],
            ),
          ),
          if (onTap != null) ...[
            const SizedBox(width: 8),
            Icon(
              Icons.arrow_forward_ios_rounded,
              color: accent.withOpacity(0.85),
              size: 14,
            ),
          ],
        ],
      ),
    );

    final frostedCard = LiquidGlassSurface(
      enabled: WindowsAppearance.presetId == 'midnight-glass',
      radius: 17,
      child: card,
    );
    if (onTap == null) return frostedCard;

    return Material(
      color: WindowsAppearance.background(Colors.transparent),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(17),
        child: frostedCard,
      ),
    );
  }

  Widget _buildLeftColumn() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _adminPanel(
          icon: Icons.campaign_rounded,
          title: 'Digital Notice Board',
          subtitle: _editingNoticeId == null
              ? 'Create and publish a new school announcement'
              : 'Editing an existing school announcement',
          accent: Colors.orangeAccent,
          trailing: _editingNoticeId == null
              ? null
              : TextButton.icon(
                  onPressed: _cancelNoticeEdit,
                  icon: const Icon(Icons.close_rounded, size: 16),
                  label: const Text('Cancel Edit'),
                  style: TextButton.styleFrom(
                    foregroundColor: WindowsAppearance.primary,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                ),
          child: Column(
            children: [
              LayoutBuilder(
                builder: (context, constraints) {WindowsAppearance.watch(context);
                  final compact = constraints.maxWidth < 560;

                  final category = DropdownButtonFormField<String>(
                    isExpanded: true,
                    value: _noticeCategory,
                    dropdownColor: WindowsAppearance.resolve(const Color(0xFF1B2A32)),
                    style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
                    decoration: _inputDecoration('Notice Type').copyWith(
                      prefixIcon: Icon(
                        Icons.category_outlined,
                        color: WindowsAppearance.foreground(Color(0xFF00A884)),
                        size: 19,
                      ),
                    ),
                    items: _noticeCategories
                        .map(
                          (value) => DropdownMenuItem<String>(
                            value: value,
                            child: Text(value),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value != null) {
                        setState(() => _noticeCategory = value);
                      }
                    },
                  );

                  final title = TextField(
                    controller: _noticeTitleController,
                    style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
                    decoration: _inputDecoration('Notice Title').copyWith(
                      prefixIcon: Icon(
                        Icons.title_rounded,
                        color: WindowsAppearance.foreground(Color(0xFF00A884)),
                        size: 19,
                      ),
                    ),
                  );

                  if (compact) {
                    return Column(
                      children: [
                        category,
                        const SizedBox(height: 10),
                        title,
                      ],
                    );
                  }

                  return Row(
                    children: [
                      SizedBox(width: 180, child: category),
                      const SizedBox(width: 10),
                      Expanded(child: title),
                    ],
                  );
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _noticeDescController,
                minLines: 3,
                maxLines: 5,
                style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
                decoration: _inputDecoration('Details / Instructions').copyWith(
                  alignLabelWithHint: true,
                  prefixIcon: Padding(
                    padding: EdgeInsets.only(bottom: 54),
                    child: Icon(
                      Icons.notes_rounded,
                      color: WindowsAppearance.foreground(Color(0xFF00A884)),
                      size: 19,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 13),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: WindowsAppearance.primary,
                    disabledBackgroundColor: WindowsAppearance.disabledSurface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: _isSavingNotice ? null : _saveNotice,
                  icon: _isSavingNotice
                      ?  SizedBox(
                          width: 17,
                          height: 17,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: WindowsAppearance.foreground(Colors.white),
                          ),
                        )
                      : Icon(
                          _editingNoticeId == null
                              ? Icons.send_rounded
                              : Icons.check_circle_outline_rounded,
                          color: null,
                          size: 18,
                        ),
                  label: Text(
                    _isSavingNotice
                        ? 'Saving...'
                        : (_editingNoticeId == null
                            ? 'Publish Notice'
                            : 'Update Notice'),
                    style:  TextStyle(fontFamily: 'Segoe UI', 
                      color: null,
                      fontWeight: FontWeight.w800,
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _adminPanel(
          icon: Icons.badge_rounded,
          title: 'Student Directory & ID Cards',
          subtitle: 'Search student records and manage digital ID cards',
          accent: const Color(0xFF00A884),
          child: Column(
            children: [
              if (_studentPhotoUrl != null && _studentPhotoUrl!.trim().isNotEmpty) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: WindowsAppearance.background(const Color(0xFF0D171C)),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: WindowsAppearance.outline(const Color(0xFF00A884).withOpacity(0.12)),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 54,
                        height: 54,
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: WindowsAppearance.outline(const Color(0xFF00A884)),
                            width: 1.5,
                          ),
                        ),
                        child: ClipOval(
                          child: schoolNetworkImage(
                            _studentPhotoUrl!,
                            fit: BoxFit.cover,
errorBuilder: (_, __, ___) =>  ColoredBox(
                              color: WindowsAppearance.background(Color(0xFF162229)),
                              child: Icon(
                                Icons.person_rounded,
                                color: WindowsAppearance.foreground(Color(0xFF00A884)),
                                size: 27,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _nameController.text.trim().isEmpty
                                  ? 'Student Found'
                                  : _nameController.text.trim(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:  TextStyle(fontFamily: 'Segoe UI', 
                                color: WindowsAppearance.foreground(Colors.white),
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '$_directoryClass â€¢ Roll ${_rollController.text.trim()}',
                              style:  TextStyle(fontFamily: 'Segoe UI', 
                                color: WindowsAppearance.foreground(Colors.white38),
                                fontSize: 10.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.verified_rounded,
                        color: WindowsAppearance.foreground(Color(0xFF00A884)),
                        size: 19,
                      ),
                    ],
                  ),
                ),
              ],
              LayoutBuilder(
                builder: (context, constraints) {WindowsAppearance.watch(context);
                  final compact = constraints.maxWidth < 520;

                  final classField = DropdownButtonFormField<String>(
                    value: _directoryClass,
                    dropdownColor: WindowsAppearance.resolve(const Color(0xFF1B2A32)),
                    style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
                    decoration: _inputDecoration('Class').copyWith(
                      prefixIcon: Icon(
                        Icons.school_outlined,
                        color: WindowsAppearance.foreground(Color(0xFF00A884)),
                        size: 19,
                      ),
                    ),
                    items: _classList
                        .map(
                          (value) => DropdownMenuItem<String>(
                            value: value,
                            child: Text(value),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value != null) {
                        setState(() {
                          _directoryClass = value;
                          _nameController.clear();
                          _parentContactController.clear();
                          _studentPhotoUrl = null;
                        });
                      }
                    },
                  );

                  final rollField = TextField(
                    controller: _rollController,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    keyboardType: TextInputType.number,
                    style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
                    onChanged: (_) {
                      if (_studentPhotoUrl != null ||
                          _nameController.text.isNotEmpty ||
                          _parentContactController.text.isNotEmpty) {
                        setState(() {
                          _studentPhotoUrl = null;
                          _nameController.clear();
                          _parentContactController.clear();
                        });
                      }
                    },
                    decoration: _inputDecoration('Roll No').copyWith(
                      prefixIcon: Icon(
                        Icons.numbers_rounded,
                        color: WindowsAppearance.foreground(Color(0xFF00A884)),
                        size: 19,
                      ),
                    ),
                  );

                  if (compact) {
                    return Column(
                      children: [
                        classField,
                        const SizedBox(height: 10),
                        rollField,
                      ],
                    );
                  }

                  return Row(
                    children: [
                      Expanded(child: classField),
                      const SizedBox(width: 10),
                      Expanded(child: rollField),
                    ],
                  );
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _nameController,
                readOnly: true,
                style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
                decoration: _inputDecoration('Student Full Name').copyWith(
                  prefixIcon:  Icon(
                    Icons.person_outline_rounded,
                    color: WindowsAppearance.foreground(Colors.white38),
                    size: 19,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _parentContactController,
                readOnly: true,
                style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
                decoration: _inputDecoration('Parent Contact No').copyWith(
                  prefixIcon:  Icon(
                    Icons.phone_outlined,
                    color: WindowsAppearance.foreground(Colors.white38),
                    size: 19,
                  ),
                ),
              ),
              const SizedBox(height: 13),
              LayoutBuilder(
                builder: (context, constraints) {WindowsAppearance.watch(context);
                  final compact = constraints.maxWidth < 520;

                  final searchButton = _dashboardActionButton(
                    icon: Icons.search_rounded,
                    label: _isSearchingStudent ? 'Searching...' : 'Search Record',
                    onPressed: _isSearchingStudent ? null : _searchStudent,
                    primary: true,
                  );

                  final idButton = _dashboardActionButton(
                    icon: Icons.badge_outlined,
                    label: 'View ID Card',
                    onPressed: _showIdCardPreview,
                  );

                  if (compact) {
                    return Column(
                      children: [
                        SizedBox(width: double.infinity, child: searchButton),
                        const SizedBox(height: 9),
                        SizedBox(width: double.infinity, child: idButton),
                      ],
                    );
                  }

                  return Row(
                    children: [
                      Expanded(child: searchButton),
                      const SizedBox(width: 9),
                      Expanded(child: idButton),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRightColumn() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _adminPanel(
          icon: Icons.notifications_active_outlined,
          title: 'Published Notices',
          subtitle: 'Preview, edit or remove live announcements',
          accent: Colors.blueAccent,
          child: SizedBox(
            height: 430,
            child: StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('school_notices')
                  .orderBy('timestamp', descending: true)
                  .snapshots(),
              builder: (context, snapshot) {WindowsAppearance.watch(context);
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return Center(
                    child: CircularProgressIndicator(
                      color: WindowsAppearance.foreground(Color(0xFF00A884)),
                      strokeWidth: 2.4,
                    ),
                  );
                }

                if (snapshot.hasError) {
                  return _adminEmptyState(
                    icon: Icons.cloud_off_rounded,
                    title: 'Notice load nahi ho paya',
                    subtitle: 'Internet ya Firebase connection check karein.',
                  );
                }

                if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
                  return _adminEmptyState(
                    icon: Icons.notifications_none_rounded,
                    title: 'Abhi koi notice published nahi hai',
                    subtitle: 'Left panel se pehla notice publish karein.',
                  );
                }

                final docs = snapshot.data!.docs;

                return ListView.separated(
                  padding: EdgeInsets.zero,
                  itemCount: docs.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 9),
                  itemBuilder: (context, index) {
                    final doc = docs[index];
                    final data = doc.data() as Map<String, dynamic>;
                    final category = data['category']?.toString() ?? 'General';
                    final accent = _adminCategoryColor(category);

                    return Material(
                      color: WindowsAppearance.background(Colors.transparent),
                      child: InkWell(
                        onTap: () => _showNoticeDetailDialog(data),
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: WindowsAppearance.background(const Color(0xFF0D171C)),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: WindowsAppearance.outline(Colors.white).withOpacity(0.045),
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: accent.withOpacity(0.11),
                                  borderRadius: BorderRadius.circular(11),
                                ),
                                child: Icon(
                                  _adminCategoryIcon(category),
                                  color: WindowsAppearance.foreground(accent),
                                  size: 19,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      spacing: 7,
                                      runSpacing: 5,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: accent.withOpacity(0.10),
                                            borderRadius: BorderRadius.circular(20),
                                          ),
                                          child: Text(
                                            category,
                                            style: TextStyle(fontFamily: 'Segoe UI', 
                                              color: WindowsAppearance.foreground(accent),
                                              fontSize: 9,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                        Text(
                                          noticeDateLabel(data), translate: false,
                                          style:  TextStyle(fontFamily: 'Segoe UI', 
                                            color: WindowsAppearance.foreground(Colors.white24),
                                            fontSize: 8.8,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (noticeEditLabel(data) case final String edited)
                                      Text(edited, translate: false, style: TextStyle(fontSize: 10, color: WindowsAppearance.foreground(Colors.white60))),
                                    const SizedBox(height: 6),
                                    Text(data['title']?.toString() ?? 'Untitled Notice', translate: false,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style:  TextStyle(fontFamily: 'Segoe UI', 
                                        color: WindowsAppearance.foreground(Colors.white),
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w800,
                                        height: 1.25,
                                      ),
                                    ),
                                    const SizedBox(height: 5),
                                    Text(data['description']?.toString() ?? '', translate: false,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style:  TextStyle(fontFamily: 'Segoe UI', 
                                        color: WindowsAppearance.foreground(Colors.white38),
                                        fontSize: 10.2,
                                        height: 1.4,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              WindowsNoticeActionMenu(
                                onSelected: (value) {
                                  if (value == 'preview') {
                                    _showNoticeDetailDialog(data);
                                  } else if (value == 'edit') {
                                    _startEditNotice(doc.id, data);
                                  } else if (value == 'delete') {
                                    _deleteNotice(doc.id);
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _adminPanel({
    required IconData icon,
    required String title,
    required String subtitle,
    required Color accent,
    required Widget child,
    Widget? trailing,
  }) {
    return LiquidGlassSurface(
      enabled: WindowsAppearance.presetId == 'midnight-glass',
      radius: 19,
      child: Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: WindowsAppearance.background(const Color(0xFF111B21)),
        borderRadius: BorderRadius.circular(19),
        border: Border.all(color: WindowsAppearance.preset==null?WindowsAppearance.outline(Colors.white).withOpacity(0.055):WindowsAppearance.accent.withValues(alpha:.38)),
        boxShadow: [
          BoxShadow(
            color: WindowsAppearance.shadow(Colors.black.withOpacity(0.14)),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: accent.withOpacity(0.11),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: accent.withOpacity(0.15)),
                ),
                child: Icon(icon, color: WindowsAppearance.foreground(accent), size: 20),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:  TextStyle(fontFamily: 'Segoe UI', 
                        color: WindowsAppearance.foreground(Colors.white),
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style:  TextStyle(fontFamily: 'Segoe UI', 
                        color: WindowsAppearance.foreground(Colors.white38),
                        fontSize: 9.8,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                trailing,
              ],
            ],
          ),
          const SizedBox(height: 15),
          Container(
            height: 1,
            color: WindowsAppearance.background(Colors.white).withOpacity(0.045),
          ),
          const SizedBox(height: 15),
          child,
        ],
      ),
    ));
  }

  Widget _dashboardActionButton({
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
    bool primary = false,
    bool soft = false,
  }) {
    if (primary) {
      return ElevatedButton.icon(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: WindowsAppearance.primary,
          disabledBackgroundColor: WindowsAppearance.disabledSurface,
          foregroundColor: WindowsAppearance.onPrimary,
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
          ),
        ),
        icon: Icon(icon, size: 18),
        label: Text(
          label,
          style: const TextStyle(fontFamily: 'Segoe UI', 
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
    }

    if (soft) {
      return TextButton.icon(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: WindowsAppearance.primary,
          backgroundColor: WindowsAppearance.primary,
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
            side: BorderSide(
              color: WindowsAppearance.outline(const Color(0xFF00A884).withOpacity(0.14)),
            ),
          ),
        ),
        icon: Icon(icon, size: 18),
        label: Text(
          label,
          style: const TextStyle(fontFamily: 'Segoe UI', 
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      );
    }

    return OutlinedButton.icon(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: WindowsAppearance.primary,
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 13),
        side: BorderSide(
          color: WindowsAppearance.outline(const Color(0xFF00A884).withOpacity(0.38)),
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(11),
        ),
      ),
      icon: Icon(icon, size: 18),
      label: Text(
        label,
        style: const TextStyle(fontFamily: 'Segoe UI', 
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _adminEmptyState({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 62,
              height: 62,
              decoration: BoxDecoration(
                color: WindowsAppearance.background(const Color(0xFF00A884).withOpacity(0.08)),
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                color: WindowsAppearance.foreground(const Color(0xFF00A884)),
                size: 27,
              ),
            ),
            const SizedBox(height: 13),
            Text(
              title,
              textAlign: TextAlign.center,
              style:  TextStyle(fontFamily: 'Segoe UI', 
                color: WindowsAppearance.foreground(Colors.white70),
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style:  TextStyle(fontFamily: 'Segoe UI', 
                color: WindowsAppearance.foreground(Colors.white30),
                fontSize: 10,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Color _adminCategoryColor(String category) {
    switch (category.toLowerCase()) {
      case 'holiday':
        return WindowsAppearance.foreground(Colors.orangeAccent);
      case 'exam':
        return WindowsAppearance.foreground(Colors.redAccent);
      case 'event':
        return WindowsAppearance.foreground(Colors.blueAccent);
      case 'general':
      default:
        return WindowsAppearance.foreground(const Color(0xFF00A884));
    }
  }

  IconData _adminCategoryIcon(String category) {
    switch (category.toLowerCase()) {
      case 'holiday':
        return Icons.beach_access_rounded;
      case 'exam':
        return Icons.menu_book_rounded;
      case 'event':
        return Icons.event_rounded;
      case 'general':
      default:
        return Icons.campaign_rounded;
    }
  }

  void _showNoticeDetailDialog(Map<String, dynamic> data) {
    final category = data['category']?.toString() ?? 'General';
    final accent = _adminCategoryColor(category);

    showDialog(
      context: context,
      builder: (ctx) { WindowsAppearance.watch(ctx); return  AlertDialog(
        backgroundColor: WindowsAppearance.background(const Color(0xFF111B21)),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
        ),
        titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
        contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
        actionsPadding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        title: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: accent.withOpacity(0.11),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                _adminCategoryIcon(category),
                color: WindowsAppearance.foreground(accent),
                size: 20,
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: accent.withOpacity(0.10),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      category,
                      style: TextStyle(fontFamily: 'Segoe UI', 
                        color: WindowsAppearance.foreground(accent),
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(data['title']?.toString() ?? 'Notice', translate: false,
                    style:  TextStyle(fontFamily: 'Segoe UI', 
                      color: WindowsAppearance.foreground(Colors.white),
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(noticeDateLabel(data), translate: false, style: TextStyle(fontSize: 11, color: WindowsAppearance.foreground(Colors.white60))),
            if (noticeEditLabel(data) case final String edited)
              Text(edited, translate: false, style: TextStyle(fontSize: 11, color: WindowsAppearance.foreground(Colors.white60))),
            const SizedBox(height: 8),
            Text(data['description']?.toString() ?? '', translate: false,
              style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white70), fontSize: 12, height: 1.6)),
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              'Close',
              style: TextStyle(fontFamily: 'Segoe UI', 
                color: WindowsAppearance.foreground(Color(0xFF00A884)),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ); },
    );
  }

  InputDecoration _inputDecoration(String hint) {
    return InputDecoration(
      hintText: hint,
      hintStyle:  TextStyle(fontFamily: 'Segoe UI', 
        color: WindowsAppearance.foreground(Colors.white30),
        fontSize: 11.5,
      ),
      filled: true,
      fillColor: WindowsAppearance.background(const Color(0xFF0D171C)),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: 13,
        vertical: 13,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: BorderSide(
          color: WindowsAppearance.preset==null?WindowsAppearance.outline(Colors.white).withOpacity(0.055):WindowsAppearance.accent.withValues(alpha:.38),
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: BorderSide(
          color: WindowsAppearance.outline(Color(0xFF00A884)),
          width: 1.15,
        ),
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: BorderSide.none,
      ),
    );
  }

}

// ============================================================
// PROTECTED ADMIN ANALYTICS
// ============================================================

class _AdminAnalyticsPair {
  const _AdminAnalyticsPair({this.pass = 0, this.fail = 0});

  final double pass;
  final double fail;
}

class _AdminAnalyticsData {
  const _AdminAnalyticsData({
    required this.totalStudents,
    required this.totalTeachers,
    required this.totalFees,
    required this.totalExpenses,
    required this.passStudents,
    required this.failStudents,
    required this.studentAttendance,
    required this.teacherAttendance,
    required this.attendanceTrend,
    required this.feesByMonth,
    required this.expensesByMonth,
    required this.passFailByMonth,
    required this.admissionsByMonth,
  });

  final int totalStudents;
  final int totalTeachers;
  final double totalFees;
  final double totalExpenses;
  final int passStudents;
  final int failStudents;
  final double studentAttendance;
  final double teacherAttendance;
  final List<double> attendanceTrend;
  final List<double> feesByMonth;
  final List<double> expensesByMonth;
  final List<_AdminAnalyticsPair> passFailByMonth;
  final List<double> admissionsByMonth;
}

class AdminAnalyticsScreen extends StatefulWidget {
  const AdminAnalyticsScreen({super.key, this.clock});
  final DateTime Function()? clock;

  @override
  State<AdminAnalyticsScreen> createState() => _AdminAnalyticsScreenState();
}

class _AdminAnalyticsScreenState extends State<AdminAnalyticsScreen> {
  late final String _analyticsProfile;
  int _loadGeneration = 0;

  void _checkAnalyticsProfile() {
    if (FirebaseFirestore.instance.activeProfileId != _analyticsProfile)
      throw StateError('School changed. Reopen analytics.');
  }

  static const List<String> _monthLabels = <String>[
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  // The rollover month is selected in Admin Settings.
  DateTime _now() => widget.clock?.call() ?? DateTime.now();
  late DateTime _observedMonth;
  late int _selectedMonth;
  Timer? _periodTimer;
  bool _periodReady = false;
  int get _currentAcademicYear => WindowsAcademicYearSettings.startYear(_observedMonth, _academicYearRolloverMonth);
  List<int> get _availableYears => List.generate(3, (i) => _currentAcademicYear - i);
  String _periodLabel(int month) => '${WindowsUiLanguage.translate(_monthLabels[month])} ${month + 1 < _academicYearRolloverMonth ? _selectedYear + 1 : _selectedYear}';
  int _chartMonth(String chart) => _chartMonths[chart] ?? _selectedMonth;

  void _checkPeriodRollover() {
    if (!mounted || !_periodReady || FirebaseFirestore.instance.activeProfileId != _analyticsProfile) return;
    final now = _now();
    if (now.year == _observedMonth.year && now.month == _observedMonth.month) return;
    setState(() {
      _observedMonth = now;
      _selectedYear = _currentAcademicYear;
      _selectedMonth = now.month - 1;
      _chartMonths.clear();
      _data = null;
    });
    unawaited(_loadAnalytics());
  }

  @override
  void dispose() {
    _periodTimer?.cancel();
    _loadGeneration++;
    super.dispose();
  }

  final Map<String, int> _chartMonths = {};
  late int _selectedYear;
  int _academicYearRolloverMonth = 1;
  bool _loading = true;
  String? _error;
  _AdminAnalyticsData? _data;

  @override
  void initState() {
    super.initState();
    _analyticsProfile = FirebaseFirestore.instance.activeProfileId;
    _observedMonth = _now();
    _selectedMonth = _observedMonth.month - 1;
    _selectedYear = _availableYears.first;
    _loadAcademicYearSettingsAndAnalytics();
    _periodTimer = Timer.periodic(const Duration(seconds: 15), (_) => _checkPeriodRollover());
  }

  Future<void> _loadAcademicYearSettingsAndAnalytics() async {
    final month = await WindowsAcademicYearSettings.load();
    if (!mounted) return;
    if (FirebaseFirestore.instance.activeProfileId != _analyticsProfile) {
      setState(() {_error = 'School changed. Reopen analytics.'; _data = null; _loading = false;});
      return;
    }
    setState(() {
      _academicYearRolloverMonth = month;
      _observedMonth = _now();
      _selectedYear = _currentAcademicYear;
      _selectedMonth = _observedMonth.month - 1;
      _chartMonths.clear();
      _data = null;
      _periodReady = true;
    });
    await _loadAnalytics();
  }

  Future<QuerySnapshot<Map<String, dynamic>>?> _analyticsGet(
    String collection,
  ) async {
    try {
      _checkAnalyticsProfile();
      final result = await FirebaseFirestore.instance.collection(collection).get();
      _checkAnalyticsProfile();
      return result;
    } catch (e) {
      debugPrint('Analytics $collection read unavailable.');
      rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> _analyticsLoadExpenses() async {
    _checkAnalyticsProfile();
    final snapshot = await FirebaseFirestore.instance.collection('school_expenses').get();
    _checkAnalyticsProfile();
    return windowsExpenseHistory(snapshot.docs.map((d) => <String,dynamic>{...d.data(), 'expenseId': d.id}),
      schoolId: FirebaseFirestore.instance.activeProfileIdentity['schoolSyncId']?.toString() ?? '');
  }

  double _analyticsNumber(dynamic value) {
    if (value is num) return value.toDouble();
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty) return 0;
    return double.tryParse(
          text.replaceAll(',', '').replaceAll('â‚¹', '').replaceAll('%', ''),
        ) ??
        0;
  }

  double _analyticsAmount(
    Map<String, dynamic> data,
    List<String> keys,
  ) {
    for (final key in keys) {
      if (data.containsKey(key)) {
        final value = _analyticsNumber(data[key]);
        if (value != 0) return value;
      }
    }
    return 0;
  }

  DateTime? _analyticsDate(dynamic value) {
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;

    if (value is num) {
      final number = value.toInt();
      if (number > 100000000000) {
        return DateTime.fromMillisecondsSinceEpoch(number);
      }
      if (number > 1000000000) {
        return DateTime.fromMillisecondsSinceEpoch(number * 1000);
      }
    }

    if (value is Map) {
      final seconds = value['seconds'] ?? value['_seconds'];
      if (seconds is num) {
        return DateTime.fromMillisecondsSinceEpoch(seconds.toInt() * 1000);
      }
    }

    final text = value?.toString().trim() ?? '';
    if (text.isEmpty) return null;

    final parsed = DateTime.tryParse(text);
    if (parsed != null) return parsed;

    final dmy = RegExp(r'^(\d{1,2})[/-](\d{1,2})[/-](\d{4})$')
        .firstMatch(text);
    if (dmy != null) {
      return DateTime(
        int.parse(dmy.group(3)!),
        int.parse(dmy.group(2)!),
        int.parse(dmy.group(1)!),
      );
    }

    return null;
  }

  int? _analyticsMonthToken(String token) {
    final text = token.trim();
    if (text.isEmpty) return null;

    final yearMonth = RegExp(r'^(\d{4})[-/](\d{1,2})').firstMatch(text);
    if (yearMonth != null) {
      final year = int.tryParse(yearMonth.group(1) ?? '');
      final month = int.tryParse(yearMonth.group(2) ?? '');
      if (year != null && month != null && month >= 1 && month <= 12 && WindowsAcademicYearSettings.startYear(DateTime(year, month), _academicYearRolloverMonth) == _selectedYear) {
        return month - 1;
      }
      return null;
    }

    final numeric = int.tryParse(text);
    if (numeric != null && numeric >= 1 && numeric <= 12) return numeric - 1;

    final lower = text.toLowerCase();
    for (var index = 0; index < _monthLabels.length; index++) {
      if (lower.startsWith(_monthLabels[index].toLowerCase())) return index;
    }
    return null;
  }

  int? _analyticsMonth(
    Map<String, dynamic> data, {
    List<String>? keys,
  }) {
    final candidates = keys ?? const <String>[
      'month',
      'timestamp',
      'createdAt',
      'updatedAt',
      'date',
      'dateText',
      'paymentDate',
      'paidAt',
      'admissionDate',
    ];

    for (final key in candidates.where((k) => k != 'month')) {
      final date = _analyticsDate(data[key]);
      if (date == null) continue;
      return WindowsAcademicYearSettings.startYear(date, _academicYearRolloverMonth) == _selectedYear ? date.month - 1 : null;
    }
    for (final key in candidates) {
      final value = data[key];
      if (value == null) continue;

      final tokenMonth = _analyticsMonthToken(value.toString());
      if (tokenMonth != null && RegExp(r'^\d{4}[-/]\d{1,2}$').hasMatch(value.toString().trim())) {
        return tokenMonth;
      }
      final year = int.tryParse(data['year']?.toString() ?? '');
      if (tokenMonth != null && year != null && !RegExp(r'^\d{4}[-/]').hasMatch(value.toString()) &&
          WindowsAcademicYearSettings.startYear(DateTime(year, tokenMonth + 1), _academicYearRolloverMonth) == _selectedYear) {
        return tokenMonth;
      }

      final date = _analyticsDate(value);
      if (date != null && WindowsAcademicYearSettings.startYear(date, _academicYearRolloverMonth) == _selectedYear) return date.month - 1;
    }
    return null;
  }

  double? _analyticsAttendance(
    Map<String, dynamic> data,
    List<String> directKeys,
  ) {
    for (final key in directKeys) {
      if (!data.containsKey(key)) continue;
      var value = _analyticsNumber(data[key]);
      if (value > 0 && value <= 1) value *= 100;
      if (value >= 0 && value <= 100) return value;
    }

    final present = _analyticsAmount(
      data,
      const ['presentDays', 'daysPresent', 'present', 'attendancePresent'],
    );
    final total = _analyticsAmount(
      data,
      const ['totalDays', 'workingDays', 'attendanceDays', 'daysTotal'],
    );
    if (total > 0) return (present / total * 100).clamp(0, 100).toDouble();
    return null;
  }

  List<double> _analyticsAttendanceTrend(
    List<Map<String, dynamic>> records,
    double average,
    List<String> historyKeys,
  ) {
    final values = List<double>.filled(12, 0);
    final counts = List<int>.filled(12, 0);

    for (final record in records) {
      dynamic history;
      for (final key in historyKeys) {
        if (record[key] is Map) {
          history = record[key];
          break;
        }
      }
      if (history is! Map) continue;

      for (final entry in history.entries) {
        if (!RegExp(r'^\d{4}[-/]\d{1,2}').hasMatch(entry.key.toString())) continue;
        final month = _analyticsMonthToken(entry.key.toString());
        final value = _analyticsNumber(entry.value);
        if (month == null || value <= 0) continue;
        values[month] += value <= 1 ? value * 100 : value;
        counts[month]++;
      }
    }

    for (var index = 0; index < values.length; index++) {
      if (counts[index] > 0) {
        values[index] /= counts[index];
      }
    }
    return values;
  }

  String _analyticsStatus(Map<String, dynamic> data) {
    for (final key in const [
      'result',
      'status',
      'lastExamResult',
      'lastResult',
    ]) {
      final value = data[key]?.toString().trim().toUpperCase() ?? '';
      if (value == 'PASS' || value == 'FAIL') return value;
    }
    return '';
  }

  Future<void> _loadAnalytics() async {
    final generation = ++_loadGeneration;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    try {
      _checkAnalyticsProfile();
      final snapshots =
          await Future.wait<QuerySnapshot<Map<String, dynamic>>?>([
        _analyticsGet('students_directory'),
        _analyticsGet('teachers_directory'),
        _analyticsGet('fee_payments'),
        _analyticsGet('fee_ledger'),
        _analyticsGet('attendance_records'),
        _analyticsGet('school_calendar'),
        _analyticsGet('school_settings'),
      ]);

      final rawStudents = snapshots[0]?.docs
              .map((doc) => <String, dynamic>{
                    ...doc.data(),
                    '_analyticsDocId': doc.id,
                  })
              .toList() ??
          <Map<String, dynamic>>[];
      final students = windowsAnalyticsUniqueStudents(rawStudents);
      final teachers = snapshots[1]?.docs
              .map((doc) => doc.data())
              .toList() ??
          <Map<String, dynamic>>[];
      var feeRecords = snapshots[2]?.docs
              .map((doc) => doc.data())
              .toList() ??
          <Map<String, dynamic>>[];
      if (feeRecords.isEmpty) {
        feeRecords = snapshots[3]?.docs
                .map((doc) => doc.data())
                .toList() ??
            <Map<String, dynamic>>[];
      }

      final expenses = await _analyticsLoadExpenses();

      _ExamCenterSnapshot? examSnapshot;
      try {
        final localExams=await WindowsBackendBridge.localExamAction({'action':'list_exam_center'});
        examSnapshot=_ExamCenterSnapshot(exams:(localExams['exams'] as List? ?? []).whereType<Map>().map((e)=>Map<String,dynamic>.from(e)).toList(),results:(localExams['results'] as List? ?? []).whereType<Map>().map((e)=>Map<String,dynamic>.from(e)).toList(),studentCounts:const {},loadedAt:DateTime.now());
        // Analytics is a read-only snapshot. Only the original actual Save/
        // Delete outbox owner may schedule upload, never a dashboard refresh.
      } catch (e) {
        debugPrint('Analytics exam data skipped: $e');
      }

      final feesByMonth = List<double>.filled(12, 0);
      
      for (final record in feeRecords) {
        final amount = _analyticsAmount(
          record,
          const [
            'installmentAmount',
            'amount',
            'paidAmount',
            'totalPaid',
            'paid',
          ],
        );
        
        final month = _analyticsMonth(record);
        if (month != null) feesByMonth[month] += amount;
      }

      final expensesByMonth = List<double>.filled(12, 0);
      
      for (final record in expenses) {
        final date = windowsExpenseDate(record);
        if (date == null || WindowsAcademicYearSettings.startYear(date, _academicYearRolloverMonth) != _selectedYear) continue;
        expensesByMonth[date.month - 1] += windowsExpensePaise(record) / 100;
      }

      
      
      final passFailByMonth = List<_AdminAnalyticsPair>.generate(
        12,
        (_) => const _AdminAnalyticsPair(),
      );

      final examResults = examSnapshot?.results ?? <Map<String, dynamic>>[];
      for (final result in examResults) {
        final status = _analyticsStatus(result);
        final passed = status == 'PASS';
        final failed = status == 'FAIL';
        
        
        final month = _analyticsMonth(result);
        if (month != null) {
          final old = passFailByMonth[month];
          passFailByMonth[month] = _AdminAnalyticsPair(
            pass: old.pass + (passed ? 1 : 0),
            fail: old.fail + (failed ? 1 : 0),
          );
        }
      }

      final studentAttendanceValues = students
          .map(
            (item) => _analyticsAttendance(
              item,
              const [
                'attendancePercentage',
                'attendancePercent',
                'attendanceRate',
                'studentAttendance',
              ],
            ),
          )
          .whereType<double>()
          .toList();
      final teacherAttendanceValues = teachers
          .map(
            (item) => _analyticsAttendance(
              item,
              const [
                'attendancePercentage',
                'attendancePercent',
                'attendanceRate',
                'teacherAttendance',
              ],
            ),
          )
          .whereType<double>()
          .toList();

      double average(List<double> values) => values.isEmpty
          ? 0
          : values.reduce((a, b) => a + b) / values.length;

      final studentAttendance = average(studentAttendanceValues);
      final teacherAttendance = average(teacherAttendanceValues);

      final admissionsByMonth = List<double>.filled(12, 0);
      for (final student in students) {
        final month = _analyticsMonth(
          student,
          keys: const [
            'admissionDate',
            'admissionDateText',
            'createdAt',
            'timestamp',
          ],
        );
        if (month != null) admissionsByMonth[month]++;
      }

      final attendanceRecords = snapshots[4]?.docs.map((d) => d.data()).toList() ?? <Map<String, dynamic>>[];
      final calendar = snapshots[5]?.docs.map((d) => {'date': d.id, ...d.data()}).toList() ?? <Map<String, dynamic>>[];
      final approvedStudentLeaves = snapshots[6]?.docs.map((d)=>d.data())
          .where((row)=>row['requestType']=='student_leave'&&row['status']=='approved')
          .toList() ?? <Map<String,dynamic>>[];
      final weeklySettings = snapshots[6]?.docs.where((d)=>d.id=='calendar').map((d)=>d.data()['closedWeekdays']).toList() ?? [];
      final weeklyClosed = weeklySettings.isNotEmpty && weeklySettings.first is List
          ? (weeklySettings.first as List).whereType<int>().where((day)=>day>=0&&day<=6).toList() : <int>[0];
      final monthlyAttendance = windowsMonthlyAttendance(records: attendanceRecords, calendar: calendar,
        role: 'student', people: students.length, startYear: _selectedYear,
        rolloverMonth: _academicYearRolloverMonth, today: _now(),
        approvedLeave: approvedStudentLeaves, closedWeekdays: weeklyClosed);

      final studentMonths = attendanceRecords.any((row) => row['role'] == 'student') || approvedStudentLeaves.isNotEmpty
          ? monthlyAttendance : _analyticsAttendanceTrend(students, studentAttendance,
              const ['attendanceHistory', 'monthlyAttendance', 'attendanceByMonth']);
      final teacherMonths = attendanceRecords.any((row) => row['role'] == 'teacher')
          ? windowsMonthlyAttendance(records: attendanceRecords, calendar: calendar,
              role: 'teacher', people: teachers.length, startYear: _selectedYear,
              rolloverMonth: _academicYearRolloverMonth, today: _now(), closedWeekdays: weeklyClosed)
          : _analyticsAttendanceTrend(teachers, teacherAttendance,
              const ['attendanceHistory', 'monthlyAttendance', 'attendanceByMonth']);
      final result = _AdminAnalyticsData(
        totalStudents: students.length,
        totalTeachers: teachers.length,
        totalFees: feesByMonth[_selectedMonth],
        totalExpenses: expensesByMonth[_selectedMonth],
        passStudents: passFailByMonth[_selectedMonth].pass.toInt(),
        failStudents: passFailByMonth[_selectedMonth].fail.toInt(),
        studentAttendance: studentMonths[_selectedMonth],
        teacherAttendance: teacherMonths[_selectedMonth],
        attendanceTrend: studentMonths,
        feesByMonth: feesByMonth,
        expensesByMonth: expensesByMonth,
        passFailByMonth: passFailByMonth,
        admissionsByMonth: admissionsByMonth,
      );

      if (!mounted || generation != _loadGeneration) return;
      _checkAnalyticsProfile();
      setState(() {
        _data = result;
        _loading = false;
      });
    } catch (e) {
      debugPrint('Admin Analytics load unavailable.');
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _loading = false;
        _error = FirebaseFirestore.instance.activeProfileId != _analyticsProfile
            ? 'School changed. Reopen analytics.' : 'Analytics data is unavailable. Retry; existing school records are retained.';
        if (FirebaseFirestore.instance.activeProfileId != _analyticsProfile) _data = null;
      });
    }
  }

  String _money(double value) {
    if (value >= 10000000) return 'â‚¹${(value / 10000000).toStringAsFixed(2)}Cr';
    if (value >= 100000) return 'â‚¹${(value / 100000).toStringAsFixed(2)}L';
    if (value >= 1000) return 'â‚¹${(value / 1000).toStringAsFixed(1)}K';
    return 'â‚¹${value.toStringAsFixed(0)}';
  }

  String _academicYear(int year) {
    final next = ((year + 1) % 100).toString().padLeft(2, '0');
    return '$year-$next';
  }

  String _trend(List<double> values, {bool percentage = false}) {
    if (_selectedMonth == _academicYearRolloverMonth - 1) return 'â€”';
    final first = values[(_selectedMonth + 11) % 12];
    final last = values[_selectedMonth];
    if (first <= 0) return 'â€”';
    final change = ((last - first) / first) * 100;
    final prefix = change >= 0 ? 'â–² +' : 'â–¼ ';
    return '$prefix${change.abs().toStringAsFixed(1)}%';
  }

  Color _trendColor(String value) => WindowsAppearance.foreground(value.startsWith('â–¼')
      ? Colors.redAccent
      : const Color(0xFF00D9A5));

  Widget _metricCard({
    required double width,
    required String title,
    required String value,
    required String subtitle,
    required String trend,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      width: width,
      constraints: const BoxConstraints(minHeight: 100),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: WindowsAppearance.background(const Color(0xFF0D2027)),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withOpacity(.25)),
        boxShadow: [
          BoxShadow(
            color: color.withOpacity(.05),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 43,
            height: 43,
            decoration: BoxDecoration(
              color: color.withOpacity(.13),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Icon(icon, color: WindowsAppearance.foreground(color), size: 22),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style:  TextStyle(fontFamily: 'Segoe UI', 
                    color: WindowsAppearance.foreground(Colors.white70),
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:  TextStyle(fontFamily: 'Segoe UI', 
                    color: WindowsAppearance.foreground(Colors.white),
                    fontSize: 19,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:  TextStyle(fontFamily: 'Segoe UI', 
                          color: WindowsAppearance.foreground(Colors.white30),
                          fontSize: 8.5,
                        ),
                      ),
                    ),
                    if (trend != 'â€”')
                      Text(
                        trend,
                        style: TextStyle(fontFamily: 'Segoe UI', 
                          color: _trendColor(trend),
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _chartCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required String trend,
    required Widget chart,
    Widget? footer,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(13, 12, 13, 10),
      decoration: BoxDecoration(
        color: WindowsAppearance.background(const Color(0xFF0D2027)),
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: color.withOpacity(.20)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: color.withOpacity(.13),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: WindowsAppearance.foreground(color), size: 18),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style:  TextStyle(fontFamily: 'Segoe UI', 
                        color: WindowsAppearance.foreground(Colors.white),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      subtitle,
                      style:  TextStyle(fontFamily: 'Segoe UI', 
                        color: WindowsAppearance.foreground(Colors.white38),
                        fontSize: 9,
                      ),
                    ),
                  ],
                ),
              ),
              if (trend != 'â€”')
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: _trendColor(trend).withOpacity(.10),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: _trendColor(trend).withOpacity(.25),
                    ),
                  ),
                  child: Text(
                    trend,
                    style: TextStyle(fontFamily: 'Segoe UI', 
                      color: _trendColor(trend),
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              const SizedBox(width: 7),
              _analyticsDropdownPill(title),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(height: 190, child: chart),
          if (_chartMonth(title) >= 0 && _data != null)
            Text(_chartMonthSummary(title, _chartMonth(title)), key: ValueKey('monthly-value-$title'),
              style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white70), fontWeight: FontWeight.w700)),
          if (footer != null) ...[
            const SizedBox(height: 2),
            footer,
          ],
        ],
      ),
    );
  }

  String _chartMonthSummary(String title, int month) {
    final data = _data!;
    final label = WindowsUiLanguage.translate(_monthLabels[month]);
    final value = switch (title) {
      'Student Attendance Trend' => '${data.attendanceTrend[month].toStringAsFixed(1)}%',
      'Monthly Fees Collection' => _money(data.feesByMonth[month]),
      'Monthly School Expenses' => _money(data.expensesByMonth[month]),
      'Pass vs Fail Trend' => '${WindowsUiLanguage.translate('Pass Students')}: ${data.passFailByMonth[month].pass.toInt()} / ${WindowsUiLanguage.translate('Fail Students')}: ${data.passFailByMonth[month].fail.toInt()}',
      _ => '${data.admissionsByMonth[month].toInt()}',
    };
    return '$label: $value';
  }

  Future<void> _pickAnalyticsMonth({String? chart}) async {
    if (!_periodReady) return;
    final year = _selectedYear, rollover = _academicYearRolloverMonth;
    final observed = _observedMonth;
    final selected = chart == null ? _selectedMonth : _chartMonth(chart);
    final months = List<int>.generate(12, (i) => (rollover - 1 + i) % 12);
    final picked = await showDialog<int>(context: context, builder: (ctx) {
      WindowsAppearance.watch(ctx);
      final scheme = Theme.of(ctx).colorScheme;
      return AlertDialog(title: Text('Select month â€¢ ${_academicYear(year)}'),
        content: SizedBox(width: 300, child: Column(mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var row = 0; row < 4; row++) ...[
            Row(children: [
              for (var col = 0; col < 3; col++) ...[
                if (col > 0) const SizedBox(width: 6),
                Expanded(child: OutlinedButton(
                  key: ValueKey('analytics-picker-month-${months[row * 3 + col]}'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    backgroundColor: selected == months[row * 3 + col] ? scheme.primaryContainer : null,
                    foregroundColor: selected == months[row * 3 + col] ? scheme.onPrimaryContainer : scheme.onSurface),
                  onPressed: () => Navigator.pop(ctx, months[row * 3 + col]),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(_monthLabels[months[row * 3 + col]]),
                    Text('${months[row * 3 + col] + 1 < rollover ? year + 1 : year}', style: const TextStyle(fontSize: 10)),
                  ]))),
              ],
            ]),
            if (row < 3) const SizedBox(height: 6),
          ],
          if (chart != null) ...[
            const SizedBox(height: 10),
            OutlinedButton(key: const ValueKey('analytics-picker-all-months'),
              onPressed: () => Navigator.pop(ctx, -1), child: const Text('All months')),
          ],
        ])));
    });
    if (!mounted || picked == null || year != _selectedYear || rollover != _academicYearRolloverMonth ||
        observed != _observedMonth || FirebaseFirestore.instance.activeProfileId != _analyticsProfile) return;
    if (chart != null) {
      setState(() => _chartMonths[chart] = picked);
    } else if (picked != _selectedMonth) {
      setState(() { _selectedMonth = picked; _chartMonths.clear(); _data = null; });
      unawaited(_loadAnalytics());
    }
  }

  Widget _analyticsDropdownPill(String chart) => TextButton(
    key: ValueKey('analytics-chart-month-$chart'),
    onPressed: _periodReady ? () => _pickAnalyticsMonth(chart: chart) : null,
    style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      minimumSize: Size.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      backgroundColor: WindowsAppearance.background(const Color(0xFF12313A)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Text(_chartMonth(chart) == -1 ? 'All months' : _periodLabel(_chartMonth(chart)),
        style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white70), fontSize: 10)),
      const Icon(Icons.keyboard_arrow_down_rounded, size: 16),
    ]),
  );
  List<T> _chartValues<T>(String chart, List<T> values) {
    final month = _chartMonth(chart);
    return month == -1 ? List<T>.generate(12, (i) => values[(_academicYearRolloverMonth - 1 + i) % 12]) : [values[month]];
  }
  List<String> _chartLabels(String chart) => _chartValues(chart, _monthLabels);

  Widget _legend(String label, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: WindowsAppearance.background(color), shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white54), fontSize: 9),
        ),
      ],
    );
  }

  Future<void> _openAnalyticsDrawer() async {
    final selection = await _showWindowsAdminDrawer(context, allowAnalytics: false);
    if (!mounted || FirebaseFirestore.instance.activeProfileId != _analyticsProfile) return;
    if (selection == _WindowsAdminDrawerAction.logout) {
      await _windowsConfirmLogout(context);
      return;
    }
    if (selection is! WindowsAdminPage) return;
    if (selection == WindowsAdminPage.dashboard) {
      Navigator.of(context).pop();
      return;
    }
    final module = _windowsAdminModule(selection);
    final lock = _windowsAdminModuleLock(selection);
    if (lock != null) {
      await _openAnalyticsModule(module, sectionKey: lock,
        sectionTitle: _windowsAdminModuleTitle(selection));
    } else {
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (appearanceContext) {
          WindowsAppearance.watch(appearanceContext);
          return module;
        }));
    }
  }

  Future<void> _openAnalyticsSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (appearanceContext) { WindowsAppearance.watch(appearanceContext); return  const AdminSettingsScreen(); },
      ),
    );

    if (!mounted) return;
    await _loadAcademicYearSettingsAndAnalytics();
    setState(() {});
  }

  Future<void> _openAnalyticsModule(
    Widget page, {
    required String sectionKey,
    required String sectionTitle,
  }) async {
    final unlocked = await _requireWindowsSectionPassword(
      context,
      sectionKey,
      sectionTitle,
    );
    if (!unlocked || !mounted) return;

    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (appearanceContext) { WindowsAppearance.watch(appearanceContext); return  page; }),
    );
  }

  @override
  Widget build(BuildContext context) {WindowsAppearance.watch(context);
    if (FirebaseFirestore.instance.activeProfileId != _analyticsProfile) {
      return Scaffold(appBar: AppBar(title: const Text('Admin Panel')),
        body: const Center(child: Text('School changed. Reopen analytics.')));
    }
    final data = _data;

    return Scaffold(
      backgroundColor: WindowsAppearance.background(const Color(0xFF06151B)),
      appBar: AppBar(
        backgroundColor: WindowsAppearance.background(const Color(0xFF071A21)),
        elevation: 0,
        automaticallyImplyLeading: false,
        title: Row(
          children: [
            _windowsAdminMenuButton(_openAnalyticsDrawer),
            const SizedBox(width: 12),
            const Expanded(child: Text(
              'Admin Panel',
              style: TextStyle(fontFamily: 'Segoe UI', fontWeight: FontWeight.w800),
            )),
          ],
        ),
        actions: [
          IconButton(
            tooltip: WindowsUiLanguage.translate('Refresh analytics'),
            onPressed: _loading ? null : _loadAnalytics,
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {WindowsAppearance.watch(context);
          final horizontal = constraints.maxWidth < 700 ? 12.0 : 22.0;
          final content = SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(horizontal, 18, horizontal, 30),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1450),
                child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                  stream: _schoolProfileCacheRef().snapshots(),
                  builder: (context, profileSnapshot) {WindowsAppearance.watch(context);
                    final profile = _mergeSchoolProfile(
                      profileSnapshot.data?.data(),
                    );
                    final schoolName = _schoolName(profile);

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            gradient:  LinearGradient(
                              colors: [
                                WindowsAppearance.resolve(Color(0xFF0A2830)),
                                WindowsAppearance.resolve(Color(0xFF07181F)),
                              ],
                            ),
                            borderRadius: BorderRadius.circular(21),
                            border: Border.all(
                              color: WindowsAppearance.outline(const Color(0xFF00D9A5).withOpacity(.22)),
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 54,
                                height: 54,
                                decoration: BoxDecoration(
                                  color: WindowsAppearance.background(const Color(0xFF00A884).withOpacity(.14)),
                                  borderRadius: BorderRadius.circular(15),
                                ),
                                child: Icon(
                                  Icons.analytics_rounded,
                                  color: WindowsAppearance.foreground(Color(0xFF00D9A5)),
                                  size: 29,
                                ),
                              ),
                              const SizedBox(width: 13),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                     Text(
                                      'School Analytics',
                                      style: TextStyle(fontFamily: 'Segoe UI', 
                                        color: WindowsAppearance.foreground(Colors.white),
                                        fontSize: 24,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      schoolName.toUpperCase(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style:  TextStyle(fontFamily: 'Segoe UI', 
                                        color: WindowsAppearance.foreground(Colors.white54),
                                        fontSize: 10,
                                        letterSpacing: 1.3,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              TextButton(
                                key: const ValueKey('analytics-month'),
                                onPressed: _periodReady ? () => _pickAnalyticsMonth() : null,
                                child: Row(mainAxisSize: MainAxisSize.min, children: [
                                  Text(_periodLabel(_selectedMonth), translate: false,
                                    style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white), fontSize: 11)),
                                  const Icon(Icons.keyboard_arrow_down_rounded, size: 16),
                                ]),
                              ),
                              const SizedBox(width: 8),
                              DropdownButtonHideUnderline(
                                child: DropdownButton<int>(
                                  value: _selectedYear,
                                  dropdownColor: WindowsAppearance.resolve(const Color(0xFF12272F)),
                                  icon: Icon(
                                    Icons.keyboard_arrow_down_rounded,
                                    color: WindowsAppearance.foreground(Color(0xFF00D9A5)),
                                  ),
                                  style:  TextStyle(fontFamily: 'Segoe UI', 
                                    color: WindowsAppearance.foreground(Colors.white),
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  items: _availableYears
                                      .map(
                                        (year) => DropdownMenuItem<int>(
                                          value: year,
                                          child: Text(_academicYear(year)),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: (value) {
                                    if (value == null || value == _selectedYear) {
                                      return;
                                    }
                                    setState(() { _selectedYear = value; _chartMonths.clear(); _data = null; });
                                    _loadAnalytics();
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton(
                                tooltip: WindowsUiLanguage.translate('Admin Settings'),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints.tightFor(
                                  width: 42,
                                  height: 42,
                                ),
                                splashRadius: 21,
                                onPressed: () async {
                                  await _openAnalyticsSettings();
                                },
                                icon: Container(
                                  width: 42,
                                  height: 42,
                                  decoration: BoxDecoration(
                                    color: WindowsAppearance.background(const Color(0xFF00A884).withOpacity(.12)),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: WindowsAppearance.outline(const Color(0xFF00A884).withOpacity(.25)),
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.settings_rounded,
                                    color: WindowsAppearance.foreground(Color(0xFF00D9A5)),
                                    size: 20,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        if (_loading && data == null)
                          Padding(
                            padding: EdgeInsets.symmetric(vertical: 100),
                            child: Center(
                              child: CircularProgressIndicator(
                                color: WindowsAppearance.foreground(Color(0xFF00D9A5)),
                              ),
                            ),
                          )
                        else if (data == null)
                          Center(
                            child: Padding(
                              padding: const EdgeInsets.all(40),
                              child: Text(
                                _error ?? 'Analytics data available nahi hai.',
                                textAlign: TextAlign.center,
                                style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white54)),
                              ),
                            ),
                          )
                        else ...[
                          _buildMetrics(data, constraints.maxWidth),
                          const SizedBox(height: 16),
                          _buildCharts(data, constraints.maxWidth),
                        ],
                        if (_error != null && !_loading)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              _error!,
                              style: TextStyle(fontFamily: 'Segoe UI', 
                                color: WindowsAppearance.foreground(Colors.orangeAccent),
                                fontSize: 10,
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          );

          return content;
        },
      ),
    );
  }

  Widget _buildMetrics(_AdminAnalyticsData data, double maxWidth) {
    return LayoutBuilder(
      builder: (context, constraints) {WindowsAppearance.watch(context);
        final columns = constraints.maxWidth >= 1200
            ? 4
            : (constraints.maxWidth >= 700 ? 2 : 1);
        final gap = 12.0;
        final width = columns == 1
            ? constraints.maxWidth
            : (constraints.maxWidth - gap * (columns - 1)) / columns;

        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            _metricCard(
              width: width,
              title: 'Total Students',
              value: '${data.totalStudents}',
              subtitle: 'Live student records',
              trend: _trend(data.admissionsByMonth),
              icon: Icons.groups_rounded,
              color: WindowsAppearance.foreground(const Color(0xFF00D9D0)),
            ),
            _metricCard(
              width: width,
              title: 'Total Teachers',
              value: '${data.totalTeachers}',
              subtitle: 'Teacher directory',
              trend: 'â€”',
              icon: Icons.person_rounded,
              color: WindowsAppearance.foreground(Colors.purpleAccent),
            ),
            _metricCard(
              width: width,
              title: 'Total Student Fees Collection',
              value: _money(data.totalFees),
              subtitle: _periodLabel(_selectedMonth),
              trend: _trend(data.feesByMonth),
              icon: Icons.account_balance_wallet_rounded,
              color: WindowsAppearance.foreground(Colors.greenAccent),
            ),
            _metricCard(
              width: width,
              title: 'Total School Expenses',
              value: _money(data.totalExpenses),
              subtitle: _periodLabel(_selectedMonth),
              trend: _trend(data.expensesByMonth),
              icon: Icons.monetization_on_rounded,
              color: WindowsAppearance.foreground(Colors.amberAccent),
            ),
            _metricCard(
              width: width,
              title: 'Total Students Pass',
              value: '${data.passStudents}',
              subtitle: _periodLabel(_selectedMonth),
              trend: _trend(data.passFailByMonth.map((e) => e.pass).toList()),
              icon: Icons.school_rounded,
              color: WindowsAppearance.foreground(const Color(0xFF00D9A5)),
            ),
            _metricCard(
              width: width,
              title: 'Total Students Fail',
              value: '${data.failStudents}',
              subtitle: _periodLabel(_selectedMonth),
              trend: _trend(data.passFailByMonth.map((e) => e.fail).toList()),
              icon: Icons.school_outlined,
              color: WindowsAppearance.foreground(Colors.redAccent),
            ),
            _metricCard(
              width: width,
              title: 'Total Student Attendance',
              value: '${data.studentAttendance.toStringAsFixed(1)}%',
              subtitle: _periodLabel(_selectedMonth),
              trend: _trend(data.attendanceTrend),
              icon: Icons.person_pin_circle_rounded,
              color: WindowsAppearance.foreground(const Color(0xFF69C2FF)),
            ),
            _metricCard(
              width: width,
              title: 'Total Teacher Attendance',
              value: '${data.teacherAttendance.toStringAsFixed(1)}%',
              subtitle: _periodLabel(_selectedMonth),
              trend: 'â€”',
              icon: Icons.groups_rounded,
              color: WindowsAppearance.foreground(const Color(0xFF4D86FF)),
            ),
          ],
        );
      },
    );
  }

  Widget _buildCharts(_AdminAnalyticsData data, double maxWidth) {
    return LayoutBuilder(
      builder: (context, constraints) {WindowsAppearance.watch(context);
        final gap = 14.0;
        final columns = constraints.maxWidth >= 1100 ? 2 : 1;
        final width = columns == 1
            ? constraints.maxWidth
            : (constraints.maxWidth - gap) / columns;

        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            SizedBox(
              width: width,
              child: _chartCard(
                title: 'Student Attendance Trend',
                subtitle: 'Monthly student attendance',
                icon: Icons.groups_rounded,
                color: WindowsAppearance.foreground(const Color(0xFF00D9D0)),
                trend: _trend(data.attendanceTrend),
                chart: _AnalyticsLineChart(
                  values: _chartValues('Student Attendance Trend', data.attendanceTrend),
                  labels: _chartLabels('Student Attendance Trend'),
                  color: WindowsAppearance.foreground(const Color(0xFF16D8E4)),
                  percent: true,
                ),
              ),
            ),
            SizedBox(
              width: width,
              child: _chartCard(
                title: 'Monthly Fees Collection',
                subtitle: 'Student fee payments',
                icon: Icons.account_balance_wallet_rounded,
                color: WindowsAppearance.foreground(Colors.greenAccent),
                trend: _trend(data.feesByMonth),
                chart: _AnalyticsBarChart(
                  values: _chartValues('Monthly Fees Collection', data.feesByMonth),
                  labels: _chartLabels('Monthly Fees Collection'),
                  color: WindowsAppearance.foreground(const Color(0xFF24D5BE)),
                  money: true,
                ),
              ),
            ),
            SizedBox(
              width: width,
              child: _chartCard(
                title: 'Monthly School Expenses',
                subtitle: 'Google Drive expense entries',
                icon: Icons.monetization_on_rounded,
                color: WindowsAppearance.foreground(Colors.amberAccent),
                trend: _trend(data.expensesByMonth),
                chart: _AnalyticsBarChart(
                  values: _chartValues('Monthly School Expenses', data.expensesByMonth),
                  labels: _chartLabels('Monthly School Expenses'),
                  color: WindowsAppearance.foreground(Colors.orangeAccent),
                  money: true,
                ),
              ),
            ),
            SizedBox(
              width: width,
              child: _chartCard(
                title: 'Pass vs Fail Trend',
                subtitle: 'Monthly exam results',
                icon: Icons.bar_chart_rounded,
                color: WindowsAppearance.foreground(Colors.orangeAccent),
                trend: _trend(
                  data.passFailByMonth.map((e) => e.pass).toList(),
                ),
                chart: _AnalyticsPassFailChart(
                  values: _chartValues('Pass vs Fail Trend', data.passFailByMonth),
                  labels: _chartLabels('Pass vs Fail Trend'),
                ),
                footer: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _legend('Pass Students', const Color(0xFF53E6A6)),
                    const SizedBox(width: 18),
                    _legend('Fail Students', Colors.redAccent),
                  ],
                ),
              ),
            ),
            SizedBox(
              width: width,
              child: _chartCard(
                title: 'New Admissions',
                subtitle: 'Monthly admission records',
                icon: Icons.person_add_alt_1_rounded,
                color: WindowsAppearance.foreground(const Color(0xFF00B7FF)),
                trend: _trend(data.admissionsByMonth),
                chart: _AnalyticsLineChart(
                  values: _chartValues('New Admissions', data.admissionsByMonth),
                  labels: _chartLabels('New Admissions'),
                  color: WindowsAppearance.foreground(const Color(0xFF28A9F0)),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _AnalyticsLineChart extends StatelessWidget {
  const _AnalyticsLineChart({
    required this.values,
    required this.labels,
    required this.color,
    this.percent = false,
  });

  final List<double> values;
  final List<String> labels;
  final Color color;
  final bool percent;

  @override
  Widget build(BuildContext context) {WindowsAppearance.watch(context);
    return CustomPaint(
      painter: _AnalyticsLinePainter(
        values: values,
        labels: labels,
        color: WindowsAppearance.foreground(color),
        percent: percent,
      ),
      child: const SizedBox.expand(),
    );
  }
}

class _AnalyticsBarChart extends StatelessWidget {
  const _AnalyticsBarChart({
    required this.values,
    required this.labels,
    required this.color,
    this.money = false,
  });

  final List<double> values;
  final List<String> labels;
  final Color color;
  final bool money;

  @override
  Widget build(BuildContext context) {WindowsAppearance.watch(context);
    return CustomPaint(
      painter: _AnalyticsBarPainter(
        values: values,
        labels: labels,
        color: WindowsAppearance.foreground(color),
        money: money,
      ),
      child: const SizedBox.expand(),
    );
  }
}

class _AnalyticsPassFailChart extends StatelessWidget {
  const _AnalyticsPassFailChart({
    required this.values,
    required this.labels,
  });

  final List<_AdminAnalyticsPair> values;
  final List<String> labels;

  @override
  Widget build(BuildContext context) {WindowsAppearance.watch(context);
    return CustomPaint(
      painter: _AnalyticsPassFailPainter(values: values, labels: labels),
      child: const SizedBox.expand(),
    );
  }
}

abstract class _AnalyticsPainterBase extends CustomPainter {
  static const Color gridColor = Color(0x263A7B86);
  static TextStyle get axisStyle => TextStyle(fontFamily: 'Segoe UI', 
    color: WindowsAppearance.foreground(Colors.white54),
    fontSize: 8,
  );

  void drawText(Canvas canvas, String text, Offset offset, {TextStyle? style}) {
    final painter = TextPainter(
      text: TextSpan(text: WindowsUiLanguage.translate(text), style: style ?? axisStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, offset);
  }

  void drawGrid(Canvas canvas, Size size, Rect chart) {
    final paint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = chart.top + chart.height * i / 4;
      canvas.drawLine(Offset(chart.left, y), Offset(chart.right, y), paint);
    }
    for (var i = 0; i < 12; i++) {
      final x = chart.left + chart.width * i / 11;
      canvas.drawLine(Offset(x, chart.top), Offset(x, chart.bottom), paint);
    }
  }

  Rect chartRect(Size size) => Rect.fromLTRB(
        35,
        10,
        size.width - 8,
        size.height - 25,
      );
}

class _AnalyticsLinePainter extends _AnalyticsPainterBase {
  _AnalyticsLinePainter({
    required this.values,
    required this.labels,
    required this.color,
    required this.percent,
  });

  final List<double> values;
  final List<String> labels;
  final Color color;
  final bool percent;

  @override
  void paint(Canvas canvas, Size size) {
    final chart = chartRect(size);
    drawGrid(canvas, size, chart);
    final maxValue = percent
        ? 100.0
        : ((values.fold<double>(0, (a, b) => a > b ? a : b) * 1.18) <= 1
            ? 1.0
            : values.fold<double>(0, (a, b) => a > b ? a : b) * 1.18);
    final safeMax = maxValue <= 0 ? 1.0 : maxValue;

    final path = Path();
    final fill = Path();
    for (var i = 0; i < values.length; i++) {
      final x = values.length <= 1
          ? chart.left
          : chart.left + chart.width * i / (values.length - 1);
      final y = chart.bottom -
          (values[i].clamp(0, safeMax).toDouble() / safeMax) * chart.height;
      if (i == 0) {
        path.moveTo(x, y);
        fill.moveTo(x, chart.bottom);
        fill.lineTo(x, y);
      } else {
        path.lineTo(x, y);
        fill.lineTo(x, y);
      }
      canvas.drawCircle(Offset(x, y), 3.1, Paint()..color = color);
    }
    fill.lineTo(chart.right, chart.bottom);
    fill.close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          colors: [color.withOpacity(.30), color.withOpacity(.01)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ).createShader(chart),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.1
        ..strokeJoin = StrokeJoin.round,
    );

    for (var i = 0; i < labels.length; i++) {
      final x = chart.left + chart.width * i / max(1, labels.length - 1);
      drawText(canvas, labels[i], Offset(x - 8, chart.bottom + 7));
    }
    if (percent) {
      drawText(canvas, '100%', const Offset(2, 7));
      drawText(canvas, '50%', Offset(7, chart.top + chart.height / 2 - 5));
      drawText(canvas, '0%', Offset(13, chart.bottom - 5));
    }
  }

  @override
  bool shouldRepaint(covariant _AnalyticsLinePainter oldDelegate) => true;
}

class _AnalyticsBarPainter extends _AnalyticsPainterBase {
  _AnalyticsBarPainter({
    required this.values,
    required this.labels,
    required this.color,
    required this.money,
  });

  final List<double> values;
  final List<String> labels;
  final Color color;
  final bool money;

  @override
  void paint(Canvas canvas, Size size) {
    final chart = chartRect(size);
    drawGrid(canvas, size, chart);
    final highest = values.fold<double>(0, (a, b) => a > b ? a : b);
    final maxValue = highest <= 0 ? 1.0 : highest * 1.2;
    final slot = chart.width / values.length;
    final barWidth = slot * .56;

    for (var i = 0; i < values.length; i++) {
      final height =
          (values[i].clamp(0, maxValue).toDouble() / maxValue) * chart.height;
      final left = chart.left + slot * i + (slot - barWidth) / 2;
      final rect = Rect.fromLTRB(
        left,
        chart.bottom - height,
        left + barWidth,
        chart.bottom,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(3)),
        Paint()
          ..shader = LinearGradient(
            colors: [color, color.withOpacity(.55)],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ).createShader(rect),
      );
      drawText(canvas, labels[i], Offset(left + barWidth / 2 - 8, chart.bottom + 7));
    }

    final suffix = money ? 'â‚¹' : '';
    drawText(canvas, '$suffix${_compactChartNumber(maxValue)}', const Offset(2, 7));
    drawText(canvas, '$suffix${_compactChartNumber(maxValue / 2)}', Offset(2, chart.top + chart.height / 2 - 5));
    drawText(canvas, '${suffix}0', Offset(13, chart.bottom - 5));
  }

  String _compactChartNumber(double value) {
    if (value >= 100000) return '${(value / 100000).toStringAsFixed(1)}L';
    if (value >= 1000) return '${(value / 1000).toStringAsFixed(1)}K';
    return value.toStringAsFixed(0);
  }

  @override
  bool shouldRepaint(covariant _AnalyticsBarPainter oldDelegate) => true;
}

class _AnalyticsPassFailPainter extends _AnalyticsPainterBase {
  _AnalyticsPassFailPainter({required this.values, required this.labels});

  final List<_AdminAnalyticsPair> values;
  final List<String> labels;

  @override
  void paint(Canvas canvas, Size size) {
    final chart = chartRect(size);
    drawGrid(canvas, size, chart);
    final highest = values.fold<double>(0, (best, item) {
      final value = item.pass > item.fail ? item.pass : item.fail;
      return value > best ? value : best;
    });
    final maxValue = highest <= 0 ? 1.0 : highest * 1.2;
    final slot = chart.width / values.length;
    final barWidth = slot * .23;

    for (var i = 0; i < values.length; i++) {
      final left = chart.left + slot * i + slot * .22;
      final passHeight = (values[i].pass / maxValue) * chart.height;
      final failHeight = (values[i].fail / maxValue) * chart.height;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(left, chart.bottom - passHeight, left + barWidth, chart.bottom),
          const Radius.circular(2),
        ),
        Paint()..color = const Color(0xFF53E6A6),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(left + barWidth + 2, chart.bottom - failHeight, left + barWidth * 2 + 2, chart.bottom),
          const Radius.circular(2),
        ),
        Paint()..color = Colors.redAccent,
      );
      drawText(canvas, labels[i], Offset(left - 2, chart.bottom + 7));
    }

    drawText(canvas, _compactChartNumber(maxValue), const Offset(2, 7));
    drawText(canvas, _compactChartNumber(maxValue / 2), Offset(2, chart.top + chart.height / 2 - 5));
    drawText(canvas, '0', Offset(20, chart.bottom - 5));
  }

  String _compactChartNumber(double value) {
    if (value >= 1000) return '${(value / 1000).toStringAsFixed(1)}K';
    return value.toStringAsFixed(0);
  }

  @override
  bool shouldRepaint(covariant _AnalyticsPassFailPainter oldDelegate) => true;
}

// ============================================================
// SETTINGS SCREEN
// ============================================================
// ============================================================
// SCHOOL SETTINGS
// Text + Logo + Seal + Principal Signature are stored in Google Drive.
// Firestore keeps only a fast cache of the Drive-backed profile.
// ============================================================

class SchoolSettingsScreen extends StatefulWidget {
  const SchoolSettingsScreen({super.key});

  @override
  State<SchoolSettingsScreen> createState() => _SchoolSettingsScreenState();
}

class _SchoolSettingsScreenState extends State<SchoolSettingsScreen> {
  final TextEditingController _schoolNameController = TextEditingController();
  final TextEditingController _principalNameController = TextEditingController();
  final TextEditingController _schoolContactController = TextEditingController();
  final TextEditingController _schoolLatitudeController = TextEditingController();
  final TextEditingController _schoolLongitudeController = TextEditingController();
  final TextEditingController _attendanceRadiusController = TextEditingController(text: '200');
  String _selectedWindowsLanguage = _windowsLanguage();
  List<String>? _appliedSchoolFields;

  List<String> _schoolFields() => [
    _schoolNameController.text.trim(), _principalNameController.text.trim(),
    _schoolContactController.text.trim(), _schoolLatitudeController.text.trim(),
    _schoolLongitudeController.text.trim(), _attendanceRadiusController.text.trim(),
  ];

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _profileImages;
  late final String _profileOrigin;
  bool _loading = false;
  bool _saving = false;
  String? _error;

  String _logoUrl = '';
  String _sealUrl = '';
  String _signatureUrl = '';

  Uint8List? _logoBytes;
  Uint8List? _sealBytes;
  Uint8List? _signatureBytes;

  String _logoFileName = 'school_logo.png';
  String _sealFileName = 'school_seal.png';
  String _signatureFileName = 'principal_signature.png';

  String _logoMimeType = 'image/png';
  String _sealMimeType = 'image/png';
  String _signatureMimeType = 'image/png';

  @override
  void initState() {
    super.initState();
    _profileOrigin = FirebaseFirestore.instance.activeProfileId;
    _profileImages = _schoolProfileCacheRef().snapshots().listen((snapshot) {
      if (!mounted || FirebaseFirestore.instance.activeProfileId != _profileOrigin) return;
      final raw = snapshot.data();
      if (raw == null) return;
      final profile = _mergeSchoolProfile(raw);
      _schoolProfileMemoryCache = Map<String, dynamic>.from(profile);
      setState(() {
        _logoUrl = profile['logoUrl']?.toString() ?? '';
        _sealUrl = profile['sealUrl']?.toString() ?? '';
        _signatureUrl = profile['principalSignatureUrl']?.toString() ?? '';
      });
    }, onError: (Object error) {
      if (mounted && FirebaseFirestore.instance.activeProfileId == _profileOrigin) {
        setState(() => _error = 'School images could not refresh. Retry.');
      }
    });

    // Paint immediately from memory/defaults; refresh cache/Drive in background.
    _applyProfile(
      _schoolProfileMemoryCache ?? _defaultSchoolProfile(),
    );
    _load();
  }

  @override
  void dispose() {
    _profileImages?.cancel();
    _schoolNameController.dispose();
    _principalNameController.dispose();
    _schoolContactController.dispose();
    _schoolLatitudeController.dispose();
    _schoolLongitudeController.dispose();
    _attendanceRadiusController.dispose();
    super.dispose();
  }

  String _mimeFromName(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) {
      return 'image/jpeg';
    }
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    return 'image/png';
  }

  void _applyProfile(Map<String, dynamic> profile) {
    _schoolNameController.text = _schoolName(profile);
    _principalNameController.text = _principalName(profile);
    _schoolContactController.text =
        profile['schoolContactNo']?.toString().trim() ?? '';
    _logoUrl = profile['logoUrl']?.toString().trim() ?? '';
    _sealUrl = profile['sealUrl']?.toString().trim() ?? '';
    _signatureUrl =
        profile['principalSignatureUrl']?.toString().trim() ?? '';
    _schoolLatitudeController.text = profile['latitude']?.toString() ?? '';
    _schoolLongitudeController.text = profile['longitude']?.toString() ?? '';
    _attendanceRadiusController.text =
        (profile['attendanceRadiusMeters'] ?? schoolAttendanceRadiusMeters).toString();
    _appliedSchoolFields = _schoolFields();
  }

  Future<void> _selectSchoolMapPin() async {
    final latitude = double.tryParse(_schoolLatitudeController.text);
    final longitude = double.tryParse(_schoolLongitudeController.text);
    final current = latitude == null || longitude == null ? null : SchoolMapPin(latitude, longitude);
    final pin = await selectWindowsSchoolMapPin(context,
        schoolName: _schoolNameController.text, current: current,
        radiusMeters: parseSchoolAttendanceRadius(_attendanceRadiusController.text) ?? schoolAttendanceRadiusMeters);
    if (pin == null || !mounted) return;
    setState(() {
      _schoolLatitudeController.text = pin.latitude.toStringAsFixed(7);
      _schoolLongitudeController.text = pin.longitude.toStringAsFixed(7);
    });
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('School exact location selected. Save School Settings to apply your chosen attendance range.')));
  }

  Future<void> _load() async {
    // Never block the screen with a full-page loader.
    try {
      final cached = await _loadSchoolProfileCache();
      if (mounted && FirebaseFirestore.instance.activeProfileId == _profileOrigin) {
        setState(() {
          _applyProfile(cached);
          _loading = false;
          _error = null;
        });
      }
    } catch (e) {
      debugPrint('School profile cache load warning: $e');
    }


  }

  Future<void> _pickAsset(String type) async {
    final image = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 85,
      maxWidth: 1600,
    );
    if (image == null) return;

    final bytes = await image.readAsBytes();
    if (!mounted) return;

    final mime = _mimeFromName(image.name);

    setState(() {
      if (type == 'logo') {
        _logoBytes = bytes;
        _logoFileName = image.name;
        _logoMimeType = mime;
      } else if (type == 'seal') {
        _sealBytes = bytes;
        _sealFileName = image.name;
        _sealMimeType = mime;
      } else {
        _signatureBytes = bytes;
        _signatureFileName = image.name;
        _signatureMimeType = mime;
      }
    });
  }

  String _dataUri(Uint8List bytes, String mime) {
    return 'data:$mime;base64,${base64Encode(bytes)}';
  }

  Future<void> _save() async {
    if (_saving) return;
    if (FirebaseFirestore.instance.activeProfileId != _profileOrigin) return;
    // Language is already persisted by WindowsUiLanguage on this device.
    // An unchanged form must not create school/location writes or sync work.
    final fields = _schoolFields();
    if (_appliedSchoolFields != null &&
        List.generate(fields.length, (i) => fields[i] == _appliedSchoolFields![i]).every((same) => same) &&
        _logoBytes == null && _sealBytes == null && _signatureBytes == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('App preferences saved on this device. No school changes to sync.')));
      return;
    }

    final schoolName = _schoolNameController.text.trim();
    final principalName = _principalNameController.text.trim();
    final schoolContactNo = _schoolContactController.text.trim();
    final schoolLatitude = double.tryParse(_schoolLatitudeController.text.trim());
    final schoolLongitude = double.tryParse(_schoolLongitudeController.text.trim());
    final attendanceRadius = parseSchoolAttendanceRadius(_attendanceRadiusController.text.trim());
    if (attendanceRadius == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        backgroundColor: WindowsAppearance.background(Colors.orangeAccent),
        content: Text('Attendance range 25 se 200 metre ke beech select karein.')));
      return;
    }

    if (schoolLatitude == null || schoolLongitude == null ||
        !schoolLatitude.isFinite || !schoolLongitude.isFinite ||
        schoolLatitude < -90 || schoolLatitude > 90 ||
        schoolLongitude < -180 || schoolLongitude > 180) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.orangeAccent),
          content: Text('Valid School Latitude aur Longitude required hai.'),
        ),
      );
      return;
    }

    if (schoolName.isEmpty || principalName.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.orangeAccent),
          content: Text('School Name aur Principal Name required hai.'),
        ),
      );
      return;
    }

    if (!mounted) return;

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final payload = <String, dynamic>{
        'action': 'save_school_profile',
        'schoolName': schoolName,
        'principalName': principalName,
        'schoolContactNo': schoolContactNo,
        'latitude': schoolLatitude,
        'longitude': schoolLongitude,
        'attendanceRadiusMeters': attendanceRadius,
        'updatedBy': FirebaseAuth.instance.currentUser?.email ?? 'Admin',
      };

      if (_logoBytes != null) {
        payload.addAll({
          'logoBase64': _dataUri(_logoBytes!, _logoMimeType),
          'logoMimeType': _logoMimeType,
          'logoFileName': _logoFileName,
        });
      }

      if (_sealBytes != null) {
        payload.addAll({
          'sealBase64': _dataUri(_sealBytes!, _sealMimeType),
          'sealMimeType': _sealMimeType,
          'sealFileName': _sealFileName,
        });
      }

      if (_signatureBytes != null) {
        payload.addAll({
          'principalSignatureBase64':
              _dataUri(_signatureBytes!, _signatureMimeType),
          'principalSignatureMimeType': _signatureMimeType,
          'principalSignatureFileName': _signatureFileName,
        });
      }

      final profile = await WindowsSchoolProfileStore.saveLocal(payload);
      _schoolProfileMemoryCache = Map<String, dynamic>.from(profile);
      WindowsSyncEngine.instance.scheduleSoon();

      if (!mounted) return;
      setState(() {
        _applyProfile(profile);
        _logoBytes = null;
        _sealBytes = null;
        _signatureBytes = null;
        _saving = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Color(0xFF00A884)),
          content: Text(
            'School settings saved on this PC. Cloud sync pending.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.redAccent),
          content: Text('School Settings save error: $e'),
        ),
      );
    }
  }

  Widget _assetCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required Uint8List? selectedBytes,
    required String currentUrl,
    required VoidCallback onPick,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: WindowsAppearance.background(const Color(0xFF111B21)),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: WindowsAppearance.outline(Colors.white10)),
      ),
      child: Row(
        children: [
          Container(
            width: 74,
            height: 74,
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: WindowsAppearance.background(Colors.white),
              borderRadius: BorderRadius.circular(14),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: selectedBytes != null
                  ? Image.memory(selectedBytes, fit: BoxFit.contain)
                  : currentUrl.isNotEmpty
                      ? _windowsSchoolProfileImage(
                          currentUrl,
                          fallback: Icon(
                            icon,
                            color: WindowsAppearance.foreground(const Color(0xFF00A884)),
                            size: 34,
                          ),
                        )
                      : Icon(
                          icon,
                          color: WindowsAppearance.foreground(const Color(0xFF00A884)),
                          size: 34,
                        ),
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style:  TextStyle(fontFamily: 'Segoe UI', 
                    color: WindowsAppearance.foreground(Colors.white),
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style:  TextStyle(fontFamily: 'Segoe UI', 
                    color: WindowsAppearance.foreground(Colors.white38),
                    fontSize: 10,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 9),
                OutlinedButton.icon(
                  onPressed: _saving ? null : onPick,
                  icon: const Icon(Icons.upload_rounded, size: 17),
                  label: Text(
                    selectedBytes != null || currentUrl.isNotEmpty
                        ? 'Change'
                        : 'Upload',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  InputDecoration _field(String label, IconData icon) {
    return InputDecoration(
      labelText: label,
      labelStyle:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white54)),
      prefixIcon: Icon(icon, color: WindowsAppearance.foreground(const Color(0xFF00A884))),
      filled: true,
      fillColor: WindowsAppearance.background(const Color(0xFF0F191F)),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: BorderSide(color: WindowsAppearance.outline(Colors.white).withOpacity(.07)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: BorderSide(color: WindowsAppearance.outline(Color(0xFF00A884))),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {WindowsAppearance.watch(context);
    return Scaffold(
      backgroundColor: WindowsAppearance.background(const Color(0xFF0B141A)),
      appBar: AppBar(
        backgroundColor: WindowsAppearance.background(const Color(0xFF172229)),
        elevation: 0,
        title: const Text(
          'School Settings',
          style: TextStyle(fontFamily: 'Segoe UI', fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            tooltip: WindowsUiLanguage.translate('Refresh from Google Drive'),
            onPressed: _loading || _saving ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loading
          ? Center(
              child: CircularProgressIndicator(color: WindowsAppearance.foreground(Color(0xFF00A884))),
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 30),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 900),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          gradient:  LinearGradient(
                            colors: [WindowsAppearance.resolve(Color(0xFF123D38)), WindowsAppearance.resolve(Color(0xFF172229))],
                          ),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: WindowsAppearance.outline(const Color(0xFF00A884).withOpacity(.20)),
                          ),
                        ),
                        child:  Row(
                          children: [
                            Icon(
                              Icons.school_rounded,
                              color: WindowsAppearance.foreground(Color(0xFF00D9A5)),
                              size: 30,
                            ),
                            SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Reusable School Identity',
                                    style: TextStyle(fontFamily: 'Segoe UI', 
                                      color: WindowsAppearance.foreground(Colors.white),
                                      fontSize: 18,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
 
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _schoolNameController,
                        style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
                        decoration: _field(
                          'School Name',
                          Icons.account_balance_rounded,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _principalNameController,
                        style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
                        decoration: _field(
                          'School Principal Name',
                          Icons.person_rounded,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _schoolContactController,
                        keyboardType: TextInputType.phone,
                        style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
                        decoration: _field(
                          'School Contact No.',
                          Icons.phone_rounded,
                        ),
                      ),
                      const SizedBox(height: 16),
                      LayoutBuilder(
                        builder: (context, constraints) {WindowsAppearance.watch(context);
                          final cards = <Widget>[
                            _assetCard(
                              title: 'School Logo',
                              subtitle: 'ID Card / school branding ke liye.',
                              icon: Icons.image_rounded,
                              selectedBytes: _logoBytes,
                              currentUrl: _logoUrl,
                              onPick: () => _pickAsset('logo'),
                            ),
                            _assetCard(
                              title: 'School Seal',
                              subtitle: 'Official seal/stamp image.',
                              icon: Icons.approval_rounded,
                              selectedBytes: _sealBytes,
                              currentUrl: _sealUrl,
                              onPick: () => _pickAsset('seal'),
                            ),
                            _assetCard(
                              title: 'Principal Signature',
                              subtitle: 'ID cards / reports me principal signature.',
                              icon: Icons.draw_rounded,
                              selectedBytes: _signatureBytes,
                              currentUrl: _signatureUrl,
                              onPick: () => _pickAsset('signature'),
                            ),
                          ];

                          if (constraints.maxWidth < 700) {
                            return Column(
                              children: [
                                for (var i = 0; i < cards.length; i++) ...[
                                  cards[i],
                                  if (i != cards.length - 1)
                                    const SizedBox(height: 10),
                                ],
                              ],
                            );
                          }

                          return Column(
                            children: [
                              Row(
                                children: [
                                  Expanded(child: cards[0]),
                                  const SizedBox(width: 10),
                                  Expanded(child: cards[1]),
                                ],
                              ),
                              const SizedBox(height: 10),
                              cards[2],
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 16),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: WindowsAppearance.background(const Color(0xFF111B21)),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: WindowsAppearance.outline(const Color(0xFF69C2FF).withOpacity(.20))),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                             Row(
                              children: [
                                Icon(Icons.location_on_rounded, color: WindowsAppearance.foreground(Color(0xFF69C2FF))),
                                SizedBox(width: 9),
                                Text('School Location & Attendance Geofence', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white), fontWeight: FontWeight.w900)),
                              ],
                            ),
                            const SizedBox(height: 6),
                             Text(
                              'Student/Teacher QR attendance tabhi accept hogi jab device configured school location ke radius ke andar ho.',
                              style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white54), fontSize: 10.5, height: 1.4),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _schoolLatitudeController,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                                    style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
                                    decoration: _field('Latitude', Icons.my_location_rounded),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: TextField(
                                    controller: _schoolLongitudeController,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                                    style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
                                    decoration: _field('Longitude', Icons.explore_rounded),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                SizedBox(
                                  width: 180,
                                  child: TextField(
                                    controller: _attendanceRadiusController,
                                    enabled: !_saving,
                                    keyboardType: TextInputType.number,
                                    style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
                                    decoration: _field('Range (25â€“200 m)', Icons.radar_rounded),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                OutlinedButton.icon(
                                  key: const ValueKey('select-school-map-pin'),
                                  onPressed: _saving ? null : _selectSchoolMapPin,
                                  icon: const Icon(Icons.map_rounded),
                                  label: const Text('Pinpoint school location on map'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                             Text(
                              'Map par school ki exact location select karein. Selection area 1 km hai; attendance range 25â€“200 metre pehle jaisi rahegi. Save School Settings karne par location apply hogi.',
                              style: TextStyle(fontFamily: 'Segoe UI', 
                                color: WindowsAppearance.foreground(Colors.white38),
                                fontSize: 10,
                                height: 1.35,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: WindowsAppearance.background(const Color(0xFF111B21)),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: WindowsAppearance.outline(Colors.white10)),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.language_rounded, color: WindowsAppearance.foreground(Color(0xFF00D9A5))),
                            const SizedBox(width: 10),
                             Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Windows App Language', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white), fontWeight: FontWeight.w900)),
                                  SizedBox(height: 3),
                                  Text('English â€¢ Hindi â€¢ Bengali â€¢ Assamese', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white38), fontSize: 10)),
                                ],
                              ),
                            ),
                            DropdownButton<String>(
                              key: const ValueKey('windows-ui-language'),
                              value: _selectedWindowsLanguage,
                              dropdownColor: WindowsAppearance.resolve(const Color(0xFF172229)),
                              items: const [
                                DropdownMenuItem(value: 'en', child: Text('English')),
                                DropdownMenuItem(value: 'hi', child: Text('à¤¹à¤¿à¤¨à¥à¤¦à¥€')),
                                DropdownMenuItem(value: 'bn', child: Text('à¦¬à¦¾à¦‚à¦²à¦¾')),
                                DropdownMenuItem(value: 'as', child: Text('à¦…à¦¸à¦®à§€à¦¯à¦¼à¦¾')),
                              ],
                              onChanged: (value) async {
                                if (value == null) return;
                                _setWindowsLanguage(value);
                                if (mounted) {
                                  setState(() => _selectedWindowsLanguage = value);
                                }

                              },
                            ),
                          ],
                        ),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _error!,
                          style: TextStyle(fontFamily: 'Segoe UI', 
                            color: WindowsAppearance.foreground(Colors.redAccent),
                            fontSize: 11,
                          ),
                        ),
                      ],
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        height: 50,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: WindowsAppearance.primary,
                            foregroundColor: WindowsAppearance.onPrimary,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                            ),
                          ),
                          key: const ValueKey('save-school-settings'),
                          onPressed: _saving ? null : _save,
                          icon: _saving
                              ?  SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: WindowsAppearance.foreground(Colors.white),
                                  ),
                                )
                              : const Icon(Icons.cloud_upload_rounded),
                          label: Text(
                            _saving
                                ? 'Saving to Google Drive...'
                                : 'SAVE SCHOOL SETTINGS',
                            style: const TextStyle(fontFamily: 'Segoe UI', 
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}


class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {WindowsAppearance.watch(context);
    return Scaffold(
      backgroundColor: WindowsAppearance.background(const Color(0xFF0B141A)),
      appBar: AppBar(
        elevation: 0,
        backgroundColor: WindowsAppearance.background(const Color(0xFF172229)),
        titleSpacing: 6,
        title:  Text(
          'Settings',
          style: TextStyle(fontFamily: 'Segoe UI', 
            color: WindowsAppearance.foreground(Colors.white),
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      body: WindowsSettingsBody(children: [
        const WindowsAppUpdateCard(),
        const SizedBox(height: 12),
        const WindowsSyncStatusCard(),
        FutureBuilder<Map<String,dynamic>>(
          future:CentralSchoolCloud.saved(),
          builder:(context,snapshot) {
            final school=snapshot.data;
            if(school?['managed']!=true ||
                school?['schoolId']!=WindowsTestSchoolLocalDemoSeed.schoolId) {
              return const SizedBox.shrink();
            }
            return Padding(
              padding:const EdgeInsets.only(top:18),
              child:OutlinedButton.icon(
                key:const ValueKey('test-100k-local-student-import'),
                onPressed:()=>Navigator.of(context).pushNamed('/admin/student-import'),
                icon:const Icon(Icons.groups_rounded),
                label:const Text('TEST Sync V2: Add 1,00,000 demo students'),
              ),
            );
          },
        ),
      ]),
    );
  }
}

/// Full protected settings opened from the School Analytics gear.
/// App Update intentionally lives only in the dashboard Settings screen.
class AdminSettingsScreen extends StatefulWidget {
  const AdminSettingsScreen({super.key});

  @override
  State<AdminSettingsScreen> createState() => _AdminSettingsScreenState();
}

class _AdminSettingsScreenState extends State<AdminSettingsScreen> {
  final TextEditingController _gmailController = TextEditingController();
  final TextEditingController _scriptUrlController = TextEditingController();
  final TextEditingController _uidStartController =
      TextEditingController(text: 'TEST-000001');

  String? _linkedGmail;
  String? _linkedScriptUrl;
  bool _isLoading = false;
  int _academicYearRolloverMonth = 1;
  bool _academicYearSettingsLoading = true;

  bool _uidSettingsLoading = true;
  bool _uidMasterEnabled = false;
  bool _uidFeesEnabled = false;
  bool _uidIdCardEnabled = false;
  bool _uidEverActivated = false;
  String _uidPrefix = 'TEST-';
  int _uidPadding = 6;
  int _uidNextNumber = 1;
  String _uidLastIssued = '';

  @override
  void initState() {
    super.initState();
    _fetchLinkedAccount();
    _loadAcademicYearSettings();
  }

  @override
  void dispose() {
    _gmailController.dispose();
    _scriptUrlController.dispose();
    _uidStartController.dispose();
    super.dispose();
  }

  bool get _isDriveLinked {
    return (_linkedGmail?.trim().isNotEmpty ?? false) &&
        (_linkedScriptUrl?.trim().isNotEmpty ?? false);
  }

  Future<void> _loadAcademicYearSettings() async {
    final month = await WindowsAcademicYearSettings.load();
    if (!mounted) return;
    setState(() {
      _academicYearRolloverMonth = month;
      _academicYearSettingsLoading = false;
    });
  }

  Future<void> _saveAcademicYearRolloverMonth(int month) async {
    if (_academicYearSettingsLoading) return;

    try {
      await WindowsAcademicYearSettings.save(month);
      if (!mounted) return;
      setState(() => _academicYearRolloverMonth = month);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(const Color(0xFF00A884)),
          content: Text(
            'Academic year ab ${month == 1 ? 'January' : 'April'} se change hoga.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.redAccent),
          content: Text('Academic year setting save error: $e'),
        ),
      );
    }
  }

  Future<void> _fetchLinkedAccount() async {
    try {
      final data = await WindowsExternalConnections.load();

      if (!mounted) return;

      setState(() {
        _linkedGmail = data['googleEmail']?.toString();
        _linkedScriptUrl = data['googleScriptUrl']?.toString();
        _gmailController.text = _linkedGmail ?? '';
        _scriptUrlController.text = _linkedScriptUrl ?? '';
      });
    } catch (e) {
      debugPrint('Settings load error: $e');
    }
  }

  Future<void> _linkGmail() async {
    final email = _gmailController.text.trim();
    final scriptUrl = _scriptUrlController.text.trim();

    if (email.isEmpty || !email.toLowerCase().endsWith('@gmail.com')) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.redAccent),
          content: Text('Kripya valid Gmail ID daalein.'),
        ),
      );
      return;
    }

    if (scriptUrl.isEmpty ||
        !scriptUrl.startsWith('https://script.google.com/')) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.redAccent),
          content: Text('Kripya valid Google Apps Script Web App URL daalein.'),
        ),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      await WindowsSyncEngine.instance.changeGoogleConnection(
        email: email,
        scriptUrl: scriptUrl,
      );
      await WindowsAppRestart.restart(reason: 'Google Drive connection changed');

      if (!mounted) return;

      setState(() {
        _linkedGmail = email;
        _linkedScriptUrl = scriptUrl;
        _isLoading = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Color(0xFF00A884)),
          content: Text('Google Drive configuration save ho gayi!'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.redAccent),
          content: Text('Error: $e'),
        ),
      );
    }
  }

  Future<void> _unlinkGmail() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) { WindowsAppearance.watch(ctx); return  AlertDialog(
        backgroundColor: WindowsAppearance.background(const Color(0xFF172229)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title:  Row(
          children: [
            Icon(Icons.link_off_rounded, color: WindowsAppearance.foreground(Colors.orangeAccent)),
            SizedBox(width: 10),
            Text(
              'Change Drive Account?',
              style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white), fontSize: 17),
            ),
          ],
        ),
        content:  Text(
          'Current Google Drive / Apps Script configuration remove ho jayegi. Student records delete nahi honge.',
          style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white70), height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child:  Text('Cancel', style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.grey))),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: WindowsAppearance.primary,
              foregroundColor: WindowsAppearance.onPrimary,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Continue'),
          ),
        ],
      ); },
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isLoading = true);

    try {
      await WindowsSyncEngine.instance.disconnectGoogle();

      if (!mounted) return;

      setState(() {
        _linkedGmail = null;
        _linkedScriptUrl = null;
        _gmailController.clear();
        _scriptUrlController.clear();
        _isLoading = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.orangeAccent),
          content: Text('Google Drive configuration remove ho gayi.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.redAccent),
          content: Text('Error: $e'),
        ),
      );
    }
  }

  Future<void> _fetchUidTestSettings() async {
    try {
      final data = await _loadTestStudentUidConfig();
      if (!mounted) return;

      final prefix = data['prefix']?.toString() ?? 'TEST-';
      final padding = (data['padding'] as num?)?.toInt() ?? 6;
      final nextNumber = (data['nextNumber'] as num?)?.toInt() ?? 1;
      final everActivated = data['everActivated'] == true;

      setState(() {
        _uidMasterEnabled = data['masterEnabled'] == true;
        _uidFeesEnabled = data['feesEnabled'] == true;
        _uidIdCardEnabled = data['idCardEnabled'] == true;
        _uidEverActivated = everActivated;
        _uidPrefix = prefix;
        _uidPadding = padding;
        _uidNextNumber = nextNumber;
        _uidLastIssued = data['lastIssuedUid']?.toString() ?? '';
        _uidSettingsLoading = false;

        if (everActivated) {
          _uidStartController.text =
              _formatTestStudentUid(prefix, padding, nextNumber);
        } else {
          _uidStartController.text =
              data['startPattern']?.toString() ?? 'TEST-000001';
        }
      });
    } catch (e) {
      debugPrint('Test UID settings load error: $e');
      if (!mounted) return;
      setState(() => _uidSettingsLoading = false);
    }
  }

  int _classSortNumber(String value) {
    return int.tryParse(value.replaceAll(RegExp(r'[^0-9]'), '')) ?? 999999;
  }

  int _rollSortNumber(String value) {
    return int.tryParse(value.trim()) ?? 999999;
  }

  Future<String?> _showUidActivationPasswordDialog() async {
    final passwordController = TextEditingController();
    int secondsLeft = 20;
    bool countdownStarted = false;

    final result = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {WindowsAppearance.watch(dialogContext);
        return StatefulBuilder(
          builder: (context, setDialogState) {WindowsAppearance.watch(context);
            if (!countdownStarted) {
              countdownStarted = true;

              Future<void>(() async {
                while (secondsLeft > 0) {
                  await Future<void>.delayed(const Duration(seconds: 1));
                  if (!dialogContext.mounted) return;
                  setDialogState(() => secondsLeft--);
                }
              });
            }

            return AlertDialog(
              backgroundColor: WindowsAppearance.background(const Color(0xFF172229)),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              title:  Row(
                children: [
                  Icon(Icons.badge_rounded, color: WindowsAppearance.foreground(Color(0xFF00D9A5))),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Activate TEST Student UID?',
                      style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white), fontSize: 17),
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 470,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                     Text(
                      'Kya school ke sabhi existing students Student Directory me add ho chuke hain?\n\n'
                      'TEST UID activate hone par existing students ko Class 1 â†’ Class 12 aur Roll No order me permanent TEST UID assign hoga. '
                      'Delete hone ke baad purana UID dobara issue nahi hoga. Final production UID baad me alag se activate kiya jayega.',
                      style: TextStyle(fontFamily: 'Segoe UI', 
                        color: WindowsAppearance.foreground(Colors.white70),
                        fontSize: 12,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: WindowsAppearance.background(Colors.orangeAccent.withOpacity(0.08)),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: WindowsAppearance.outline(Colors.orangeAccent.withOpacity(0.25)),
                        ),
                      ),
                      child: Text(
                        secondsLeft > 0
                            ? 'Student Directory verify karein... Password option $secondsLeft sec baad unlock hoga.'
                            : 'Verification time complete. Ab App Lock Password enter karein.',
                        style: TextStyle(fontFamily: 'Segoe UI', 
                          color: secondsLeft > 0
                              ? Colors.orangeAccent
                              : const Color(0xFF00D9A5),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: passwordController,
                      enabled: secondsLeft == 0,
                      obscureText: true,
                      style:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white)),
                      onChanged: (_) => setDialogState(() {}),
                      decoration: InputDecoration(
                        labelText: 'App Lock Password',
                        labelStyle:  TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white54)),
                        prefixIcon: Icon(
                          Icons.lock_outline_rounded,
                          color: WindowsAppearance.foreground(Color(0xFF00A884)),
                        ),
                        filled: true,
                        fillColor: WindowsAppearance.background(const Color(0xFF0F191F)),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child:  Text(
                    'Cancel',
                    style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.grey)),
                  ),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: WindowsAppearance.primary,
                    foregroundColor: WindowsAppearance.onPrimary,
                  ),
                  onPressed: secondsLeft == 0 &&
                          passwordController.text.trim().isNotEmpty
                      ? () => Navigator.pop(
                            dialogContext,
                            passwordController.text,
                          )
                      : null,
                  icon: const Icon(Icons.verified_user_rounded, size: 18),
                  label: const Text('Verify & Activate'),
                ),
              ],
            );
          },
        );
      },
    );

    passwordController.dispose();
    return result;
  }

  Future<void> _verifyCurrentAdminPassword(String password) async {
    final user = FirebaseAuth.instance.currentUser;
    final email = user?.email?.trim() ?? '';

    if (user == null || email.isEmpty) {
      throw Exception('Admin login session nahi mila.');
    }

    final credential = EmailAuthProvider.credential(
      email: email,
      password: password,
    );

    await user.reauthenticateWithCredential(credential);
  }

  Future<void> _activateUidTestMode() async {
    if (_uidSettingsLoading) return;

    Map<String, dynamic>? parsedPattern;

    if (!_uidEverActivated) {
      try {
        parsedPattern = _parseTestUidPattern(_uidStartController.text);
      } on FormatException catch (e) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: WindowsAppearance.background(Colors.redAccent),
            content: Text(e.message.toString()),
          ),
        );
        return;
      }
    }

    final password = await _showUidActivationPasswordDialog();
    if (password == null || password.isEmpty || !mounted) return;

    setState(() => _uidSettingsLoading = true);

    try {
      await _verifyCurrentAdminPassword(password);

      final freshConfig = await _loadTestStudentUidConfig();
      final everActivated = freshConfig['everActivated'] == true;

      final prefix = everActivated
          ? (freshConfig['prefix']?.toString() ?? _uidPrefix)
          : parsedPattern!['prefix'].toString();
      final padding = everActivated
          ? ((freshConfig['padding'] as num?)?.toInt() ?? _uidPadding)
          : parsedPattern!['padding'] as int;
      var nextNumber = everActivated
          ? ((freshConfig['nextNumber'] as num?)?.toInt() ?? _uidNextNumber)
          : parsedPattern!['startNumber'] as int;

      final students = await FirebaseFirestore.instance
          .collection('students_directory')
          .get();

      final docs = [...students.docs];
      docs.sort((a, b) {
        final ad = a.data();
        final bd = b.data();

        final classCompare = _classSortNumber(
          ad['class']?.toString() ?? '',
        ).compareTo(
          _classSortNumber(bd['class']?.toString() ?? ''),
        );
        if (classCompare != 0) return classCompare;

        final rollCompare = _rollSortNumber(
          ad['rollNo']?.toString() ?? '',
        ).compareTo(
          _rollSortNumber(bd['rollNo']?.toString() ?? ''),
        );
        if (rollCompare != 0) return rollCompare;

        return (ad['name']?.toString() ?? '')
            .toLowerCase()
            .compareTo((bd['name']?.toString() ?? '').toLowerCase());
      });

      final missing = docs.where((doc) {
        return (doc.data()[_testStudentUidField]?.toString().trim() ?? '')
            .isEmpty;
      }).toList();

      final assignments = <MapEntry<
          DocumentReference<Map<String, dynamic>>, String>>[];
      var reservedNextNumber = nextNumber;
      String lastIssued = freshConfig['lastIssuedUid']?.toString() ?? '';

      for (final doc in missing) {
        final uid =
            _formatTestStudentUid(prefix, padding, reservedNextNumber);
        assignments.add(MapEntry(doc.reference, uid));
        lastIssued = uid;
        reservedNextNumber++;
      }

      // Counter pehle reserve hota hai. Agar network/batch beech me fail bhi ho,
      // reserved UID dobara reuse nahi hoga; sirf gap aa sakta hai.
      await _testStudentUidConfigRef().set(
        {
          'testMode': true,
          'masterEnabled': false,
          'everActivated': true,
          'prefix': prefix,
          'padding': padding,
          'startPattern': everActivated
              ? freshConfig['startPattern']?.toString()
              : _uidStartController.text.trim(),
          'nextNumber': reservedNextNumber,
          'lastIssuedUid': lastIssued,
          'updatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );

      for (var start = 0; start < assignments.length; start += 400) {
        final batch = FirebaseFirestore.instance.batch();
        final end = (start + 400 < assignments.length)
            ? start + 400
            : assignments.length;

        for (var i = start; i < end; i++) {
          final assignment = assignments[i];
          batch.update(assignment.key, {
            _testStudentUidField: assignment.value,
            'studentUidTestAssignedAt': FieldValue.serverTimestamp(),
          });
        }

        await batch.commit();
      }

      await _testStudentUidConfigRef().set(
        {
          'masterEnabled': true,
          'feesEnabled': freshConfig['feesEnabled'] == true,
          'idCardEnabled': freshConfig['idCardEnabled'] == true,
          'activatedAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );

      await _fetchUidTestSettings();

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(const Color(0xFF00A884)),
          content: Text(
            missing.isEmpty
                ? 'TEST Student UID ON ho gaya. Sab existing students ke UID pehle se assigned hain.'
                : 'TEST Student UID ON. ${missing.length} existing students ko UID assign hua.',
          ),
        ),
      );
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      setState(() => _uidSettingsLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.redAccent),
          content: Text(
            e.code == 'wrong-password' || e.code == 'invalid-credential'
                ? 'App Lock Password galat hai.'
                : 'Admin verification failed: ${e.message ?? e.code}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _uidSettingsLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.redAccent),
          content: Text('TEST UID activation error: $e'),
        ),
      );
    }
  }

  Future<void> _setUidMasterEnabled(bool value) async {
    if (value) {
      await _activateUidTestMode();
      return;
    }

    setState(() => _uidSettingsLoading = true);

    try {
      await _testStudentUidConfigRef().set(
        {
          'masterEnabled': false,
          'feesEnabled': false,
          'idCardEnabled': false,
          'updatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
      await _fetchUidTestSettings();
    } catch (e) {
      if (!mounted) return;
      setState(() => _uidSettingsLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.redAccent),
          content: Text('TEST UID OFF error: $e'),
        ),
      );
    }
  }

  Future<void> _setUidFeatureFlag(String field, bool value) async {
    if (!_uidMasterEnabled) return;

    setState(() => _uidSettingsLoading = true);
    try {
      await _testStudentUidConfigRef().set(
        {
          field: value,
          'updatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
      await _fetchUidTestSettings();
    } catch (e) {
      if (!mounted) return;
      setState(() => _uidSettingsLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: WindowsAppearance.background(Colors.redAccent),
          content: Text('TEST UID setting save error: $e'),
        ),
      );
    }
  }

  bool _openingDevices=false;
  Future<void> _openDevices()async{
    if(_openingDevices)return;
    _openingDevices=true;
    final db=FirebaseFirestore.instance,profile=db.activeProfileId;
    final school=db.activeProfileIdentity['schoolSyncId'];
    final generation=WindowsAdminSecurity.panelSessionGeneration;
    bool sameSchool()=>mounted&&db.activeProfileId==profile&&
        db.activeProfileIdentity['schoolSyncId']==school;
    bool current()=>sameSchool()&&WindowsAdminSecurity.panelSessionIsCurrent(generation);
    try{
      // Retain the existing screen during checks instead of pushing a
      // temporary password/loading page when the section lock is OFF.
      if(!await WindowsAdminSecurity.hasPanelSession()){
        if(sameSchool())await Navigator.of(context).pushNamed('/admin/device-management');
        return;
      }
      if(!current())return;
      final enabled=await WindowsSectionLocks.enabled(_windowsDeviceManagementLock);
      if(!current())return;
      if(enabled){
        if(!await _requireWindowsSectionPassword(context,_windowsDeviceManagementLock,'Device Management'))return;
        if(!current()||!await WindowsAdminSecurity.hasPanelSession())return;
      }
      if(!current())return;
      await Navigator.of(context).pushNamed('/admin/device-management',
        arguments:_DeviceManagementAdmission(profile,school,generation));
    }catch(_){
      if(sameSchool())ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('Device Management access could not be verified. Please retry.')));
    }finally{_openingDevices=false;}
  }

  String _profileInitial(User? user) {
    final name = user?.displayName?.trim() ?? '';
    if (name.isNotEmpty) return name.substring(0, 1).toUpperCase();

    final email = user?.email?.trim() ?? '';
    if (email.isNotEmpty) return email.substring(0, 1).toUpperCase();

    return 'A';
  }

  @override
  Widget build(BuildContext context) {WindowsAppearance.watch(context);
    final user = FirebaseAuth.instance.currentUser;
    final email = user?.email?.trim().isNotEmpty == true
        ? user!.email!.trim() : 'Admin account';
    return WindowsAdminSettingsLayout(
      email: email, name: user?.displayName?.trim() ?? '',
      authenticated: user != null,
      avatar: WindowsAdminAvatar(
        key: ValueKey('${FirebaseFirestore.instance.activeProfileId}:${user?.email}'),
        initial: _profileInitial(user)),
      year: WindowsAcademicYearSettings.format(DateTime.now(), _academicYearRolloverMonth),
      month: _academicYearRolloverMonth, loadingYear: _academicYearSettingsLoading,
      onMonthChanged: _saveAcademicYearRolloverMonth,
      onDevices: _openDevices,
      onSchool: () async {
        await Navigator.push(context, MaterialPageRoute(builder: (appearanceContext) { WindowsAppearance.watch(appearanceContext); return  const SchoolSettingsScreen(); }));
        if (mounted) setState(() {});
      },
      onPasswords: () => Navigator.push(context,
        MaterialPageRoute(builder: (aÛ½;ó†òµë(š+myÒçv—F„÷6—G’€¢ã"À¢’À¢&÷&FW%&F—W3 ¢&÷&FW%&F—W0¢æ6—&7VÆ"€¢#À¢’À¢’À¢6†–ÆC¢FW‡B€¢7FGW2À¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢7FGW2ÓÐ¢t7F—fRp¢ò6öç7B6öÆ÷"€¢„dcC”RÀ¢¢¢6öÆ÷'0¢æ÷&ævT66VçBÀ¢föçE6—¦S ¢’À¢föçEvV–v‡C ¢föçEvV–v‡@¢çsƒÀ¢’À¢’À¢’À¢ÒÀ¢’À¢6öç7B6—¦VD&÷‚€¢†V–v‡C¢rÀ¢’À¢FW‡B€¢rG¶FF²vFW6–væF–öâuÒóòuFV6†W"wÒ(
"G¶FF²w7V&¦V7BuÒóòu7V&¦V7Bæ÷B76–væVBwÒrÀ¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSs’À¢föçE6—¦S ¢ãRÀ¢föçEvV–v‡C ¢föçEvV–v‡@¢çscÀ¢’À¢’À¢6öç7B6—¦VD&÷‚€¢†V–v‡C¢RÀ¢’À¢FW‡B€¢uVÆ–f–6F–öã¢G¶FF²wVÆ–f–6F–öâuÒóòtâôwÒrÀ¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’À¢föçE6—¦S ¢ãRÀ¢’À¢’À¢6öç7B6—¦VD&÷‚€¢†V–v‡C¢RÀ¢’À¢FW‡B€¢t6Æ76W3¢G¶FF²v76–væVD6Æ76W2uÒóòtæ÷B76–væVBwÒrÀ¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’À¢föçE6—¦S ¢ãRÀ¢’À¢’À¢6öç7B6—¦VD&÷‚€¢†V–v‡C¢RÀ¢’À¢FW‡B€¢rG¶FF²w†öæRuÒóòrwÒG²†FF²vVÖ–ÂuÓòçFõ7G&–ær‚’æ—4æ÷DV×G’óòfÇ6R’òr(
"G¶FF²vVÖ–Âu×Òr¢rwÒrÀ¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’À¢föçE6—¦S ¢ãRÀ¢’À¢’À¢ÒÀ¢’À¢’À¢6öç7B6—¦VD&÷‚€¢v–GFƒ¢"À¢’À ¢òòÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÐ¢òò44„TETÄRòTD•BòDTÄUDP¢òòÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÐ¢6öÇVÖâ€¢Ö–ä†—56—¦S ¢Ö–ä†—56—¦RæÖ–âÀ¢6†–ÆG&Vã¢°¢÷WFÆ–æVD'WGFöâæ–6öâ€¢7G–ÆS ¢÷WFÆ–æVD'WGFöà¢ç7G–ÆTg&öÒ€¢f÷&Vw&÷VæD6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'0¢çW'ÆT66VçB’À¢6–FS ¢&÷&FW%6–FR€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'0¢çW'ÆT66Vç@¢çv—F„÷6—G’€¢ãCRÀ¢’’À¢’À¢6†S ¢&÷VæFVE&V7FævÆT&÷&FW"€¢&÷&FW%&F—W3 ¢&÷&FW%&F—W0¢æ6—&7VÆ"€¢À¢’À¢’À¢’À¢öå&W76VC¢‚’Óà¢ö÷Vå66†VGVÆR€¢Fö2æ–BÀ¢FFÀ¢’À¢–6öã¢6öç7B–6öâ€¢–6öç0¢æ6ÆVæF%öÖöçF…÷&÷VæFVBÀ¢6—¦S¢bÀ¢’À¢Æ&VÃ ¢6öç7BFW‡B€¢u66†VGVÆRrÀ¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢föçE6—¦S ¢ãRÀ¢föçEvV–v‡C ¢föçEvV–v‡@¢çssÀ¢’À¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢r’À¢÷WFÆ–æVD'WGFöâæ–6öâ€¢7G–ÆS¢÷WFÆ–æVD'WGFöâç7G–ÆTg&öÒ€¢f÷&Vw&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Rç&–Ö'’À¢6–FS¢&÷&FW%6–FR†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR†6öç7B6öÆ÷"ƒ„dcc”3$db’çv—F„÷6—G’‚ãCR’’’À¢6†S¢&÷VæFVE&V7FævÆT&÷&FW"†&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ’’À¢’À¢öå&W76VC¢‚’Óâ÷6†÷uFV6†W%v–æF÷w4–D6&B†Fö2æ–BÂFF’À¢–6öã¢6öç7B–6öâ„–6öç2æ&FvU÷&÷VæFVBÂ6—¦S¢b’À¢Æ&VÃ¢6öç7BFW‡B‚t”B6&BrÂ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂföçE6—¦S¢ãRÂföçEvV–v‡C¢föçEvV–v‡Bçss’’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢r’À¢&÷r€¢Ö–ä†—56—¦S ¢Ö–ä†—56—¦P¢æÖ–âÀ¢6†–ÆG&Vã¢°¢FööÇF—€¢ÖW76vS ¢tVF—BFV6†W"rÀ¢6†–ÆC ¢–6öä'WGFöâ€¢7G–ÆS ¢–6öä'WGFöà¢ç7G–ÆTg&öÒ€¢&6¶w&÷VæD6öÆ÷# ¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'0¢æ&ÇVT66Vç@¢çv—F„÷6—G’€¢ã"À¢’’À¢f÷&Vw&÷VæD6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'0¢æ&ÇVT66VçB’À¢’À¢öå&W76VC¢‚’Óà¢öVF—EFV6†W"€¢Fö2æ–BÀ¢FFÀ¢’À¢–6öã ¢6öç7B–6öâ€¢–6öç0¢æVF—E÷&÷VæFVBÀ¢6—¦S¢‚À¢’À¢’À¢’À¢6öç7B6—¦VD&÷‚€¢v–GFƒ¢bÀ¢’À¢FööÇF—€¢ÖW76vS ¢tFVÆWFRFV6†W"rÀ¢6†–ÆC ¢–6öä'WGFöâ€¢7G–ÆS ¢–6öä'WGFöà¢ç7G–ÆTg&öÒ€¢&6¶w&÷VæD6öÆ÷# ¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'0¢ç&VD66Vç@¢çv—F„÷6—G’€¢ã"À¢’’À¢f÷&Vw&÷VæD6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'0¢ç&VD66VçB’À¢’À¢öå&W76VC¢‚’Óà¢öFVÆWFUFV6†W"€¢Fö2æ–BÀ¢FFÀ¢’À¢–6öã ¢6öç7B–6öâ€¢–6öç0¢æFVÆWFUö÷WFÆ–æU÷&÷VæFVBÀ¢6—¦S¢‚À¢’À¢’À¢’À¢ÒÀ¢’À¢ÒÀ¢’À¢ÒÀ¢’À¢“°¢ÒÀ¢“°¢ÒÀ¢’À¢’À¢ÒÀ¢’À¢“°¢Ð§Ð  ¢òòÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÐ¢òòDBDT4„U"45$TTà¢òòÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÐ¦6Æ72FEFV6†W%67&VVâW‡FVæG27FFVgVÅv–FvWB°¢6öç7BFEFV6†W%67&VVâ‡·7WW"æ¶W—Ò“° ¢÷fW'&–FP¢7FFSÄFEFV6†W%67&VVãâ7&VFU7FFR‚’Óà¢ôFEFV6†W%67&VVå7FFR‚“°§Ð ¦6Æ72ôFEFV6†W%67&VVå7FFP¢W‡FVæG27FFSÄFEFV6†W%67&VVãâ°¢f–æÂöF—&V7F÷'•&öf–ÆSÔf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–C°¢f–æÂöæÖT7G&ÂÐ¢FW‡DVF—F–æt6öçG&öÆÆW"‚“° ¢f–æÂöfF†W$7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‚“° ¢f–æÂöFW6–væF–öä7G&ÂÐ¢FW‡DVF—F–æt6öçG&öÆÆW"€¢FW‡C¢uFV6†W"rÀ¢“° ¢f–æÂ÷7V&¦V7D7G&ÂÐ¢FW‡DVF—F–æt6öçG&öÆÆW"‚“° ¢f–æÂ÷VÆ–f–6F–öä7G&ÂÐ¢FW‡DVF—F–æt6öçG&öÆÆW"‚“° ¢f–æÂ÷†öæT7G&ÂÐ¢FW‡DVF—F–æt6öçG&öÆÆW"‚“° ¢f–æÂöVÖ–Ä7G&ÂÐ¢FW‡DVF—F–æt6öçG&öÆÆW"‚“° ¢f–æÂöFö$7G&ÂÐ¢FW‡DVF—F–æt6öçG&öÆÆW"‚“° ¢f–æÂö¦ö–æ–æt7G&ÂÐ¢FW‡DVF—F–æt6öçG&öÆÆW"‚“°¢f–æÂö6öçG&7DVæD7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢f–æÂ÷6Æ'”&6–47G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢f–æÂ÷6Æ'”ÆÆ÷væ6T7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢sr“°¢f–æÂ÷6Æ'”FVGV7F–öä7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢sr“°¢f–æÂö–æ7&VÖVçEfÇVT7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢sr“°¢f–æÂöf—'7D–æ7&VÖVçD7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢7G&–ærö–æ7&VÖVçEG—RÒrs° ¢f–æÂö6÷VçG'”7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢t–æF–r“°¢f–æÂ÷7FFT7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢f–æÂöF—7G&–7D7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‚“° ¢f–æÂöFG&W747G&ÂÐ¢FW‡DVF—F–æt6öçG&öÆÆW"‚“° ¢f–æÂö6Æ76W47G&ÂÐ¢FW‡DVF—F–æt6öçG&öÆÆW"‚“° ¢f–æÂ÷66†VGVÆT6öçG&öÆÆW'2Ò°¢f÷"†f–æÂF’–â6öç7B°¢tÖöæF’rÂuGVW6F’rÂuvVFæW6F’rÂuF‡W'6F’rÂtg&–F’rÂu6GW&F’rÀ¢Ò¢F“¢FW‡DVF—F–æt6öçG&öÆÆW"‚’À¢Ó° ¢7G&–æröV×Æ÷–ÖVçEG—RÒrs° ¢7G&–ær÷7FGW2Òt7F—fRs° ¢Æ—7CÆ–çCãò÷†÷Fô'—FW3°¢7G&–ær÷†÷FôÖ–ÖUG—RÐ¢v–ÖvRö§Vrs° ¢&ööÂ÷6f–ærÒfÇ6S° ¢÷fW'&–FP¢fö–B–æ—E7FFR‚’°¢7WW"æ–æ—E7FFR‚“° ¢f–æÂæ÷rÒFFUF–ÖRææ÷r‚“° ¢ö¦ö–æ–æt7G&ÂçFW‡BÐ¢rG¶æ÷ræF’çFõ7G&–ær‚’çDÆVgBƒ"Âsr—Òòp¢rG¶æ÷ræÖöçF‚çFõ7G&–ær‚’çDÆVgBƒ"Âsr—Òòp¢rG¶æ÷rç–V'Òs°¢f–æÂæW‡D–æ7&VÖVçBÒFFUF–ÖR†æ÷rç–V"²Âæ÷ræÖöçF‚Âæ÷ræF’“°¢öf—'7D–æ7&VÖVçD7G&ÂçFW‡BÒv–æF÷w4V×Æ÷–ÖVçE6Æ'•&öf–ÆRæf÷&ÖDFFR†æW‡D–æ7&VÖVçB“°¢Ð ¢÷fW'&–FP¢fö–BF—7÷6R‚’°¢öæÖT7G&ÂæF—7÷6R‚“°¢öfF†W$7G&ÂæF—7÷6R‚“°¢öFW6–væF–öä7G&ÂæF—7÷6R‚“°¢÷7V&¦V7D7G&ÂæF—7÷6R‚“°¢÷VÆ–f–6F–öä7G&ÂæF—7÷6R‚“°¢÷†öæT7G&ÂæF—7÷6R‚“°¢öVÖ–Ä7G&ÂæF—7÷6R‚“°¢öFö$7G&ÂæF—7÷6R‚“°¢ö¦ö–æ–æt7G&ÂæF—7÷6R‚“°¢ö6öçG&7DVæD7G&ÂæF—7÷6R‚“°¢÷6Æ'”&6–47G&ÂæF—7÷6R‚“°¢÷6Æ'”ÆÆ÷væ6T7G&ÂæF—7÷6R‚“°¢÷6Æ'”FVGV7F–öä7G&ÂæF—7÷6R‚“°¢ö–æ7&VÖVçEfÇVT7G&ÂæF—7÷6R‚“°¢öf—'7D–æ7&VÖVçD7G&ÂæF—7÷6R‚“°¢öFG&W747G&ÂæF—7÷6R‚“°¢ö6÷VçG'”7G&ÂæF—7÷6R‚“°¢÷7FFT7G&ÂæF—7÷6R‚“°¢öF—7G&–7D7G&ÂæF—7÷6R‚“°¢ö6Æ76W47G&ÂæF—7÷6R‚“°¢f÷"†f–æÂ6öçG&öÆÆW"–â÷66†VGVÆT6öçG&öÆÆW'2çfÇVW2’°¢6öçG&öÆÆW"æF—7÷6R‚“°¢Ð¢7WW"æF—7÷6R‚“°¢Ð ¢–çWDFV6÷&F–öâöf–VÆB€¢7G&–ærÆ&VÂÀ¢–6öäFF–6öâÀ¢’°¢&WGW&â–çWDFV6÷&F–öâ€¢Æ&VÅFW‡C¢Æ&VÂÀ¢Æ&VÅ7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’À¢’À¢&Vf—„–6öã¢–6öâ€¢–6öâÀ¢6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çW'ÆT66VçB’À¢6—¦S¢’À¢’À¢f–ÆÆVC¢G'VRÀ¢f–ÆÄ6öÆ÷# ¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc“b’’À¢&÷&FW#¢÷WFÆ–æT–çWD&÷&FW"€¢&÷&FW%&F—W3 ¢&÷&FW%&F—W2æ6—&7VÆ"ƒ"’À¢&÷&FW%6–FS ¢&÷&FW%6–FRææöæRÀ¢’À¢“°¢Ð ¢gWGW&SÅ7G&–æsâövWEFV6†W%67&—EW&Â‚’7–æ2°¢&WGW&â÷v–æF÷w4F—&V7F÷'”×WFF–öåW&Â‚“°¢Ð ¢gWGW&SÄÖÅ7G&–ærÂG–æÖ–3ãà¢ö6ÆÅFV6†W$’€¢ÖÅ7G&–ærÂG–æÖ–3â&öG’À¢’7–æ2°¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÕöF—&V7F÷'•&öf–ÆR’F‡&÷r7FFTW'&÷"‚u66†ööÂ6†ævVBâ&V÷VâF†RF—&V7F÷'’âr“°¢f–æÂ67&—EW&ÂÐ¢v—BövWEFV6†W%67&—EW&Â‚“° ¢f–æÂ&W7öç6RÒv—Bv–æF÷w4&6¶VæD'&–FvRç÷7B€¢W&’ç'6R‡67&—EW&Â’À¢†VFW'3¢°¢t6öçFVçBÕG—Rs ¢wFW‡B÷Æ–ã¶6†'6WC×WFbÓ‚rÀ¢ÒÀ¢&öG“¢§6öäVæ6öFR†&öG’’À¢¢çF–ÖV÷WB€¢6öç7BGW&F–öâ‡6V6öæG3¢3’À¢“° ¢–b‡&W7öç6Rç7FGW46öFRÐ¢#’°¢F‡&÷rW†6WF–öâ€¢tvöövÆR’W'&÷#¢G·&W7öç6Rç7FGW46öFWÒrÀ¢“°¢Ð ¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÕöF—&V7F÷'•&öf–ÆR’F‡&÷r7FFTW'&÷"‚u66†ööÂ6†ævVBâ&V÷VâF†RF—&V7F÷'’âr“°¢f–æÂFV6öFVBÐ¢§6öäFV6öFR‡&W7öç6Ræ&öG’“° ¢–b†FV6öFVB—2Ö’°¢F‡&÷rW†6WF–öâ€¢tvöövÆR’6R–çfÆ–B&W7öç6RÖ–ÆârÀ¢“°¢Ð ¢&WGW&âÖÅ7G&–ærÂG–æÖ–3âæg&öÒ€¢FV6öFVBÀ¢“°¢Ð ¢òòÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÐ¢òò”4²„õDð¢òòÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÐ ¢gWGW&SÇfö–Câ÷–6µ†÷Fò‚’7–æ2°¢f–æÂ–6¶W"Ò–ÖvU–6¶W"‚“° ¢f–æÂ–ÖvRÐ¢v—B–6¶W"ç–6´–ÖvR€¢6÷W&6S¢–ÖvU6÷W&6RævÆÆW'’À¢Ö…v–GFƒ¢sÀ¢–ÖvUVÆ—G“¢cRÀ¢“° ¢–b†–ÖvRÓÒçVÆÂ’&WGW&ã° ¢f–æÂ'—FW2Ð¢v—B–ÖvRç&VD4'—FW2‚“° ¢–b†'—FW2æÆVæwF‚âs’°¢–b‚Ö÷VçFVB’&WGW&ã° ¢66fföÆDÖW76VævW"æöb†6öçFW‡B¢ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷# ¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B€¢u†÷Fò6—¦R§–F†’â6††÷F†÷Fò6VÆV7B¶&V–âârÀ¢’À¢’À¢“° ¢&WGW&ã°¢Ð ¢6WE7FFR‚‚’°¢÷†÷Fô'—FW2Ò'—FW3° ¢f–æÂæÖRÐ¢–ÖvRææÖRçFôÆ÷vW$66R‚“° ¢–b†æÖRæVæG5v—F‚‚rçærr’’°¢÷†÷FôÖ–ÖUG—RÐ¢v–ÖvR÷ærs°¢ÒVÇ6R–b€¢æÖRæVæG5v—F‚‚rçvV'r’’°¢÷†÷FôÖ–ÖUG—RÐ¢v–ÖvR÷vV's°¢ÒVÇ6R°¢÷†÷FôÖ–ÖUG—RÐ¢v–ÖvRö§Vrs°¢Ð¢Ò“°¢Ð ¢òòÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÐ¢òò4dRDT4„U ¢òòÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÐ ¢gWGW&SÇfö–Câ÷6fUFV6†W"‚’7–æ2°¢–b…÷6f–ær’&WGW&ã°¢f–æÂæÖRÐ¢öæÖT7G&ÂçFW‡BçG&–Ò‚“° ¢f–æÂ7V&¦V7BÐ¢÷7V&¦V7D7G&ÂçFW‡BçG&–Ò‚“° ¢f–æÂ†öæRÐ¢÷†öæT7G&ÂçFW‡BçG&–Ò‚“° ¢–b†æÖRæ—4V×G’ÇÀ¢7V&¦V7Bæ—4V×G’ÇÀ¢†öæRæ—4V×G’’°¢66fföÆDÖW76VævW"æöb†6öçFW‡B¢ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷# ¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B€¢tæÖRÂ7V&¦V7BW"Öö&–ÆR&WV—&VB†–âârÀ¢’À¢’À¢“°¢&WGW&ã°¢Ð ¢–b‚&VtW‡€¢"uå³Ó•×³ÒBrÀ¢’æ†4ÖF6‚‡†öæR’’°¢66fföÆDÖW76VævW"æöb†6öçFW‡B¢ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷# ¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B€¢ufÆ–BF–v—BÖö&–ÆRçVÖ&W"FÆV–âârÀ¢’À¢’À¢“°¢&WGW&ã°¢Ð ¢f–æÂ÷F–öæÄW'&÷"ÒfÆ–FFUFV6†W$÷F–öæÄf–VÆG2€¢VÖ–Ã¢öVÖ–Ä7G&ÂçFW‡BÂ&—'F„FFS¢öFö$7G&ÂçFW‡BÀ¢¦ö–æ–ætFFS¢ö¦ö–æ–æt7G&ÂçFW‡BÀ¢“°¢–b†÷F–öæÄW'&÷"ÒçVÆÂ’°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"†6öçFVçC¢FW‡B†÷F–öæÄW'&÷"’’À¢“°¢&WGW&ã°¢Ð¢ÆFRf–æÂÖÅ7G&–ærÆG–æÖ–3â6Æ'•&öf–ÆS°¢G'’°¢6Æ'•&öf–ÆRÒv–æF÷w4V×Æ÷–ÖVçE6Æ'•&öf–ÆRæ'V–ÆB€¢7Ffd–C¢wVæF–ær×FV6†W"rÂV×Æ÷–ÖVçEG—S¢öV×Æ÷–ÖVçEG—RÀ¢¦ö–æ–ætFFS¢ö¦ö–æ–æt7G&ÂçFW‡BÂ6öçG&7DVæDFFS¢ö6öçG&7DVæD7G&ÂçFW‡BÀ¢&6–5—6S¢7Ffe—&öÆÂæÖöæW’…÷6Æ'”&6–47G&ÂçFW‡B’À¢ÆÆ÷væ6U—6S¢7Ffe—&öÆÂæÖöæW’…÷6Æ'”ÆÆ÷væ6T7G&ÂçFW‡B’À¢FVGV7F–öå—6S¢7Ffe—&öÆÂæÖöæW’…÷6Æ'”FVGV7F–öä7G&ÂçFW‡B’À¢–æ7&VÖVçEG—S¢ö–æ7&VÖVçEG—RÂ–æ7&VÖVçEfÇVS¢ö–æ7&VÖVçEfÇVT7G&ÂçFW‡BÀ¢f—'7D–æ7&VÖVçDFFS¢öf—'7D–æ7&VÖVçD7G&ÂçFW‡BÀ¢“°¢Ò6F6‚†R’°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"…6æ6´&"†6öçFVçC¢FW‡B†RçFõ7G&–ær‚’ç&WÆ6Tf—'7B‚t&B7FFS¢rÂrr’’’“°¢&WGW&ã°¢Ð¢6WE7FFR‚‚’°¢÷6f–ærÒG'VS°¢Ò“° ¢7G&–ær7&VFVEFV6†W$–BÒrs° ¢G'’°¢òòf—&W7F÷&RGWÆ–6FR6†V6²à¢òòW&æRFFÖR³“ò76W2†òF"&†’6ÖRÖö&–ÆRGWÆ–6FRÖæ¦–Vvà ¢f–æÂæ÷&ÖÆ—¦VE†öæRÒæ÷&ÖÆ—¦UFV6†W%†öæR‡†öæR“° ¢f–æÂW†—7F–æuFV6†W'2Ð¢v—Bf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6P¢æ6öÆÆV7F–öâ‚wFV6†W'5öF—&V7F÷'’r¢ævWB‚“° ¢f–æÂÇ&VG”W†—7G2ÒW†—7F–æuFV6†W'2æFö72æç’‚†Fö2’°¢f–æÂFFÒFö2æFF‚“° ¢&WGW&âæ÷&ÖÆ—¦UFV6†W%†öæR†FF²w†öæRuÒ’ÓÐ¢æ÷&ÖÆ—¦VE†öæS°¢Ò“° ¢–b†Ç&VG”W†—7G2’°¢F‡&÷rW†6WF–öâ€¢t—2Öö&–ÆRçVÖ&W"6RFV6†W"Ç&VG’&Vv—7FW&VB†’ârÀ¢“°¢Ð ¢f–æÂ66†VGVÆRÒ°¢f÷"†f–æÂVçG'’–â÷66†VGVÆT6öçG&öÆÆW'2æVçG&–W2¢VçG'’æ¶W“¢VçG'’çfÇVRçFW‡BçG&–Ò‚’À¢Ó° ¢òòF†RÖævVBFFW"&W&W2Æö6ÂFFöæÇ’âv—fRWfW'’æWrÖævV@¢òòFV6†W"â–Ö×WF&ÆR–FVçF—G’&Vf÷&RF†B6ÆÃ²æò†öæRÖ¶W–VB&V6÷&Bà¢f–æÂÖævVBÒv—B6VçG&Å66†ööÄ6Æ÷VBç6fVB‚“°¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÒöF—&V7F÷'•&öf–ÆRÇÀ¢ÖævVE²vÖævVBuÒÓÒG'VRbbf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–FVçF—G•²w66†ööÅ7–æ4–BuÒÒÖævVE²w66†ööÄ–BuÒ’°¢F‡&÷r7FFTW'&÷"‚u66†ööÂ6†ævVBâ&V÷VâFV6†W"VçG'’âr“°¢Ð¢f–æÂ&WVW7FVEFV6†W$–BÒÖævVE²vÖævVBuÒÓÒG'VRò66†ööÅW'6öä–FVçF—G’ææWuFV6†W$–B‚’¢çVÆÃ°¢f–æÂvVæW&F–öâÒÖævVE²vÖævVBuÒÓÒG'VRò66†ööÅW'6öä–FVçF—G’ææWtvVæW&F–öâ‚’¢çVÆÃ°¢f–æÂ&W7VÇBÐ¢v—Bö6ÆÅFV6†W$’‡°¢v7F–öâs¢vFE÷FV6†W"rÀ¢–b‡&WVW7FVEFV6†W$–BÒçVÆÂ’wFV6†W$–Bs¢&WVW7FVEFV6†W$–BÀ¢væÖRs¢æÖRÀ¢vfF†W$æÖRs¢öfF†W$7G&ÂçFW‡BçG&–Ò‚’À¢vFW6–væF–öâs ¢öFW6–væF–öä7G&À¢çFW‡@¢çG&–Ò‚’À¢w7V&¦V7Bs¢7V&¦V7BÀ¢wVÆ–f–6F–öâs ¢÷VÆ–f–6F–öä7G&À¢çFW‡@¢çG&–Ò‚’À¢w†öæRs¢†öæRÀ¢vVÖ–Âs ¢öVÖ–Ä7G&ÂçFW‡BçG&–Ò‚’À¢vFFTöd&—'F‚s ¢öFö$7G&ÂçFW‡BçG&–Ò‚’À¢v¦ö–æ–ætFFRs ¢ö¦ö–æ–æt7G&À¢çFW‡@¢çG&–Ò‚’À¢vFG&W72s ¢öFG&W747G&À¢çFW‡@¢çG&–Ò‚’À¢v6÷VçG'’s¢ö6÷VçG'”7G&ÂçFW‡BçG&–Ò‚’À¢w7FFRs¢÷7FFT7G&ÂçFW‡BçG&–Ò‚’À¢vF—7G&–7Bs¢öF—7G&–7D7G&ÂçFW‡BçG&–Ò‚’À¢v76–væVD6Æ76W2s ¢ö6Æ76W47G&À¢çFW‡@¢çG&–Ò‚’À¢vV×Æ÷–ÖVçEG—Rs ¢öV×Æ÷–ÖVçEG—RÀ¢w7FGW2s¢÷7FGW2À¢w†÷Fô&6ScBs ¢÷†÷Fô'—FW2ÓÒçVÆÀ¢òrp¢¢&6ScDVæ6öFR€¢÷†÷Fô'—FW2À¢’À¢w†÷FôÖ–ÖUG—Rs ¢÷†÷FôÖ–ÖUG—RÀ¢w66†VGVÆRs¢66†VGVÆRÀ¢Ò“° ¢–b‡&W7VÇE²w7V66W72uÒÒG'VR’°¢F‡&÷rW†6WF–öâ€¢&W7VÇE²vÖW76vRuÒóð¢uFV6†W"vöövÆR6†VWB6fRf–ÆVBrÀ¢“°¢Ð ¢7&VFVEFV6†W$–BÐ¢&W7VÇE²wFV6†W$–BuÐ¢òçFõ7G&–ær‚¢çG&–Ò‚’óð¢rs° ¢f–æÂ†÷FõW&ÂÐ¢&W7VÇE²w†÷FõW&ÂuÐ¢òçFõ7G&–ær‚¢çG&–Ò‚’óð¢rs° ¢–b†7&VFVEFV6†W$–Bæ—4V×G’ÇÂ&WVW7FVEFV6†W$–BÒçVÆÂbb7&VFVEFV6†W$–BÒ&WVW7FVEFV6†W$–B’°¢F‡&÷r7FFTW'&÷"‚uFV6†W"”B&6¶VæB6¶æ÷vÆVFvVÖVçBF–Bæ÷BÖF6‚F†R&WVW7FVB–FVçF—G’âr“°¢Ð ¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÕöF—&V7F÷'•&öf–ÆR’F‡&÷r7FFTW'&÷"‚u66†ööÂ6†ævVBâ&V÷VâFV6†W"VçG'’âr“°¢òò4T4ôäC ¢òòf—&W7F÷&P¢f–æÂ&VbÐ¢f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6P¢æ6öÆÆV7F–öâ€¢wFV6†W'5öF—&V7F÷'’rÀ¢¢æFö2‡&WVW7FVEFV6†W$–BóòuFV6†W%òFæ÷&ÖÆ—¦VE†öæRr“° ¢f–æÂ&F6‚Òf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ&F6‚‚“°¢&F6‚ç&WV—&UVæ6†ævVB‡&VbÂçVÆÂ“°¢&F6‚ç6WB‡&VbÂ°¢–b†vVæW&F–öâÒçVÆÂ’vÖö&–ÆU7F&ÆT–Bs¢vVæW&F–öâÀ¢wFV6†W$–Bs ¢7&VFVEFV6†W$–BÀ¢væÖRs¢æÖRÀ¢vfF†W$æÖRs¢öfF†W$7G&ÂçFW‡BçG&–Ò‚’À¢vFW6–væF–öâs ¢öFW6–væF–öä7G&À¢çFW‡@¢çG&–Ò‚’À¢w7V&¦V7Bs¢7V&¦V7BÀ¢wVÆ–f–6F–öâs ¢÷VÆ–f–6F–öä7G&À¢çFW‡@¢çG&–Ò‚’À¢w†öæRs¢†öæRÀ¢vVÖ–Âs ¢öVÖ–Ä7G&ÂçFW‡BçG&–Ò‚’À¢vFFTöd&—'F‚s ¢öFö$7G&ÂçFW‡BçG&–Ò‚’À¢v¦ö–æ–ætFFRs ¢ö¦ö–æ–æt7G&À¢çFW‡@¢çG&–Ò‚’À¢vFG&W72s ¢öFG&W747G&À¢çFW‡@¢çG&–Ò‚’À¢v6÷VçG'’s¢ö6÷VçG'”7G&ÂçFW‡BçG&–Ò‚’À¢w7FFRs¢÷7FFT7G&ÂçFW‡BçG&–Ò‚’À¢vF—7G&–7Bs¢öF—7G&–7D7G&ÂçFW‡BçG&–Ò‚’À¢v76–væVD6Æ76W2s ¢ö6Æ76W47G&À¢çFW‡@¢çG&–Ò‚’À¢vV×Æ÷–ÖVçEG—Rs ¢öV×Æ÷–ÖVçEG—RÀ¢w7FGW2s¢÷7FGW2À ¢òò&6ScBf—&W7F÷&RÖR6fRæ†’†övà¢òò6—&bvöövÆRG&—fRU$Âà¢w†÷FõW&Âs¢†÷FõW&ÂÀ ¢w66†VGVÆRs¢66†VGVÆRÀ ¢v7&VFVDBs ¢f–VÆEfÇVP¢ç6W'fW%F–ÖW7F×‚’À ¢wWFFVDBs ¢f–VÆEfÇVP¢ç6W'fW%F–ÖW7F×‚’À¢Ò“°¢f–æÂ—&öÆÅ7Ffd–BÒwFV6†W#¢G·&Vbæ–GÒs°¢f–æÂ6Æ'•&VbÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ6öÆÆV7F–öâ‚w66†ööÅ÷6WGF–æw2r¢æFö2…v–æF÷w4V×Æ÷–ÖVçE6Æ'•&öf–ÆRç7G'V7GW&T–B‡—&öÆÅ7Ffd–B’“°¢&F6‚ç&WV—&UVæ6†ævVB‡6Æ'•&VbÂçVÆÂ“°¢&F6‚ç6WB‡6Æ'•&VbÂ²ââç6Æ'•&öf–ÆRÂw7Ffd–Bs¢—&öÆÅ7Ffd–BÀ¢wWFFVDBs¢FFUF–ÖRææ÷r‚’æÖ–ÆÆ—6V6öæG56–æ6TWö6‡Ò“°¢v—B&F6‚æ6öÖÖ—B‚“° ¢–b‚Ö÷VçFVB’&WGW&ã° ¢66fföÆDÖW76VævW"æöb†6öçFW‡B¢ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷# ¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷"ƒ„dcƒƒB’’À¢6öçFVçC¢FW‡B€¢uFV6†W"6fVBöâF†—22â&6¶w&÷VæB66†ööÂ7–æ2VWVVBârÀ¢’À¢’À¢“° ¢æf–vF÷"ç÷†6öçFW‡B“°¢Ò6F6‚†R’°¢òòvöövÆRÖR6fR†òv–À¢òòÆV¶–âf—&W7F÷&Rf–Â‡V ¢òòvöövÆR&V6÷&B÷†÷Fò&öÆÆ&6²à¢–b†7&VFVEFV6†W$–Bæ—4æ÷DV×G’’°¢G'’°¢v—Bö6ÆÅFV6†W$’‡°¢v7F–öâs ¢vFVÆWFU÷FV6†W"rÀ¢wFV6†W$–Bs ¢7&VFVEFV6†W$–BÀ¢w†öæRs¢†öæRÀ¢Ò“°¢Ò6F6‚…ò’·Ð¢Ð ¢–b‚Ö÷VçFVB’&WGW&ã° ¢6WE7FFR‚‚’°¢÷6f–ærÒfÇ6S°¢Ò“° ¢66fföÆDÖW76VævW"æöb†6öçFW‡B¢ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷# ¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B€¢uFV6†W"6fRW'&÷#¢FRrÀ¢’À¢’À¢“°¢Ð¢Ð ¢òòÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÐ¢òòDBDT4„U"T¢òòÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÐ ¢÷fW'&–FP¢v–FvWB'V–ÆB„'V–ÆD6öçFW‡B6öçFW‡B’µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢&WGW&â66fföÆB€¢&6¶w&÷VæD6öÆ÷# ¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc#C’’À¢&#¢&"€¢&6¶w&÷VæD6öÆ÷# ¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc##’’À¢F—FÆS¢FW‡B€¢tFBæWrFV6†W"rÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçEvV–v‡C ¢föçEvV–v‡BçsƒÀ¢’À¢’À¢’À¢&öG“¢6–ævÆT6†–ÆE67&öÆÅf–Wr€¢FF–æs ¢6öç7BVFvT–ç6WG2æÆÂƒ‚’À¢6†–ÆC¢6VçFW"€¢6†–ÆC¢6öç7G&–æVD&÷‚€¢6öç7G&–çG3 ¢6öç7B&÷„6öç7G&–çG2€¢Ö…v–GFƒ¢ƒSÀ¢’À¢6†–ÆC¢6öçF–æW"€¢FF–æs ¢6öç7BVFvT–ç6WG2æÆÂ€¢#"À¢’À¢FV6÷&F–öã ¢&÷„FV6÷&F–öâ€¢6öÆ÷# ¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢&÷&FW%&F—W3 ¢&÷&FW%&F—W0¢æ6—&7VÆ"€¢#À¢’À¢&÷&FW#¢&÷&FW"æÆÂ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FR¢çv—F„÷6—G’€¢ãbÀ¢’À¢’À¢’À¢6†–ÆC¢6öÇVÖâ€¢6†–ÆG&Vã¢°¢vW7GW&TFWFV7F÷"€¢öåF¢÷6f–æp¢òçVÆÀ¢¢÷–6µ†÷FòÀ¢6†–ÆC¢6öçF–æW"€¢v–GFƒ¢RÀ¢†V–v‡C¢RÀ¢FF–æs ¢6öç7BVFvT–ç6WG0¢æÆÂƒB’À¢FV6÷&F–öã ¢&÷„FV6÷&F–öâ€¢6†S ¢&÷…6†Ræ6—&6ÆRÀ¢&÷&FW# ¢&÷&FW"æÆÂ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'0¢çW'ÆT66VçB’À¢v–GFƒ¢"À¢’À¢’À¢6†–ÆC¢6Æ—÷fÂ€¢6†–ÆC ¢÷†÷Fô'—FW2Ð¢çVÆÀ¢ò–ÖvP¢æÖVÖ÷'’€¢&6ScDFV6öFR€¢&6ScDVæ6öFR€¢÷†÷Fô'—FW2À¢’À¢’À¢f—C¢&÷„f—@¢æ6÷fW"À¢¢¢6öçF–æW"€¢6öÆ÷# ¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc“b’’À¢6†–ÆC ¢–6öâ€¢–6öç0¢æFEö÷†÷Fõ÷&÷VæFVBÀ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'0¢çW'ÆT66VçB’À¢6—¦S ¢3RÀ¢’À¢’À¢’À¢’À¢’À ¢6öç7B6—¦VD&÷‚€¢†V–v‡C¢‚À¢’À ¢FW‡B€¢uWÆöBFV6†W"†÷FòrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’À¢föçE6—¦S¢À¢’À¢’À ¢6öç7B6—¦VD&÷‚€¢†V–v‡C¢#"À¢’À ¢FW‡Df–VÆB€¢6öçG&öÆÆW# ¢öæÖT7G&ÂÀ¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢’À¢FV6÷&F–öã ¢öf–VÆB€¢uFV6†W"gVÆÂæÖR¢rÀ¢–6öç0¢çW'6öåö÷WFÆ–æU÷&÷VæFVBÀ¢’À¢’À ¢6öç7B6—¦VD&÷‚€¢†V–v‡C¢À¢’À ¢FW‡Df–VÆB†6öçG&öÆÆW#¢öfF†W$7G&ÂÂFV6÷&F–öã¢öf–VÆB‚tfF†W"æÖRrÂ–6öç2çW'6öåö÷WFÆ–æU÷&÷VæFVB’’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À ¢òò–çFW&æÂ&V6÷&B–FVçF—G’—2vVæW&FVBWFöÖF–6ÆÇ’à¢FW‡Df–VÆB€¢6öçG&öÆÆW# ¢öFW6–væF–öä7G&ÂÀ¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢’À¢FV6÷&F–öã ¢öf–VÆB€¢tFW6–væF–öârÀ¢–6öç0¢çv÷&µö÷WFÆ–æU÷&÷VæFVBÀ¢’À¢’À ¢6öç7B6—¦VD&÷‚€¢†V–v‡C¢À¢’À ¢&÷r€¢6†–ÆG&Vã¢°¢W‡æFVB€¢6†–ÆC ¢FW‡Df–VÆB€¢6öçG&öÆÆW# ¢÷7V&¦V7D7G&ÂÀ¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢’À¢FV6÷&F–öã ¢öf–VÆB€¢u7V&¦V7BòFW'FÖVçB¢rÀ¢–6öç0¢æÖVçUö&ööµ÷&÷VæFVBÀ¢’À¢’À¢’À¢6öç7B6—¦VD&÷‚€¢v–GFƒ¢À¢’À¢W‡æFVB€¢6†–ÆC ¢FW‡Df–VÆB€¢6öçG&öÆÆW# ¢÷VÆ–f–6F–öä7G&ÂÀ¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢’À¢FV6÷&F–öã ¢öf–VÆB€¢uVÆ–f–6F–öârÀ¢–6öç0¢ç66†ööÅö÷WFÆ–æVBÀ¢’À¢’À¢’À¢ÒÀ¢’À ¢6öç7B6—¦VD&÷‚€¢†V–v‡C¢À¢’À ¢&÷r€¢6†–ÆG&Vã¢°¢W‡æFVB€¢6†–ÆC ¢FW‡Df–VÆB€¢6öçG&öÆÆW# ¢÷†öæT7G&ÂÀ¢¶W–&ö&EG—S ¢FW‡D–çWEG—P¢ç†öæRÀ¢Ö„ÆVæwFƒ¢À¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢’À¢FV6÷&F–öã ¢öf–VÆB€¢tÖö&–ÆRçVÖ&W"¢rÀ¢–6öç0¢ç†öæUö÷WFÆ–æVBÀ¢’æ6÷•v—F‚€¢6÷VçFW%FW‡C¢rrÀ¢’À¢’À¢’À¢6öç7B6—¦VD&÷‚€¢v–GFƒ¢À¢’À¢W‡æFVB€¢6†–ÆC ¢FW‡Df–VÆB€¢6öçG&öÆÆW# ¢öVÖ–Ä7G&ÂÀ¢¶W–&ö&EG—S ¢FW‡D–çWEG—P¢æVÖ–ÄFG&W72À¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢’À¢FV6÷&F–öã ¢öf–VÆB€¢tVÖ–ÂFG&W72rÀ¢–6öç0¢æVÖ–Åö÷WFÆ–æVBÀ¢’À¢’À¢’À¢ÒÀ¢’À ¢6öç7B6—¦VD&÷‚€¢†V–v‡C¢À¢’À ¢&÷r€¢6†–ÆG&Vã¢°¢W‡æFVB€¢6†–ÆC ¢v–æF÷w4FFTöd&—'F„f–VÆB†6öçG&öÆÆW#¢öFö$7G&ÂÀ¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢’À¢FV6÷&F–öã ¢öf–VÆB€¢tFFRöb&—'F‚rÀ¢–6öç0¢æ6¶Uö÷WFÆ–æVBÀ¢’À¢’À¢’À¢6öç7B6—¦VD&÷‚€¢v–GFƒ¢À¢’À¢W‡æFVB€¢6†–ÆC ¢v–æF÷w4FFTöd&—'F„f–VÆB€¢—4&—'F„FFS¢fÇ6RÀ¢6öçG&öÆÆW# ¢ö¦ö–æ–æt7G&ÂÀ¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢’À¢FV6÷&F–öã ¢öf–VÆB€¢t¦ö–æ–ærFFRrÀ¢–6öç0¢æ6ÆVæF%÷FöF•ö÷WFÆ–æVBÀ¢’À¢’À¢’À¢ÒÀ¢’À ¢6öç7B6—¦VD&÷‚€¢†V–v‡C¢À¢’À ¢FW‡Df–VÆB€¢6öçG&öÆÆW# ¢ö6Æ76W47G&ÂÀ¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢’À¢FV6÷&F–öã ¢öf–VÆB€¢t76–væVB6Æ76W2„W†×ÆS¢6Æ72RÂ6Æ72b’rÀ¢–6öç0¢æ6Æ75ö÷WFÆ–æVBÀ¢’À¢’À ¢6öç7B6—¦VD&÷‚€¢†V–v‡C¢À¢’À ¢FW‡Df–VÆB€¢6öçG&öÆÆW# ¢öFG&W747G&ÂÀ¢Ö–äÆ–æW3¢"À¢Ö„Æ–æW3¢2À¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢’À¢FV6÷&F–öã ¢öf–VÆB€¢tFG&W72rÀ¢–6öç0¢æÆö6F–öåööåö÷WFÆ–æVBÀ¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢–æF–FG&W74f–VÆG2†6÷VçG'“¢ö6÷VçG'”7G&ÂÂ7FFS¢÷7FFT7G&ÂÂF—7G&–7C¢öF—7G&–7D7G&ÂÂVæ&ÆVC¢÷6f–ær’À ¢6öç7B6—¦VD&÷‚€¢†V–v‡C¢À¢’À ¢&÷r€¢6†–ÆG&Vã¢°¢W‡æFVB€¢6†–ÆC ¢G&÷F÷vä'WGFöäf÷&Ôf–VÆCÀ¢7G&–æsâ€¢fÇVS ¢öV×Æ÷–ÖVçEG—Ræ—4V×G’òçVÆÂ¢öV×Æ÷–ÖVçEG—RÀ¢†–çC¢6öç7BFW‡B‚u6VÆV7BV×Æ÷–ÖVçBG—Rr’À¢G&÷F÷vä6öÆ÷# ¢v–æF÷w4V&æ6Rç&W6öÇfR†6öç7B6öÆ÷"ƒ„dcs###’’’À¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢’À¢FV6÷&F–öã ¢öf–VÆB€¢tV×Æ÷–ÖVçBG—R¢rÀ¢–6öç0¢æ'W6–æW75ö6VçFW%ö÷WFÆ–æVBÀ¢’À¢—FV×3 ¢6öç7B°¢G&÷F÷väÖVçT—FVÒ€¢fÇVS ¢uW&ÖæVçBrÀ¢6†–ÆC¢FW‡B€¢uW&ÖæVçBrÀ¢’À¢’À¢G&÷F÷väÖVçT—FVÒ€¢fÇVS ¢t6öçG&7BrÀ¢6†–ÆC¢FW‡B€¢t6öçG&7GVÂrÀ¢’À¢’À¢G&÷F÷väÖVçT—FVÒ€¢fÇVS ¢twVW7BrÀ¢6†–ÆC¢FW‡B€¢twVW7BrÀ¢’À¢’À¢ÒÀ¢öä6†ævVC ¢‡fÇVR’°¢–b‡fÇVRÐ¢çVÆÂ’°¢6WE7FFR€¢‚’°¢öV×Æ÷–ÖVçEG—RÐ¢fÇVS°¢ÒÀ¢“°¢Ð¢ÒÀ¢’À¢’À¢6öç7B6—¦VD&÷‚€¢v–GFƒ¢À¢’À¢W‡æFVB€¢6†–ÆC ¢G&÷F÷vä'WGFöäf÷&Ôf–VÆCÀ¢7G&–æsâ€¢fÇVS ¢÷7FGW2À¢G&÷F÷vä6öÆ÷# ¢v–æF÷w4V&æ6Rç&W6öÇfR†6öç7B6öÆ÷"ƒ„dcs###’’’À¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷# ¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢’À¢FV6÷&F–öã ¢öf–VÆB€¢u7FGW2rÀ¢–6öç0¢çfW&–f–VE÷W6W%ö÷WFÆ–æVBÀ¢’À¢—FV×3 ¢6öç7B°¢G&÷F÷väÖVçT—FVÒ€¢fÇVS ¢t7F—fRrÀ¢6†–ÆC¢FW‡B€¢t7F—fRrÀ¢’À¢’À¢G&÷F÷väÖVçT—FVÒ€¢fÇVS ¢töâÆVfRrÀ¢6†–ÆC¢FW‡B€¢töâÆVfRrÀ¢’À¢’À¢G&÷F÷väÖVçT—FVÒ€¢fÇVS ¢t–æ7F—fRrÀ¢6†–ÆC¢FW‡B€¢t–æ7F—fRrÀ¢’À¢’À¢ÒÀ¢öä6†ævVC ¢‡fÇVR’°¢–b‡fÇVRÐ¢çVÆÂ’°¢6WE7FFR€¢‚’°¢÷7FGW2Ð¢fÇVS°¢ÒÀ¢“°¢Ð¢ÒÀ¢’À¢’À¢ÒÀ¢’À ¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢6öçF–æW"€¢v–GFƒ¢F÷V&ÆRæ–æf–æ—G’À¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒB’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc“b’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ"’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FR’çv—F„÷6—G’‚ã‚’’À¢’À¢6†–ÆC¢6öÇVÖâ†7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7G&WF6‚Â6†–ÆG&Vã¢°¢6öç7BFW‡B‚tV×Æ÷–ÖVçBb6Æ'’FWF–Ç2¢rÂ7G–ÆS¢FW‡E7G–ÆR†föçEvV–v‡C¢föçEvV–v‡Bçsƒ’’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢–b…öV×Æ÷–ÖVçEG—Ræ—4æ÷DV×G’bböV×Æ÷–ÖVçEG—RÒuW&ÖæVçBr¢v–æF÷w4FFTöd&—'F„f–VÆB€¢—4&—'F„FFS¢fÇ6RÂ6öçG&öÆÆW#¢ö6öçG&7DVæD7G&ÂÂVæ&ÆVC¢÷6f–ærÀ¢FV6÷&F–öã¢öf–VÆB‚t6öçG&7BVæBFFR¢rÂ–6öç2æWfVçEö'W7•ö÷WFÆ–æVB’À¢’À¢–b…öV×Æ÷–ÖVçEG—Ræ—4æ÷DV×G’bböV×Æ÷–ÖVçEG—RÒuW&ÖæVçBr’6öç7B6—¦VD&÷‚††V–v‡C¢’À¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢÷6Æ'”&6–47G&ÂÂVæ&ÆVC¢÷6f–ærÀ¢¶W–&ö&EG—S¢6öç7BFW‡D–çWEG—RæçVÖ&W%v—F„÷F–öç2†FV6–ÖÃ¢G'VR’À¢FV6÷&F–öã¢öf–VÆB‚tf—†VBÖöçF†Ç’6Æ'’Ž(+’’¢rÂ–6öç2æ7W'&Væ7•÷'WVR’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢&÷r†6†–ÆG&Vã¢°¢W‡æFVB†6†–ÆC¢FW‡Df–VÆB†6öçG&öÆÆW#¢÷6Æ'”ÆÆ÷væ6T7G&ÂÂVæ&ÆVC¢÷6f–ærÀ¢¶W–&ö&EG—S¢6öç7BFW‡D–çWEG—RæçVÖ&W%v—F„÷F–öç2†FV6–ÖÃ¢G'VR’À¢FV6÷&F–öã¢öf–VÆB‚tÖöçF†Ç’ÆÆ÷væ6RŽ(+’’rÂ–6öç2æFEö6&Eö÷WFÆ–æVB’’’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB†6†–ÆC¢FW‡Df–VÆB†6öçG&öÆÆW#¢÷6Æ'”FVGV7F–öä7G&ÂÂVæ&ÆVC¢÷6f–ærÀ¢¶W–&ö&EG—S¢6öç7BFW‡D–çWEG—RæçVÖ&W%v—F„÷F–öç2†FV6–ÖÃ¢G'VR’À¢FV6÷&F–öã¢öf–VÆB‚tÖöçF†Ç’FVGV7F–öâŽ(+’’rÂ–6öç2ç&VÖ÷fUö6—&6ÆUö÷WFÆ–æR’’’À¢Ò’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢G&÷F÷vä'WGFöäf÷&Ôf–VÆCÅ7G&–æsâ€¢fÇVS¢ö–æ7&VÖVçEG—Ræ—4V×G’òçVÆÂ¢ö–æ7&VÖVçEG—RÂG&÷F÷vä6öÆ÷#¢v–æF÷w4V&æ6Rç&W6öÇfR†6öç7B6öÆ÷"ƒ„dcs###’’’À¢†–çC¢6öç7BFW‡B‚u6VÆV7B–æ7&VÖVçBöÆ–7’r’À¢FV6÷&F–öã¢öf–VÆB‚u–V&Ç’–æ7&VÖVçBöÆ–7’¢rÂ–6öç2çG&VæF–æu÷W’À¢—FV×3¢6öç7B°¢G&÷F÷väÖVçT—FVÒ‡fÇVS¢uW&6VçFvRrÂ6†–ÆC¢FW‡B‚uW&6VçFvRr’’À¢G&÷F÷väÖVçT—FVÒ‡fÇVS¢tf—†VBÖ÷VçBrÂ6†–ÆC¢FW‡B‚tf—†VBÖ÷VçBr’’À¢G&÷F÷väÖVçT—FVÒ‡fÇVS¢tæò–æ7&VÖVçBrÂ6†–ÆC¢FW‡B‚tæò–æ7&VÖVçBr’’À¢ÒÀ¢öä6†ævVC¢÷6f–æròçVÆÂ¢‡b’Óâ6WE7FFR‚‚’°¢ö–æ7&VÖVçEG—RÒbóòö–æ7&VÖVçEG—S°¢ö–æ7&VÖVçEfÇVT7G&ÂçFW‡BÒö–æ7&VÖVçEG—RÓÒuW&6VçFvRròsr¢ö–æ7&VÖVçEG—RÓÒtf—†VBÖ÷VçBròrr¢rs°¢Ò’À¢’À¢–b…ö–æ7&VÖVçEG—Ræ—4æ÷DV×G’bbö–æ7&VÖVçEG—RÒtæò–æ7&VÖVçBr’ââå°¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢&÷r†6†–ÆG&Vã¢°¢W‡æFVB†6†–ÆC¢FW‡Df–VÆB†6öçG&öÆÆW#¢ö–æ7&VÖVçEfÇVT7G&ÂÂVæ&ÆVC¢÷6f–ærÀ¢¶W–&ö&EG—S¢6öç7BFW‡D–çWEG—RæçVÖ&W%v—F„÷F–öç2†FV6–ÖÃ¢G'VR’À¢FV6÷&F–öã¢öf–VÆB…ö–æ7&VÖVçEG—RÓÒuW&6VçFvRròu–V&Ç’–æ7&VÖVçB‚R’¢r¢u–V&Ç’–æ7&VÖVçBÖ÷VçBŽ(+’’¢rÂ–6öç2çG&VæF–æu÷W’’’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB†6†–ÆC¢v–æF÷w4FFTöd&—'F„f–VÆB€¢—4&—'F„FFS¢fÇ6RÂ6öçG&öÆÆW#¢öf—'7D–æ7&VÖVçD7G&ÂÂVæ&ÆVC¢÷6f–ærÀ¢FV6÷&F–öã¢öf–VÆB‚tf—'7B–æ7&VÖVçBFFR¢rÂ–6öç2æ6ÆVæF%öÖöçF…ö÷WFÆ–æVB’À¢’’À¢Ò’À¢ÒÀ¢6öç7B6—¦VD&÷‚††V–v‡C¢b’À¢6öç7BFW‡B‚t¦ö–æ–ærFFR—2W6VB2F†RV×Æ÷–ÖVçB7F'BFFRâ6Æ'’æB–æ7&VÖVçBFWF–Ç2&R6fVBv—F‚F†RæWrFV6†W"–âöæRÆö6ÂG&ç67F–öâârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçE6—¦S¢Â6öÆ÷#¢6öÆ÷'2çv†—FSc’’À¢Ò’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢ÖFW&–Â€¢G—S¢ÖFW&–ÅG—RçG&ç7&Væ7’À¢6†–ÆC¢W‡ç6–öåF–ÆR€¢F—FÆS¢6öç7BFW‡B‚uvVV¶Ç’66†VGVÆRr’À¢6†–ÆG&Vã¢°¢f÷"†f–æÂVçG'’–â÷66†VGVÆT6öçG&öÆÆW'2æVçG&–W2¢FF–ær€¢FF–æs¢6öç7BVFvT–ç6WG2æöæÇ’†&÷GFöÓ¢’À¢6†–ÆC¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢VçG'’çfÇVRÀ¢Væ&ÆVC¢÷6f–ærÀ¢FV6÷&F–öã¢öf–VÆB€¢VçG'’æ¶W’À¢–6öç2ç66†VGVÆUö÷WFÆ–æVBÀ¢’À¢’À¢’À¢ÒÀ¢’À¢’À ¢6öç7B6—¦VD&÷‚€¢†V–v‡C¢#"À¢’À ¢6—¦VD&÷‚€¢v–GFƒ ¢F÷V&ÆRæ–æf–æ—G’À¢†V–v‡C¢SÀ¢6†–ÆC ¢VÆWfFVD'WGFöâæ–6öâ€¢7G–ÆS ¢VÆWfFVD'WGFöà¢ç7G–ÆTg&öÒ€¢&6¶w&÷VæD6öÆ÷# ¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'0¢çW'ÆT66VçB’À¢6†S ¢&÷VæFVE&V7FævÆT&÷&FW"€¢&÷&FW%&F—W3 ¢&÷&FW%&F—W0¢æ6—&7VÆ"€¢2À¢’À¢’À¢’À¢öå&W76VC ¢÷6f–æp¢òçVÆÀ¢¢÷6fUFV6†W"À¢–6öã¢÷6f–æp¢ò6—¦VD&÷‚€¢v–GFƒ¢’À¢†V–v‡C¢’À¢6†–ÆC ¢6—&7VÆ%&öw&W74–æF–6F÷"€¢7G&ö¶Uv–GFƒ ¢"À¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢’À¢¢¢–6öâ€¢–6öç0¢ç6fU÷&÷VæFVBÀ¢6öÆ÷# ¢çVÆÂÀ¢’À¢Æ&VÃ¢FW‡B€¢÷6f–æp¢òu6f–ærFV6†W"âââp¢¢u4dRDT4„U"$ôd”ÄRrÀ¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷# ¢çVÆÂÀ¢föçEvV–v‡C ¢föçEvV–v‡@¢çsƒÀ¢’À¢’À¢’À¢’À¢ÒÀ¢’À¢’À¢’À¢’À¢’À¢“°¢Ð§Ð ¢òòÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÐ¢òòÄÂ5ETDTåE2Ä•5@¢òòÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÐ¦6Æ72ÆÅ7GVFVçG4Æ—7E67&VVâW‡FVæG27FFVgVÅv–FvWB°¢6öç7BÆÅ7GVFVçG4Æ—7E67&VVâ‡·7WW"æ¶W—Ò“° ¢÷fW'&–FP¢7FFSÄÆÅ7GVFVçG4Æ—7E67&VVãâ7&VFU7FFR‚’ÓâôÆÅ7GVFVçG4Æ—7E67&VVå7FFR‚“°§Ð ¦6Æ72ôÆÅ7GVFVçG4Æ—7E67&VVå7FFRW‡FVæG27FFSÄÆÅ7GVFVçG4Æ—7E67&VVãâ°¢f–æÂöF—&V7F÷'•&öf–ÆSÔf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–C°¢7G&–ær÷6VÆV7FVD6Æ74f–ÇFW"ÒtÆÂ6Æ76W2s°¢&ööÂöW‡÷'F–ætW†6VÂÒfÇ6S°¢7G&–æröW‡÷'E&öw&W72Òrs° ¢f–æÂÆ—7CÅ7G&–æsâö6Æ76W2Ò°¢tÆÂ6Æ76W2rÀ¢ââäÆ—7BævVæW&FRƒ"Â†–æFW‚’Óât6Æ72G¶–æFW‚²Òr’À¢Ó°  ¢fö–Bö÷VäFE7GVFVçDF–Æör‚’°¢f–æÂ÷&–v–å&öf–ÆSÔf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–C°¢f–æÂæÖT7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢f–æÂ&VçD7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢f–æÂ&öÆÄ7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢f–æÂ6öçF7D7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢f–æÂFG&W747G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢f–æÂ–ä7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢f–æÂ6÷VçG'”7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢t–æF–r“°¢f–æÂ7FFT7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢f–æÂF—7G&–7D7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢f–æÂFÖ—76–öäFFT7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢rG´FFUF–ÖRææ÷r‚’æF—ÒòG´FFUF–ÖRææ÷r‚’æÖöçF‡ÒòG´FFUF–ÖRææ÷r‚’ç–V'Òr“°¢f–æÂFö$7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢7G&–ær6VÆV7FVD6Æ72Ò÷6VÆV7FVD6Æ74f–ÇFW"ÓÒtÆÂ6Æ76W2ròt6Æ72r¢÷6VÆV7FVD6Æ74f–ÇFW#°¢7G&–ær†÷7FVÄf6–Æ—G’Òtæòs°¢Æ—7CÆ–çCãò6VÆV7FVE†÷Fô'—FW3°¢&ööÂ—56f–ærÒfÇ6S° ¢6†÷tF–Æör€¢6öçFW‡C¢6öçFW‡BÀ¢&'&–W$F—6Ö—76–&ÆS¢—56f–ærÀ¢'V–ÆFW#¢†F–Æöt6öçFW‡B’µv–æF÷w4V&æ6RçvF6‚†F–Æöt6öçFW‡B“°¢&WGW&â7FFVgVÄ'V–ÆFW"€¢'V–ÆFW#¢†6öçFW‡BÂ6WDFÆu7FFR’µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢&WGW&âÆW'DF–Æör€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc$33B’’À¢6†S¢&÷VæFVE&V7FævÆT&÷&FW"†&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒB’’À¢F—FÆS¢&÷r€¢6†–ÆG&Vã¢°¢–6öâ„–6öç2çW'6öåöFEöÇEóÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcƒƒB’’Â6—¦S¢#"’À¢6—¦VD&÷‚‡v–GFƒ¢’À¢FW‡B‚tFBæWr7GVFVçBrÂ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’ÂföçE6—¦S¢rÂföçEvV–v‡C¢föçEvV–v‡Bæ&öÆB’’À¢ÒÀ¢’À¢6öçFVçC¢6—¦VD&÷‚€¢v–GFƒ¢S#À¢6†–ÆC¢6–ævÆT6†–ÆE67&öÆÅf–Wr€¢6†–ÆC¢6öÇVÖâ€¢Ö–ä†—56—¦S¢Ö–ä†—56—¦RæÖ–âÀ¢6†–ÆG&Vã¢°¢&÷r€¢6†–ÆG&Vã¢°¢W‡æFVB€¢6†–ÆC¢G&÷F÷vä'WGFöäf÷&Ôf–VÆCÅ7G&–æsâ€¢fÇVS¢6VÆV7FVD6Æ72À¢G&÷F÷vä6öÆ÷#¢v–æF÷w4V&æ6Rç&W6öÇfR†6öç7B6öÆ÷"ƒ„dcc$33B’’À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢ö–çWDFV6÷&F–öâ‚t6Æ72r’À¢—FV×3¢ö6Æ76W2çv†W&R‚‡fÇVR’ÓâfÇVRÒtÆÂ6Æ76W2r’æÖ‚‡fÇVR’ÓâG&÷F÷väÖVçT—FVÓÅ7G&–æsâ‡fÇVS¢fÇVRÂ6†–ÆC¢FW‡B‡fÇVR’’’çFôÆ—7B‚’À¢öä6†ævVC¢‡fÇVR’°¢–b‡fÇVRÒçVÆÂ’6WDFÆu7FFR‚‚’Óâ6VÆV7FVD6Æ72ÒfÇVR“°¢ÒÀ¢’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB€¢6†–ÆC¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢&öÆÄ7G&ÂÀ¢–çWDf÷&ÖGFW'3¢´f–ÇFW&–æuFW‡D–çWDf÷&ÖGFW"æF–v—G4öæÇ•ÒÀ¢¶W–&ö&EG—S¢FW‡D–çWEG—RæçVÖ&W"À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢ö–çWDFV6÷&F–öâ‚u&öÆÂæò¢r’À¢’À¢’À¢ÒÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢FW‡Df–VÆB†6öçG&öÆÆW#¢æÖT7G&ÂÂ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’ÂFV6÷&F–öã¢ö–çWDFV6÷&F–öâ‚u7GVFVçBgVÆÂæÖR¢r’’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢FW‡Df–VÆB†6öçG&öÆÆW#¢&VçD7G&ÂÂ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’ÂFV6÷&F–öã¢ö–çWDFV6÷&F–öâ‚%&VçBw2òwV&F–âæÖR¢"’’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢6öçF7D7G&ÂÀ¢¶W–&ö&EG—S¢FW‡D–çWEG—Rç†öæRÀ¢–çWDf÷&ÖGFW'3¢°¢f–ÇFW&–æuFW‡D–çWDf÷&ÖGFW"æF–v—G4öæÇ’À¢ÆVæwF„Æ–Ö—F–æuFW‡D–çWDf÷&ÖGFW"ƒ’À¢ÒÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢ö–çWDFV6÷&F–öâ‚t6öçF7Bæò¢r’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢G&÷F÷vä'WGFöäf÷&Ôf–VÆCÅ7G&–æsâ€¢fÇVS¢†÷7FVÄf6–Æ—G’À¢G&÷F÷vä6öÆ÷#¢v–æF÷w4V&æ6Rç&W6öÇfR†6öç7B6öÆ÷"ƒ„dcc$33B’’À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢ö–çWDFV6÷&F–öâ‚t†÷7FVÂf6–Æ—G’r’À¢—FV×3¢6öç7B°¢G&÷F÷väÖVçT—FVÒ‡fÇVS¢tæòrÂ6†–ÆC¢FW‡B‚t†÷7FVÂf6–Æ—G“¢æòr’’À¢G&÷F÷väÖVçT—FVÒ‡fÇVS¢u–W2rÂ6†–ÆC¢FW‡B‚t†÷7FVÂf6–Æ—G“¢–W2r’’À¢ÒÀ¢öä6†ævVC¢‡fÇVR’°¢–b‡fÇVRÒçVÆÂ’6WDFÆu7FFR‚‚’Óâ†÷7FVÄf6–Æ—G’ÒfÇVR“°¢ÒÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢FW‡Df–VÆB†6öçG&öÆÆW#¢FG&W747G&ÂÂ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’ÂFV6÷&F–öã¢ö–çWDFV6÷&F–öâ‚tFG&W72r’’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢–æF–FG&W74f–VÆG2†6÷VçG'“¢6÷VçG'”7G&ÂÂ7FFS¢7FFT7G&ÂÂF—7G&–7C¢F—7G&–7D7G&ÂÂVæ&ÆVC¢—56f–ær’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢&÷r€¢6†–ÆG&Vã¢°¢W‡æFVB†6†–ÆC¢FW‡Df–VÆB†6öçG&öÆÆW#¢–ä7G&ÂÂ¶W–&ö&EG—S¢FW‡D–çWEG—RæçVÖ&W"Â–çWDf÷&ÖGFW'3¢÷7FÅ–ä–çWDf÷&ÖGFW'2Â7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’ÂFV6÷&F–öã¢ö–çWDFV6÷&F–öâ‚u”â6öFRr’’’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB†6†–ÆC¢v–æF÷w4FFTöd&—'F„f–VÆB†6öçG&öÆÆW#¢FÖ—76–öäFFT7G&ÂÂ—4&—'F„FFS¢fÇ6RÂ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’ÂFV6÷&F–öã¢ö–çWDFV6÷&F–öâ‚tFÖ—76–öâFFRr’’’À¢ÒÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢v–æF÷w4FFTöd&—'F„f–VÆB†6öçG&öÆÆW#¢Fö$7G&ÂÂ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’ÂFV6÷&F–öã¢ö–çWDFV6÷&F–öâ‚tFFRöb&—'F‚„DBôÔÒõ•••’’r’’À¢ÒÀ¢’À¢’À¢’À¢7F–öç3¢°¢÷WFÆ–æVD'WGFöâæ–6öâ€¢7G–ÆS¢÷WFÆ–æVD'WGFöâç7G–ÆTg&öÒ‡6–FS¢&÷&FW%6–FR†6öÆ÷#¢6VÆV7FVE†÷Fô'—FW2ÒçVÆÂò6öç7B6öÆ÷"ƒ„dcƒƒB’¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2æw&W’’’’À¢öå&W76VC¢—56f–æròçVÆÂ¢‚’7–æ2°¢f–æÂ–6¶W"Ò–ÖvU–6¶W"‚“°¢f–æÂ–ÖvRÒv—B–6¶W"ç–6´–ÖvR‡6÷W&6S¢–ÖvU6÷W&6RævÆÆW'’Â–ÖvUVÆ—G“¢s“°¢–b†–ÖvRÓÒçVÆÂ’&WGW&ã°¢G'’°¢òòt”âÓ3¢&WW6RF†RW†—7F–æröffÆ–æR÷'G&—BVæv–æRà¢f–æÂ'—FW2Òv—B–ÖvRç&VD4'—FW2‚“°¢f–æÂ÷'G&—BÒv—B6ö×WFR€¢Fö7VÖVçE&ö6W76–ætVæv–æRç÷'G&—EWÆöBÀ¢Å7G&–ærÂG–æÖ–3ç²v'—FW2s¢V–çC„Æ—7Bæg&öÔÆ—7B†'—FW2—ÒÀ¢“°¢–b‚F–Æöt6öçFW‡BæÖ÷VçFVB’&WGW&ã°¢6WDFÆu7FFR‚‚’Óâ6VÆV7FVE†÷Fô'—FW2Ò÷'G&—E²v÷F–Ö—¦VBuÒ2V–çC„Æ—7B“°¢Òöâf÷&ÖDW†6WF–öâ6F6‚†R’°¢–b‚F–Æöt6öçFW‡BæÖ÷VçFVB’&WGW&ã°¢66fföÆDÖW76VævW"æöb†F–Æöt6öçFW‡B’ç6†÷u6æ6´&"…6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B†RæÖW76vR’À¢’“°¢Ò6F6‚…ò’°¢–b‚F–Æöt6öçFW‡BæÖ÷VçFVB’&WGW&ã°¢66fföÆDÖW76VævW"æöb†F–Æöt6öçFW‡B’ç6†÷u6æ6´&"…6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢6öç7BFW‡B‚u†÷Fò&ö6W72æ†’†ò–âFö÷7&–ÖvR6VÆV7B¶&V–ââr’À¢’“°¢Ð¢ÒÀ¢–6öã¢–6öâ‡6VÆV7FVE†÷Fô'—FW2ÒçVÆÂò–6öç2æ6†V6µö6—&6ÆR¢–6öç2æFEö÷†÷Fõö÷WFÆ–æVBÂ6öÆ÷#¢6VÆV7FVE†÷Fô'—FW2ÒçVÆÂò6öç7B6öÆ÷"ƒ„dcƒƒB’¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSs’’À¢Æ&VÃ¢FW‡B‡6VÆV7FVE†÷Fô'—FW2ÒçVÆÂòu†÷Fò&VG’r¢uWÆöB†÷FòrÂ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢6VÆV7FVE†÷Fô'—FW2ÒçVÆÂò6öç7B6öÆ÷"ƒ„dcƒƒB’¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSs’’’À¢’À¢FW‡D'WGFöâ€¢öå&W76VC¢—56f–æròçVÆÂ¢‚’Óâæf–vF÷"ç÷†F–Æöt6öçFW‡B’À¢6†–ÆC¢FW‡B‚t6æ6VÂrÂ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æw&W’’’’À¢’À¢VÆWfFVD'WGFöâ€¢7G–ÆS¢VÆWfFVD'WGFöâç7G–ÆTg&öÒ€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Rç&–Ö'’À¢’À¢öå&W76VC¢—56f–æp¢òçVÆÀ¢¢‚’7–æ2°¢–b†—56f–ær’&WGW&ã°¢f–æÂæÖRÒæÖT7G&ÂçFW‡BçG&–Ò‚“°¢f–æÂ&VçBÒ&VçD7G&ÂçFW‡BçG&–Ò‚“°¢f–æÂ&öÆÂÒ&öÆÄ7G&ÂçFW‡BçG&–Ò‚“°¢f–æÂ6öçF7BÒ6öçF7D7G&ÂçFW‡BçG&–Ò‚“° ¢f–æÂ&öÆÄçVÖ&W"Ò–çBçG'•'6R‡&öÆÂ“°¢–b†æÖRæ—4V×G’ÇÀ¢&VtW‡‡"uå³Ó•Ò²Br’æ†4ÖF6‚‡&öÆÂ’ÇÀ¢&öÆÄçVÖ&W"ÓÒçVÆÂÇÂ&öÆÄçVÖ&W"ÃÒÇÂ6öçF7Bæ—4V×G’’°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B€¢tæÖRÂ&VçBôwV&F–âÂfÆ–B&öÆÂæòW"6öçF7B¦&ö÷&’†’rÀ¢’À¢’À¢“°¢&WGW&ã°¢Ð ¢–b‚&VtW‡‡"uå³Ó•×³ÒBr’æ†4ÖF6‚†6öçF7B’’°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B‚t6öçF7BçVÖ&W"ÖV–âW†7FÇ’F–v—G2FÆV–ââr’À¢’À¢“°¢&WGW&ã°¢Ð ¢òò¶VWF†RW†—7F–ær6öçF7BÖçVÖ&W"W'&÷"&–÷&—G’à¢–b‡&VçBæ—4V×G’’°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"…6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢6öç7BFW‡B‚u&VçBôwV&F–âæÖR&†&æ¦&ö÷&’†’âr’À¢’“°¢&WGW&ã°¢Ð ¢f–æÂ–ä6öFRÒ–ä7G&ÂçFW‡BçG&–Ò‚“°¢–b‡–ä6öFRæ—4æ÷DV×G’bb&VtW‡‡"uå³Ó•×³gÒBr’æ†4ÖF6‚‡–ä6öFR’’°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"…6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢6öç7BFW‡B‚u”â6öFRÖV–âW†7FÇ’bF–v—G2FÆV–ââr’À¢’“°¢&WGW&ã°¢Ð ¢òòfÆ–FFR&VÂw&Vv÷&–â6ÆVæF"FFRà¢f–æÂFFUfÇVRÒFÖ—76–öäFFT7G&ÂçFW‡BçG&–Ò‚“°¢f–æÂ'G2Ò&VtW‡‡"uâ…ÆG³Ã'Ò’ò…ÆG³Ã'Ò’ò…ÆG³GÒ’Br’æf—'7DÖF6‚†FFUfÇVR“°¢f–æÂF’Ò'G2ÓÒçVÆÂò¢–çBç'6R‡'G5³Ò“°¢f–æÂÖöçF‚Ò'G2ÓÒçVÆÂò¢–çBç'6R‡'G5³%Ò“°¢f–æÂ–V"Ò'G2ÓÒçVÆÂò¢–çBç'6R‡'G5³5Ò“°¢f–æÂ'6VDFFRÒ'G2ÓÒçVÆÂòçVÆÂ¢FFUF–ÖRçWF2‡–V"ÂÖöçF‚ÂF’“°¢–b‡'6VDFFRÓÒçVÆÂÇÂ'6VDFFRç–V"Ò–V"ÇÀ¢'6VDFFRæÖöçF‚ÒÖöçF‚ÇÂ'6VDFFRæF’ÒF’ÇÂ–V"Â“’°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"…6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢6öç7BFW‡B‚ufÆ–BFÖ—76–öâFFR„DBôÔÒõ•••’’FÆV–ââr’À¢’“°¢&WGW&ã°¢Ð ¢f–æÂ&—'F…FW‡BÒFö$7G&ÂçFW‡BçG&–Ò‚“°¢f–æÂ&—'F„FFRÒ'6UW'6öä&—'F„FFR†&—'F…FW‡B“°¢–b†&—'F…FW‡Bæ—4æ÷DV×G’bb†&—'F„FFRÓÒçVÆÂÇÀ¢&—'F„FFRç–V"Â“ÇÂ&—'F„FFRæ—4gFW"„FFUF–ÖRææ÷r‚’’ÇÀ¢&—'F„FFRæ—4gFW"‡'6VDFFR’’’°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6öç7B6æ6´&"†6öçFVçC¢FW‡B‚tVçFW"fÆ–BFFRöb&—'F‚&Vf÷&RFÖ—76–öââr’’“°¢&WGW&ã°¢Ð ¢7G&–æræ÷&ÖÆ—¦U&öÆÂ…7G&–ærfÇVR’°¢f–æÂ6ÆVæVBÒfÇVRçG&–Ò‚“°¢f–æÂçVÖ&W"Ò–çBçG'•'6R†6ÆVæVB“° ¢–b†çVÖ&W"ÒçVÆÂ’°¢&WGW&âçVÖ&W"çFõ7G&–ær‚“°¢Ð ¢&WGW&â6ÆVæVBçFôÆ÷vW$66R‚“°¢Ð ¢6WDFÆu7FFR‚‚’Óâ—56f–ærÒG'VR“° ¢òòöæRW&ÖæVçB7GVFVçB–FVçF—G“ ¢òò6Æ72²&öÆÂóóÆÂW6RF†R4ÔRFö7VÖVçB”Bà¢f–æÂæ÷&ÖÆ—¦VDæWu&öÆÂÒæ÷&ÖÆ—¦U&öÆÂ‡&öÆÄçVÖ&W"çFõ7G&–ær‚’“°¢f–æÂFö4–BÒrG·6VÆV7FVD6Æ77Õõ&öÆÅòFæ÷&ÖÆ—¦VDæWu&öÆÂs°¢f–æÂ7GVFVçE&VbÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6P¢æ6öÆÆV7F–öâ‚w7GVFVçG5öF—&V7F÷'’r’æFö2†Fö4–B“°¢f–æÂÆö6Å†÷FòÒ6VÆV7FVE†÷Fô'—FW2ÓÒçVÆÂòrr¢v–æF÷w566†ööÄ–ÖvT66†RæFFW&Â‡6VÆV7FVE†÷Fô'—FW2“°¢7G&–ærf–æÅ†÷FõW&ÂÒÆö6Å†÷Fó°¢&ööÂG&—fU6fVBÒfÇ6S° ¢G'’°¢òòGWÆ–6FR&÷FV7F–öã ¢òòÂÂÂ¶ò6ÖR&öÆÂÖæ¦–Vvà ¢òò6æöæ–6Â”BÆöö·Wfö–G2gVÆÂÖ6Æ7266âà¢f–æÂÇ&VG”W†—7G2Ò†v—B7GVFVçE&VbævWB‚’’æW†—7G3° ¢–b†Ç&VG”W†—7G2’°¢6WDFÆu7FFR‚‚’Óâ—56f–ærÒfÇ6R“° ¢–b‚Ö÷VçFVB’&WGW&ã° ¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2æ÷&ævT66VçB’À¢6öçFVçC¢FW‡B€¢rG6VÆV7FVD6Æ72ÖR&öÆÂG&öÆÂÇ&VG’W†—7B¶'F†’rÀ¢’À¢’À¢“°¢&WGW&ã°¢Ð ¢f–æÂ67&—EW&ÂÐ¢v—B÷v–æF÷w4vöövÆU67&—EW&Â‡&WV—&VC¢fÇ6R“° ¢–b‡67&—EW&Âæ—4æ÷DV×G’’°¢f–æÂ&6ScD–ÖvRÐ¢6VÆV7FVE†÷Fô'—FW2ÒçVÆÀ¢ò&6ScDVæ6öFR‡6VÆV7FVE†÷Fô'—FW2¢¢rs° ¢f–æÂ&W7öç6RÒv—Bv–æF÷w4&6¶VæD'&–FvRç÷7B€¢W&’ç'6R‡67&—EW&Â’À¢†VFW'3¢°¢t6öçFVçBÕG—Rs ¢wFW‡B÷Æ–ã¶6†'6WC×WFbÓ‚rÀ¢ÒÀ¢&öG“¢§6öäVæ6öFR‡°¢v7F–öâs¢vFE÷7GVFVçBrÀ¢væÖRs¢æÖRÀ¢w&VçDæÖRs¢&VçBÀ¢w7GVFVçD6Æ72s¢6VÆV7FVD6Æ72À¢w&öÆÂs¢æ÷&ÖÆ—¦VDæWu&öÆÂÀ¢v6öçF7Bs¢6öçF7BÀ¢w†÷Fô&6ScBs¢&6ScD–ÖvRÀ¢w†÷FôÖ–ÖUG—Rs¢6VÆV7FVE†÷Fô'—FW2ÓÒçVÆÀ¢òv–ÖvRö§Vrp¢¢‡6VÆV7FVE†÷Fô'—FW2æf—'7BÓÒ3ròv–ÖvR÷ærr¢v–ÖvRö§Vrr’À¢v†÷7FVÄf6–Æ—G’s¢†÷7FVÄf6–Æ—G’À¢vFG&W72s¢FG&W747G&ÂçFW‡BçG&–Ò‚’À¢v6÷VçG'’s¢6÷VçG'”7G&ÂçFW‡BçG&–Ò‚’À¢vF—7G&–7Bs¢F—7G&–7D7G&ÂçFW‡BçG&–Ò‚’À¢w7FFRs¢7FFT7G&ÂçFW‡BçG&–Ò‚’À¢w–ä6öFRs¢–ä7G&ÂçFW‡BçG&–Ò‚’À¢v¦ö–æ–ætFFRs ¢FÖ—76–öäFFT7G&ÂçFW‡BçG&–Ò‚’À¢vFFTöd&—'F‚s¢Fö$7G&ÂçFW‡BçG&–Ò‚’À¢Ò’À¢“° ¢–b‡&W7öç6Rç7FGW46öFRÒ#’°¢F‡&÷rW†6WF–öâ€¢tvöövÆR6fRf–ÆVC¢G·&W7öç6Rç7FGW46öFWÒrÀ¢“°¢Ð ¢f–æÂ&W7öç6T§6öâÐ¢ÖÅ7G&–ærÂG–æÖ–3âæg&öÒ€¢§6öäFV6öFR‡&W7öç6Ræ&öG’’À¢“° ¢–b‡&W7öç6T§6öå²w7V66W72uÒÒG'VR’°¢F‡&÷rW†6WF–öâ€¢&W7öç6T§6öå²vÖW76vRuÒóð¢u7GVFVçB6fRf–ÆVBrÀ¢“°¢Ð ¢G&—fU6fVBÒ&W7öç6T§6öå²v6Æ÷VE7–æ5VæF–æruÒÒG'VS° ¢–b‡&W7öç6T§6öå²w†÷FõW&ÂuÒÒçVÆÂ’°¢f–æÅ†÷FõW&ÂÐ¢&W7öç6T§6öå²w†÷FõW&ÂuÒçFõ7G&–ær‚“°¢Ð¢Ð ¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÖ÷&–v–å&öf–ÆR’F‡&÷r7FFTW'&÷"‚u66†ööÂ6†ævVBâ&V÷Vâ7GVFVçBVçG'’âr“°¢f–æÂV–D6öæf–u&VbÒ÷FW7E7GVFVçEV–D6öæf–u&Vb‚“°¢f–æÂV–D6öæf–t&Vf÷&RÒ†v—BV–D6öæf–u&VbævWB‚’’æFF‚“°¢f–æÂV–DVæ&ÆVBÒV–D6öæf–t&Vf÷&Sõ²vÖ7FW$Væ&ÆVBuÒÓÒG'VS°¢f–æÂV–DæW‡DçVÖ&W"Ò‡V–D6öæf–t&Vf÷&Sõ²væW‡DçVÖ&W"uÒ2çVÓò“òçFô–çB‚’óò°¢f–æÂ76–væVEFW7EV–BÒV–DVæ&ÆV@¢òöf÷&ÖEFW7E7GVFVçEV–B€¢V–D6öæf–t&Vf÷&Sõ²w&Vf—‚uÓòçFõ7G&–ær‚’óòuDU5BÒrÀ¢‡V–D6öæf–t&Vf÷&Sõ²wFF–æruÒ2çVÓò“òçFô–çB‚’óòbÀ¢V–DæW‡DçVÖ&W"¢¢çVÆÃ°¢f–æÂ&F6‚Òf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ&F6‚‚“°¢òòFöÖ–26ö×&RÖæBÖ–ç6W'C¢æWfW"÷fW'w&—FR6Æ72µ&öÆÂà¢&F6‚ç&WV—&UVæ6†ævVB‡7GVFVçE&VbÂçVÆÂ“°¢–b‡V–DVæ&ÆVB’°¢òò÷F–öæÂT”BÆÆö6F–öâ6öÖÖ—G2v—F‚F†R7GVFVçBà¢&F6‚ç&WV—&UVæ6†ævVB‡V–D6öæf–u&VbÂV–D6öæf–t&Vf÷&R“°¢&F6‚ç6WB‡V–D6öæf–u&VbÂ°¢væW‡DçVÖ&W"s¢V–DæW‡DçVÖ&W"²À¢vÆ7D—77VVEV–Bs¢76–væVEFW7EV–BÀ¢wWFFVDBs¢f–VÆEfÇVRç6W'fW%F–ÖW7F×‚’À¢ÒÂ6öç7B6WD÷F–öç2†ÖW&vS¢G'VR’“°¢Ð¢&F6‚ç6WB‡7GVFVçE&VbÂ°¢–b†76–væVEFW7EV–BÒçVÆÂ’ââç°¢÷FW7E7GVFVçEV–Df–VÆC¢76–væVEFW7EV–BÀ¢w7GVFVçEV–EFW7D76–væVDBs¢f–VÆEfÇVRç6W'fW%F–ÖW7F×‚’À¢ÒÀ¢vÖö&–ÆU7F&ÆT–Bs¢66†ööÅW'6öä–FVçF—G’ææWtvVæW&F–öâ‚’À¢væÖRs¢æÖRÀ¢w&VçDæÖRs¢&VçBÀ¢v6Æ72s¢6VÆV7FVD6Æ72À¢w&öÆÄæòs¢æ÷&ÖÆ—¦VDæWu&öÆÂÀ¢w&VçD6öçF7Bs¢6öçF7BÀ¢w†÷FõW&Âs¢f–æÅ†÷FõW&ÂÀ¢v†÷7FVÄf6–Æ—G’s¢†÷7FVÄf6–Æ—G’À¢vFG&W72s¢FG&W747G&ÂçFW‡BçG&–Ò‚’À¢w–ä6öFRs¢–ä7G&ÂçFW‡BçG&–Ò‚’À¢v6÷VçG'’s¢6÷VçG'”7G&ÂçFW‡BçG&–Ò‚’À¢vF—7G&–7Bs¢F—7G&–7D7G&ÂçFW‡BçG&–Ò‚’À¢w7FFRs¢7FFT7G&ÂçFW‡BçG&–Ò‚’À¢v¦ö–æ–ætFFRs ¢FÖ—76–öäFFT7G&ÂçFW‡BçG&–Ò‚’À¢vFFTöd&—'F‚s¢Fö$7G&ÂçFW‡BçG&–Ò‚’À¢v7&VFVDBs¢f–VÆEfÇVRç6W'fW%F–ÖW7F×‚’À¢wWFFVDBs¢f–VÆEfÇVRç6W'fW%F–ÖW7F×‚’À¢Ò“°¢v—B&F6‚æ6öÖÖ—B‚“° ¢–b‚Ö÷VçFVB’&WGW&ã° ¢æf–vF÷"ç÷†F–Æöt6öçFW‡B“° ¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢G&—fU6fV@¢ò6öç7B6öÆ÷"ƒ„dcƒƒB¢¢6öÆ÷'2æ÷&ævT66VçBÀ¢6öçFVçC¢FW‡B€¢†G&—fU6fV@¢òu7GVFVçBvöövÆR6†VWBÂG&—fRW"f—&W7F÷&RÖR6fR†òv–âp¢¢u7GVFVçB6fVBöâF†—22â6Æ÷VB7–æ2VæF–ærâr’°¢†76–væVEFW7EV–BÒçVÆÀ¢òrFW7BT”C¢F76–væVEFW7EV–Bp¢¢rr’À¢’À¢’À¢“°¢6WE7FFR‚‚’Óâ÷6VÆV7FVD6Æ74f–ÇFW"Ò6VÆV7FVD6Æ72“°¢Ò6F6‚†R’°¢–b†F–Æöt6öçFW‡BæÖ÷VçFVB’6WDFÆu7FFR‚‚’Óâ—56f–ærÒfÇ6R“° ¢–b‚Ö÷VçFVB’&WGW&ã° ¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B€¢u7GVFVçB6fRW'&÷#¢FRrÀ¢’À¢’À¢“°¢Ð¢ÒÀ¢6†–ÆC¢FW‡B€¢—56f–æròu6f–ærâââr¢u6fR7GVFVçBrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢çVÆÂ’À¢’À¢’À¢ÒÀ¢“°¢ÒÀ¢“°¢ÒÀ¢“°¢Ð ¢–çWDFV6÷&F–öâö–çWDFV6÷&F–öâ…7G&–ær†–çB’°¢&WGW&â–çWDFV6÷&F–öâ€¢†–çEFW‡C¢†–çBÀ¢†–çE7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3’À¢föçE6—¦S¢ãRÀ¢’À¢f–ÆÆVC¢G'VRÀ¢f–ÆÄ6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcCs2’’À¢6öçFVçEFF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2€¢†÷&—¦öçFÃ¢2À¢fW'F–6Ã¢2À¢’À¢Væ&ÆVD&÷&FW#¢÷WFÆ–æT–çWD&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ’À¢&÷&FW%6–FS¢&÷&FW%6–FR€¢6öÆ÷#¢v–æF÷w4V&æ6Rç&W6WCÓÖçVÆÃõv–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FR’çv—F„÷6—G’ƒãSR“¥v–æF÷w4V&æ6Ræ66VçBçv—F…fÇVW2†Ç†¢ã3‚’À¢’À¢’À¢fö7W6VD&÷&FW#¢÷WFÆ–æT–çWD&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ’À¢&÷&FW%6–FS¢&÷&FW%6–FR€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷"ƒ„dcƒƒB’’À¢v–GFƒ¢ãRÀ¢’À¢’À¢&÷&FW#¢÷WFÆ–æT–çWD&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ’À¢&÷&FW%6–FS¢&÷&FW%6–FRææöæRÀ¢’À¢“°¢Ð  ¢gWGW&SÇfö–CâöW‡÷'DW†6VÂ‚’7–æ2°¢–b…öW‡÷'F–ætW†6VÂ’&WGW&ã°¢f–æÂF"Òf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6S°¢f–æÂ66†ööÂÒF"æ7F—fU&öf–ÆT–FVçF—G•²w66†ööÅ7–æ4–BuÓòçFõ7G&–ær‚’óòrs°¢f–æÂ6VÆV7FVBÒ÷6VÆV7FVD6Æ74f–ÇFW#°¢fö–B6†V6µ66†ööÂ‚’°¢–b†F"æ7F—fU&öf–ÆT–BÒöF—&V7F÷'•&öf–ÆRÇÂ†F"æ7F—fU&öf–ÆT–FVçF—G•²w66†ööÅ7–æ4–BuÓòçFõ7G&–ær‚’óòrr’Ò66†ööÂ’F‡&÷r7FFTW'&÷"‚u66†ööÂ6†ævVBâ&V÷VâF†RF—&V7F÷'’âr“°¢Ð¢6WE7FFR‚‚’²öW‡÷'F–ætW†6VÂÒG'VS²öW‡÷'E&öw&W72Òu&W&–ærW†6VÎ(
bs²Ò“°¢G'’°¢6†V6µ66†ööÂ‚“°¢f–æÂ6æ6†÷BÒv—BF"æ6öÆÆV7F–öâ‚w7GVFVçG5öF—&V7F÷'’r’ævWB‚“°¢6†V6µ66†ööÂ‚“°¢f–æÂ&÷w2Ò6æ6†÷BæFö72æÖ‚†B’Óâ²v–Bs¢Bæ–BÂââæBæFF‚—Ò’çv†W&R‚‡"’Óâ6VÆV7FVBÓÒtÆÂ6Æ76W2rÇÂ%²v6Æ72uÒÓÒ6VÆV7FVB’çFôÆ—7B‚“°¢–b‡&÷w2æ—4V×G’’F‡&÷r7FFTW'&÷"‚tæò7GVFVçG2FòW‡÷'Bâr“°¢f–æÂÆö6F–öâÒv—BW†6VÅöf–ÆRævWE6fTÆö6F–öâ‡7VvvW7FVDæÖS¢u7GVFVçG5òG·6VÆV7FVBç&WÆ6TÆÂ‚rrÂuòr—Òç†Ç7‚rÂ66WFVEG—Tw&÷W3¢6öç7B¶W†6VÅöf–ÆRå…G—Tw&÷W†Æ&VÃ¢tW†6VÂv÷&¶&öö²rÆW‡FVç6–öç3¥²w†Ç7‚uÒ•Ò“°¢–b†Æö6F–öâÓÒçVÆÂ’&WGW&ã°¢6†V6µ66†ööÂ‚“°¢f–æÂ'—FW2Òv—B7GVFVçDW†6VÄW‡÷'Bæ'V–ÆB‡66†ööÄ–C§66†ööÂÂ7GVFVçG3§&÷w2Â–ÖvU&VFW#§66†ööÄ–ÖvT'—FW2Â6†V6µ66†ööÃ¦6†V6µ66†ööÂÀ¢&öw&W73¢†FöæRÇF÷FÂ’²–b†Ö÷VçFVB’6WE7FFR‚‚’ÓâöW‡÷'E&öw&W72ÒtW‡÷'F–ærFFöæRòGF÷FÂr“²Ò“°¢6†V6µ66†ööÂ‚“°¢v—BW†6VÅöf–ÆRå„f–ÆRæg&öÔFF†'—FW2ÆÖ–ÖUG—S¢vÆ–6F–öâ÷fæBæ÷Vç†ÖÆf÷&ÖG2Ööff–6VFö7VÖVçBç7&VG6†VWFÖÂç6†VWBrÆæÖS¢u7GVFVçG2ç†Ç7‚r’ç6fUFò†Æö6F–öâçF‚“°¢–b†Ö÷VçFVB’66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"†6öç7B6æ6´&"†6öçFVçC¥FW‡B‚tW†6VÂ6fVBâf–Æ&ÆR7GVFVçB†÷F÷2&RVÖ&VFFVC²Ö—76–ær†÷F÷2&RÆ&VÆÆVBâr’’“°¢Ò6F6‚†R’²–b†Ö÷VçFVB’66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"…6æ6´&"†6öçFVçC¥FW‡B‚rFRr’’“²Ð¢f–æÆÇ’²–b†Ö÷VçFVB’6WE7FFR‚‚’ÓâöW‡÷'F–ætW†6VÂÒfÇ6R“²Ð¢Ð ¢Æ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâ÷7GVFVçDW†Õ&W7VÇG2ÒÄÖÅ7G&–ærÂG–æÖ–3ãåµÓ°¢&ööÂ÷7GVFVçDW†Õ&W7VÇG4ÆöF–ærÒG'VS° ¢÷fW'&–FP¢fö–B–æ—E7FFR‚’°¢7WW"æ–æ—E7FFR‚“°¢÷v&Õ7GVFVçDW†Õ&W7VÇG2‚“°¢Ð ¢gWGW&SÇfö–Câ÷v&Õ7GVFVçDW†Õ&W7VÇG2‚’7–æ2°¢G'’°¢f–æÂ66†VBÒôW†Ô6VçFW$FF66†Rç6æ6†÷Df÷$7W'&VçE66†ööÃ°¢f–æÂ6æ6†÷BÒ66†VBóòv—BôW†Ô6VçFW$FF66†Rç&Vg&W6‚‚“°¢–b‚Ö÷VçFVB’&WGW&ã°¢6WE7FFR‚‚’°¢÷7GVFVçDW†Õ&W7VÇG2Ð¢Æ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâæg&öÒ‡6æ6†÷Bç&W7VÇG2“°¢÷7GVFVçDW†Õ&W7VÇG4ÆöF–ærÒfÇ6S°¢Ò“°¢Ò6F6‚†R’°¢FV'Vu&–çB‚u7GVFVçB&W7VÇB&VÆöBv&æ–æs¢FRr“°¢–b‚Ö÷VçFVB’&WGW&ã°¢6WE7FFR‚‚’Óâ÷7GVFVçDW†Õ&W7VÇG4ÆöF–ærÒfÇ6R“°¢Ð¢Ð ¢7G&–æröæ÷&ÖÆ—¦U7GVFVçE&öÆÂ†G–æÖ–2fÇVR’°¢f–æÂ&rÒfÇVSòçFõ7G&–ær‚’çG&–Ò‚’óòrs°¢f–æÂçVÖ&W"Ò–çBçG'•'6R‡&r“°¢&WGW&âçVÖ&W#òçFõ7G&–ær‚’óò&rçFôÆ÷vW$66R‚“°¢Ð ¢–çB÷7GVFVçD6Æ74çVÖ&W"†G–æÖ–2fÇVR’°¢f–æÂ&rÒfÇVSòçFõ7G&–ær‚’óòrs°¢&WGW&â–çBçG'•'6R‡&rç&WÆ6TÆÂ…&VtW‡‡"uµãÓ•Òr’Ârr’’óò°¢Ð ¢7G&–ær÷7GVFVçDF—&V7F÷'”–FVçF—G’„ÖÅ7G&–ærÂG–æÖ–3â7GVFVçB’°¢f–æÂ6Æ74çVÖ&W"Ò÷7GVFVçD6Æ74çVÖ&W"‡7GVFVçE²v6Æ72uÒ“°¢f–æÂ&öÆÂÒöæ÷&ÖÆ—¦U7GVFVçE&öÆÂ‡7GVFVçE²w&öÆÄæòuÒ“° ¢–b†6Æ74çVÖ&W"âbb&öÆÂæ—4æ÷DV×G’’°¢&WGW&âv6Æ73¢F6Æ74çVÖ&W'Ç&öÆÃ¢G&öÆÂs°¢Ð ¢f–æÂæÖRÒ7GVFVçE²væÖRuÓòçFõ7G&–ær‚’çG&–Ò‚’çFôÆ÷vW$66R‚’óòrs°¢f–æÂ6öçF7BÒ‡7GVFVçE²w&VçD6öçF7BuÒóòrr¢çFõ7G&–ær‚¢ç&WÆ6TÆÂ…&VtW‡‡"uÄBr’Ârr“°¢&WGW&âvæÖS¢FæÖWÆ6öçF7C¢F6öçF7Bs°¢Ð ¢7G&–ær÷7GVFVçDF—&V7F÷'”FFR†G–æÖ–2fÇVR’°¢–b‡fÇVRÓÒçVÆÂ’&WGW&âtâôs° ¢FFUF–ÖSòFFS°¢–b‡fÇVR—2FFUF–ÖR’°¢FFRÒfÇVS°¢ÒVÇ6R–b‡fÇVR—2–çB’°¢FFRÒFFUF–ÖRæg&öÔÖ–ÆÆ—6V6öæG56–æ6TWö6‚‡fÇVR“°¢Ð ¢f–æÂ&rÒfÇVRçFõ7G&–ær‚’çG&–Ò‚“°¢–b‡&ræ—4V×G’’&WGW&âtâôs° ¢FFRóóÒFFUF–ÖRçG'•'6R‡&r“° ¢–b†FFRÓÒçVÆÂ’°¢f–æÂ6–×ÆRÒ&VtW‡‡"uâ…ÆG³Ã'Ò•²òÕÒ…ÆG³Ã'Ò•²òÕÒ…ÆG³GÒ’Br¢æf—'7DÖF6‚‡&r“°¢–b‡6–×ÆRÒçVÆÂ’°¢f–æÂF’Ò–çBçG'•'6R‡6–×ÆRæw&÷Wƒ’óòrr“°¢f–æÂÖöçF‚Ò–çBçG'•'6R‡6–×ÆRæw&÷Wƒ"’óòrr“°¢f–æÂ–V"Ò–çBçG'•'6R‡6–×ÆRæw&÷Wƒ2’óòrr“°¢–b†F’ÒçVÆÂbbÖöçF‚ÒçVÆÂbb–V"ÒçVÆÂ’°¢FFRÒFFUF–ÖR‡–V"ÂÖöçF‚ÂF’“°¢Ð¢Ð¢Ð ¢–b†FFRÓÒçVÆÂ’°¢f–æÂfW&&÷6RÒ&VtW‡€¢"uâƒó¤ÖöçÅGVWÅvVGÅF‡WÄg&—Å6GÅ7Vâ•Ç2²p¢"r„¦çÄfV'ÄÖ'Ä'ÄÖ—Ä§VçÄ§VÇÄVwÅ6WÄö7GÄæ÷gÄFV2•Ç2²p¢"r…ÆG³Ã'Ò•Ç2²…ÆG³GÒ’rÀ¢66U6Vç6—F—fS¢fÇ6RÀ¢’æf—'7DÖF6‚‡&r“° ¢–b‡fW&&÷6RÒçVÆÂ’°¢6öç7BÖöçF‡2ÒÅ7G&–ærÂ–çCç°¢v¦âs¢À¢vfV"s¢"À¢vÖ"s¢2À¢v"s¢BÀ¢vÖ’s¢RÀ¢v§Vâs¢bÀ¢v§VÂs¢rÀ¢vVrs¢‚À¢w6Ws¢’À¢vö7Bs¢À¢væ÷bs¢À¢vFV2s¢"À¢Ó°¢f–æÂÖöçF‚ÒÖöçF‡5²‡fW&&÷6Ræw&÷Wƒ’óòrr’çFôÆ÷vW$66R‚•Ó°¢f–æÂF’Ò–çBçG'•'6R‡fW&&÷6Ræw&÷Wƒ"’óòrr“°¢f–æÂ–V"Ò–çBçG'•'6R‡fW&&÷6Ræw&÷Wƒ2’óòrr“°¢–b†ÖöçF‚ÒçVÆÂbbF’ÒçVÆÂbb–V"ÒçVÆÂ’°¢FFRÒFFUF–ÖR‡–V"ÂÖöçF‚ÂF’“°¢Ð¢Ð¢Ð ¢–b†FFRÓÒçVÆÂ’&WGW&â&s° ¢&WGW&ârG¶FFRæF’çFõ7G&–ær‚’çDÆVgBƒ"Âsr—Òòp¢rG¶FFRæÖöçF‚çFõ7G&–ær‚’çDÆVgBƒ"Âsr—Òòp¢rG¶FFRç–V"çFõ7G&–ær‚’çDÆVgBƒBÂsr—Òs°¢Ð ¢ÖÅ7G&–ærÂG–æÖ–3ãòöÆFW7DW†Õ&W7VÇDf÷%7GVFVçB€¢7G&–ærFö4–BÀ¢ÖÅ7G&–ærÂG–æÖ–3â7GVFVçBÀ¢’°¢f–æÂ7GVFVçD6Æ72Ò7GVFVçE²v6Æ72uÓòçFõ7G&–ær‚’çG&–Ò‚’óòrs°¢f–æÂ&öÆÂÒöæ÷&ÖÆ—¦U7GVFVçE&öÆÂ‡7GVFVçE²w&öÆÄæòuÒ“° ¢f–æÂÖF6†W2Ò÷7GVFVçDW†Õ&W7VÇG2çv†W&R‚‡&W7VÇB’°¢–b‡&W7VÇE²v—4f–æÂuÒ×G'VR—&WGW&âfÇ6S°¢f–æÂ&W7VÇE7GVFVçD–BÒ&W7VÇE²w7GVFVçD–BuÓòçFõ7G&–ær‚’çG&–Ò‚’óòrs°¢–b‡&W7VÇE7GVFVçD–Bæ—4æ÷DV×G’bb&W7VÇE7GVFVçD–BÓÒFö4–B’°¢&WGW&âG'VS°¢Ð ¢&WGW&â‡&W7VÇE²w7GVFVçD6Æ72uÓòçFõ7G&–ær‚’çG&–Ò‚’óòrr’ÓÒ7GVFVçD6Æ72b`¢öæ÷&ÖÆ—¦U7GVFVçE&öÆÂ‡&W7VÇE²w&öÆÄæòuÒ’ÓÒ&öÆÃ°¢Ò’æÖ‚†R’ÓâÖÅ7G&–ærÂG–æÖ–3âæg&öÒ†R’’çFôÆ—7B‚“° ¢ÖF6†W2ç6÷'B€¢†Â"’Óâ†%²wF–ÖW7F×uÒ2çVÓòóò¢æ6ö×&UFò†²wF–ÖW7F×uÒ2çVÓòóò’À¢“° ¢–b†ÖF6†W2æ—4æ÷DV×G’’&WGW&âÖF6†W2æf—'7C° ¢f–æÂ7F÷&VE&W7VÇBÒ7GVFVçE²vÆ7DW†Õ&W7VÇBuÓòçFõ7G&–ær‚’çG&–Ò‚’óòrs°¢–b‡7F÷&VE&W7VÇBæ—4æ÷DV×G’’°¢&WGW&âÅ7G&–ærÂG–æÖ–3ç°¢w&W7VÇBs¢7F÷&VE&W7VÇBÀ¢vW†Ô–Bs¢7GVFVçE²w&öÖ÷F–öäW†Ô–BuÒóòrrÀ¢v—4f–æÂs¢7GVFVçE²w&öÖ÷F–öäW†Ô–BuÓòçFõ7G&–ær‚’æ—4æ÷DV×G“Ó×G'VRÀ¢vW†ÔæÖRs¢7GVFVçE²vÆ7DW†ÔæÖRuÓòçFõ7G&–ær‚’óòu&Wf–÷W2W†ÒrÀ¢wW&6VçFvRs¢7GVFVçE²vÆ7DW†ÕW&6VçFvRuÒóòÀ¢wF–ÖW7F×s¢7GVFVçE²vÆ7DW†ÕF–ÖW7F×uÒóòÀ¢Ó°¢Ð ¢&WGW&âçVÆÃ°¢Ð ¢gWGW&SÇfö–CâöFVÆWFU7GVFVçB…7G&–ærFö4–B’7–æ2°¢f–æÂ77v÷&D6öçG&öÆÆW"ÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢&ööÂö'67W&UFW‡BÒG'VS°¢&ööÂ—4ÆöF–ærÒfÇ6S°¢7G&–æsòW'&÷$ÖW76vS°¢7G&–æsòFÖ–ä&÷fÅFö¶Vã° ¢f–æÂ6öæf—&ÒÒv—B6†÷tF–ÆösÆ&ööÃâ€¢6öçFW‡C¢6öçFW‡BÀ¢&'&–W$F—6Ö—76–&ÆS¢fÇ6RÀ¢'V–ÆFW#¢†7G‚’µv–æF÷w4V&æ6RçvF6‚†7G‚“°¢&WGW&â7FFVgVÄ'V–ÆFW"€¢'V–ÆFW#¢†6öçFW‡BÂ6WDF–Æöu7FFR’µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢&WGW&âÆW'DF–Æör€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc$33B’’À¢6†S¢&÷VæFVE&V7FævÆT&÷&FW"†&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒb’’À¢F—FÆS¢&÷r€¢6†–ÆG&Vã¢°¢–6öâ„–6öç2çv&æ–æuöÖ&W%÷&÷VæFVBÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2ç&VD66VçB’’À¢6—¦VD&÷‚‡v–GFƒ¢’À¢FW‡B‚tFVÆWFR7GVFVçCòrÂ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’ÂföçE6—¦S¢‚ÂföçEvV–v‡C¢föçEvV–v‡Bæ&öÆB’’À¢ÒÀ¢’À¢6öçFVçC¢6öÇVÖâ€¢Ö–ä†—56—¦S¢Ö–ä†—56—¦RæÖ–âÀ¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B€¢t·–66‚ÖV–â—27GVFVçB¶&V6÷&B†ÖW6†¶RÆ—–RFVÆWFR¶&æ6†‡FR†–ãò–V‚v2æ†’–VvârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSs’ÂföçE6—¦S¢2’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢FW‡B‚tFÖ–â77v÷&BFÆV–ã¢rÂ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’ÂföçE6—¦S¢"’’À¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢77v÷&D6öçG&öÆÆW"À¢ö'67W&UFW‡C¢ö'67W&UFW‡BÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢–çWDFV6÷&F–öâ€¢†–çEFW‡C¢tVçFW"FÖ–â77v÷&BrÀ¢†–çE7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æw&W’’ÂföçE6—¦S¢2’À¢f–ÆÆVC¢G'VRÀ¢f–ÆÄ6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc###"’’À¢&÷&FW#¢÷WFÆ–æT–çWD&÷&FW"†&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ‚’Â&÷&FW%6–FS¢&÷&FW%6–FRææöæR’À¢7Vff—„–6öã¢–6öä'WGFöâ€¢–6öã¢–6öâ†ö'67W&UFW‡Bò–6öç2çf—6–&–Æ—G•ööfb¢–6öç2çf—6–&–Æ—G’Â6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æw&W’’Â6—¦S¢‚’À¢öå&W76VC¢‚’Óâ6WDF–Æöu7FFR‚‚’Óâö'67W&UFW‡BÒö'67W&UFW‡B’À¢’À¢’À¢’À¢–b†W'&÷$ÖW76vRÒçVÆÂ’ââå°¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢FW‡B†W'&÷$ÖW76vRÂ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2ç&VD66VçB’ÂföçE6—¦S¢"’’À¢Ð¢ÒÀ¢’À¢7F–öç3¢°¢FW‡D'WGFöâ€¢öå&W76VC¢—4ÆöF–æròçVÆÂ¢‚’Óâæf–vF÷"ç÷†7G‚ÂfÇ6R’À¢6†–ÆC¢FW‡B‚t6æ6VÂrÂ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æw&W’’’’À¢’À¢VÆWfFVD'WGFöâ€¢7G–ÆS¢VÆWfFVD'WGFöâç7G–ÆTg&öÒ†&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Rç&–Ö'’’À¢öå&W76VC¢—4ÆöF–æp¢òçVÆÀ¢¢‚’7–æ2°¢f–æÂ72Ò77v÷&D6öçG&öÆÆW"çFW‡BçG&–Ò‚“°¢–b‡72æ—4V×G’’°¢6WDF–Æöu7FFR‚‚’ÓâW'&÷$ÖW76vRÒu77v÷&BFÆæ¦&ö÷&’†’âr“°¢&WGW&ã°¢Ð¢6WDF–Æöu7FFR‚‚’°¢—4ÆöF–ærÒG'VS°¢W'&÷$ÖW76vRÒçVÆÃ°¢Ò“° ¢G'’°¢FÖ–ä&÷fÅFö¶VãÖv—Bv–æF÷w4FÖ–å6V7W&—G’æ&÷fR€¢77v÷&C§72Â66÷S¢wW'6öâÖFVÆWFRrÀ¢F&vWC¢w7GVFVçG5öF—&V7F÷'’òFFö4–Br“°¢–b†7G‚æÖ÷VçFVB’æf–vF÷"ç÷†7G‚ÇG'VR“°¢Ò6F6‚†R’°¢6WDF–Æöu7FFR‚‚’²—4ÆöF–ærÒfÇ6S²W'&÷$ÖW76vRÒtvÆBFÖ–â77v÷&Bs²Ò“°¢Ð¢ÒÀ¢6†–ÆC¢—4ÆöF–æp¢ò6—¦VD&÷‚‡v–GFƒ¢bÂ†V–v‡C¢bÂ6†–ÆC¢6—&7VÆ%&öw&W74–æF–6F÷"†6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’Â7G&ö¶Uv–GFƒ¢"’¢¢FW‡B‚tFVÆWFRæ÷rrÂ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢çVÆÂ’’À¢’À¢ÒÀ¢“°¢Ð¢“°¢ÒÀ¢“° ¢–b†6öæf—&ÒÒG'VR’&WGW&ã° ¢G'’°¢v—Bv–æF÷w4FÖ–å6V7W&—G’æ6öç7VÖT&÷fÂ€¢Fö¶Vã¦FÖ–ä&÷fÅFö¶VâóòrrÇ66÷S¢wW'6öâÖFVÆWFRrÀ¢F&vWC¢w7GVFVçG5öF—&V7F÷'’òFFö4–Br“°¢f–æÂ7GVFVçG5&VbÐ¢f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ6öÆÆV7F–öâ‚w7GVFVçG5öF—&V7F÷'’r“°¢f–æÂ7GVFVçDFö2Òv—B7GVFVçG5&VbæFö2†Fö4–B’ævWB‚“° ¢–b‚7GVFVçDFö2æW†—7G2’°¢F‡&÷rW†6WF–öâ‚u7GVFVçBf—&W7F÷&RÖRæ†’Ö–Æâr“°¢Ð ¢f–æÂFFÒ7GVFVçDFö2æFF‚’°¢f–æÂ7GVFVçD6Æ72ÒFF²v6Æ72uÓòçFõ7G&–ær‚’çG&–Ò‚’óòrs°¢f–æÂæ÷&ÖÆ—¦VE&öÆÂÒöæ÷&ÖÆ—¦U7GVFVçE&öÆÂ†FF²w&öÆÄæòuÒ“°¢f–æÂ6Æ74çVÖ&W"Ò÷7GVFVçD6Æ74çVÖ&W"‡7GVFVçD6Æ72“° ¢–b†6Æ74çVÖ&W"ÃÒÇÂæ÷&ÖÆ—¦VE&öÆÂæ—4V×G’’°¢F‡&÷rW†6WF–öâ‚u7GVFVçB6Æ72ò&öÆÂfÆ–Bæ†’†’âr“°¢Ð ¢òò”Õõ%DåC¢v"¶—6’W&æRf–ÆVB&WVW7B¶FBöVF—BvöövÆR÷WF&÷€¢òòÖRF†òÂFVÆWFR¶R&Bvö‚7GVFVçB¶òFö&&7&VFRæ¶&Rà¢f–æÂvöövÆT÷WF&÷‚Òv—Bf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6P¢æ6öÆÆV7F–öâ‚u÷v–æF÷w5övöövÆUö÷WF&÷‚r¢ævWB‚“° ¢f÷"†f–æÂVWVVB–âvöövÆT÷WF&÷‚æFö72’°¢f–æÂVWVVDFFÒVWVVBæFF‚“°¢f–æÂ7F–öâÒVWVVDFF²v7F–öâuÓòçFõ7G&–ær‚’çG&–Ò‚’óòrs°¢–b†7F–öâÒvFE÷7GVFVçBrb`¢7F–öâÒvVF—E÷7GVFVçBrb`¢7F–öâÒv6†ævU÷7GVFVçEö6Æ72r’°¢6öçF–çVS°¢Ð ¢f–æÂ&t&öG’ÒVWVVDFF²v&öG’uÓ°¢–b‡&t&öG’—2Ö’6öçF–çVS°¢f–æÂ&öG’ÒÖÅ7G&–ærÂG–æÖ–3âæg&öÒ‡&t&öG’“°¢f–æÂVWVVD6Æ72Ð¢†&öG•²w7GVFVçD6Æ72uÒóò&öG•²v6Æ72uÒóò&öG•²vöÆD6Æ72uÒ¢òçFõ7G&–ær‚’óð¢rs°¢f–æÂVWVVE&öÆÂÐ¢öæ÷&ÖÆ—¦U7GVFVçE&öÆÂ†&öG•²w&öÆÂuÒóò&öG•²w&öÆÄæòuÒ“° ¢–b…÷7GVFVçD6Æ74çVÖ&W"‡VWVVD6Æ72’ÓÒ6Æ74çVÖ&W"b`¢VWVVE&öÆÂÓÒæ÷&ÖÆ—¦VE&öÆÂ’°¢v—BVWVVBç&VfW&Væ6RæFVÆWFR‚“°¢Ð¢Ð ¢f–æÂ67&—EW&ÂÒv—B÷v–æF÷w4F—&V7F÷'”×WFF–öåW&Â‚“° ¢gWGW&SÄÖÅ7G&–ærÂG–æÖ–3ãâFVÆWFTg&öÔvöövÆR‚’7–æ2°¢f–æÂ&W7öç6RÒv—Bv–æF÷w4&6¶VæD'&–FvRç÷7B€¢W&’ç'6R‡67&—EW&Â’À¢†VFW'3¢6öç7B²t6öçFVçBÕG—Rs¢wFW‡B÷Æ–ã¶6†'6WC×WFbÓ‚wÒÀ¢&öG“¢§6öäVæ6öFR‡°¢v7F–öâs¢vFVÆWFU÷7GVFVçBrÀ¢w7GVFVçD6Æ72s¢t6Æ72F6Æ74çVÖ&W"rÀ¢w&öÆÂs¢æ÷&ÖÆ—¦VE&öÆÂÀ¢Ò’À¢“° ¢–b‡&W7öç6Rç7FGW46öFRÒ#’°¢F‡&÷rW†6WF–öâ‚tvöövÆRFVÆWFRf–ÆVC¢G·&W7öç6Rç7FGW46öFWÒr“°¢Ð ¢f–æÂFV6öFVBÒ§6öäFV6öFR‡&W7öç6Ræ&öG’“°¢–b†FV6öFVB—2Ö’°¢F‡&÷rW†6WF–öâ‚tvöövÆRFVÆWFR&W7öç6R–çfÆ–B†’âr“°¢Ð¢&WGW&âÖÅ7G&–ærÂG–æÖ–3âæg&öÒ†FV6öFVB“°¢Ð ¢òò7W'&VçB267&—BöæRÖF6†–ær&÷rW"6ÆÂFVÆWFR¶'F†’à¢òòW&æRGWÆ–6FR&÷w2†òFò6"&VÖ÷fR†öâÂ—6Æ—–RÇ&VG”FVÆWFV@¢òòÖ–ÆæRF²&WVB¶'FR†–â‡6fWG’6#’à¢f"vöövÆTgVÆÇ”FVÆWFVBÒfÇ6S°¢f÷"‡f"GFV×BÒ²GFV×BÂ#²GFV×B²²’°¢f–æÂ&W7VÇBÒv—BFVÆWFTg&öÔvöövÆR‚“°¢–b‡&W7VÇE²w7V66W72uÒÒG'VR’°¢F‡&÷rW†6WF–öâ€¢&W7VÇE²vÖW76vRuÒóòu7GVFVçBvöövÆR6†VWBFVÆWFRf–ÆVBârÀ¢“°¢Ð¢–b‡&W7VÇE²vÇ&VG”FVÆWFVBuÒÓÒG'VRÇÂ&W7VÇE²v6Æ÷VE7–æ5VæF–æruÒÓÒG'VR’°¢vöövÆTgVÆÇ”FVÆWFVBÒG'VS°¢'&V³°¢Ð¢Ð ¢–b‚vöövÆTgVÆÇ”FVÆWFVB’°¢F‡&÷rW†6WF–öâ‚u7GVFVçBGWÆ–6FR6ÆVçWÆ–Ö—BW†6VVB‡Vâr“°¢Ð ¢òò6ÖR7GVFVçB¶R6&RÆVv7’Æ–6W2…&öÆÅóò&öÆÅóòWF2â¢òòÆö6Â&öf–ÆR6RFVÆWFR¶&òâG&6¶VBFVÆWFRf—&V&6R¶R6&RÆ–0¢òòFö7VÖVçG2¶ò&†’æW‡B7–æ2ÖRFVÆWFR¶&Vvà¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÕöF—&V7F÷'•&öf–ÆR’F‡&÷r7FFTW'&÷"‚u66†ööÂ6†ævVBâ&V÷VâF†RF—&V7F÷'’âr“°¢f–æÂÆÅ7GVFVçG2Òv—B7GVFVçG5&VbævWB‚“°¢f"FVÆWFVD6÷VçBÒ° ¢f÷"†f–æÂ7GVFVçB–âÆÅ7GVFVçG2æFö72’°¢f–æÂ7GVFVçDFFÒ7GVFVçBæFF‚“°¢f–æÂ6ÖT6Æ72Ð¢÷7GVFVçD6Æ74çVÖ&W"‡7GVFVçDFF²v6Æ72uÒ’ÓÒ6Æ74çVÖ&W#°¢f–æÂ6ÖU&öÆÂÐ¢öæ÷&ÖÆ—¦U7GVFVçE&öÆÂ‡7GVFVçDFF²w&öÆÄæòuÒ’ÓÒæ÷&ÖÆ—¦VE&öÆÃ° ¢–b‡6ÖT6Æ72bb6ÖU&öÆÂ’°¢v—B7GVFVçBç&VfW&Væ6RæFVÆWFR‚“°¢FVÆWFVD6÷VçB²³°¢Ð¢Ð ¢–b†FVÆWFVD6÷VçBÓÒ’°¢v—B7GVFVçG5&VbæFö2†Fö4–B’æFVÆWFR‚“°¢Ð ¢–b†Ö÷VçFVB’°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B‚u7GVFVçB&VÖ÷fVBöâF†—22â&6¶w&÷VæB66†ööÂ7–æ2VWVVBâr’À¢’À¢“°¢Ð¢Ò6F6‚†R’°¢–b†Ö÷VçFVB’66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"…6æ6´&"†&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’Â6öçFVçC¢FW‡B‚tFVÆWFRW'&÷#¢FRr’’“°¢Ð¢Ð ¢fö–BöVF—E7GVFVçB…7G&–ærFö4–BÂÖÅ7G&–ærÂG–æÖ–3âFF’°¢f–æÂæÖT7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢FF²væÖRuÓòçFõ7G&–ær‚’óòrr“°¢f–æÂ&VçD7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢FF²w&VçDæÖRuÓòçFõ7G&–ær‚’óòrr“°¢f–æÂ6öçF7D7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢FF²w&VçD6öçF7BuÓòçFõ7G&–ær‚’óòrr“°¢f–æÂFG&W747G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢FF²vFG&W72uÓòçFõ7G&–ær‚’óòrr“°¢f–æÂ–ä7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢FF²w–ä6öFRuÓòçFõ7G&–ær‚’óòrr“°¢f–æÂF—7G&–7D7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢FF²vF—7G&–7BuÓòçFõ7G&–ær‚’óòrr“°¢f–æÂ7FFT7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢FF²w7FFRuÓòçFõ7G&–ær‚’óòrr“°¢f–æÂFÖ—76–öä7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢FF²v¦ö–æ–ætFFRuÓòçFõ7G&–ær‚’óòrr“°¢f–æÂFö$7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢FF²vFFTöd&—'F‚uÓòçFõ7G&–ær‚’óòrr“° ¢f–æÂ6÷VçG'”7G&ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢FF²v6÷VçG'’uÓòçFõ7G&–ær‚’çG&–Ò‚’æ—4æ÷DV×G’ÓÒG'VRòFF²v6÷VçG'’uÒçFõ7G&–ær‚’¢t–æF–r“° ¢f–æÂW†—7F–æu†÷FõW&ÂÒFF²w†÷FõW&ÂuÓòçFõ7G&–ær‚’çG&–Ò‚’óòrs°¢V–çC„Æ—7Cò6VÆV7FVE†÷Fô'—FW3°¢7G&–ær6VÆV7FVE†÷FôÖ–ÖUG—RÒv–ÖvRö§Vrs°¢7G&–ær†÷7FVÄf6–Æ—G’ÒFF²v†÷7FVÄf6–Æ—G’uÓòçFõ7G&–ær‚’óòtæòs°¢&ööÂ6f–ærÒfÇ6S° ¢6†÷tF–Æör€¢6öçFW‡C¢6öçFW‡BÀ¢&'&–W$F—6Ö—76–&ÆS¢fÇ6RÀ¢'V–ÆFW#¢†7G‚’µv–æF÷w4V&æ6RçvF6‚†7G‚“°¢&WGW&â7FFVgVÄ'V–ÆFW"€¢'V–ÆFW#¢†6öçFW‡BÂ6WDF–Æöu7FFR’µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢v–FvWB7GVFVçDVF—E†÷Fõ&Wf–Wr‚’°¢–b‡6VÆV7FVE†÷Fô'—FW2ÒçVÆÂ’°¢&WGW&â–ÖvRæÖVÖ÷'’€¢6VÆV7FVE†÷Fô'—FW2À¢v–GFƒ¢F÷V&ÆRæ–æf–æ—G’À¢†V–v‡C¢F÷V&ÆRæ–æf–æ—G’À¢f—C¢&÷„f—Bæ6÷fW"À¢“°¢Ð ¢–b†W†—7F–æu†÷FõW&Âæ—4æ÷DV×G’’°¢&WGW&â66†ööÄæWGv÷&´–ÖvR€¢W†—7F–æu†÷FõW&ÂÀ¢v–GFƒ¢F÷V&ÆRæ–æf–æ—G’À¢†V–v‡C¢F÷V&ÆRæ–æf–æ—G’À¢f—C¢&÷„f—Bæ6÷fW"À¦W'&÷$'V–ÆFW#¢…òÂõòÂõõò’Óâ6öÆ÷&VD&÷‚€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷"ƒ„dc###"’’À¢6†–ÆC¢–6öâ€¢–6öç2çW'6öå÷&÷VæFVBÀ¢6—¦S¢3‚À¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcƒƒB’’À¢’À¢’À¢“°¢Ð ¢&WGW&â6öÆ÷&VD&÷‚€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷"ƒ„dc###"’’À¢6†–ÆC¢–6öâ€¢–6öç2çW'6öå÷&÷VæFVBÀ¢6—¦S¢3‚À¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcƒƒB’’À¢’À¢“°¢Ð ¢&WGW&âÆW'DF–Æör€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc$33B’’À¢F—FÆS¢FW‡B€¢tVF—B7GVFVçB‚G¶FF²v6Æ72uÒóòrwÒÒ&öÆÂG¶FF²w&öÆÄæòuÒóòrwÒ’rÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçE6—¦S¢bÀ¢’À¢’À¢6öçFVçC¢6—¦VD&÷‚€¢v–GFƒ¢SÀ¢6†–ÆC¢6–ævÆT6†–ÆE67&öÆÅf–Wr€¢6†–ÆC¢6öÇVÖâ€¢Ö–ä†—56—¦S¢Ö–ä†—56—¦RæÖ–âÀ¢6†–ÆG&Vã¢°¢&÷r€¢6†–ÆG&Vã¢°¢6öçF–æW"€¢v–GFƒ¢ƒ"À¢†V–v‡C¢ƒ"À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6†S¢&÷…6†Ræ6—&6ÆRÀ¢&÷&FW#¢&÷&FW"æÆÂ€¢6öÆ÷#¢6VÆV7FVE†÷Fô'—FW2ÒçVÆÀ¢ò6öç7B6öÆ÷"ƒ„dcƒƒB¢¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FS#B’À¢v–GFƒ¢"À¢’À¢’À¢6Æ—&V†f–÷#¢6Æ—æçF”Æ–2À¢6†–ÆC¢7GVFVçDVF—E†÷Fõ&Wf–Wr‚’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢B’À¢W‡æFVB€¢6†–ÆC¢÷WFÆ–æVD'WGFöâæ–6öâ€¢7G–ÆS¢÷WFÆ–æVD'WGFöâç7G–ÆTg&öÒ€¢6–FS¢&÷&FW%6–FR€¢6öÆ÷#¢6VÆV7FVE†÷Fô'—FW2ÒçVÆÀ¢ò6öç7B6öÆ÷"ƒ„dcƒƒB¢¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FS#B’À¢’À¢FF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2€¢†÷&—¦öçFÃ¢BÀ¢fW'F–6Ã¢2À¢’À¢’À¢öå&W76VC¢6f–æp¢òçVÆÀ¢¢‚’7–æ2°¢f–æÂ–6¶W"Ò–ÖvU–6¶W"‚“°¢f–æÂ–ÖvRÒv—B–6¶W"ç–6´–ÖvR€¢6÷W&6S¢–ÖvU6÷W&6RævÆÆW'’À¢Ö…v–GFƒ¢sÀ¢–ÖvUVÆ—G“¢cRÀ¢“°¢–b†–ÖvRÓÒçVÆÂ’&WGW&ã° ¢f–æÂ'—FW2Òv—B–ÖvRç&VD4'—FW2‚“°¢–b†'—FW2æÆVæwF‚âs’°¢–b‚Ö÷VçFVB’&WGW&ã°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B€¢u†÷Fò6—¦R§–F†’â6††÷F†÷Fò6VÆV7B¶&V–âârÀ¢’À¢’À¢“°¢&WGW&ã°¢Ð ¢f–æÂf–ÆTæÖRÒ–ÖvRææÖRçFôÆ÷vW$66R‚“°¢6WDF–Æöu7FFR‚‚’°¢6VÆV7FVE†÷Fô'—FW2Ò'—FW3°¢–b†f–ÆTæÖRæVæG5v—F‚‚rçærr’’°¢6VÆV7FVE†÷FôÖ–ÖUG—RÒv–ÖvR÷ærs°¢ÒVÇ6R–b†f–ÆTæÖRæVæG5v—F‚‚rçvV'r’’°¢6VÆV7FVE†÷FôÖ–ÖUG—RÒv–ÖvR÷vV's°¢ÒVÇ6R°¢6VÆV7FVE†÷FôÖ–ÖUG—RÒv–ÖvRö§Vrs°¢Ð¢Ò“°¢ÒÀ¢–6öã¢–6öâ€¢6VÆV7FVE†÷Fô'—FW2ÒçVÆÀ¢ò–6öç2æ6†V6µö6—&6ÆU÷&÷VæFV@¢¢–6öç2æFEö÷†÷Fõö÷WFÆ–æVBÀ¢6öÆ÷#¢6VÆV7FVE†÷Fô'—FW2ÒçVÆÀ¢ò6öç7B6öÆ÷"ƒ„dcƒƒB¢¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSs’À¢’À¢Æ&VÃ¢FW‡B€¢6VÆV7FVE†÷Fô'—FW2ÒçVÆÀ¢òtæWr†÷Fò&VG’p¢¢t6†ævR7GVFVçB†÷FòrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢6VÆV7FVE†÷Fô'—FW2ÒçVÆÀ¢ò6öç7B6öÆ÷"ƒ„dcƒƒB¢¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSs’À¢föçEvV–v‡C¢föçEvV–v‡BçssÀ¢’À¢’À¢’À¢’À¢ÒÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢æÖT7G&ÂÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢öF–Æöt–çWB‚tgVÆÂæÖRr’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢&VçD7G&ÂÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢öF–Æöt–çWB‚%&VçBw2æÖR"’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢6öçF7D7G&ÂÀ¢¶W–&ö&EG—S¢FW‡D–çWEG—Rç†öæRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢öF–Æöt–çWB‚t6öçF7Bæòr’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢G&÷F÷vä'WGFöäf÷&Ôf–VÆCÅ7G&–æsâ€¢fÇVS¢†÷7FVÄf6–Æ—G’À¢G&÷F÷vä6öÆ÷#¢v–æF÷w4V&æ6Rç&W6öÇfR†6öç7B6öÆ÷"ƒ„dcc$33B’’À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢öF–Æöt–çWB‚t†÷7FVÂf6–Æ—G’r’À¢—FV×3¢6öç7B°¢G&÷F÷väÖVçT—FVÒ€¢fÇVS¢tæòrÀ¢6†–ÆC¢FW‡B‚t†÷7FVÂf6–Æ—G“¢æòr’À¢’À¢G&÷F÷väÖVçT—FVÒ€¢fÇVS¢u–W2rÀ¢6†–ÆC¢FW‡B‚t†÷7FVÂf6–Æ—G“¢–W2r’À¢’À¢ÒÀ¢öä6†ævVC¢6f–æp¢òçVÆÀ¢¢‡fÇVR’°¢–b‡fÇVRÒçVÆÂ’°¢6WDF–Æöu7FFR‚‚’Óâ†÷7FVÄf6–Æ—G’ÒfÇVR“°¢Ð¢ÒÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢FG&W747G&ÂÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢öF–Æöt–çWB‚tFG&W72r’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢–æF–FG&W74f–VÆG2†6÷VçG'“¢6÷VçG'”7G&ÂÂ7FFS¢7FFT7G&ÂÂF—7G&–7C¢F—7G&–7D7G&ÂÂVæ&ÆVC¢6f–ær’À¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢–ä7G&ÂÀ¢¶W–&ö&EG—S¢FW‡D–çWEG—RæçVÖ&W"À¢–çWDf÷&ÖGFW'3¢÷7FÅ–ä–çWDf÷&ÖGFW'2À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢öF–Æöt–çWB‚u”â6öFRr’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢v–æF÷w4FFTöd&—'F„f–VÆB€¢—4&—'F„FFS¢fÇ6RÀ¢6öçG&öÆÆW#¢FÖ—76–öä7G&ÂÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢öF–Æöt–çWB‚tFÖ—76–öâFFRr’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢v–æF÷w4FFTöd&—'F„f–VÆB†6öçG&öÆÆW#¢Fö$7G&ÂÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢öF–Æöt–çWB‚tFFRöb&—'F‚r’À¢’À¢ÒÀ¢’À¢’À¢’À¢7F–öç4Æ–væÖVçC¢Ö–ä†—4Æ–væÖVçBç76T&WGvVVâÀ¢7F–öç3¢°¢FW‡D'WGFöâæ–6öâ€¢öå&W76VC¢6f–æp¢òçVÆÀ¢¢‚’°¢æf–vF÷"ç÷†7G‚“°¢öFVÆWFU7GVFVçB†Fö4–B“°¢ÒÀ¢–6öã¢–6öâ€¢–6öç2æFVÆWFUö÷WFÆ–æRÀ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6—¦S¢‚À¢’À¢Æ&VÃ¢FW‡B€¢tFVÆWFR7GVFVçBrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2ç&VD66VçB’’À¢’À¢’À¢&÷r€¢Ö–ä†—56—¦S¢Ö–ä†—56—¦RæÖ–âÀ¢6†–ÆG&Vã¢°¢FW‡D'WGFöâ€¢öå&W76VC¢6f–æròçVÆÂ¢‚’Óâæf–vF÷"ç÷†7G‚’À¢6†–ÆC¢FW‡B€¢t6æ6VÂrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æw&W’’’À¢’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢‚’À¢VÆWfFVD'WGFöâ€¢7G–ÆS¢VÆWfFVD'WGFöâç7G–ÆTg&öÒ€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Rç&–Ö'’À¢’À¢öå&W76VC¢6f–æp¢òçVÆÀ¢¢‚’7–æ2°¢f–æÂ–âÒ–ä7G&ÂçFW‡BçG&–Ò‚“°¢f–æÂFÖ—76–öâÒFÖ—76–öä7G&ÂçFW‡BçG&–Ò‚“°¢f–æÂ&—'F‚ÒFö$7G&ÂçFW‡BçG&–Ò‚“°¢–b‡–âæ—4æ÷DV×G’bb–âÒ†FF²w–ä6öFRuÓòçFõ7G&–ær‚’çG&–Ò‚’óòrr’bb—5fÆ–E÷7FÅ–â‡–â’’°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6öç7B6æ6´&"†6öçFVçC¢FW‡B‚u”â6öFRÖV–âW†7FÇ’bF–v—G2FÆV–ââr’’“°¢&WGW&ã°¢Ð¢–b‚†FÖ—76–öâæ—4æ÷DV×G’bbFÖ—76–öâÒ†FF²v¦ö–æ–ætFFRuÓòçFõ7G&–ær‚’óòrr’b`¢‡'6UW'6öä&—'F„FFR†FÖ—76–öâ’ÓÒçVÆÂÇÂ'6UW'6öä&—'F„FFR†FÖ—76–öâ’ç–V"Â“’’ÇÀ¢†&—'F‚æ—4æ÷DV×G’bb&—'F‚Ò†FF²vFFTöd&—'F‚uÓòçFõ7G&–ær‚’óòrr’b`¢‡'6UW'6öä&—'F„FFR†&—'F‚’ÓÒçVÆÂÇÂ'6UW'6öä&—'F„FFR†&—'F‚’ç–V"Â“ÇÀ¢'6UW'6öä&—'F„FFR†&—'F‚’æ—4gFW"„FFUF–ÖRææ÷r‚’’’’’°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6öç7B6æ6´&"†6öçFVçC¢FW‡B‚tVçFW"fÆ–B6ÆVæF"FFRâr’’“°¢&WGW&ã°¢Ð¢6WDF–Æöu7FFR‚‚’Óâ6f–ærÒG'VR“° ¢G'’°¢f–æÂ67&—EW&ÂÐ¢v—B÷v–æF÷w4F—&V7F÷'”×WFF–öåW&Â‚“° ¢f–æÂ7GVFVçD6Æ72Ð¢FF²v6Æ72uÓòçFõ7G&–ær‚’óòrs°¢f–æÂ&öÆÄæòÐ¢FF²w&öÆÄæòuÓòçFõ7G&–ær‚’óòrs° ¢f–æÂ&W7öç6RÒv—Bv–æF÷w4&6¶VæD'&–FvRç÷7B€¢W&’ç'6R‡67&—EW&Â’À¢†VFW'3¢°¢t6öçFVçBÕG—Rs ¢wFW‡B÷Æ–ã¶6†'6WC×WFbÓ‚rÀ¢ÒÀ¢&öG“¢§6öäVæ6öFR‡°¢v7F–öâs¢vVF—E÷7GVFVçBrÀ¢væÖRs¢æÖT7G&ÂçFW‡BçG&–Ò‚’À¢w&VçDæÖRs¢&VçD7G&ÂçFW‡BçG&–Ò‚’À¢w7GVFVçD6Æ72s¢7GVFVçD6Æ72À¢w&öÆÂs¢&öÆÄæòÀ¢v6öçF7Bs¢6öçF7D7G&ÂçFW‡BçG&–Ò‚’À¢w†÷Fô&6ScBs¢6VÆV7FVE†÷Fô'—FW2ÓÒçVÆÀ¢òrp¢¢&6ScDVæ6öFR‡6VÆV7FVE†÷Fô'—FW2’À¢w†÷FôÖ–ÖUG—Rs¢6VÆV7FVE†÷FôÖ–ÖUG—RÀ¢v†÷7FVÄf6–Æ—G’s¢†÷7FVÄf6–Æ—G’À¢vFG&W72s¢FG&W747G&ÂçFW‡BçG&–Ò‚’À¢v6÷VçG'’s¢6÷VçG'”7G&ÂçFW‡BçG&–Ò‚’À¢vF—7G&–7Bs¢F—7G&–7D7G&ÂçFW‡BçG&–Ò‚’À¢w7FFRs¢7FFT7G&ÂçFW‡BçG&–Ò‚’À¢w–ä6öFRs¢–ä7G&ÂçFW‡BçG&–Ò‚’À¢v¦ö–æ–ætFFRs¢FÖ—76–öä7G&ÂçFW‡BçG&–Ò‚’À¢vFFTöd&—'F‚s¢Fö$7G&ÂçFW‡BçG&–Ò‚’À¢Ò’À¢“° ¢–b‡&W7öç6Rç7FGW46öFRÒ#’°¢F‡&÷rW†6WF–öâ€¢tvöövÆRWFFRf–ÆVC¢G·&W7öç6Rç7FGW46öFWÒrÀ¢“°¢Ð ¢f–æÂFV6öFVBÒ§6öäFV6öFR‡&W7öç6Ræ&öG’“°¢–b†FV6öFVB—2Ö’°¢F‡&÷rW†6WF–öâ‚tvöövÆRWFFR&W7öç6R–çfÆ–B†’âr“°¢Ð ¢f–æÂ&W7VÇBÒÖÅ7G&–ærÂG–æÖ–3âæg&öÒ†FV6öFVB“°¢–b‡&W7VÇE²w7V66W72uÒÒG'VR’°¢F‡&÷rW†6WF–öâ€¢&W7VÇE²vÖW76vRuÒóòtvöövÆRWFFRf–ÆVBrÀ¢“°¢Ð ¢f–æÂ&WGW&æVE†÷FõW&ÂÐ¢&W7VÇE²w†÷FõW&ÂuÓòçFõ7G&–ær‚’çG&–Ò‚’óòrs° ¢f–æÂWFFTFFÒÅ7G&–ærÂG–æÖ–3ç°¢væÖRs¢æÖT7G&ÂçFW‡BçG&–Ò‚’À¢w&VçDæÖRs¢&VçD7G&ÂçFW‡BçG&–Ò‚’À¢w&VçD6öçF7Bs¢6öçF7D7G&ÂçFW‡BçG&–Ò‚’À¢v†÷7FVÄf6–Æ—G’s¢†÷7FVÄf6–Æ—G’À¢vFG&W72s¢FG&W747G&ÂçFW‡BçG&–Ò‚’À¢v6÷VçG'’s¢6÷VçG'”7G&ÂçFW‡BçG&–Ò‚’À¢vF—7G&–7Bs¢F—7G&–7D7G&ÂçFW‡BçG&–Ò‚’À¢w7FFRs¢7FFT7G&ÂçFW‡BçG&–Ò‚’À¢w–ä6öFRs¢–ä7G&ÂçFW‡BçG&–Ò‚’À¢v¦ö–æ–ætFFRs¢FÖ—76–öä7G&ÂçFW‡BçG&–Ò‚’À¢vFFTöd&—'F‚s¢Fö$7G&ÂçFW‡BçG&–Ò‚’À¢wWFFVDBs¢f–VÆEfÇVRç6W'fW%F–ÖW7F×‚’À¢Ó° ¢–b‡&WGW&æVE†÷FõW&Âæ—4æ÷DV×G’’°¢WFFTFF²w†÷FõW&ÂuÒÒ&WGW&æVE†÷FõW&Ã°¢Ð ¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÕöF—&V7F÷'•&öf–ÆR’F‡&÷r7FFTW'&÷"‚u66†ööÂ6†ævVBâ&V÷VâF†RF—&V7F÷'’âr“°¢v—Bv–æF÷w4Æö6Äf—&W7F÷&U7–æ46öçG&öÂç'VäF—&V7F÷'•6fR‚‚’Óâf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6P¢æ6öÆÆV7F–öâ‚w7GVFVçG5öF—&V7F÷'’r¢æFö2†Fö4–B¢çWFFR‡WFFTFF’“° ¢–b‚Ö÷VçFVB’&WGW&ã° ¢æf–vF÷"ç÷†7G‚“°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcƒƒB’’À¢6öçFVçC¢FW‡B€¢6VÆV7FVE†÷Fô'—FW2ÓÒçVÆÀ¢òu7GVFVçB6fVBöâF†—22â&6¶w&÷VæB66†ööÂ7–æ2VWVVBâp¢¢u7GVFVçBFWF–Ç2æB†÷Fò6fVBöâF†—22â&6¶w&÷VæB66†ööÂ7–æ2VWVVBârÀ¢’À¢’À¢“°¢Ò6F6‚†R’°¢–b‚Ö÷VçFVB’&WGW&ã°¢6WDF–Æöu7FFR‚‚’Óâ6f–ærÒfÇ6R“°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B‚uWFFRW'&÷#¢FRr’À¢’À¢“°¢Ð¢ÒÀ¢6†–ÆC¢6f–æp¢ò6—¦VD&÷‚€¢v–GFƒ¢rÀ¢†V–v‡C¢rÀ¢6†–ÆC¢6—&7VÆ%&öw&W74–æF–6F÷"€¢7G&ö¶Uv–GFƒ¢"À¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢’À¢¢¢FW‡B€¢u6fR6†ævW2rÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢çVÆÂ’À¢’À¢’À¢ÒÀ¢’À¢ÒÀ¢“°¢ÒÀ¢“°¢ÒÀ¢“°¢Ð ¢÷fW'&–FP¢v–FvWB'V–ÆB„'V–ÆD6öçFW‡B6öçFW‡B’µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢&WGW&â66fföÆB€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc###"’’À¢&#¢&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc$33B’’À¢F—FÆS¢6öç7BFW‡B‚u7GVFVçBF—&V7F÷'’&V6÷&G2r’À¢7F–öç3¢µFW‡D'WGFöâæ–6öâ€¢öå&W76VC¢ö÷VäFE7GVFVçDF–ÆörÀ¢7G–ÆS¢FW‡D'WGFöâç7G–ÆTg&öÒ€¢f÷&Vw&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræöå&–Ö'’À¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Rç&–Ö'’À¢FF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2††÷&—¦öçFÃ¢ÂfW'F–6Ã¢‚’À¢6†S¢&÷VæFVE&V7FævÆT&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ’À¢’À¢’À¢–6öã¢6öç7B–6öâ„–6öç2çW'6öåöFEöÇEó÷&÷VæFVBÂ6—¦S¢b’À¢Æ&VÃ¢6öç7BFW‡B€¢tFB7GVFVçBrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂföçE6—¦S¢ÂföçEvV–v‡C¢föçEvV–v‡Bçss’À¢’À¢’ÂFW‡D'WGFöâæ–6öâ†öå&W76VC¥öW‡÷'F–ætW†6VÃöçVÆÃ¥öW‡÷'DW†6VÂÆ–6öã¦6öç7B–6öâ„–6öç2çF&ÆU÷f–Wuö÷WFÆ–æVB’ÆÆ&VÃ¥FW‡B…öW‡÷'F–ætW†6VÃõöW‡÷'E&öw&W73¢tW‡÷'BW†6VÂr’’Æ6öç7B6—¦VD&÷‚‡v–GFƒ£"•ÒÀ¢’À¢&öG“¢6öÇVÖâ€¢6†–ÆG&Vã¢°¢6öçF–æW"€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc$33B’’À¢†V–v‡C¢S"À¢6†–ÆC¢Æ—7Ef–Wræ'V–ÆFW"€¢67&öÆÄF—&V7F–öã¢†—2æ†÷&—¦öçFÂÀ¢FF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2††÷&—¦öçFÃ¢‚ÂfW'F–6Ã¢‚’À¢—FVÔ6÷VçC¢ö6Æ76W2æÆVæwF‚À¢—FVÔ'V–ÆFW#¢†6öçFW‡BÂ–æFW‚’°¢f–æÂ7W'&VçD6Æ72Òö6Æ76W5¶–æFW…Ó°¢f–æÂ6VÆV7FVBÒ7W'&VçD6Æ72ÓÒ÷6VÆV7FVD6Æ74f–ÇFW#° ¢&WGW&âFF–ær€¢FF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2††÷&—¦öçFÃ¢B’À¢6†–ÆC¢6†ö–6T6†—€¢Æ&VÃ¢FW‡B€¢7W'&VçD6Æ72À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢6VÆV7FVBòv–æF÷w4V&æ6Rç&W6öÇfR„6öÆ÷'2çv†—FR’¢v–æF÷w4V&æ6Rç&W6öÇfR„6öÆ÷'2æw&W’’ÂföçEvV–v‡C¢föçEvV–v‡Bæ&öÆBÂföçE6—¦S¢"’À¢’À¢6VÆV7FVC¢6VÆV7FVBÀ¢6VÆV7FVD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcƒƒB’’À¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc###"’’À¢öå6VÆV7FVC¢…ò’Óâ6WE7FFR‚‚’Óâ÷6VÆV7FVD6Æ74f–ÇFW"Ò7W'&VçD6Æ72’À¢’À¢“°¢ÒÀ¢’À¢’À¢W‡æFVB€¢6†–ÆC¢7G&VÔ'V–ÆFW#ÅVW'•6æ6†÷Câ€¢7G&VÓ¢÷6VÆV7FVD6Æ74f–ÇFW"ÓÒtÆÂ6Æ76W2p¢òf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6P¢æ6öÆÆV7F–öâ‚w7GVFVçG5öF—&V7F÷'’r¢ç6æ6†÷G2‚¢¢f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6P¢æ6öÆÆV7F–öâ‚w7GVFVçG5öF—&V7F÷'’r¢çv†W&R‚v6Æ72rÂ—4WVÅFó¢÷6VÆV7FVD6Æ74f–ÇFW"¢ç6æ6†÷G2‚’À¢'V–ÆFW#¢†6öçFW‡BÂ6æ6†÷B’µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢–b‡6æ6†÷Bæ6öææV7F–öå7FFRÓÒ6öææV7F–öå7FFRçv—F–ær’°¢&WGW&â6VçFW"€¢6†–ÆC¢6—&7VÆ%&öw&W74–æF–6F÷"€¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcƒƒB’’À¢’À¢“°¢Ð ¢–b‚6æ6†÷Bæ†4FFÇÂ6æ6†÷BæFFæFö72æ—4V×G’’°¢&WGW&â6VçFW"€¢6†–ÆC¢FW‡B€¢÷6VÆV7FVD6Æ74f–ÇFW"ÓÒtÆÂ6Æ76W2p¢òt&†’¶ö’7GVFVçB&Vv—7FW&VBæ†’†’âp¢¢rE÷6VÆV7FVD6Æ74f–ÇFW"ÖR¶ö’7GVFVçB&Vv—7FW&VBæ†’†’ârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æw&W’’’À¢’À¢“°¢Ð ¢f–æÂ&tFö72Ò6æ6†÷BæFFæFö72çFôÆ—7B‚“° ¢òò6ÖR6Æ72²6ÖR&öÆÂ—2öæR7GVFVçBâöÆB÷7–æ6VBGWÆ–6FP¢òòFö7VÖVçG2&Ræ÷B6†÷vâGv–6R–â7GVFVçBF—&V7F÷'’à¢f–æÂVæ—VT'•7GVFVçBÒÅ7G&–ærÂG–æÖ–3ç·Ó°¢f÷"†f–æÂFö2–â&tFö72’°¢f–æÂFFÒFö2æFF‚’2ÖÅ7G&–ærÂG–æÖ–3ã°¢f–æÂ¶W’Ò÷7GVFVçDF—&V7F÷'”–FVçF—G’†FF“°¢f–æÂW†—7F–ærÒVæ—VT'•7GVFVçE¶¶W•Ó° ¢–b†W†—7F–ærÓÒçVÆÂ’°¢Væ—VT'•7GVFVçE¶¶W•ÒÒFö3°¢6öçF–çVS°¢Ð ¢f–æÂW‡V7FVD–BÐ¢rG¶FF²v6Æ72u×Õõ&öÆÅòG¶FF²w&öÆÄæòu×Òs°¢f–æÂW†—7F–ætFFÐ¢W†—7F–æræFF‚’2ÖÅ7G&–ærÂG–æÖ–3ã°¢f–æÂW†—7F–ætW‡V7FVD–BÐ¢rG¶W†—7F–ætFF²v6Æ72u×Õõ&öÆÅòG¶W†—7F–ætFF²w&öÆÄæòu×Òs° ¢f–æÂ7W'&VçD—46æöæ–6ÂÒFö2æ–BÓÒW‡V7FVD–C°¢f–æÂW†—7F–æt—46æöæ–6ÂÐ¢W†—7F–æræ–BÓÒW†—7F–ætW‡V7FVD–C° ¢–b†7W'&VçD—46æöæ–6ÂbbW†—7F–æt—46æöæ–6Â’°¢Væ—VT'•7GVFVçE¶¶W•ÒÒFö3°¢Ð¢Ð ¢f–æÂFö72ÒVæ—VT'•7GVFVçBçfÇVW2çFôÆ—7B‚“°¢Fö72ç6÷'B‚†Â"’°¢f–æÂFFÒæFF‚’2ÖÅ7G&–ærÂG–æÖ–3ã°¢f–æÂ$FFÒ"æFF‚’2ÖÅ7G&–ærÂG–æÖ–3ã° ¢f–æÂ6Æ75FW‡BÒFF²v6Æ72uÓòçFõ7G&–ær‚’óòrs°¢f–æÂ$6Æ75FW‡BÒ$FF²v6Æ72uÓòçFõ7G&–ær‚’óòrs° ¢f–æÂ6Æ72Ð¢–çBçG'•'6R†6Æ75FW‡Bç&WÆ6TÆÂ…&VtW‡‡"uµãÓ•Òr’Ârr’’óð¢““““““°¢f–æÂ$6Æ72Ð¢–çBçG'•'6R†$6Æ75FW‡Bç&WÆ6TÆÂ…&VtW‡‡"uµãÓ•Òr’Ârr’’óð¢““““““° ¢–b†6Æ72Ò$6Æ72’°¢&WGW&â6Æ72æ6ö×&UFò†$6Æ72“°¢Ð ¢f–æÂ&öÆÂÐ¢–çBçG'•'6R†FF²w&öÆÄæòuÓòçFõ7G&–ær‚’óòrr’óò““““““°¢f–æÂ%&öÆÂÐ¢–çBçG'•'6R†$FF²w&öÆÄæòuÓòçFõ7G&–ær‚’óòrr’óò““““““° ¢&WGW&â&öÆÂæ6ö×&UFò†%&öÆÂ“°¢Ò“° ¢&WGW&âÆ—7Ef–Wræ'V–ÆFW"€¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ"’À¢—FVÔ6÷VçC¢Fö72æÆVæwF‚À¢—FVÔ'V–ÆFW#¢†6öçFW‡BÂ–æFW‚’°¢f–æÂFö2ÒFö75¶–æFW…Ó°¢f–æÂ7GVFVçBÒFö2æFF‚’2ÖÅ7G&–ærÂG–æÖ–3ã°¢f–æÂÆFW7E&W7VÇBÐ¢öÆFW7DW†Õ&W7VÇDf÷%7GVFVçB†Fö2æ–BÂ7GVFVçB“°¢f–æÂ&W7VÇE7FGW2Ð¢ÆFW7E&W7VÇCõ²w&W7VÇBuÓòçFõ7G&–ær‚’çG&–Ò‚’óòrs°¢f–æÂ&W7VÇEW&6VçFvRÐ¢†ÆFW7E&W7VÇCõ²wW&6VçFvRuÒ2çVÓò“òçFôF÷V&ÆR‚“°¢f–æÂ&W7VÇDW†ÔæÖRÐ¢ÆFW7E&W7VÇCõ²vW†ÔæÖRuÓòçFõ7G&–ær‚’çG&–Ò‚’óòrs°¢f–æÂ6Æ74çVÖ&W"Ð¢÷7GVFVçD6Æ74çVÖ&W"‡7GVFVçE²v6Æ72uÒ“° ¢&WGW&â6öçF–æW"€¢Ö&v–ã¢6öç7BVFvT–ç6WG2æöæÇ’†&÷GFöÓ¢’À¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ"’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ†6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc$33B’’Â&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ"’’À¢6†–ÆC¢&÷r€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢v–æF÷w5W'6öäfF"‡W'6öã¢7GVFVçBÂ&F—W3¢#‚’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢B’À¢W‡æFVB€¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢&÷r€¢6†–ÆG&Vã¢°¢W‡æFVB€¢6†–ÆC¢FW‡B‡7GVFVçE²væÖRuÓòçFõ7G&–ær‚’óòrrÂG&ç6ÆFS¢fÇ6RÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçEvV–v‡C¢föçEvV–v‡Bæ&öÆBÀ¢föçE6—¦S¢RÀ¢’À¢÷fW&fÆ÷s¢FW‡D÷fW&fÆ÷ræVÆÆ—6—2À¢’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢‚’À¢6öçF–æW"€¢FF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2€¢†÷&—¦öçFÃ¢rÀ¢fW'F–6Ã¢2À¢’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2æ&ÇVT66VçBçv—F„÷6—G’ƒã"’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒb’À¢’À¢6†–ÆC¢FW‡B€¢7GVFVçE²v6Æ72uÓòçFõ7G&–ær‚’óòtâôrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æ&ÇVT66VçB’À¢föçE6—¦S¢ãRÀ¢föçEvV–v‡C¢föçEvV–v‡Bæ&öÆBÀ¢’À¢’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢b’À¢6öçF–æW"€¢FF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2€¢†÷&—¦öçFÃ¢rÀ¢fW'F–6Ã¢2À¢’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcƒƒB’¢çv—F„÷6—G’ƒã‚’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒb’À¢’À¢6†–ÆC¢FW‡B€¢u&öÆÃ¢G·7GVFVçE²w&öÆÄæòuÒóòtâôwÒrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcƒƒB’’À¢föçE6—¦S¢ãRÀ¢föçEvV–v‡C¢föçEvV–v‡Bæ&öÆBÀ¢’À¢’À¢’À¢ÒÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢R’À¢FW‡B‚u&VçC¢G·7GVFVçE²w&VçDæÖRuÒóòtâôwÒ(
"6öçF7C¢G·7GVFVçE²w&VçD6öçF7BuÒóòtâôwÒrÂ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æw&W’’ÂföçE6—¦S¢"’’À¢6öç7B6—¦VD&÷‚††V–v‡C¢2’À¢FW‡B‚tFG&W73¢G·7GVFVçE²vFG&W72uÒóòrwÒÂG·7GVFVçE²vF—7G&–7BuÒóòrwÒÂG·7GVFVçE²w7FFRuÒóòrwÒÒG·7GVFVçE²w–ä6öFRuÒóòrwÒrÂ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSc’ÂföçE6—¦S¢’’À¢6öç7B6—¦VD&÷‚††V–v‡C¢2’À¢FW‡B€¢t†÷7FVÃ¢G·7GVFVçE²v†÷7FVÄf6–Æ—G’uÒóòtæòwÒ(
"p¢tFÖ—76–öã¢Gµ÷7GVFVçDF—&V7F÷'”FFR‡7GVFVçE²v¦ö–æ–ætFFRuÒ—Ò(
"p¢tDô#¢Gµ÷7GVFVçDF—&V7F÷'”FFR‡7GVFVçE²vFFTöd&—'F‚uÒ—ÒrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æw&W’’À¢föçE6—¦S¢À¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢w&€¢76–æs¢‚À¢'Vå76–æs¢‚À¢7&÷74†—4Æ–væÖVçC¢w&7&÷74Æ–væÖVçBæ6VçFW"À¢6†–ÆG&Vã¢°¢6öçF–æW"€¢FF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2€¢†÷&—¦öçFÃ¢’À¢fW'F–6Ã¢rÀ¢’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢&W7VÇE7FGW2ÓÒu52p¢ò6öç7B6öÆ÷"ƒ„dcƒƒB¢çv—F„÷6—G’ƒãB¢¢&W7VÇE7FGW2ÓÒtd”Âp¢ò6öÆ÷'2ç&VD66Vç@¢çv—F„÷6—G’ƒã"¢¢v–æF÷w4V&æ6Rç&W6öÇfR„6öÆ÷'2çv†—FR¢çv—F„÷6—G’ƒãR’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ’’À¢&÷&FW#¢&÷&FW"æÆÂ€¢6öÆ÷#¢&W7VÇE7FGW2ÓÒu52p¢ò6öç7B6öÆ÷"ƒ„dcC”R¢çv—F„÷6—G’ƒã3¢¢&W7VÇE7FGW2ÓÒtd”Âp¢ò6öÆ÷'2ç&VD66Vç@¢çv—F„÷6—G’ƒã#‚¢¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FS"’À¢’À¢’À¢6†–ÆC¢&÷r€¢Ö–ä†—56—¦S¢Ö–ä†—56—¦RæÖ–âÀ¢6†–ÆG&Vã¢°¢–6öâ€¢&W7VÇE7FGW2ÓÒu52p¢ò–6öç2æ6†V6µö6—&6ÆU÷&÷VæFV@¢¢&W7VÇE7FGW2ÓÒtd”Âp¢ò–6öç2æ6æ6VÅ÷&÷VæFV@¢¢–6öç2æf7Eö6†V6µö÷WFÆ–æVBÀ¢6öÆ÷#¢&W7VÇE7FGW2ÓÒu52p¢ò6öç7B6öÆ÷"ƒ„dcC”R¢¢&W7VÇE7FGW2ÓÒtd”Âp¢ò6öÆ÷'2ç&VD66Vç@¢¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’À¢6—¦S¢RÀ¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢R’À¢FW‡B€¢÷7GVFVçDW†Õ&W7VÇG4ÆöF–ærb`¢ÆFW7E&W7VÇBÓÒçVÆÀ¢òu&W7VÇBÆöF–ærâââp¢¢&W7VÇE7FGW2æ—4V×G¢òu&W7VÇC¢æ÷BVçFW&VBp¢¢rG·&W7VÇDW†ÔæÖRæ—4V×G’òtÆFW7Br¢&W7VÇDW†ÔæÖWÓ¢G&W7VÇE7FGW2p¢rG·&W7VÇEW&6VçFvRÓÒçVÆÂòrr¢r(
"G·&W7VÇEW&6VçFvRçFõ7G&–æt4f—†VBƒ—ÒRwÒrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢&W7VÇE7FGW2ÓÒu52p¢ò6öç7B6öÆ÷"ƒ„dcC”R¢¢&W7VÇE7FGW2ÓÒtd”Âp¢ò6öÆ÷'2ç&VD66Vç@¢¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’À¢föçE6—¦S¢’ã‚À¢föçEvV–v‡C¢föçEvV–v‡BçsƒÀ¢’À¢’À¢ÒÀ¢’À¢’À¢÷WFÆ–æVD'WGFöâæ–6öâ€¢7G–ÆS¢÷WFÆ–æVD'WGFöâç7G–ÆTg&öÒ€¢f÷&Vw&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Rç&–Ö'’À¢6–FS¢&÷&FW%6–FR†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR€¢6öç7B6öÆ÷"ƒ„dcƒdCdSB’çv—F„÷6—G’‚ã3‚’’’À¢FF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2††÷&—¦öçFÃ¢"ÂfW'F–6Ã¢‚’À¢6†S¢&÷VæFVE&V7FævÆT&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ’’’À¢’À¢öå&W76VC¢‚’Óâæf–vF÷"çW6‚†6öçFW‡BÀ¢ÖFW&–ÅvU&÷WFSÇfö–Câ†'V–ÆFW#¢…ò’Óâ6öç7BW†Ô6VçFW%67&VVâ‚’’’À¢–6öã¢6öç7B–6öâ„–6öç2ç66†ööÅö÷WFÆ–æVBÂ6—¦S¢b’À¢Æ&VÃ¢6öç7BFW‡B‚u&öÖ÷F–öâ–âW†Ò6VçFW"rÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÀ¢föçE6—¦S¢ãRÂföçEvV–v‡C¢föçEvV–v‡Bçsƒ’’À¢’À¢ÒÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢Æ–vâ€¢Æ–væÖVçC¢Æ–væÖVçBæ6VçFW$ÆVgBÀ¢6†–ÆC¢÷WFÆ–æVD'WGFöâæ–6öâ€¢7G–ÆS¢÷WFÆ–æVD'WGFöâç7G–ÆTg&öÒ€¢f÷&Vw&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Rç&–Ö'’À¢6–FS¢&÷&FW%6–FR€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR†6öç7B6öÆ÷"ƒ„dct4#”db’çv—F„÷6—G’ƒã3"’’À¢’À¢FF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2€¢†÷&—¦öçFÃ¢À¢fW'F–6Ã¢‚À¢’À¢6†S¢&÷VæFVE&V7FævÆT&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ’’À¢’À¢’À¢öå&W76VC¢‚’°¢æf–vF÷"çW6‚€¢6öçFW‡BÀ¢ÖFW&–ÅvU&÷WFR€¢'V–ÆFW#¢†V&æ6T6öçFW‡B’²v–æF÷w4V&æ6RçvF6‚†V&æ6T6öçFW‡B“²&WGW&â7GVFVçDFö7VÖVçG567&VVâ€¢7GVFVçD–C¢Fö2æ–BÀ¢7GVFVçDFF¢ÖÅ7G&–ærÂG–æÖ–3âæg&öÒ‡7GVFVçB’À¢“²ÒÀ¢’À¢“°¢ÒÀ¢–6öã¢6öç7B–6öâ€¢–6öç2æföÆFW%ö6÷•÷&÷VæFVBÀ¢6—¦S¢bÀ¢’À¢Æ&VÃ¢6öç7BFW‡B€¢u7GVFVçB–çfVçF÷'’rÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢föçE6—¦S¢ãRÀ¢föçEvV–v‡C¢föçEvV–v‡BçssÀ¢’À¢’À¢’À¢’À¢ÒÀ¢’À¢’À¢6öÇVÖâ€¢Ö–ä†—56—¦S¢Ö–ä†—56—¦RæÖ–âÀ¢6†–ÆG&Vã¢°¢6öçF–æW"€¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc#TC3cb’çv—F„÷6—G’ƒã"’’À¢6†S¢&÷…6†Ræ6—&6ÆRÀ¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR†6öç7B6öÆ÷"ƒ„dc#TC3cb’çv—F„÷6—G’ƒã3’’’À¢’À¢6†–ÆC¢–6öä'WGFöâ€¢FööÇF—¢v–æF÷w5V”ÆæwVvRçG&ç6ÆFR‚uv†G4&VçBr’À¢–6öã¢f–6öâ€¢föçDvW6öÖT–6öç2çv†G6À¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dc#TC3cb’’À¢6—¦S¢#"À¢’À¢öå&W76VC¢‚’°¢f–æÂ6öçF7BÒ7GVFVçE²w&VçD6öçF7BuÓòçFõ7G&–ær‚’óòrs°¢f–æÂ6ÆVäçVÒÒ6öçF7Bç&WÆ6TÆÂ…&VtW‡‡"uÄBr’Ârr“°¢–b†6ÆVäçVÒæÆVæwF‚ãÒ’°¢f–æÂvçVÒÒ6ÆVäçVÒæÆVæwF‚ÓÒòs“F6ÆVäçVÒr¢6ÆVäçVÓ°¢‡FÖÂçv–æF÷ræ÷Vâ‚v‡GG3¢ò÷væÖRòGvçVÒrÂuö&Ææ²r“°¢ÒVÇ6R°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"†&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’Â6öçFVçC¢FW‡B‚u7GVFVçB¶fÆ–B6öçF7BçVÖ&W"æ†’†’r’’À¢“°¢Ð¢ÒÀ¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢6öçF–æW"€¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2æ&ÇVT66VçBçv—F„÷6—G’ƒã’’À¢6†S¢&÷…6†Ræ6—&6ÆRÀ¢’À¢6†–ÆC¢–6öä'WGFöâ€¢FööÇF—¢v–æF÷w5V”ÆæwVvRçG&ç6ÆFR‚tVF—B&V6÷&Br’À¢–6öã¢–6öâ„–6öç2æVF—E÷&÷VæFVBÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æ&ÇVT66VçB’Â6—¦S¢‚’À¢öå&W76VC¢‚’ÓâöVF—E7GVFVçB†Fö2æ–BÂ7GVFVçB’À¢’À¢’À¢ÒÀ¢’À¢ÒÀ¢’À¢“°¢ÒÀ¢“°¢ÒÀ¢’À¢’À¢ÒÀ¢’À¢“°¢Ð ¢–çWDFV6÷&F–öâöF–Æöt–çWB…7G&–ær†–çB’°¢&WGW&â–çWDFV6÷&F–öâ€¢Æ&VÅFW‡C¢†–çBÀ¢Æ&VÅ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æw&W’’ÂföçE6—¦S¢2’À¢f–ÆÆVC¢G'VRÀ¢f–ÆÄ6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc###"’’À¢6öçFVçEFF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2††÷&—¦öçFÃ¢"ÂfW'F–6Ã¢‚’À¢&÷&FW#¢÷WFÆ–æT–çWD&÷&FW"†&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ‚’Â&÷&FW%6–FS¢&÷&FW%6–FRææöæR’À¢“°¢Ð§Ð ¢òòÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÐ¢òòEdä4TB4UED”äu0¢òòÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÐ¦6Æ7277v÷&DÖævVÖVçE67&VVâW‡FVæG27FFVÆW75v–FvWB°¢6öç7B77v÷&DÖævVÖVçE67&VVâ‡·7WW"æ¶W—Ò“° ¢÷fW'&–FP¢v–FvWB'V–ÆB„'V–ÆD6öçFW‡B6öçFW‡B’µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢&WGW&â66fföÆB€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc#C’’À¢&#¢&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢F—FÆS¢6öç7BFW‡B‚u77v÷&BÖævVÖVçBr’À¢’À¢&öG“¢6–ævÆT6†–ÆE67&öÆÅf–Wr€¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ‚’À¢6†–ÆC¢6VçFW"€¢6†–ÆC¢6öç7G&–æVD&÷‚€¢6öç7G&–çG3¢6öç7B&÷„6öç7G&–çG2†Ö…v–GFƒ¢“’À¢6†–ÆC¢6öç7Bõv–æF÷w56V7F–öå77v÷&DÆö6·5æVÂ‚’À¢’À¢’À¢’À¢“°¢Ð§Ð ¦6Æ72Gfæ6VE6WGF–æw567&VVâW‡FVæG27FFVgVÅv–FvWB°¢6öç7BGfæ6VE6WGF–æw567&VVâ‡·7WW"æ¶W’ÇF†—2æ6öææV7F–öç4öæÇ“ÖfÇ6WÒ“°¢f–æÂ&ööÂ6öææV7F–öç4öæÇ“° ¢÷fW'&–FP¢7FFSÄGfæ6VE6WGF–æw567&VVãâ7&VFU7FFR‚’ÓâôGfæ6VE6WGF–æw567&VVå7FFR‚“°§Ð ¦6Æ72ôGfæ6VE6WGF–æw567&VVå7FFRW‡FVæG27FFSÄGfæ6VE6WGF–æw567&VVãâ°¢f–æÂövÖ–ÂÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢f–æÂ÷67&—BÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢7G&–æsòöÆ–æ¶VDvÖ–Ã°¢7G&–æsòöÆ–æ¶VE67&—C°¢&ööÂöÆöF–ærÒG'VS°¢&ööÂ÷6f–ærÒfÇ6S°¢&ööÂöÖævVD6öææV7F–öãÖfÇ6S°¢&ööÂöVF—F–ætG&—fSÖfÇ6S° ¢&ööÂvWBöÆ–æ¶VBÓà¢öVF—F–ætG&—fRbb…öÆ–æ¶VE67&—CòçG&–Ò‚’æ—4æ÷DV×G’óòfÇ6R“° ¢÷fW'&–FP¢fö–B–æ—E7FFR‚’°¢7WW"æ–æ—E7FFR‚“°¢öÆöB‚“°¢Ð ¢÷fW'&–FP¢fö–BF—7÷6R‚’°¢övÖ–ÂæF—7÷6R‚“°¢÷67&—BæF—7÷6R‚“°¢7WW"æF—7÷6R‚“°¢Ð ¢gWGW&SÇfö–CâöÆöB‚’7–æ2°¢G'’°¢f–æÂFFÒv—Bv–æF÷w4W‡FW&æÄ6öææV7F–öç2æÆöB‚“°¢f–æÂÖævVCÖv—B6VçG&Å66†ööÄ6Æ÷VBç6fVB‚“°¢–b†ÖævVE²vÖævVBuÓÓ×G'VR—¶FF²vvöövÆTVÖ–ÂuÓÖÖævVE²vvöövÆTVÖ–ÂuÓóòrs¶FF²vvöövÆU67&—EW&ÂuÓÖÖævVE²w67&—EW&ÂuÓ·Ð¢–b‚Ö÷VçFVB’&WGW&ã°¢6WE7FFR‚‚’°¢öÖævVD6öææV7F–öãÖÖævVE²vÖævVBuÓÓ×G'VS°¢öÆ–æ¶VDvÖ–ÂÒFF²vvöövÆTVÖ–ÂuÓòçFõ7G&–ær‚’çG&–Ò‚“°¢öÆ–æ¶VE67&—BÒFF²vvöövÆU67&—EW&ÂuÓòçFõ7G&–ær‚’çG&–Ò‚“°¢övÖ–ÂçFW‡BÒöÆ–æ¶VDvÖ–Âóòrs°¢÷67&—BçFW‡BÒöÆ–æ¶VE67&—Bóòrs°¢öÆöF–ærÒfÇ6S°¢Ò“° ¢f–æÂÆöFVEW&ÂÒöÆ–æ¶VE67&—CòçG&–Ò‚’óòrs°¢–b†ÆöFVEW&Âæ—4æ÷DV×G’’°¢Væv—FVB€¢÷fW&–g”G&—fR†ÆöFVEW&Â’À¢“°¢ÒVÇ6R°¢v–æF÷w56W'f–6U7FGW2æ–ç7Fæ6RçVæ†VÇF‡’€¢v–æF÷w56W'f–6UG—RævöövÆTG&—fRÀ¢tvöövÆRG&—fRò267&—B6öææV7FVBæ†’†’ârÀ¢“°¢Ð¢Ò6F6‚†R’°¢–b‚Ö÷VçFVB’&WGW&ã°¢6WE7FFR‚‚’ÓâöÆöF–ærÒfÇ6R“°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"†6öçFVçC¢FW‡B‚tGfæ6VB6WGF–æw2ÆöBW'&÷#¢FRr’’À¢“°¢Ð¢Ð ¢gWGW&SÇfö–Câ÷fW&–g”G&—fR…7G&–ærW&Â’7–æ2°¢f–æÂ÷&–v–ãÔf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–C°¢v–æF÷w56W'f–6U7FGW2æ–ç7Fæ6Ræ6†V6¶–ær…v–æF÷w56W'f–6UG—RævöövÆTG&—fRÂt6†V6¶–ærF†R7GVÂ66†ööÂG&—fRò267&—B6öææV7F–öî(
br“°¢G'’°¢f–æÂ6fVCÖv—B6VçG&Å66†ööÄ6Æ÷VBç6fVB‚“°¢–b‡6fVE²vÖævVBuÓÓ×G'VR’°¢f–æÂ&W7VÇCÖv—BÖævVE66†ööÅ6W76–öâæ6ÆÄf÷%66†ööÂ‡6fVE²w66†ööÄ–BuÒÂvÖævVB÷7F÷&vRö6†V6²rÇ·Ò“°¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÖ÷&–v–â’&WGW&ã°¢f–æÂ66÷VçC×&W7VÇE²vvöövÆTVÖ–ÂuÓòçFõ7G&–ær‚“óòrs°¢–b†66÷VçBæ—4æ÷DV×G’’°¢v—B6VçG&Å66†ööÄ6Æ÷VBçWFFU6W76–öâ‡6fVE²w66†ööÄ–BuÒÇ²vvöövÆTVÖ–Âs¦66÷VçGÒÆW‡V7FVEV–C§6fVE²wV–BuÒ“°¢–b†Ö÷VçFVB—6WE7FFR‚‚“ÓåöÆ–æ¶VDvÖ–ÃÖ66÷VçB“°¢Ð¢v–æF÷w56W'f–6U7FGW2æ–ç7Fæ6Ræ†VÇF‡’…v–æF÷w56W'f–6UG—RævöövÆTG&—fRÂu66†ööÂG&—fRòu27GVÂfW&–f–6F–öâ7V66VVFVBâr“°¢ÒVÇ6R°¢f–æÂ†VÇF‡“Öv—Bv–æF÷w4&6¶VæD'&–FvRçFW7E&VÖ÷FR…W&’ç'6R‡W&Â’“°¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÖ÷&–v–â—&WGW&ã°¢–b‚†VÇF‡’—F‡&÷r7FFTW'&÷"‚u66†ööÂG&—fR†VÇF‚6†V6²f–ÆVBâr“°¢Ð¢Ò6F6‚†R’°¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–CÓÖ÷&–v–â’v–æF÷w56W'f–6U7FGW2æ–ç7Fæ6RçVæ†VÇF‡’…v–æF÷w56W'f–6UG—RævöövÆTG&—fRÂu66†ööÂG&—fRòu2W'&÷#¢FRr“°¢Ð¢Ð ¢gWGW&SÇfö–Câ÷6fR‚’7–æ2°¢–b…÷6f–ær’&WGW&ã°¢f–æÂVÖ–ÂÒövÖ–ÂçFW‡BçG&–Ò‚“°¢f–æÂW&ÂÒ÷67&—BçFW‡BçG&–Ò‚“° ¢f–æÂÖævVE6W76–öãÖv—B6VçG&Å66†ööÄ6Æ÷VBç6fVB‚“°¢–b†ÖævVE6W76–öå²vÖævVBuÒ×G'VRbb†VÖ–Âæ—4V×G’ÇÂVÖ–ÂçFôÆ÷vW$66R‚’æVæG5v—F‚‚tvÖ–Âæ6öÒr’’’°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B‚ufÆ–B66†ööÂvÖ–Â”BFÆV–ââr’À¢’À¢“°¢&WGW&ã°¢Ð¢–b‚W&Âç7F'G5v—F‚‚v‡GG3¢ò÷67&—BævöövÆRæ6öÒòr’’°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B‚ufÆ–BvöövÆR267&—BöW†V2U$ÂFÆV–ââr’À¢’À¢“°¢&WGW&ã°¢Ð ¢f–æÂFÖ–ä&÷fÅFö¶VãÖv—B&WVW7Ev–æF÷w4FÖ–ä&÷fÂ†6öçFW‡BÀ¢66÷S¢vG&—fRÖ6öææV7F–öârÇF&vWC§W&Â“°¢–b†FÖ–ä&÷fÅFö¶VãÓÖçVÆÂÇÂÖ÷VçFVB—&WGW&ã°¢6WE7FFR‚‚’Óâ÷6f–ærÒG'VR“°¢f–æÂ÷&–v–ãÔf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–C°¢f"6öææV7FVDVÖ–ÃÖVÖ–Ã°¢G'’°¢f–æÂÖævVCÖv—B6VçG&Å66†ööÄ6Æ÷VBç6fVB‚“°¢–b†ÖævVE²vÖævVBuÓÓ×G'VR—°¢f–æÂ&W7VÇCÖv—BÖævVE66†ööÅ6W76–öâæ6ÆÂ‚vÖævVB÷7F÷&vRö6öææV7BrÇ²w67&—EW&Âs§W&ÂÆ–b†FÖ–ä&÷fÅFö¶VâÖçVÆÂ’vFÖ–ä&÷fÅFö¶Vâs¦FÖ–ä&÷fÅFö¶VâÆ–b…öVF—F–ætG&—fR’w&WÆ6Rs§G'VRÆ–b…öVF—F–ætG&—fR’vW‡V7FVE67&—EW&Âs¥öÆ–æ¶VE67&—GÒ“°¢–b‡&W7VÇE²vvöövÆTVÖ–ÂuÒ—27G&–ær’v—B6VçG&Å66†ööÄ6Æ÷VBçWFFU6W76–öâ†ÖævVE²w66†ööÄ–BuÒÇ²vvöövÆTVÖ–Âs§&W7VÇE²vvöövÆTVÖ–Âu×ÒÆW‡V7FVEV–C¦ÖævVE²wV–BuÒ“°¢6öææV7FVDVÖ–Ã×&W7VÇE²vvöövÆTVÖ–ÂuÓòçFõ7G&–ær‚“óòrs°¢v—B6VçG&Å66†ööÄ6Æ÷VBçWFFU6W76–öâ†ÖævVE²w66†ööÄ–BuÒÇ²w67&—EW&Âs§W&ÇÒÆW‡V7FVEV–C¦ÖævVE²wV–BuÒ“°¢v—Bv–æF÷w57–æ4Væv–æRæ–ç7Fæ6Ræ7F—fFT7W'&VçD6öææV7F–öç2†ÆÆ÷u—&–æs¦fÇ6R“°¢ÖVÇ6W°¢v—Bv–æF÷w4FÖ–å6V7W&—G’æ6öç7VÖT&÷fÂ€¢Fö¶Vã¦FÖ–ä&÷fÅFö¶VâÇ66÷S¢vG&—fRÖ6öææV7F–öârÇF&vWC§W&Â“°¢v—Bv–æF÷w57–æ4Væv–æRæ–ç7Fæ6Ræ6†ævTvöövÆT6öææV7F–öâ€¢VÖ–Ã¦VÖ–ÂÇ67&—EW&Ã§W&Â“°¢Ð¢–b‚Ö÷VçFVBÇÂf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÖ÷&–v–â’&WGW&ã°¢6WE7FFR‚‚’°¢öÆ–æ¶VDvÖ–ÂÒ6öææV7FVDVÖ–Ã°¢öVF—F–ætG&—fSÖfÇ6S°¢öÆ–æ¶VE67&—BÒW&Ã°¢÷6f–ærÒfÇ6S°¢Ò“°¢Væv—FVB€¢÷fW&–g”G&—fR‡W&Â’À¢“°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷"ƒ„dcƒƒB’’À¢6öçFVçC¢FW‡B‚tvöövÆRG&—fR6öæf–wW&F–öâ6fR†òv–’âr’À¢’À¢“°¢Ò6F6‚†R’°¢–b‚Ö÷VçFVB’&WGW&ã°¢6WE7FFR‚‚’Óâ÷6f–ærÒfÇ6R“°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B‚u6fRW'&÷#¢FRr’À¢’À¢“°¢Ð¢Ð ¢gWGW&SÇfö–Câö&6·WG&—fR‚’7–æ2°¢–b…÷6f–ær—&WGW&ã·6WE7FFR‚‚“Óå÷6f–æs×G'VR“°¢f–æÂ6fVCÖv—B6VçG&Å66†ööÄ6Æ÷VBç6fVB‚“°¢f–æÂ6Æ÷VCÔ6VçG&Å66†ööÄ6Æ÷VB†VæGö–çC§6fVE²vVæGö–çBuÓóô6VçG&Å66†ööÄ6Æ÷VBæ•W&Â“°¢G'’°¢v—Bv–æF÷w57–æ4Væv–æRæ–ç7Fæ6Rç&W&TG&—fT&6·W‚“°¢–b…v–æF÷w57–æ4Væv–æRæ–ç7Fæ6Rç7–æ4&Æö6¶VB—F‡&÷r7FFTW'&÷"‚u&W6öÇfR66†ööÂ7–æ2&Vf÷&R7&VF–ærG&—fR&6·Wâr“°¢v—B6Æ÷VBæ&6·W‚“°¢–b†Ö÷VçFVB•66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"†6öç7B6æ6´&"†6öçFVçC¥FW‡B‚t&6·W6fVBFòF†—266†ööÂvöövÆRG&—fRâr’’“°¢Ö6F6‚†R—¶–b†Ö÷VçFVB•66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"…6æ6´&"†6öçFVçC¥FW‡B‚tG&—fR&6·Wf–ÆVC¢FRr’’“·Ð¢f–æÆÇ—¶6Æ÷VBæ6Æ÷6R‚“¶–b†Ö÷VçFVB—6WE7FFR‚‚“Óå÷6f–æsÖfÇ6R“·Ð¢Ð ¢gWGW&SÇfö–Câ÷VæÆ–æ²‚’7–æ2°¢f–æÂ÷&–v–ãÔf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–C°¢–b†v—Bv–æF÷w4FÖ–å6V7W&—G’æ—4ÖævVB’°¢–b‚Ö÷VçFVB—&WGW&ã°¢f–æÂ&÷fVCÖv—B&WVW7Ev–æF÷w4FÖ–ä&÷fÂ†6öçFW‡BÀ¢66÷S¢w&÷FV7FVB×6WGF–æw2rÇF&vWC¢w66†ööÅöG&—fUöVF—Br“°¢–b†&÷fVCÓÖçVÆÂÇÂÖ÷VçFVBÇÀ¢f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÖ÷&–v–â—&WGW&ã°¢G'’°¢v—Bv–æF÷w4FÖ–å6V7W&—G’æ6öç7VÖT&÷fÂ€¢Fö¶Vã¦&÷fVBÇ66÷S¢w&÷FV7FVB×6WGF–æw2rÀ¢F&vWC¢w66†ööÅöG&—fUöVF—Br“°¢–b†Ö÷VçFVBbbf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–CÓÖ÷&–v–â¢6WE7FFR‚‚’ÓâöVF—F–ætG&—fS×G'VR“°¢Ò6F6‚†W'&÷"’°¢–b†Ö÷VçFVB•66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"†6öçFVçC¥FW‡B‚tFÖ–âW&Ö—76–öâf–ÆVC¢FW'&÷"r’’“°¢Ð¢&WGW&ã°¢Ð¢–b‚v–æF÷w4Æö6Å6V7W&—G’æ6öæf–wW&VB—µ66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"†6öç7B6æ6´&"†6öçFVçC¥FW‡B‚u6WBÆö6²–â77v÷&BÖævVÖVçB&Vf÷&R6†æv–ærG&—fRâr’’“·&WGW&ã·Ð¢f–æÂ7W&RÒv—B6†÷tF–ÆösÆ&ööÃâ€¢6öçFW‡C¢6öçFW‡BÀ¢&'&–W$F—6Ö—76–&ÆS¢fÇ6RÀ¢'V–ÆFW#¢†7G‚’²v–æF÷w4V&æ6RçvF6‚†7G‚“²&WGW&âÆW'DF–Æör€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢F—FÆS¢FW‡B€¢t&R–÷R7W&SòrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢’À¢6öçFVçC¢FW‡B€¢t6†ævRF†R6fVBG&—fR6öææV7F–öãò–÷W"W†—7F–ærf–ÆW2&VÖ–â&W6W'fVBâ3×6V6öæBFVÆ’æBÆö6²fW&–f–6F–öâ&R&WV—&VBârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSs’’À¢’À¢7F–öç3¢°¢FW‡D'WGFöâ€¢öå&W76VC¢‚’Óâæf–vF÷"ç÷†7G‚ÂfÇ6R’À¢6†–ÆC¢6öç7BFW‡B‚t6æ6VÂr’À¢’À¢VÆWfFVD'WGFöâ€¢7G–ÆS¢VÆWfFVD'WGFöâç7G–ÆTg&öÒ€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Rç&–Ö'’À¢f÷&Vw&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræöå&–Ö'’À¢’À¢öå&W76VC¢‚’Óâæf–vF÷"ç÷†7G‚ÂG'VR’À¢6†–ÆC¢6öç7BFW‡B‚t6öçF–çVRr’À¢’À¢ÒÀ¢“²ÒÀ¢“°¢–b‡7W&RÒG'VRÇÂÖ÷VçFVB’&WGW&ã° ¢f–æÂfW&–f–VBÒv—B6†÷tF–ÆösÆ&ööÃâ€¢6öçFW‡C¢6öçFW‡BÀ¢&'&–W$F—6Ö—76–&ÆS¢fÇ6RÀ¢'V–ÆFW#¢†V&æ6T6öçFW‡B’²v–æF÷w4V&æ6RçvF6‚†V&æ6T6öçFW‡B“²&WGW&â6öç7BôG&—fUVæÆ–æµ6V7W&—G”F–Æör‚“²ÒÀ¢“°¢–b‡fW&–f–VBÒG'VRÇÂÖ÷VçFVBÇÂf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÖ÷&–v–â’&WGW&ã°¢f–æÂ&÷fVCÖv—B&WVW7Ev–æF÷w4FÖ–ä&÷fÂ†6öçFW‡BÀ¢66÷S¢w&÷FV7FVB×6WGF–æw2rÇF&vWC¢w66†ööÅöG&—fUöVF—Br“°¢–b†&÷fVCÓÖçVÆÂÇÂÖ÷VçFVBÇÂf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÖ÷&–v–â—&WGW&ã°¢G'’°¢v—Bv–æF÷w4FÖ–å6V7W&—G’æ6öç7VÖT&÷fÂ€¢Fö¶Vã¦&÷fVBÇ66÷S¢w&÷FV7FVB×6WGF–æw2rÇF&vWC¢w66†ööÅöG&—fUöVF—Br“°¢–b‚Ö÷VçFVGÇÄf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÖ÷&–v–â—&WGW&ã°¢òòVF—F–ærFöW2æ÷BF—66öææV7B÷"W&6RF†RW†—7F–ær66†ööÂ7F÷&vRà¢6WE7FFR‚‚’ÓâöVF—F–ætG&—fS×G'VR“°¢Ò6F6‚†W'&÷"’°¢–b†Ö÷VçFVB•66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"†6öçFVçC¥FW‡B‚tFÖ–æ—7G&F÷"&÷fÂf–ÆVC¢FW'&÷"r’’“°¢Ð¢Ð ¢–çWDFV6÷&F–öâö–çWB…7G&–ærFW‡BÂ–6öäFF–6öâ’Óâ–çWDFV6÷&F–öâ€¢†–çEFW‡C¢FW‡BÀ¢†–çE7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3’’À¢&Vf—„–6öã¢–6öâ†–6öâÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æ÷&ævT66VçB’’À¢f–ÆÆVC¢G'VRÀ¢f–ÆÄ6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc“b’’À¢&÷&FW#¢÷WFÆ–æT–çWD&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ"’À¢&÷&FW%6–FS¢&÷&FW%6–FRææöæRÀ¢’À¢“° ¢v–FvWBö–æfò…7G&–ærÆ&VÂÂ7G&–ærfÇVRÂ–6öäFF–6öâ’Óâ6öçF–æW"€¢v–GFƒ¢F÷V&ÆRæ–æf–æ—G’À¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ2’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc“b’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ"’À¢’À¢6†–ÆC¢&÷r€¢6†–ÆG&Vã¢°¢–6öâ†–6öâÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öç7B6öÆ÷"ƒ„dcDD4db’’’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB€¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B†Æ&VÂÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’ÂföçE6—¦S¢’’À¢6öç7B6—¦VD&÷‚††V–v‡C¢2’À¢6VÆV7F&ÆUFW‡B€¢fÇVRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSs’ÂföçE6—¦S¢ãR’À¢’À¢ÒÀ¢’À¢’À¢ÒÀ¢’À¢“° ¢÷fW'&–FP¢v–FvWB'V–ÆB„'V–ÆD6öçFW‡B6öçFW‡B’µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢&WGW&â66fföÆB€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc#C’’À¢&#¢&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢F—FÆS¢6öç7BFW‡B‚tGfæ6VB6WGF–æw2r’À¢’À¢&öG“¢öÆöF–æp¢ò6VçFW"€¢6†–ÆC¢6—&7VÆ%&öw&W74–æF–6F÷"†6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcƒƒB’’’¢¢6–ævÆT6†–ÆE67&öÆÅf–Wr€¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ‚’À¢6†–ÆC¢6VçFW"€¢6†–ÆC¢6öç7G&–æVD&÷‚€¢6öç7G&–çG3¢6öç7B&÷„6öç7G&–çG2†Ö…v–GFƒ¢“’À¢6†–ÆC¢6öÇVÖâ€¢6†–ÆG&Vã¢°¢6öçF–æW"€¢v–GFƒ¢F÷V&ÆRæ–æf–æ—G’À¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ‚’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ‚’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FS’’À¢’À¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢&÷r€¢6†–ÆG&Vã¢°¢–6öâ„–6öç2æFE÷FõöG&—fU÷&÷VæFVBÀ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcDD4db’’’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB€¢6†–ÆC¢FW‡B€¢tvöövÆRG&—fR–çFVw&F–öârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçE6—¦S¢bÀ¢föçEvV–v‡C¢föçEvV–v‡BçsƒÀ¢’À¢’À¢’À¢6öç7Bv–æF÷w57FGW4ÆVB€¢6W'f–6S¢v–æF÷w56W'f–6UG—RævöövÆTG&—fRÀ¢’À¢ÒÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢–b…öÆ–æ¶VB’ââå°¢ö–æfò‚tÆ–æ¶VBvÖ–Â”BrÂ…öÆ–æ¶VDvÖ–Ãòæ—4æ÷DV×G“óöfÇ6R“õöÆ–æ¶VDvÖ–Â¢t66÷VçBVæf–Æ&ÆRg&öÒF†—2FWÆ÷–ÖVçBrÀ¢–6öç2æÖ–Åö÷WFÆ–æU÷&÷VæFVB’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢ö–æfò‚tvöövÆR267&—BU$ÂrÀ¢öÆ–æ¶VE67&—BóòrrÂ–6öç2æÆ–æµ÷&÷VæFVB’À¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢FW‡B€¢u7GVFVçBFö7VÖVçG2ÂfVR†—7F÷'’ÂW†ÒFFW"&W÷'B6&G2Æ–æ¶VBvöövÆR&6¶VæBÖR6fR†öævRârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcC”R’’À¢föçE6—¦S¢À¢†V–v‡C¢ãB’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À ¢6—¦VD&÷‚€¢v–GFƒ¢F÷V&ÆRæ–æf–æ—G’À¢6†–ÆC¢÷WFÆ–æVD'WGFöâæ–6öâ€¢öå&W76VC¢÷6f–æròçVÆÂ¢÷VæÆ–æ²À¢–6öã¢6öç7B–6öâ„–6öç2ç7–æ5öÇE÷&÷VæFVB’À¢Æ&VÃ¢6öç7BFW‡B‚t6†ævRr’À¢7G–ÆS¢÷WFÆ–æVD'WGFöâç7G–ÆTg&öÒ€¢f÷&Vw&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Rç&–Ö'’À¢6–FS¢&÷&FW%6–FR€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2æ÷&ævT66VçB¢çv—F„÷6—G’ƒãR’’À¢’À¢’À¢’À¢ÒVÇ6Rââå°¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢övÖ–ÂÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã ¢ö–çWB‚u66†ööÂvÖ–Â”BrÂ–6öç2æÖ–Åö÷WFÆ–æR’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢÷67&—BÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢ö–çWB€¢tvöövÆR267&—BöW†V2U$ÂrÀ¢–6öç2æÆ–æµ÷&÷VæFVB’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢6—¦VD&÷‚€¢v–GFƒ¢F÷V&ÆRæ–æf–æ—G’À¢6†–ÆC¢VÆWfFVD'WGFöâæ–6öâ€¢öå&W76VC¢÷6f–æròçVÆÂ¢÷6fRÀ¢7G–ÆS¢VÆWfFVD'WGFöâç7G–ÆTg&öÒ€¢&6¶w&÷VæD6öÆ÷# ¢v–æF÷w4V&æ6Rç&–Ö'’À¢’À¢–6öã¢÷6f–æp¢ò6—¦VD&÷‚€¢v–GFƒ¢rÀ¢†V–v‡C¢rÀ¢6†–ÆC¢6—&7VÆ%&öw&W74–æF–6F÷"€¢7G&ö¶Uv–GFƒ¢"À¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢¢¢–6öâ„–6öç2æ6Æ÷VEöFöæU÷&÷VæFVBÀ¢6öÆ÷#¢çVÆÂ’À¢Æ&VÃ¢FW‡B€¢÷6f–æròu6f–ærâââr¢t6öææV7BvöövÆRG&—fRrÀ¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢çVÆÂ’À¢’À¢’À¢’À¢ÒÀ¢ÒÀ¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢6öç7Bv–æF÷w56WGF–æw5æVÂ€¢6†÷tÆö6ÄÆö6³¢fÇ6RÀ¢6†÷tf—&V&6S¢G'VRÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢6öç7Bv–æF÷w4Æ–6Vç6U6WGF–æw5æVÂ‚’À¢–b‚v–FvWBæ6öææV7F–öç4öæÇ’–6öç7B&öÖ÷F–öåöÆ–7•7v—F6‚‚’À¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢–b‚v–FvWBæ6öææV7F–öç4öæÇ’–6öç7Bv–æF÷w4Æö6Å7F÷&vT6&B‚’À¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢–b‚v–FvWBæ6öææV7F–öç4öæÇ’–6öç7BôGfæ6VE7GVFVçEV–E6WGF–æw5æVÂ‚’À¢–b‚v–FvWBæ6öææV7F–öç4öæÇ’’ââå°¢6öç7B6—¦VD&÷‚††V–v‡C¢#’À¢÷WFÆ–æVD'WGFöâæ–6öâ†–6öã¢6öç7B–6öâ„–6öç2ç&W7F÷&U÷&÷VæFVB’À¢Æ&VÃ¢6öç7BFW‡B‚u&W6WB6WGF–æw2r’À¢öå&W76VC¢‚’Óâv–æF÷w5&VfW&Væ6W5&W6WBæ6öæf—&ÔæE&W6WB†6öçFW‡B’’À¢ÒÀ¢ÒÀ¢’À¢’À¢’À¢’À¢“°¢Ð§Ð   ¦6Æ72õv–æF÷w56V7F–öå77v÷&DÆö6·5æVÂW‡FVæG27FFVgVÅv–FvWB°¢6öç7Bõv–æF÷w56V7F–öå77v÷&DÆö6·5æVÂ‚“° ¢÷fW'&–FP¢7FFSÅõv–æF÷w56V7F–öå77v÷&DÆö6·5æVÃâ7&VFU7FFR‚’Óà¢õv–æF÷w56V7F–öå77v÷&DÆö6·5æVÅ7FFR‚“°§Ð ¦6Æ72õv–æF÷w56V7F–öå77v÷&DÆö6·5æVÅ7FFP¢W‡FVæG27FFSÅõv–æF÷w56V7F–öå77v÷&DÆö6·5æVÃâ°¢f–æÂÖÅ7G&–ærÂ&ööÃâö6öæf–wW&VBÒÅ7G&–ærÂ&ööÃç·Ó°¢f–æÂÖÅ7G&–ærÂ&ööÃâöVæ&ÆVBÒÅ7G&–ærÂ&ööÃç·Ó°¢7G&–æsòö'W7”¶W“°¢&ööÂöÆöF–ærÒG'VS° ¢÷fW'&–FP¢fö–B–æ—E7FFR‚’°¢7WW"æ–æ—E7FFR‚“°¢öÆöB‚“°¢Ð ¢gWGW&SÇfö–CâöÆöB‚’7–æ2°¢f–æÂ6öæf–wW&VBÒÅ7G&–ærÂ&ööÃç·Ó°¢f–æÂVæ&ÆVBÒÅ7G&–ærÂ&ööÃç·Ó° ¢G'’°¢f÷"†f–æÂFVf–æ—F–öâ–â÷v–æF÷w56V7F–öäÆö6´FVf–æ—F–öç2’°¢6öæf–wW&VE¶FVf–æ—F–öâæ¶W•ÒÐ¢v—Bv–æF÷w56V7F–öäÆö6·2æ6öæf–wW&VB†FVf–æ—F–öâæ¶W’“°¢Væ&ÆVE¶FVf–æ—F–öâæ¶W•ÒÐ¢v—Bv–æF÷w56V7F–öäÆö6·2æVæ&ÆVB†FVf–æ—F–öâæ¶W’“°¢Ð¢Ò6F6‚†R’°¢FV'Vu&–çB‚u6V7F–öâÆö6²6WGF–æw2ÆöBv&æ–æs¢FRr“°¢Ð ¢–b‚Ö÷VçFVB’&WGW&ã°¢6WE7FFR‚‚’°¢ö6öæf–wW&V@¢âæ6ÆV"‚¢âæFDÆÂ†6öæf–wW&VB“°¢öVæ&ÆV@¢âæ6ÆV"‚¢âæFDÆÂ†Væ&ÆVB“°¢öÆöF–ærÒfÇ6S°¢ö'W7”¶W’ÒçVÆÃ°¢Ò“°¢Ð ¢gWGW&SÇfö–CâöVF—E77v÷&B€¢õv–æF÷w56V7F–öäÆö6´FVf–æ—F–öâFVf–æ—F–öâÀ¢’7–æ2°¢f–æÂ—46†ævRÒö6öæf–wW&VE¶FVf–æ—F–öâæ¶W•ÒÓÒG'VS°¢f–æÂ7W'&VçBÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢f–æÂæW‡BÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢f–æÂ6öæf—&ÒÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢7G&–æsòW'&÷#°¢&ööÂ6f–ærÒfÇ6S°¢&ööÂö'67W&RÒG'VS° ¢f–æÂ6fVBÒv—B6†÷tF–ÆösÆ&ööÃâ€¢6öçFW‡C¢6öçFW‡BÀ¢&'&–W$F—6Ö—76–&ÆS¢fÇ6RÀ¢'V–ÆFW#¢†F–Æöt6öçFW‡B’µv–æF÷w4V&æ6RçvF6‚†F–Æöt6öçFW‡B“°¢&WGW&â7FFVgVÄ'V–ÆFW"€¢'V–ÆFW#¢†6öçFW‡BÂ6WDF–Æöu7FFR’µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢gWGW&SÇfö–Câ6fR‚’7–æ2°¢–b‡6f–ær’&WGW&ã° ¢–b†—46†ævRbb7W'&VçBçFW‡Bæ—4V×G’’°¢6WDF–Æöu7FFR‚‚’ÓâW'&÷"Òt7W'&VçB77v÷&B&WV—&VB†’âr“°¢&WGW&ã°¢Ð¢–b‚v–æF÷w56V7F–öäÆö6·2çfÆ–DæWu77v÷&B†FVf–æ—F–öâæ¶W’ÆæW‡BçFW‡B’’°¢6WDF–Æöu7FFR€¢‚’ÓâW'&÷"Òtæ–77v÷&BGµv–æF÷w56V7F–öäÆö6·2ææWu77v÷&E&ævR†FVf–æ—F–öâæ¶W’—Ò6†&7FW'2¶†òÂ&–æW‡G&76W2ârÀ¢“°¢&WGW&ã°¢Ð¢–b†æW‡BçFW‡BÒ6öæf—&ÒçFW‡B’°¢6WDF–Æöu7FFR‚‚’ÓâW'&÷"Òu77v÷&BÖF6‚æ†’¶"&†âr“°¢&WGW&ã°¢Ð ¢6WDF–Æöu7FFR‚‚’°¢6f–ærÒG'VS°¢W'&÷"ÒçVÆÃ°¢Ò“° ¢G'’°¢°¢f–æÂ&÷fVCÖv—B&WVW7Ev–æF÷w4FÖ–ä&÷fÂ€¢F–Æöt6öçFW‡BÀ¢66÷S¢w&÷FV7FVB×6WGF–æw2rÀ¢F&vWC¢w6V7F–öâÖÆö6²òG¶FVf–æ—F–öâæ¶W—Òr“°¢–b†&÷fVCÓÖçVÆÂ’°¢–b†F–Æöt6öçFW‡BæÖ÷VçFVB—6WDF–Æöu7FFR‚‚’Óâ6f–æsÖfÇ6R“°¢&WGW&ã°¢Ð¢v—Bv–æF÷w4FÖ–å6V7W&—G’æ6öç7VÖT&÷fÂ€¢Fö¶Vã¦&÷fVBÇ66÷S¢w&÷FV7FVB×6WGF–æw2rÀ¢F&vWC¢w6V7F–öâÖÆö6²òG¶FVf–æ—F–öâæ¶W—Òr“°¢Ð¢–b†—46†ævR’°¢v—Bv–æF÷w56V7F–öäÆö6·2æ6†ævU77v÷&B€¢6V7F–öä¶W“¢FVf–æ—F–öâæ¶W’À¢7W'&VçE77v÷&C¢7W'&VçBçFW‡BÀ¢æWu77v÷&C¢æW‡BçFW‡BÀ¢“°¢ÒVÇ6R°¢v—Bv–æF÷w56V7F–öäÆö6·2æFE77v÷&B€¢6V7F–öä¶W“¢FVf–æ—F–öâæ¶W’À¢77v÷&C¢æW‡BçFW‡BÀ¢“°¢Ð ¢–b‚F–Æöt6öçFW‡BæÖ÷VçFVB’&WGW&ã°¢æf–vF÷"æöb†F–Æöt6öçFW‡B’ç÷‡G'VR“°¢Ò6F6‚†R’°¢–b‚F–Æöt6öçFW‡BæÖ÷VçFVB’&WGW&ã°¢6WDF–Æöu7FFR‚‚’°¢6f–ærÒfÇ6S°¢W'&÷"ÒP¢çFõ7G&–ær‚¢ç&WÆ6Tf—'7B‚tf÷&ÖDW†6WF–öã¢rÂrr¢ç&WÆ6Tf—'7B‚u7FFTW'&÷#¢rÂrr¢ç&WÆ6Tf—'7B‚t&B7FFS¢rÂrr“°¢Ò“°¢Ð¢Ð ¢–çWDFV6÷&F–öâf–VÆB…7G&–ærÆ&VÂ’°¢&WGW&â–çWDFV6÷&F–öâ€¢Æ&VÅFW‡C¢Æ&VÂÀ¢Æ&VÅ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’’À¢&Vf—„–6öã¢–6öâ€¢–6öç2ç77v÷&E÷&÷VæFVBÀ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcƒƒB’’À¢’À¢7Vff—„–6öã¢–6öä'WGFöâ€¢öå&W76VC¢6f–æp¢òçVÆÀ¢¢‚’Óâ6WDF–Æöu7FFR‚‚’Óâö'67W&RÒö'67W&R’À¢–6öã¢–6öâ€¢ö'67W&P¢ò–6öç2çf—6–&–Æ—G•ööfe÷&÷VæFV@¢¢–6öç2çf—6–&–Æ—G•÷&÷VæFVBÀ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’À¢’À¢’À¢f–ÆÆVC¢G'VRÀ¢f–ÆÄ6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc“b’’À¢&÷&FW#¢÷WFÆ–æT–çWD&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ"’À¢&÷&FW%6–FS¢&÷&FW%6–FRææöæRÀ¢’À¢“°¢Ð ¢&WGW&âÆW'DF–Æör€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢6†S¢&÷VæFVE&V7FævÆT&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ‚’À¢’À¢F—FÆS¢&÷r€¢6†–ÆG&Vã¢°¢–6öâ†FVf–æ—F–öâæ–6öâÂ6öÆ÷#¢FVf–æ—F–öâæ6öÆ÷"’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB€¢6†–ÆC¢FW‡B€¢—46†ævP¢òt6†ævRG¶FVf–æ—F–öâçF—FÆWÒ77v÷&Bp¢¢tFBG¶FVf–æ—F–öâçF—FÆWÒ77v÷&BrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçE6—¦S¢rÀ¢föçEvV–v‡C¢föçEvV–v‡BçsƒÀ¢’À¢’À¢’À¢ÒÀ¢’À¢6öçFVçC¢6—¦VD&÷‚€¢v–GFƒ¢CsÀ¢6†–ÆC¢6öÇVÖâ€¢Ö–ä†—56—¦S¢Ö–ä†—56—¦RæÖ–âÀ¢6†–ÆG&Vã¢°¢–b†—46†ævR’ââå°¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢7W'&VçBÀ¢ö'67W&UFW‡C¢ö'67W&RÀ¢Væ&ÆVC¢6f–ærÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢f–VÆB‚t7W'&VçB77v÷&Br’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢ÒÀ¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢æW‡BÀ¢ö'67W&UFW‡C¢ö'67W&RÀ¢Væ&ÆVC¢6f–ærÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢f–VÆB‚tæWr77v÷&Br’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢6öæf—&ÒÀ¢ö'67W&UFW‡C¢ö'67W&RÀ¢Væ&ÆVC¢6f–ærÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢f–VÆB‚t6öæf—&Ò77v÷&Br’À¢’À¢–b†W'&÷"ÒçVÆÂ’ââå°¢6öç7B6—¦VD&÷‚††V–v‡C¢’’À¢Æ–vâ€¢Æ–væÖVçC¢Æ–væÖVçBæ6VçFW$ÆVgBÀ¢6†–ÆC¢FW‡B€¢W'&÷"À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2ç&VD66VçB’À¢föçE6—¦S¢À¢’À¢’À¢’À¢ÒÀ¢ÒÀ¢’À¢’À¢7F–öç3¢°¢FW‡D'WGFöâ€¢öå&W76VC¢6f–æp¢òçVÆÀ¢¢‚’Óâæf–vF÷"æöb†F–Æöt6öçFW‡B’ç÷†fÇ6R’À¢6†–ÆC¢6öç7BFW‡B‚t6æ6VÂr’À¢’À¢f–ÆÆVD'WGFöâæ–6öâ€¢öå&W76VC¢6f–æròçVÆÂ¢6fRÀ¢–6öã¢6f–æp¢ò6—¦VD&÷‚€¢v–GFƒ¢bÀ¢†V–v‡C¢bÀ¢6†–ÆC¢6—&7VÆ%&öw&W74–æF–6F÷"€¢7G&ö¶Uv–GFƒ¢"À¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢’À¢¢¢6öç7B–6öâ„–6öç2ç6fU÷&÷VæFVBÂ6—¦S¢r’À¢Æ&VÃ¢FW‡B†—46†ævRòt6†ævR77v÷&Br¢tFB77v÷&Br’À¢’À¢ÒÀ¢“°¢ÒÀ¢“°¢ÒÀ¢“° ¢7W'&VçBæF—7÷6R‚“°¢æW‡BæF—7÷6R‚“°¢6öæf—&ÒæF—7÷6R‚“° ¢–b‡6fVBÓÒG'VRbbÖ÷VçFVB’°¢v—BöÆöB‚“°¢–b‚Ö÷VçFVB’&WGW&ã°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcƒƒB’’À¢6öçFVçC¢FW‡B€¢rG¶FVf–æ—F–öâçF—FÆWÒ77v÷&B6fR†òv–W"Æö6²ôâ†’ârÀ¢’À¢’À¢“°¢Ð¢Ð ¢gWGW&SÇfö–Câ÷FövvÆR€¢õv–æF÷w56V7F–öäÆö6´FVf–æ—F–öâFVf–æ—F–öâÀ¢&ööÂfÇVRÀ¢’7–æ2°¢–b…ö'W7”¶W’ÒçVÆÂ’&WGW&ã° ¢–b‡fÇVRbbö6öæf–wW&VE¶FVf–æ—F–öâæ¶W•ÒÒG'VR’°¢v—BöVF—E77v÷&B†FVf–æ—F–öâ“°¢&WGW&ã°¢Ð ¢6WE7FFR‚‚’Óâö'W7”¶W’ÒFVf–æ—F–öâæ¶W’“°¢G'’°¢°¢f–æÂ&÷fVCÖv—B&WVW7Ev–æF÷w4FÖ–ä&÷fÂ†6öçFW‡BÀ¢66÷S¢w&÷FV7FVB×6WGF–æw2rÇF&vWC¢w6V7F–öâÖÆö6²òG¶FVf–æ—F–öâæ¶W—Òr“°¢–b†&÷fVCÓÖçVÆÂ’°¢–b†Ö÷VçFVB—6WE7FFR‚‚’Óâö'W7”¶W“ÖçVÆÂ“°¢&WGW&ã°¢Ð¢v—Bv–æF÷w4FÖ–å6V7W&—G’æ6öç7VÖT&÷fÂ€¢Fö¶Vã¦&÷fVBÇ66÷S¢w&÷FV7FVB×6WGF–æw2rÀ¢F&vWC¢w6V7F–öâÖÆö6²òG¶FVf–æ—F–öâæ¶W—Òr“°¢Ð¢v—Bv–æF÷w56V7F–öäÆö6·2ç6WDVæ&ÆVB€¢6V7F–öä¶W“¢FVf–æ—F–öâæ¶W’À¢fÇVS¢fÇVRÀ¢“°¢v—BöÆöB‚“°¢Ò6F6‚†R’°¢–b‚Ö÷VçFVB’&WGW&ã°¢6WE7FFR‚‚’Óâö'W7”¶W’ÒçVÆÂ“°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B‚tÆö6²WFFRW'&÷#¢FRr’À¢’À¢“°¢Ð¢Ð ¢v–FvWB÷7FGW2†&ööÂVæ&ÆVB’°¢f–æÂ6öÆ÷"ÒVæ&ÆVBò6öç7B6öÆ÷"ƒ„dcC”R’¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚“°¢&WGW&â6öçF–æW"€¢FF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2††÷&—¦öçFÃ¢‚ÂfW'F–6Ã¢B’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢6öÆ÷"çv—F„÷6—G’ƒã’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ#’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢6öÆ÷"çv—F„÷6—G’ƒã#B’’À¢’À¢6†–ÆC¢FW‡B€¢Væ&ÆVBòtôâr¢tôdbrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öÆ÷"’À¢föçE6—¦S¢’À¢föçEvV–v‡C¢föçEvV–v‡Bçs“À¢’À¢’À¢“°¢Ð ¢v–FvWB÷&÷r…õv–æF÷w56V7F–öäÆö6´FVf–æ—F–öâFVf–æ—F–öâ’°¢f–æÂ6öæf–wW&VBÒö6öæf–wW&VE¶FVf–æ—F–öâæ¶W•ÒÓÒG'VS°¢f–æÂVæ&ÆVBÒöVæ&ÆVE¶FVf–æ—F–öâæ¶W•ÒÓÒG'VS°¢f–æÂ'W7’Òö'W7”¶W’ÓÒFVf–æ—F–öâæ¶W“° ¢&WGW&â6öçF–æW"€¢v–GFƒ¢F÷V&ÆRæ–æf–æ—G’À¢Ö&v–ã¢6öç7BVFvT–ç6WG2æöæÇ’‡F÷¢’À¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ2’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc“b’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒB’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢FVf–æ—F–öâæ6öÆ÷"çv—F„÷6—G’ƒãb’’À¢’À¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢&÷r€¢6†–ÆG&Vã¢°¢6öçF–æW"€¢v–GFƒ¢3‚À¢†V–v‡C¢3‚À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢FVf–æ—F–öâæ6öÆ÷"çv—F„÷6—G’ƒã’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ’À¢’À¢6†–ÆC¢–6öâ†FVf–æ—F–öâæ–6öâÂ6öÆ÷#¢FVf–æ—F–öâæ6öÆ÷"Â6—¦S¢#’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB€¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B€¢FVf–æ—F–öâçF—FÆRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçE6—¦S¢2À¢föçEvV–v‡C¢föçEvV–v‡BçsƒÀ¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢2’À¢FW‡B€¢FVf–æ—F–öâç7V'F—FÆRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’À¢föçE6—¦S¢À¢†V–v‡C¢ã3RÀ¢’À¢’À¢ÒÀ¢’À¢’À¢÷7FGW2†Væ&ÆVB’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢R’À¢7v—F6‚€¢fÇVS¢Væ&ÆVBÀ¢7F—fT6öÆ÷#¢FVf–æ—F–öâæ6öÆ÷"À¢öä6†ævVC¢öÆöF–ærÇÂ'W7¢òçVÆÀ¢¢‡fÇVR’Óâ÷FövvÆR†FVf–æ—F–öâÂfÇVR’À¢’À¢ÒÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’’À¢w&€¢76–æs¢‚À¢'Vå76–æs¢‚À¢6†–ÆG&Vã¢°¢÷WFÆ–æVD'WGFöâæ–6öâ€¢öå&W76VC¢öÆöF–ærÇÂ'W7¢òçVÆÀ¢¢‚’ÓâöVF—E77v÷&B†FVf–æ—F–öâ’À¢–6öã¢–6öâ€¢6öæf–wW&VBò–6öç2æ¶W•÷&÷VæFVB¢–6öç2æFE÷&÷VæFVBÀ¢6—¦S¢bÀ¢’À¢Æ&VÃ¢FW‡B€¢6öæf–wW&VBòt6†ævR77v÷&Br¢tFB77v÷&BrÀ¢’À¢7G–ÆS¢÷WFÆ–æVD'WGFöâç7G–ÆTg&öÒ€¢f÷&Vw&÷VæD6öÆ÷#¢FVf–æ—F–öâæ6öÆ÷"À¢6–FS¢&÷&FW%6–FR€¢6öÆ÷#¢FVf–æ—F–öâæ6öÆ÷"çv—F„÷6—G’ƒãCR’À¢’À¢’À¢’À¢–b‚6öæf–wW&VB¢FW‡B€¢u77v÷&Bæ÷B6WBrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3’ÂföçE6—¦S¢’À¢’À¢ÒÀ¢’À¢ÒÀ¢’À¢“°¢Ð ¢÷fW'&–FP¢v–FvWB'V–ÆB„'V–ÆD6öçFW‡B6öçFW‡B’µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢&WGW&â6öçF–æW"€¢v–GFƒ¢F÷V&ÆRæ–æf–æ—G’À¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ‚’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ‚’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FS’’À¢’À¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢&÷r€¢6†–ÆG&Vã¢°¢–6öâ„–6öç2æÆö6µ÷&÷VæFVBÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æ÷&ævT66VçB’’À¢6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB€¢6†–ÆC¢FW‡B€¢u6V7F–öâ77v÷&BÆö6·2rÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçE6—¦S¢bÀ¢föçEvV–v‡C¢föçEvV–v‡Bçs“À¢’À¢’À¢’À¢ÒÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢r’À¢FW‡B€¢tÆö6²&÷FV7G2÷Væ–ærâ÷F†W"6V7F–öâ77v÷&G2&VÖ–â–æFWVæFVçBæB¶VWF†V—"W†—7F–ærfÇVW2ârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’À¢föçE6—¦S¢ãRÀ¢†V–v‡C¢ãCRÀ¢’À¢’À¢6öç7Bv–æF÷w56WGF–æw5æVÂ†Æö6µ&÷töæÇ“§G'VR’À¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢6öç7Bv–æF÷w4FÖ–å77v÷&D6&B‚’À¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢–b…öÆöF–ær¢FF–ær€¢FF–æs¢VFvT–ç6WG2æöæÇ’‡F÷¢‚’À¢6†–ÆC¢6VçFW"€¢6†–ÆC¢6—&7VÆ%&öw&W74–æF–6F÷"†6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcC”R’’’À¢’À¢¢VÇ6P¢f÷"†f–æÂFVf–æ—F–öâ–â÷v–æF÷w56V7F–öäÆö6´FVf–æ—F–öç2¢÷&÷r†FVf–æ—F–öâ’À¢ÒÀ¢’À¢“°¢Ð§Ð ¦6Æ72ôGfæ6VE7GVFVçEV–E6WGF–æw5æVÂW‡FVæG27FFVgVÅv–FvWB°¢6öç7BôGfæ6VE7GVFVçEV–E6WGF–æw5æVÂ‚“° ¢÷fW'&–FP¢7FFSÅôGfæ6VE7GVFVçEV–E6WGF–æw5æVÃâ7&VFU7FFR‚’Óà¢ôGfæ6VE7GVFVçEV–E6WGF–æw5æVÅ7FFR‚“°§Ð ¦6Æ72ôGfæ6VE7GVFVçEV–E6WGF–æw5æVÅ7FFP¢W‡FVæG27FFSÅôGfæ6VE7GVFVçEV–E6WGF–æw5æVÃâ°¢f–æÂFW‡DVF—F–æt6öçG&öÆÆW"÷V–E7F'D6öçG&öÆÆW"Ð¢FW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢uDU5BÓr“° ¢&ööÂ÷V–E6WGF–æw4ÆöF–ærÒG'VS°¢&ööÂ÷V–DÖ7FW$Væ&ÆVBÒfÇ6S°¢&ööÂ÷V–DfVW4Væ&ÆVBÒfÇ6S°¢&ööÂ÷V–D–D6&DVæ&ÆVBÒfÇ6S°¢&ööÂ÷V–DWfW$7F—fFVBÒfÇ6S°¢7G&–ær÷V–E&Vf—‚ÒuDU5BÒs°¢–çB÷V–EFF–ærÒc°¢–çB÷V–DæW‡DçVÖ&W"Ò°¢7G&–ær÷V–DÆ7D—77VVBÒrs°¢7G&–ær÷Væ—fW'6Å66†ööÄæÖRÒrs°¢ÖÅ7G&–ærÆG–æÖ–3ãò÷Væ—fW'6Å7FGW3°¢&ööÂ÷Væ—fW'6Å7FGW4ÆöF–ærÒfÇ6S° ¢÷fW'&–FP¢fö–B–æ—E7FFR‚’°¢7WW"æ–æ—E7FFR‚“°¢öfWF6…V–EFW7E6WGF–æw2‚“°¢öfWF6…Væ—fW'6ÅV–E7FGW2‚“°¢Ð ¢÷fW'&–FP¢fö–BF—7÷6R‚’°¢÷V–E7F'D6öçG&öÆÆW"æF—7÷6R‚“°¢7WW"æF—7÷6R‚“°¢Ð ¢gWGW&SÇfö–CâöfWF6…V–EFW7E6WGF–æw2‚’7–æ2°¢G'’°¢f–æÂ÷&–v–âÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–C°¢f–æÂFFÒv—BöÆöEFW7E7GVFVçEV–D6öæf–r‚“°¢f–æÂ66†ööÂÒ†v—Bf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ6öÆÆV7F–öâ‚w66†ööÅö6öæf–rr¢æFö2‚w66†ööÅ÷&öf–ÆUö66†Rr’ævWB‚’’æFF‚“°¢–b‚Ö÷VçFVBÇÂf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÒ÷&–v–â’&WGW&ã° ¢f–æÂ&Vf—‚ÒFF²w&Vf—‚uÓòçFõ7G&–ær‚’óòuDU5BÒs°¢f–æÂFF–ærÒ†FF²wFF–æruÒ2çVÓò“òçFô–çB‚’óòc°¢f–æÂæW‡DçVÖ&W"Ò†FF²væW‡DçVÖ&W"uÒ2çVÓò“òçFô–çB‚’óò°¢f–æÂWfW$7F—fFVBÒFF²vWfW$7F—fFVBuÒÓÒG'VS° ¢6WE7FFR‚‚’°¢÷Væ—fW'6Å66†ööÄæÖRÒ66†ööÃõ²w66†ööÄæÖRuÓòçFõ7G&–ær‚’çG&–Ò‚’óòrs°¢÷V–DÖ7FW$Væ&ÆVBÒFF²vÖ7FW$Væ&ÆVBuÒÓÒG'VS°¢÷V–DfVW4Væ&ÆVBÒFF²vfVW4Væ&ÆVBuÒÓÒG'VS°¢÷V–D–D6&DVæ&ÆVBÒFF²v–D6&DVæ&ÆVBuÒÓÒG'VS°¢÷V–DWfW$7F—fFVBÒWfW$7F—fFVC°¢÷V–E&Vf—‚Ò&Vf—ƒ°¢÷V–EFF–ærÒFF–æs°¢÷V–DæW‡DçVÖ&W"ÒæW‡DçVÖ&W#°¢÷V–DÆ7D—77VVBÒFF²vÆ7D—77VVEV–BuÓòçFõ7G&–ær‚’óòrs°¢÷V–E6WGF–æw4ÆöF–ærÒfÇ6S° ¢–b†WfW$7F—fFVB’°¢÷V–E7F'D6öçG&öÆÆW"çFW‡BÐ¢öf÷&ÖEFW7E7GVFVçEV–B‡&Vf—‚ÂFF–ærÂæW‡DçVÖ&W"“°¢ÒVÇ6R°¢÷V–E7F'D6öçG&öÆÆW"çFW‡BÐ¢FF²w7F'EGFW&âuÓòçFõ7G&–ær‚’óòuDU5BÓs°¢Ð¢Ò“°¢Ò6F6‚†R’°¢FV'Vu&–çB‚uFW7BT”B6WGF–æw2ÆöBW'&÷#¢FRr“°¢–b‚Ö÷VçFVB’&WGW&ã°¢6WE7FFR‚‚’Óâ÷V–E6WGF–æw4ÆöF–ærÒfÇ6R“°¢Ð¢Ð ¢gWGW&SÇfö–CâöfWF6…Væ—fW'6ÅV–E7FGW2‚’7–æ2°¢–b…÷Væ—fW'6Å7FGW4ÆöF–ær’&WGW&ã°¢f–æÂF#Ôf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6RÆ÷&–v–ãÖF"æ7F—fU&öf–ÆT–C°¢f–æÂ66†ööÃÖF"æ7F—fU&öf–ÆT–FVçF—G•²w66†ööÅ7–æ4–BuÓòçFõ7G&–ær‚’óòrs°¢–b†Ö÷VçFVB—6WE7FFR‚‚“Óå÷Væ—fW'6Å7FGW4ÆöF–æs×G'VR“°¢6VçG&Å66†ööÄ6Æ÷VCò6Æ÷VC°¢G'’°¢f–æÂ6fVCÖv—B6VçG&Å66†ööÄ6Æ÷VBç6fVB‚“°¢–b‡6fVE²vÖævVBuÒ×G'VWÇÇ6fVE²w66†ööÄ–BuÒ×66†ööÇÇÆF"æ7F—fU&öf–ÆT–BÖ÷&–v–â—&WGW&ã°¢6Æ÷VCÔ6VçG&Å66†ööÄ6Æ÷VB†W‡V7FVE66†ööÄ–C§66†ööÂÆVæGö–çC§6fVE²vVæGö–çBuÒçFõ7G&–ær‚’“°¢f–æÂFö¶VãÖv—B6VçG&Å66†ööÄ6Æ÷VBæf—&V&6UFö¶Vâ‚“°¢f–æÂ7FGW3Öv—B6Æ÷VBæ’‡²v7F–öâs¢vÖævVBöÆ—fR÷V–B×7FGW2rÀ¢w66†ööÄ–Bs§66†ööÂÂvÆ—fU&÷Fö6öÂs£ÒÇFö¶Vã§Fö¶Vâ“°¢–b‡7FGW5²w7V66W72uÒ×G'VWÇÇ7FGW5²w66†ööÄ–BuÒ×66†ööÇÇÇ7FGW5²wV–E&÷Fö6öÂuÒÓÇÀ¢²wFW7E÷&VG’rÂvÖ–w&F–öå÷&WV—&VBrÂw&V6÷fW'•÷&WV—&VBuÒæ6öçF–ç2‡7FGW5²w7FFRuÒ’’°¢F‡&÷r7FFTW'&÷"‚uT”B7FGW2v2æ÷BfW&–f–VBâr“°¢Ð¢–b†Ö÷VçFVBbfF"æ7F—fU&öf–ÆT–CÓÖ÷&–v–âbfF"æ7F—fU&öf–ÆT–FVçF—G•²w66†ööÅ7–æ4–BuÓÓ×66†ööÂ¢6WE7FFR‚‚“Óå÷Væ—fW'6Å7FGW3×7FGW2“°¢Ò6F6‚…ò’°¢–b†Ö÷VçFVBbfF"æ7F—fU&öf–ÆT–CÓÖ÷&–v–â—6WE7FFR‚‚“Óå÷Væ—fW'6Å7FGW3ÖçVÆÂ“°¢Òf–æÆÇ’°¢6Æ÷VCòæ6Æ÷6R‚“°¢–b†Ö÷VçFVBbfF"æ7F—fU&öf–ÆT–CÓÖ÷&–v–â—6WE7FFR‚‚“Óå÷Væ—fW'6Å7FGW4ÆöF–æsÖfÇ6R“°¢Ð¢Ð ¢–çBö6Æ756÷'DçVÖ&W"…7G&–ærfÇVR’°¢&WGW&â–çBçG'•'6R‡fÇVRç&WÆ6TÆÂ…&VtW‡‡"uµãÓ•Òr’Ârr’’óò““““““°¢Ð ¢–çB÷&öÆÅ6÷'DçVÖ&W"…7G&–ærfÇVR’°¢&WGW&â–çBçG'•'6R‡fÇVRçG&–Ò‚’’óò““““““°¢Ð ¢gWGW&SÅ7G&–æsóâ÷6†÷uV–D7F—fF–öå77v÷&DF–Æör‚’7–æ2°¢f–æÂ77v÷&D6öçG&öÆÆW"ÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢–çB6V6öæG4ÆVgBÒ#°¢&ööÂ6÷VçFF÷vå7F'FVBÒfÇ6S° ¢f–æÂ&W7VÇBÒv—B6†÷tF–ÆösÅ7G&–æsâ€¢6öçFW‡C¢6öçFW‡BÀ¢&'&–W$F—6Ö—76–&ÆS¢fÇ6RÀ¢'V–ÆFW#¢†F–Æöt6öçFW‡B’µv–æF÷w4V&æ6RçvF6‚†F–Æöt6öçFW‡B“°¢&WGW&â7FFVgVÄ'V–ÆFW"€¢'V–ÆFW#¢†6öçFW‡BÂ6WDF–Æöu7FFR’µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢–b‚6÷VçFF÷vå7F'FVB’°¢6÷VçFF÷vå7F'FVBÒG'VS° ¢gWGW&SÇfö–Câ‚‚’7–æ2°¢v†–ÆR‡6V6öæG4ÆVgBâ’°¢v—BgWGW&SÇfö–CâæFVÆ–VB†6öç7BGW&F–öâ‡6V6öæG3¢’“°¢–b‚F–Æöt6öçFW‡BæÖ÷VçFVB’&WGW&ã°¢6WDF–Æöu7FFR‚‚’Óâ6V6öæG4ÆVgBÒÒ“°¢Ð¢Ò“°¢Ð ¢&WGW&âÆW'DF–Æör€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢6†S¢&÷VæFVE&V7FævÆT&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ‚’À¢’À¢F—FÆS¢&÷r€¢6†–ÆG&Vã¢°¢–6öâ„–6öç2æ&FvU÷&÷VæFVBÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcC”R’’’À¢6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB€¢6†–ÆC¢FW‡B€¢t7F—fFRDU5B7GVFVçBT”CòrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’ÂföçE6—¦S¢r’À¢’À¢’À¢ÒÀ¢’À¢6öçFVçC¢6—¦VD&÷‚€¢v–GFƒ¢CsÀ¢6†–ÆC¢6öÇVÖâ€¢Ö–ä†—56—¦S¢Ö–ä†—56—¦RæÖ–âÀ¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B€¢t·–66†ööÂ¶R6&†’W†—7F–ær7GVFVçG27GVFVçBF—&V7F÷'’ÖRFB†ò6‡V¶R†–ãõÆåÆâp¢uDU5BT”B7F—fFR†öæR"W†—7F–ær7GVFVçG2¶ò6Æ72(i"6Æ72"W"&öÆÂæò÷&FW"ÖRW&ÖæVçBDU5BT”B76–vâ†övâp¢tFVÆWFR†öæR¶R&BW&æT”BFö&&—77VRæ†’†övâf–æÂ&öGV7F–öâT”B&BÖRÆr6R7F—fFR¶—–¦–VvârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSs’À¢föçE6—¦S¢"À¢†V–v‡C¢ãRÀ¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢b’À¢6öçF–æW"€¢v–GFƒ¢F÷V&ÆRæ–æf–æ—G’À¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ"’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2æ÷&ævT66VçBçv—F„÷6—G’ƒã‚’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ"’À¢&÷&FW#¢&÷&FW"æÆÂ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2æ÷&ævT66VçBçv—F„÷6—G’ƒã#R’’À¢’À¢’À¢6†–ÆC¢FW‡B€¢6V6öæG4ÆVgBâ ¢òu7GVFVçBF—&V7F÷'’fW&–g’¶&V–ââââ77v÷&B÷F–öâG6V6öæG4ÆVgB6V2&BVæÆö6²†övâp¢¢ufW&–f–6F–öâF–ÖR6ö×ÆWFRâ"Æö6²77v÷&BVçFW"¶&V–âârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢6V6öæG4ÆVgBâ ¢ò6öÆ÷'2æ÷&ævT66Vç@¢¢6öç7B6öÆ÷"ƒ„dcC”R’À¢föçE6—¦S¢ãRÀ¢föçEvV–v‡C¢föçEvV–v‡BçssÀ¢’À¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢77v÷&D6öçG&öÆÆW"À¢Væ&ÆVC¢6V6öæG4ÆVgBÓÒÀ¢ö'67W&UFW‡C¢G'VRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢öä6†ævVC¢…ò’Óâ6WDF–Æöu7FFR‚‚’·Ò’À¢FV6÷&F–öã¢–çWDFV6÷&F–öâ€¢Æ&VÅFW‡C¢tÆö6²77v÷&BrÀ¢Æ&VÅ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’’À¢&Vf—„–6öã¢–6öâ€¢–6öç2æÆö6µö÷WFÆ–æU÷&÷VæFVBÀ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcƒƒB’’À¢’À¢f–ÆÆVC¢G'VRÀ¢f–ÆÄ6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc“b’’À¢&÷&FW#¢÷WFÆ–æT–çWD&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ"’À¢&÷&FW%6–FS¢&÷&FW%6–FRææöæRÀ¢’À¢’À¢’À¢ÒÀ¢’À¢’À¢7F–öç3¢°¢FW‡D'WGFöâ€¢öå&W76VC¢‚’Óâæf–vF÷"ç÷†F–Æöt6öçFW‡B’À¢6†–ÆC¢FW‡B€¢t6æ6VÂrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æw&W’’’À¢’À¢’À¢VÆWfFVD'WGFöâæ–6öâ€¢7G–ÆS¢VÆWfFVD'WGFöâç7G–ÆTg&öÒ€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Rç&–Ö'’À¢f÷&Vw&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræöå&–Ö'’À¢’À¢öå&W76VC¢6V6öæG4ÆVgBÓÒb`¢77v÷&D6öçG&öÆÆW"çFW‡BçG&–Ò‚’æ—4æ÷DV×G¢ò‚’Óâæf–vF÷"ç÷€¢F–Æöt6öçFW‡BÀ¢77v÷&D6öçG&öÆÆW"çFW‡BÀ¢¢¢çVÆÂÀ¢–6öã¢6öç7B–6öâ„–6öç2çfW&–f–VE÷W6W%÷&÷VæFVBÂ6—¦S¢‚’À¢Æ&VÃ¢6öç7BFW‡B‚ufW&–g’b7F—fFRr’À¢’À¢ÒÀ¢“°¢ÒÀ¢“°¢ÒÀ¢“° ¢77v÷&D6öçG&öÆÆW"æF—7÷6R‚“°¢&WGW&â&W7VÇC°¢Ð ¢gWGW&SÇfö–Câ÷fW&–g”7W'&VçDFÖ–å77v÷&B…7G&–ær77v÷&B’7–æ2°¢f–æÂW6W"Òf—&V&6TWF‚æ–ç7Fæ6Ræ7W'&VçEW6W#°¢f–æÂVÖ–ÂÒW6W#òæVÖ–ÃòçG&–Ò‚’óòrs° ¢–b‡W6W"ÓÒçVÆÂÇÂVÖ–Âæ—4V×G’’°¢F‡&÷rW†6WF–öâ‚tFÖ–âÆöv–â6W76–öâæ†’Ö–Æâr“°¢Ð ¢f–æÂ7&VFVçF–ÂÒVÖ–ÄWF…&÷f–FW"æ7&VFVçF–Â€¢VÖ–Ã¢VÖ–ÂÀ¢77v÷&C¢77v÷&BÀ¢“° ¢v—BW6W"ç&VWF†VçF–6FUv—F„7&VFVçF–Â†7&VFVçF–Â“°¢Ð ¢gWGW&SÇfö–Câö7F—fFUV–EFW7DÖöFR‚’7–æ2°¢–b…÷V–E6WGF–æw4ÆöF–ær’&WGW&ã° ¢ÖÅ7G&–ærÂG–æÖ–3ãò'6VEGFW&ã° ¢–b‚÷V–DWfW$7F—fFVB’°¢G'’°¢'6VEGFW&âÒ÷'6UFW7EV–EGFW&â…÷V–E7F'D6öçG&öÆÆW"çFW‡B“°¢Òöâf÷&ÖDW†6WF–öâ6F6‚†R’°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B†RæÖW76vRçFõ7G&–ær‚’’À¢’À¢“°¢&WGW&ã°¢Ð¢Ð ¢f–æÂ77v÷&BÒv—B÷6†÷uV–D7F—fF–öå77v÷&DF–Æör‚“°¢–b‡77v÷&BÓÒçVÆÂÇÂ77v÷&Bæ—4V×G’ÇÂÖ÷VçFVB’&WGW&ã° ¢6WE7FFR‚‚’Óâ÷V–E6WGF–æw4ÆöF–ærÒG'VR“° ¢G'’°¢v—B÷fW&–g”7W'&VçDFÖ–å77v÷&B‡77v÷&B“° ¢f–æÂg&W6„6öæf–rÒv—BöÆöEFW7E7GVFVçEV–D6öæf–r‚“°¢f–æÂWfW$7F—fFVBÒg&W6„6öæf–u²vWfW$7F—fFVBuÒÓÒG'VS° ¢f–æÂ&Vf—‚ÒWfW$7F—fFV@¢ò†g&W6„6öæf–u²w&Vf—‚uÓòçFõ7G&–ær‚’óò÷V–E&Vf—‚¢¢'6VEGFW&â²w&Vf—‚uÒçFõ7G&–ær‚“°¢f–æÂFF–ærÒWfW$7F—fFV@¢ò‚†g&W6„6öæf–u²wFF–æruÒ2çVÓò“òçFô–çB‚’óò÷V–EFF–ær¢¢'6VEGFW&â²wFF–æruÒ2–çC°¢f"æW‡DçVÖ&W"ÒWfW$7F—fFV@¢ò‚†g&W6„6öæf–u²væW‡DçVÖ&W"uÒ2çVÓò“òçFô–çB‚’óò÷V–DæW‡DçVÖ&W"¢¢'6VEGFW&â²w7F'DçVÖ&W"uÒ2–çC° ¢f–æÂ7GVFVçG2Òv—Bf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6P¢æ6öÆÆV7F–öâ‚w7GVFVçG5öF—&V7F÷'’r¢ævWB‚“° ¢f–æÂFö72Ò²ââç7GVFVçG2æFö75Ó°¢Fö72ç6÷'B‚†Â"’°¢f–æÂBÒæFF‚“°¢f–æÂ&BÒ"æFF‚“° ¢f–æÂ6Æ746ö×&RÒö6Æ756÷'DçVÖ&W"€¢E²v6Æ72uÓòçFõ7G&–ær‚’óòrrÀ¢’æ6ö×&UFò€¢ö6Æ756÷'DçVÖ&W"†&E²v6Æ72uÓòçFõ7G&–ær‚’óòrr’À¢“°¢–b†6Æ746ö×&RÒ’&WGW&â6Æ746ö×&S° ¢f–æÂ&öÆÄ6ö×&RÒ÷&öÆÅ6÷'DçVÖ&W"€¢E²w&öÆÄæòuÓòçFõ7G&–ær‚’óòrrÀ¢’æ6ö×&UFò€¢÷&öÆÅ6÷'DçVÖ&W"†&E²w&öÆÄæòuÓòçFõ7G&–ær‚’óòrr’À¢“°¢–b‡&öÆÄ6ö×&RÒ’&WGW&â&öÆÄ6ö×&S° ¢&WGW&â†E²væÖRuÓòçFõ7G&–ær‚’óòrr¢çFôÆ÷vW$66R‚¢æ6ö×&UFò‚†&E²væÖRuÓòçFõ7G&–ær‚’óòrr’çFôÆ÷vW$66R‚’“°¢Ò“° ¢f–æÂÖ—76–ærÒFö72çv†W&R‚†Fö2’°¢&WGW&â†Fö2æFF‚•µ÷FW7E7GVFVçEV–Df–VÆEÓòçFõ7G&–ær‚’çG&–Ò‚’óòrr¢æ—4V×G“°¢Ò’çFôÆ—7B‚“° ¢f–æÂ76–væÖVçG2ÒÄÖVçG'“À¢Fö7VÖVçE&VfW&Væ6SÄÖÅ7G&–ærÂG–æÖ–3ãâÂ7G&–æsãåµÓ°¢f"&W6W'fVDæW‡DçVÖ&W"ÒæW‡DçVÖ&W#°¢7G&–ærÆ7D—77VVBÒg&W6„6öæf–u²vÆ7D—77VVEV–BuÓòçFõ7G&–ær‚’óòrs° ¢f÷"†f–æÂFö2–âÖ—76–ær’°¢f–æÂV–BÐ¢öf÷&ÖEFW7E7GVFVçEV–B‡&Vf—‚ÂFF–ærÂ&W6W'fVDæW‡DçVÖ&W"“°¢76–væÖVçG2æFB„ÖVçG'’†Fö2ç&VfW&Væ6RÂV–B’“°¢Æ7D—77VVBÒV–C°¢&W6W'fVDæW‡DçVÖ&W"²³°¢Ð ¢òò6÷VçFW"V†ÆR&W6W'fR†÷F†’âv"æWGv÷&²ö&F6‚&VV6‚ÖRf–Â&†’†òÀ¢òò&W6W'fVBT”BFö&&&WW6Ræ†’†öv²6—&bv6·F†’à¢v—B÷FW7E7GVFVçEV–D6öæf–u&Vb‚’ç6WB€¢°¢wFW7DÖöFRs¢G'VRÀ¢vÖ7FW$Væ&ÆVBs¢fÇ6RÀ¢vWfW$7F—fFVBs¢G'VRÀ¢w&Vf—‚s¢&Vf—‚À¢wFF–ærs¢FF–ærÀ¢w7F'EGFW&âs¢WfW$7F—fFV@¢òg&W6„6öæf–u²w7F'EGFW&âuÓòçFõ7G&–ær‚¢¢÷V–E7F'D6öçG&öÆÆW"çFW‡BçG&–Ò‚’À¢væW‡DçVÖ&W"s¢&W6W'fVDæW‡DçVÖ&W"À¢vÆ7D—77VVEV–Bs¢Æ7D—77VVBÀ¢wWFFVDBs¢f–VÆEfÇVRç6W'fW%F–ÖW7F×‚’À¢ÒÀ¢6WD÷F–öç2†ÖW&vS¢G'VR’À¢“° ¢f÷"‡f"7F'BÒ²7F'BÂ76–væÖVçG2æÆVæwFƒ²7F'B³ÒC’°¢f–æÂ&F6‚Òf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ&F6‚‚“°¢f–æÂVæBÒ‡7F'B²CÂ76–væÖVçG2æÆVæwF‚¢ò7F'B²C ¢¢76–væÖVçG2æÆVæwFƒ° ¢f÷"‡f"’Ò7F'C²’ÂVæC²’²²’°¢f–æÂ76–væÖVçBÒ76–væÖVçG5¶•Ó°¢&F6‚çWFFR†76–væÖVçBæ¶W’Â°¢÷FW7E7GVFVçEV–Df–VÆC¢76–væÖVçBçfÇVRÀ¢w7GVFVçEV–EFW7D76–væVDBs¢f–VÆEfÇVRç6W'fW%F–ÖW7F×‚’À¢Ò“°¢Ð ¢v—B&F6‚æ6öÖÖ—B‚“°¢Ð ¢v—B÷FW7E7GVFVçEV–D6öæf–u&Vb‚’ç6WB€¢°¢vÖ7FW$Væ&ÆVBs¢G'VRÀ¢vfVW4Væ&ÆVBs¢g&W6„6öæf–u²vfVW4Væ&ÆVBuÒÓÒG'VRÀ¢v–D6&DVæ&ÆVBs¢g&W6„6öæf–u²v–D6&DVæ&ÆVBuÒÓÒG'VRÀ¢v7F—fFVDBs¢f–VÆEfÇVRç6W'fW%F–ÖW7F×‚’À¢wWFFVDBs¢f–VÆEfÇVRç6W'fW%F–ÖW7F×‚’À¢ÒÀ¢6WD÷F–öç2†ÖW&vS¢G'VR’À¢“° ¢v—BöfWF6…V–EFW7E6WGF–æw2‚“° ¢–b‚Ö÷VçFVB’&WGW&ã°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcƒƒB’’À¢6öçFVçC¢FW‡B€¢Ö—76–æræ—4V×G¢òuDU5B7GVFVçBT”Bôâ†òv–â6"W†—7F–ær7GVFVçG2¶RT”BV†ÆR6R76–væVB†–ââp¢¢uDU5B7GVFVçBT”BôââG¶Ö—76–æræÆVæwF‡ÒW†—7F–ær7GVFVçG2¶òT”B76–vâ‡VârÀ¢’À¢’À¢“°¢Òöâf—&V&6TWF„W†6WF–öâ6F6‚†R’°¢–b‚Ö÷VçFVB’&WGW&ã°¢6WE7FFR‚‚’Óâ÷V–E6WGF–æw4ÆöF–ærÒfÇ6R“°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B€¢Ræ6öFRÓÒww&öær×77v÷&BrÇÂRæ6öFRÓÒv–çfÆ–BÖ7&VFVçF–Âp¢òtÆö6²77v÷&BvÆB†’âp¢¢tFÖ–âfW&–f–6F–öâf–ÆVC¢G¶RæÖW76vRóòRæ6öFWÒrÀ¢’À¢’À¢“°¢Ò6F6‚†R’°¢–b‚Ö÷VçFVB’&WGW&ã°¢6WE7FFR‚‚’Óâ÷V–E6WGF–æw4ÆöF–ærÒfÇ6R“°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B‚uDU5BT”B7F—fF–öâW'&÷#¢FRr’À¢’À¢“°¢Ð¢Ð ¢gWGW&SÇfö–Câ÷6WEV–DÖ7FW$Væ&ÆVB†&ööÂfÇVR’7–æ2°¢–b‡fÇVR’°¢v—Bö7F—fFUV–EFW7DÖöFR‚“°¢&WGW&ã°¢Ð ¢6WE7FFR‚‚’Óâ÷V–E6WGF–æw4ÆöF–ærÒG'VR“° ¢G'’°¢v—B÷FW7E7GVFVçEV–D6öæf–u&Vb‚’ç6WB€¢°¢vÖ7FW$Væ&ÆVBs¢fÇ6RÀ¢vfVW4Væ&ÆVBs¢fÇ6RÀ¢v–D6&DVæ&ÆVBs¢fÇ6RÀ¢wWFFVDBs¢f–VÆEfÇVRç6W'fW%F–ÖW7F×‚’À¢ÒÀ¢6WD÷F–öç2†ÖW&vS¢G'VR’À¢“°¢v—BöfWF6…V–EFW7E6WGF–æw2‚“°¢Ò6F6‚†R’°¢–b‚Ö÷VçFVB’&WGW&ã°¢6WE7FFR‚‚’Óâ÷V–E6WGF–æw4ÆöF–ærÒfÇ6R“°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B‚uDU5BT”BôdbW'&÷#¢FRr’À¢’À¢“°¢Ð¢Ð ¢gWGW&SÇfö–Câ÷6WEV–DfVGW&TfÆr…7G&–ærf–VÆBÂ&ööÂfÇVR’7–æ2°¢–b‚÷V–DÖ7FW$Væ&ÆVB’&WGW&ã° ¢6WE7FFR‚‚’Óâ÷V–E6WGF–æw4ÆöF–ærÒG'VR“°¢G'’°¢v—B÷FW7E7GVFVçEV–D6öæf–u&Vb‚’ç6WB€¢°¢f–VÆC¢fÇVRÀ¢wWFFVDBs¢f–VÆEfÇVRç6W'fW%F–ÖW7F×‚’À¢ÒÀ¢6WD÷F–öç2†ÖW&vS¢G'VR’À¢“°¢v—BöfWF6…V–EFW7E6WGF–æw2‚“°¢Ò6F6‚†R’°¢–b‚Ö÷VçFVB’&WGW&ã°¢6WE7FFR‚‚’Óâ÷V–E6WGF–æw4ÆöF–ærÒfÇ6R“°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B‚uDU5BT”B6WGF–ær6fRW'&÷#¢FRr’À¢’À¢“°¢Ð¢Ð ¢–çWDFV6÷&F–öâ÷V–D–çWB…7G&–ær†–çBÂ–6öäFF–6öâ’Óâ–çWDFV6÷&F–öâ€¢†–çEFW‡C¢†–çBÀ¢†–çE7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3’ÂföçE6—¦S¢"’À¢&Vf—„–6öã¢–6öâ†–6öâÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öç7B6öÆ÷"ƒ„dcƒƒB’’Â6—¦S¢’’À¢f–ÆÆVC¢G'VRÀ¢f–ÆÄ6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc“b’’À¢Væ&ÆVD&÷&FW#¢÷WFÆ–æT–çWD&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ"’À¢&÷&FW%6–FS¢&÷&FW%6–FR†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FR’çv—F„÷6—G’ƒãb’’À¢’À¢fö7W6VD&÷&FW#¢÷WFÆ–æT–çWD&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ"’À¢&÷&FW%6–FS¢&÷&FW%6–FR†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷"ƒ„dcƒƒB’’’À¢’À¢F—6&ÆVD&÷&FW#¢÷WFÆ–æT–çWD&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ"’À¢&÷&FW%6–FS¢&÷&FW%6–FR†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FR’çv—F„÷6—G’ƒãB’’À¢’À¢“° ¢v–FvWB÷FövvÆR‡°¢&WV—&VB7G&–ærF—FÆRÀ¢&WV—&VB7G&–ær7V'F—FÆRÀ¢&WV—&VB&ööÂfÇVRÀ¢&WV—&VBfÇVT6†ævVCÆ&ööÃâöä6†ævVBÀ¢&ööÂVæ&ÆVBÒG'VRÀ¢Ò’°¢&WGW&â6öçF–æW"€¢v–GFƒ¢F÷V&ÆRæ–æf–æ—G’À¢FF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2††÷&—¦öçFÃ¢2ÂfW'F–6Ã¢’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc“b’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ"’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢v–æF÷w4V&æ6Rç&W6WCÓÖçVÆÃõv–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FR’çv—F„÷6—G’ƒãSR“¥v–æF÷w4V&æ6Ræ66VçBçv—F…fÇVW2†Ç†¢ã3‚’’À¢’À¢6†–ÆC¢&÷r€¢6†–ÆG&Vã¢°¢W‡æFVB€¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B€¢F—FÆRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢Væ&ÆVBòv–æF÷w4V&æ6Rç&W6öÇfR„6öÆ÷'2çv†—FR’¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3’À¢föçE6—¦S¢"ãRÀ¢föçEvV–v‡C¢föçEvV–v‡BçsƒÀ¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢2’À¢FW‡B€¢7V'F—FÆRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢Væ&ÆVBòv–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS#B’À¢föçE6—¦S¢À¢†V–v‡C¢ã3RÀ¢’À¢’À¢ÒÀ¢’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢"’À¢7v—F6‚€¢fÇVS¢fÇVRÀ¢7F—fT6öÆ÷#¢v–æF÷w4V&æ6Rç&–Ö'’À¢öä6†ævVC¢Væ&ÆVBòöä6†ævVB¢çVÆÂÀ¢’À¢ÒÀ¢’À¢“°¢Ð ¢÷fW'&–FP¢v–FvWB'V–ÆB„'V–ÆD6öçFW‡B6öçFW‡B’µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢f–æÂ7FGW46öÆ÷"Ð¢÷V–DÖ7FW$Væ&ÆVBò6öç7B6öÆ÷"ƒ„dcC”R’¢v–æF÷w4V&æ6Rç&W6öÇfR„6öÆ÷'2æw&W’“° ¢&WGW&â6öçF–æW"€¢v–GFƒ¢F÷V&ÆRæ–æf–æ—G’À¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ‚’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ‚’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR†6öç7B6öÆ÷"ƒ„dcC”R’çv—F„÷6—G’ƒãB’’’À¢’À¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢&÷r€¢6†–ÆG&Vã¢°¢6öçF–æW"€¢v–GFƒ¢CBÀ¢†V–v‡C¢CBÀ¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcƒƒB’çv—F„÷6—G’ƒã’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ"’À¢’À¢6†–ÆC¢–6öâ€¢–6öç2æ&FvU÷&÷VæFVBÀ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcC”R’’À¢6—¦S¢#À¢’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢"’À¢W‡æFVB€¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B€¢uVæ—fW'6ÂT”B(
"ÆVv7’DU5B6WGF–æw2rÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçE6—¦S¢RÀ¢föçEvV–v‡C¢föçEvV–v‡BçsƒÀ¢’À¢’À¢6—¦VD&÷‚††V–v‡C¢2’À¢FW‡B€¢tfVW2–FVçF—G’²÷F–öæÂ”B6&BT”B&Wf–WrrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’ÂföçE6—¦S¢ãR’À¢’À¢ÒÀ¢’À¢’À¢6öçF–æW"€¢FF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2††÷&—¦öçFÃ¢’ÂfW'F–6Ã¢b’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢7FGW46öÆ÷"çv—F„÷6—G’ƒã’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ#’À¢’À¢6†–ÆC¢FW‡B€¢÷V–DÖ7FW$Væ&ÆVBòuDU5Bôâr¢uDU5BôdbrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢7FGW46öÆ÷"À¢föçE6—¦S¢’À¢föçEvV–v‡C¢föçEvV–v‡Bçs“À¢’À¢’À¢’À¢ÒÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢R’À¢6öçF–æW"††V–v‡C¢Â6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2çv†—FR’çv—F„÷6—G’ƒãSR’’À¢6öç7B6—¦VD&÷‚††V–v‡C¢R’À¢–b…÷V–E6WGF–æw4ÆöF–ær¢6VçFW"€¢6†–ÆC¢FF–ær€¢FF–æs¢VFvT–ç6WG2æÆÂƒb’À¢6†–ÆC¢6—&7VÆ%&öw&W74–æF–6F÷"†6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcƒƒB’’’À¢’À¢¢VÇ6Rââå°¢6öçF–æW"€¢v–GFƒ¢F÷V&ÆRæ–æf–æ—G’À¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ2’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2æ÷&ævT66VçBçv—F„÷6—G’ƒãr’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ"’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2æ÷&ævT66VçBçv—F„÷6—G’ƒã‚’’’À¢’À¢6†–ÆC¢FW‡B€¢t&†’DU5BÖöFR†’âFVfVÇBW†×ÆRDU5BÓ†’â76–væVBDU5BT”BFVÆWFR†öæR¶R&B&WW6Ræ†’†övârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSc’ÂföçE6—¦S¢Â†V–v‡C¢ãCR’À¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢FW‡B€¢uVæ—fW'6ÂT”Bf÷&ÖB‡&Wf–WröæÇ’’rÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂföçEvV–v‡C¢föçEvV–v‡BçsƒÀ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢’À¢FW‡B€¢÷Væ—fW'6Å66†ööÄæÖRæ—4V×G¢òu6fR–÷W"66†ööÂæÖR–â66†ööÂ&öf–ÆRf—'7Bâp¢¢u66†ööÃ¢E÷Væ—fW'6Å66†ööÄæÖRrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSc’’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢b’À¢FW‡B€¢u5ERÕ44„ôôÃBÔäÔSBÓ(
"7GVFVçG5Æâp¢uD4‚Õ44„ôôÃBÔäÔSBÓ(
"FV6†W'5Æâp¢u5DbÕ44„ôôÃBÔäÔSBÓ(
"öff–6Rb÷F†W"7Ffb‡6†&VB6÷VçFW"’rÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSs’ÂföçE6—¦S¢’À¢’À¢–b…÷Væ—fW'6Å7FGW4ÆöF–æwÇÅ÷Væ—fW'6Å7FGW2ÖçVÆÂ•FW‡B€¢÷Væ—fW'6Å7FGW4ÆöF–æròt6†V6¶–ær6Æ÷VFfÆ&RT”BWF†÷&—Gž(
bp¢¢÷Væ—fW'6Å7FGW2²w7FFRuÓÓÒwFW7E÷&VG’p¢òt—6öÆFVBT”BDU5BWF†÷&—G’&VG’â&öGV7F–öâ7F—fF–öâ&VÖ–ç2vFVBâp¢¢÷Væ—fW'6Å7FGW2²w7FFRuÓÓÒw&V6÷fW'•÷&WV—&VBp¢òuT”B&V6÷fW'’&ööb&WV—&VBâæWr&W6W'fF–öç2&R&Æö6¶VBâp¢¢ufW&–f–VBÖ–w&F–öâ&WV—&VB&Vf÷&RVæ—fW'6ÂT”B7F—fF–öâârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æ÷&ævT66VçB’ÂföçE6—¦S¢’À¢’À¢–b…÷Væ—fW'6Å7FGW3õ²v6÷VçFW'2uÒ—2Ö¢FW‡B‚t6Æ÷VFfÆ&RæW‡B6W&–Ç3¢5ERG²…÷Væ—fW'6Å7FGW2²v6÷VçFW'2uÒ2Ö•²u5ERu×Ò+rD4‚G²…÷Væ—fW'6Å7FGW2²v6÷VçFW'2uÒ2Ö•²uD4‚u×Ò+r5DbG²…÷Væ—fW'6Å7FGW2²v6÷VçFW'2uÒ2Ö•²u5Dbu×ÒrÀ¢7G–ÆS¢FW‡E7G–ÆR†6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSs’ÆföçE6—¦S£’’À¢FW‡D'WGFöâæ–6öâ†öå&W76VC¢÷Væ—fW'6Å7FGW4ÆöF–æròçVÆÂ¢öfWF6…Væ—fW'6ÅV–E7FGW2À¢–6öã¢6öç7B–6öâ„–6öç2ç&Vg&W6‚’ÆÆ&VÃ¢6öç7BFW‡B‚u&Vg&W6‚6Æ÷VFfÆ&RT”B7FGW2r’’À¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢÷V–E7F'D6öçG&öÆÆW"À¢Væ&ÆVC¢÷V–DWfW$7F—fFVBbb÷V–DÖ7FW$Væ&ÆVBÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢÷V–D–çWB€¢u7F'F–ærT”B(	BW†×ÆS¢DU5BÓrÀ¢–6öç2çFu÷&÷VæFVBÀ¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢FW‡B€¢÷V–DWfW$7F—fFV@¢òu6WVVæ6RÆö6¶VBâæW‡BT”C¢Gµöf÷&ÖEFW7E7GVFVçEV–B…÷V–E&Vf—‚Â÷V–EFF–ærÂ÷V–DæW‡DçVÖ&W"—Òp¢¢t6Æ72&öÆÂ6RçVÖ&W&–ær7F'B†öv’Â†—"6Æ72õ&öÆÂ÷&FW"ÖRvR&FVv’ârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’ÂföçE6—¦S¢ãR’À¢’À¢–b…÷V–DÆ7D—77VVBæ—4æ÷DV×G’’ââå°¢6öç7B6—¦VD&÷‚††V–v‡C¢R’À¢FW‡B€¢tÆ7B—77VVBDU5BT”C¢E÷V–DÆ7D—77VVBrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcC”R’’À¢föçE6—¦S¢ãRÀ¢föçEvV–v‡C¢föçEvV–v‡BçssÀ¢’À¢’À¢ÒÀ¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢÷FövvÆR€¢F—FÆS¢tVæ&ÆR7GVFVçBT”BrÀ¢7V'F—FÆS¢÷V–DÖ7FW$Væ&ÆV@¢òuDU5BT”B76–væÖVçB7F—fR†’âp¢¢tôâ¶&æR"#6V2v&æ–ær²Æö6²77v÷&BfW&–f–6F–öâ†övârÀ¢fÇVS¢÷V–DÖ7FW$Væ&ÆVBÀ¢öä6†ævVC¢÷6WEV–DÖ7FW$Væ&ÆVBÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢÷FövvÆR€¢F—FÆS¢uW6R7GVFVçBT”Bf÷"fVW2rÀ¢7V'F—FÆS¢÷V–DÖ7FW$Væ&ÆV@¢òtôã¢fVRÆVFvW"DU5BT”B6RÆ–æ²†övâp¢¢uV†ÆRÖ7FW"7GVFVçBT”Bôâ¶&V–âârÀ¢fÇVS¢÷V–DfVW4Væ&ÆVBÀ¢Væ&ÆVC¢÷V–DÖ7FW$Væ&ÆVBÀ¢öä6†ævVC¢‡fÇVR’Óâ÷6WEV–DfVGW&TfÆr‚vfVW4Væ&ÆVBrÂfÇVR’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢÷FövvÆR€¢F—FÆS¢u6†÷r7GVFVçBT”Böâ”B6&BrÀ¢7V'F—FÆS¢÷V–DÖ7FW$Væ&ÆV@¢òtôã¢”B6&B"6ÖRDU5BT”BF–¶†’FVvâp¢¢uV†ÆRÖ7FW"7GVFVçBT”Bôâ¶&V–âârÀ¢fÇVS¢÷V–D–D6&DVæ&ÆVBÀ¢Væ&ÆVC¢÷V–DÖ7FW$Væ&ÆVBÀ¢öä6†ævVC¢‡fÇVR’Óâ÷6WEV–DfVGW&TfÆr‚v–D6&DVæ&ÆVBrÂfÇVR’À¢’À¢ÒÀ¢ÒÀ¢’À¢“°¢Ð§Ð¦6Æ72ôG&—fUVæÆ–æµ6V7W&—G”F–ÆörW‡FVæG27FFVgVÅv–FvWB°¢6öç7BôG&—fUVæÆ–æµ6V7W&—G”F–Æör‡·F†—2æFVFÆ–æWÒ“°¢f–æÂFFUF–ÖSòFVFÆ–æS° ¢÷fW'&–FP¢7FFSÅôG&—fUVæÆ–æµ6V7W&—G”F–Æösâ7&VFU7FFR‚’Óà¢ôG&—fUVæÆ–æµ6V7W&—G”F–Æöu7FFR‚“°§Ð ¦6Æ72ôG&—fUVæÆ–æµ6V7W&—G”F–Æöu7FFP¢W‡FVæG27FFSÅôG&—fUVæÆ–æµ6V7W&—G”F–Æösâ°¢f–æÂ÷&öf–ÆSÔf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–C°¢f–æÂ÷77v÷&BÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢F–ÖW#ò÷F–ÖW#°¢–çB÷6V6öæG2Ò3°¢&ööÂö'W7’ÒfÇ6S°¢&ööÂöö'67W&RÒG'VS°¢7G&–æsòöW'&÷#° ¢÷fW'&–FP¢fö–B–æ—E7FFR‚’°¢7WW"æ–æ—E7FFR‚“°¢–b‡v–FvWBæFVFÆ–æRÒçVÆÂ’°¢÷6V6öæG2Ò‚‡v–FvWBæFVFÆ–æRæF–ffW&Væ6R„FFUF–ÖRææ÷r‚’’æ–äÖ–ÆÆ—6V6öæG2²““’’âò’æ6Æ×ƒÂ3’çFô–çB‚“°¢Ð¢÷F–ÖW"ÒF–ÖW"çW&–öF–2†6öç7BGW&F–öâ‡6V6öæG3¢’Â‡F–ÖW"’°¢–b‚Ö÷VçFVB’°¢F–ÖW"æ6æ6VÂ‚“°¢&WGW&ã°¢Ð¢–b…÷6V6öæG2ÃÒ’°¢F–ÖW"æ6æ6VÂ‚“°¢6WE7FFR‚‚’Óâ÷6V6öæG2Ò“°¢ÒVÇ6R°¢6WE7FFR‚‚’Óâ÷6V6öæG2ÒÒ“°¢Ð¢Ò“°¢Ð ¢÷fW'&–FP¢fö–BF—7÷6R‚’°¢÷F–ÖW#òæ6æ6VÂ‚“°¢÷77v÷&BæF—7÷6R‚“°¢7WW"æF—7÷6R‚“°¢Ð ¢gWGW&SÇfö–Câ÷fW&–g’‚’7–æ2°¢–b…÷6V6öæG2âÇÂö'W7’’&WGW&ã°¢f–æÂ72Ò÷77v÷&BçFW‡BçG&–Ò‚“°¢–b‡72æ—4V×G’’°¢6WE7FFR‚‚’ÓâöW'&÷"ÒtÆö6²77v÷&BFÆV–ââr“°¢&WGW&ã°¢Ð¢6WE7FFR‚‚’°¢ö'W7’ÒG'VS°¢öW'&÷"ÒçVÆÃ°¢Ò“°¢G'’°¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÕ÷&öf–ÆR—F‡&÷r7FFTW'&÷"‚u66†ööÂ6†ævVBâ&V÷Vâ6WGF–æw2âr“°¢v—Bv–æF÷w4Æö6Å6V7W&—G’æ–æ—F–Æ—¦R‚“°¢–b‚v–æF÷w4Æö6Å6V7W&—G’çfW&–g•77v÷&B‡72’’°¢F‡&÷rW†6WF–öâ‚t–çfÆ–BÆö6ÂÆö6²77v÷&Br“°¢Ð¢–b‚Ö÷VçFVB’&WGW&ã°¢æf–vF÷"ç÷†6öçFW‡BÂG'VR“°¢Ò6F6‚…ò’°¢–b‚Ö÷VçFVB’&WGW&ã°¢6WE7FFR‚‚’°¢ö'W7’ÒfÇ6S°¢öW'&÷"ÒtvÆBÆö6²77v÷&Bâs°¢Ò“°¢Ð¢Ð ¢÷fW'&–FP¢v–FvWB'V–ÆB„'V–ÆD6öçFW‡B6öçFW‡B’µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢f–æÂv—F–ærÒ÷6V6öæG2â°¢&WGW&âÆW'DF–Æör€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢F—FÆS¢FW‡B€¢v—F–æròu6V7W&—G’v—F–ærW&–öBr¢tÆö6²fW&–f–6F–öârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢’À¢6öçFVçC¢6—¦VD&÷‚€¢v–GFƒ¢C#À¢6†–ÆC¢v—F–æp¢ò6öÇVÖâ€¢Ö–ä†—56—¦S¢Ö–ä†—56—¦RæÖ–âÀ¢6†–ÆG&Vã¢°¢FW‡B€¢rE÷6V6öæG2rÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æ÷&ævT66VçB’À¢föçE6—¦S¢S"À¢föçEvV–v‡C¢föçEvV–v‡Bçs“À¢’À¢’À¢FW‡B€¢w6V6öæG2&VÖ–æ–ærrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢"’À¢FW‡B€¢t6÷VçFF÷vâ6ö×ÆWFR†öæR¶R&BÆö6²77v÷&BÖæv¦–VvârÀ¢FW‡DÆ–vã¢FW‡DÆ–vâæ6VçFW"À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSc’’À¢’À¢ÒÀ¢¢¢6öÇVÖâ€¢Ö–ä†—56—¦S¢Ö–ä†—56—¦RæÖ–âÀ¢6†–ÆG&Vã¢°¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢÷77v÷&BÀ¢WFöfö7W3¢G'VRÀ¢ö'67W&UFW‡C¢öö'67W&RÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢–çWDFV6÷&F–öâ€¢†–çEFW‡C¢tÆö6²77v÷&BrÀ¢†–çE7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3’’À¢f–ÆÆVC¢G'VRÀ¢f–ÆÄ6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc“b’’À¢&÷&FW#¢÷WFÆ–æT–çWD&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ’À¢&÷&FW%6–FS¢&÷&FW%6–FRææöæRÀ¢’À¢7Vff—„–6öã¢–6öä'WGFöâ€¢öå&W76VC¢‚’Óà¢6WE7FFR‚‚’Óâöö'67W&RÒöö'67W&R’À¢–6öã¢–6öâ€¢öö'67W&Rò–6öç2çf—6–&–Æ—G•ööfb¢–6öç2çf—6–&–Æ—G’À¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’À¢’À¢’À¢’À¢öå7V&Ö—GFVC¢…ò’Óâ÷fW&–g’‚’À¢’À¢–b…öW'&÷"ÒçVÆÂ’ââå°¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢Æ–vâ€¢Æ–væÖVçC¢Æ–væÖVçBæ6VçFW$ÆVgBÀ¢6†–ÆC¢FW‡B…öW'&÷"À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2ç&VD66VçB’ÂföçE6—¦S¢’’À¢’À¢ÒÀ¢ÒÀ¢’À¢’À¢7F–öç3¢°¢FW‡D'WGFöâ€¢öå&W76VC¢ö'W7’òçVÆÂ¢‚’Óâæf–vF÷"ç÷†6öçFW‡BÂfÇ6R’À¢6†–ÆC¢6öç7BFW‡B‚t6æ6VÂr’À¢’À¢–b‚v—F–ær¢VÆWfFVD'WGFöâ€¢öå&W76VC¢ö'W7’òçVÆÂ¢÷fW&–g’À¢7G–ÆS¢VÆWfFVD'WGFöâç7G–ÆTg&öÒ€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Rç&–Ö'’À¢’À¢6†–ÆC¢FW‡B€¢ö'W7’òufW&–g––ærâââr¢ufW&–g’b6öçF–çVRrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢çVÆÂ’À¢’À¢’À¢ÒÀ¢“°¢Ð§Ð  ¢òòÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÐ¢òò5ETDTåBÄÂDô5TÔTåE0¢òò¥rô¥TrõärõDc²÷&–v–æÂ&WF–æVBÂ÷F–Ö—¦VB6÷–W2VWVVBÆö6ÆÇ’à¢òòÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÐ¦6Æ727GVFVçDFö7VÖVçG567&VVâW‡FVæG27FFVgVÅv–FvWB°¢f–æÂ7G&–ær7GVFVçD–C°¢f–æÂÖÅ7G&–ærÂG–æÖ–3â7GVFVçDFF° ¢6öç7B7GVFVçDFö7VÖVçG567&VVâ‡°¢7WW"æ¶W’À¢&WV—&VBF†—2ç7GVFVçD–BÀ¢&WV—&VBF†—2ç7GVFVçDFFÀ¢Ò“° ¢÷fW'&–FP¢7FFSÅ7GVFVçDFö7VÖVçG567&VVãâ7&VFU7FFR‚’Óà¢õ7GVFVçDFö7VÖVçG567&VVå7FFR‚“°§Ð ¦6Æ72õ7GVFVçDFö7VÖVçG567&VVå7FFP¢W‡FVæG27FFSÅ7GVFVçDFö7VÖVçG567&VVãâ°¢ÆFRf–æÂ7G&–ær÷66†ööÅ&öf–ÆS°¢f–æÂÆ—7CÅ7G&VÕ7V'67&—F–öãâöÆö6Å7V'67&—F–öç3ÕµÓ°¢–çBöÆöDvVæW&F–öãÓ°¢&ööÂöÆöF–ærÒG'VS°¢&ööÂ÷WÆöF–ærÒfÇ6S°¢7G&–æsòöW'&÷#°¢Æ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâöFö7VÖVçG2ÒµÓ° ¢7G&–ærvWBöæÖRÓà¢v–FvWBç7GVFVçDFF²væÖRuÓòçFõ7G&–ær‚’çG&–Ò‚’óòu7GVFVçBs°¢7G&–ærvWB÷7GVFVçD6Æ72Óà¢v–FvWBç7GVFVçDFF²v6Æ72uÓòçFõ7G&–ær‚’çG&–Ò‚’óòrs°¢7G&–ærvWB÷&öÆÂÓà¢v–FvWBç7GVFVçDFF²w&öÆÄæòuÓòçFõ7G&–ær‚’çG&–Ò‚’óòrs° ¢–çBvWB÷F÷FÄ'—FW2ÓâöFö7VÖVçG2æföÆCÆ–çCâ€¢À¢‡7VÒÂ—FVÒ’Óà¢7VÒ²‚†—FVÕ²w6—¦T'—FW2uÒ2çVÓò“òçFô–çB‚’óò’À¢“° ¢÷fW'&–FP¢fö–B–æ—E7FFR‚’°¢7WW"æ–æ—E7FFR‚“°¢÷66†ööÅ&öf–ÆSÔf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–C°¢öÆöB‚“°¢f÷"†f–æÂ6öÆÆV7F–öâ–â²vFö7VÖVçG2rÂuöÆö6Å÷7GVFVçEöFö7VÖVçG2uÒ’°¢öÆö6Å7V'67&—F–öç2æFB„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ6öÆÆV7F–öâ†6öÆÆV7F–öâ’ç6æ6†÷G2‚’æÆ—7FVâ‚…ò—°¢–b†Ö÷VçFVBbb÷WÆöF–ærbböÆöF–ær—Væv—FVB…öÆöB‚’“°¢Ò’“°¢Ð¢Ð ¢÷fW'&–FP¢fö–BF—7÷6R‚—¶f÷"†f–æÂ7V'67&—F–öâ–âöÆö6Å7V'67&—F–öç2—7V'67&—F–öâæ6æ6VÂ‚“·7WW"æF—7÷6R‚“·Ð ¢gWGW&SÅ7G&–æsâ÷67&—EW&Â‚’7–æ2°¢f–æÂ6fVBÒv—B6VçG&Å66†ööÄ6Æ÷VBç6fVB‚“°¢–b‡6fVE²vÖævVBuÒÓÒG'VR’°¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–FVçF—G•²w66†ööÅ7–æ4–BuÒÒ6fVE²w66†ööÄ–BuÒ’°¢F‡&÷r7FFTW'&÷"‚u66†ööÂ6†ævVBâ&V÷VâFö7VÖVçG2âr“°¢Ð¢òòÖævVBFö7VÖVçB÷W&F–öç2&R&÷WFVBÆö6ÆÇ’'’F†R'&–FvRâFòæ÷@¢òò&WV—&RfW&–f–VBG&—fRU$Â&Vf÷&R&V6†–ærF†BÆö6ÂÖf—'7BF‚à¢&WGW&ârs°¢Ð¢&WGW&â÷v–æF÷w4vöövÆU67&—EW&Â‚“°¢Ð ¢gWGW&SÄÖÅ7G&–ærÂG–æÖ–3ãâ÷÷7B„ÖÅ7G&–ærÂG–æÖ–3â&öG’’Óâ÷÷7D÷væVB†&öG’“° ¢gWGW&SÄÖÅ7G&–ærÂG–æÖ–3ãâ÷÷7D÷væVB„ÖÅ7G&–ærÂG–æÖ–3â&öG’’7–æ2°¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÕ÷66†ööÅ&öf–ÆR’F‡&÷r7FFTW'&÷"‚u66†ööÂ6†ævVBâ&V÷VâFö7VÖVçG2âr“°¢f–æÂ&W7öç6RÒv—Bv–æF÷w4&6¶VæD'&–FvRç÷7B€¢W&’ç'6R†v—B÷67&—EW&Â‚’’À¢†VFW'3¢²t6öçFVçBÕG—Rs¢wFW‡B÷Æ–ã¶6†'6WC×WFbÓ‚wÒÀ¢&öG“¢§6öäVæ6öFR†&öG’’À¢“°¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÕ÷66†ööÅ&öf–ÆR’F‡&÷r7FFTW'&÷"‚u66†ööÂ6†ævVBv†–ÆRÆöF–ærFö7VÖVçG2âr“°¢–b‡&W7öç6Rç7FGW46öFRÒ#’°¢F‡&÷rW†6WF–öâ‚tvöövÆR&6¶VæBW'&÷#¢G·&W7öç6Rç7FGW46öFWÒr“°¢Ð¢f–æÂFV6öFVBÒ§6öäFV6öFR‡&W7öç6Ræ&öG’“°¢–b†FV6öFVB—2Ö’°¢F‡&÷rW†6WF–öâ‚tvöövÆR&6¶VæB&W7öç6R–çfÆ–B†’âr“°¢Ð¢f–æÂ&W7VÇBÒÖÅ7G&–ærÂG–æÖ–3âæg&öÒ†FV6öFVB“°¢–b‡&W7VÇE²w7V66W72uÒÒG'VR’°¢F‡&÷rW†6WF–öâ‡&W7VÇE²vÖW76vRuÒóòtvöövÆR&6¶VæB÷W&F–öâf–ÆVBr“°¢Ð¢&WGW&â&W7VÇC°¢Ð ¢gWGW&SÇfö–CâöÆöB‚’7–æ2°¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÕ÷66†ööÅ&öf–ÆR—¶–b†Ö÷VçFVB—6WE7FFR‚‚—µöFö7VÖVçG3ÕµÓµöÆöF–æsÖfÇ6SµöW'&÷#Òu66†ööÂ6†ævVBâ&V÷VâFö7VÖVçG2âs·Ò“·&WGW&ã·Ð¢f–æÂvVæW&F–öãÒ²µöÆöDvVæW&F–öã°¢6WE7FFR‚‚’°¢öÆöF–ærÒG'VS°¢öW'&÷"ÒçVÆÃ°¢Ò“°¢G'’°¢f–æÂ&W7VÇBÒv—B÷÷7B‡°¢v7F–öâs¢vÆ—7E÷7GVFVçEöFö7VÖVçG2rÀ¢w7GVFVçD–Bs¢v–FvWBç7GVFVçD–BÀ¢w7GVFVçDæÖRs¢öæÖRÀ¢w7GVFVçD6Æ72s¢÷7GVFVçD6Æ72À¢w&öÆÄæòs¢÷&öÆÂÀ¢Ò“°¢f–æÂ&rÒ&W7VÇE²vFö7VÖVçG2uÓ°¢f–æÂFö72Ò&r—2Æ—7@¢ò&p¢çv†W&UG—SÄÖâ‚¢æÖ‚†R’ÓâÖÅ7G&–ærÂG–æÖ–3âæg&öÒ†R’¢çv†W&R…7GVFVçD–çfVçF÷'•öÆ–7’çf—6–&ÆR¢çFôÆ—7B‚¢¢ÄÖÅ7G&–ærÂG–æÖ–3ãåµÓ°¢–b‚Ö÷VçFVGÇÆvVæW&F–öâÕöÆöDvVæW&F–öçÇÄf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÕ÷66†ööÅ&öf–ÆR’&WGW&ã°¢6WE7FFR‚‚’°¢öFö7VÖVçG2ÒFö73°¢öÆöF–ærÒfÇ6S°¢Ò“°¢Ò6F6‚†R’°¢–b‚Ö÷VçFVBÇÂvVæW&F–öâÒöÆöDvVæW&F–öâ’&WGW&ã°¢6WE7FFR‚‚’°¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÒ÷66†ööÅ&öf–ÆR’öFö7VÖVçG2ÒµÓ°¢öÆöF–ærÒfÇ6S°¢öW'&÷"ÒtFö7VÖVçG26÷VÆBæ÷B&RÆöFVBâ&WG'“²W†—7F–ærf–ÆW2&R&WF–æVBâs°¢Ò“°¢Ð¢Ð ¢gWGW&SÅ7G&–æsóâö6´æÖR…7G&–æsò7W'&VçB’Óâ6†÷tF–ÆösÅ7G&–æsâ€¢6öçFW‡C¢6öçFW‡BÂ'V–ÆFW#¢†V&æ6T6öçFW‡B’²v–æF÷w4V&æ6RçvF6‚†V&æ6T6öçFW‡B“²&WGW&âFö7VÖVçDæÖTF–Æör†7W'&VçC¢7W'&VçBóòrr“²Ò“° ¢gWGW&SÇfö–Câ÷WÆöB‡´ÖÅ7G&–ærÂG–æÖ–3ãò&WÆ6WÒ’7–æ2°¢–b…÷WÆöF–ær’&WGW&ã°¢f–æÂFö4æÖRÒv—Bö6´æÖR‡&WÆ6Sõ²vFö7VÖVçDæÖRuÓòçFõ7G&–ær‚’“°¢–b†Fö4æÖRÓÒçVÆÂÇÂÖ÷VçFVB’&WGW&ã° ¢6WE7FFR‚‚’Óâ÷WÆöF–ærÒG'VR“°¢G'’°¢f–æÂf–ÆRÒv—B6†÷tF–ÆösÅ6VÆV7FVDFö7VÖVçCâ†6öçFW‡C¢6öçFW‡BÀ¢'V–ÆFW#¢†V&æ6T6öçFW‡B’²v–æF÷w4V&æ6RçvF6‚†V&æ6T6öçFW‡B“²&WGW&âFö7VÖVçEWÆöDF–Æör†æÖS¢Fö4æÖRÂ66÷S¢÷66†ööÅ&öf–ÆRÀ¢–çfVçF÷'•W6vS¢7GVFVçD–çfVçF÷'•öÆ–7’çW6vR…öFö7VÖVçG2À¢&WÆ6–æt–C¢&WÆ6Sõ²vFö7VÖVçD–BuÓòçFõ7G&–ær‚’óòrr’À¢—47W'&VçC¢‚’Óâf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÓÒ÷66†ööÅ&öf–ÆR“²Ò“°¢–b†f–ÆRÓÒçVÆÂÇÂÖ÷VçFVB’&WGW&ã°¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÒ÷66†ööÅ&öf–ÆR’F‡&÷r7FFTW'&÷"‚u66†ööÂ6†ævVBâ&V÷VâFö7VÖVçG2âr“°¢f–æÂÖ–ÖRÒf–ÆRæÖ–ÖS°¢f–æÂFFW&ÂÒvFF¢FÖ–ÖS¶&6ScBÂG¶&6ScDVæ6öFR†f–ÆRæ'—FW2—Òs°¢f–æÂ6fVBÒv—B÷÷7B‡°¢v7F–öâs¢wWÆöE÷7GVFVçEöFö7VÖVçBrÀ¢w7GVFVçD–Bs¢v–FvWBç7GVFVçD–BÀ¢w7GVFVçDæÖRs¢öæÖRÀ¢w7GVFVçD6Æ72s¢÷7GVFVçD6Æ72À¢w&öÆÄæòs¢÷&öÆÂÀ¢vFö7VÖVçDæÖRs¢Fö4æÖRÀ¢vf–ÆTæÖRs¢f–ÆRææÖRÀ¢vÖ–ÖUG—Rs¢Ö–ÖRÀ¢vf–ÆT&6ScBs¢FFW&ÂÀ¢–b†f–ÆRæVF—G2æ—4æ÷DV×G’’w66äVF—G2s¢f–ÆRæVF—G2À¢w&WÆ6TFö7VÖVçD–Bs¢&WÆ6Sõ²vFö7VÖVçD–BuÓòçFõ7G&–ær‚’óòrrÀ¢wWÆöFVD'’s¢f—&V&6TWF‚æ–ç7Fæ6Ræ7W'&VçEW6W#òæVÖ–ÂóòtFÖ–ârÀ¢Ò“° ¢v—BöÆöB‚“°¢–b‚Ö÷VçFVB’&WGW&ã°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcƒƒB’’À¢6öçFVçC¢FW‡B‡6fVE²v6Æ÷VE7–æ5VæF–æruÓÓ×G'VRòu6fVBÆö6ÆÇ’(
"7–æ2VæF–ærâ÷&–v–æÂ&W6W'fVBâr¢6fVE²wv–æF÷w4Æö6ÄfÆÆ&6²uÓÓ×G'VRòu6fVBÆö6ÆÇ’(
"6Æ÷VBWÆöBæ÷B6öæf—&ÖVBâr¢tFö7VÖVçBWÆöB6öæf—&ÖVBâr’À¢’À¢“°¢Ò6F6‚†R’°¢–b‚Ö÷VçFVB’&WGW&ã°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B‚tFö7VÖVçBWÆöBW'&÷#¢FRr’À¢’À¢“°¢Òf–æÆÇ’°¢–b†Ö÷VçFVB’6WE7FFR‚‚’Óâ÷WÆöF–ærÒfÇ6R“°¢Ð¢Ð ¢gWGW&SÇfö–CâöFVÆWFR„ÖÅ7G&–ærÂG–æÖ–3âFö7VÖVçB’7–æ2°¢f–æÂö²Òv—B6†÷tF–ÆösÆ&ööÃâ€¢6öçFW‡C¢6öçFW‡BÀ¢'V–ÆFW#¢†7G‚’²v–æF÷w4V&æ6RçvF6‚†7G‚“²&WGW&âÆW'DF–Æör€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢F—FÆS¢FW‡B‚tFVÆWFRFö7VÖVçCòrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’’À¢6öçFVçC¢FW‡B€¢u&VÖ÷fRG¶Fö7VÖVçE²vFö7VÖVçDæÖRuÒóòtFö7VÖVçBwÒg&öÒF†RFö7VÖVçBÆ—7Cò÷&–v–æÂf–ÆW2&R&WF–æVBf÷"&V6÷fW'’ârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSs’’À¢’À¢7F–öç3¢°¢FW‡D'WGFöâ€¢öå&W76VC¢‚’Óâæf–vF÷"ç÷†7G‚ÂfÇ6R’À¢6†–ÆC¢6öç7BFW‡B‚t6æ6VÂr’À¢’À¢VÆWfFVD'WGFöâ€¢öå&W76VC¢‚’Óâæf–vF÷"ç÷†7G‚ÂG'VR’À¢7G–ÆS¢VÆWfFVD'WGFöâç7G–ÆTg&öÒ†&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Rç&–Ö'’’À¢6†–ÆC¢FW‡B‚tFVÆWFRrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢çVÆÂ’’À¢’À¢ÒÀ¢“²ÒÀ¢“°¢–b†ö²ÒG'VRÇÂÖ÷VçFVB’&WGW&ã°¢G'’°¢v—B÷÷7B‡°¢v7F–öâs¢vFVÆWFU÷7GVFVçEöFö7VÖVçBrÀ¢w7GVFVçD–Bs¢v–FvWBç7GVFVçD–BÀ¢vFö7VÖVçD–Bs¢Fö7VÖVçE²vFö7VÖVçD–BuÓòçFõ7G&–ær‚’óòrrÀ¢Ò“°¢v—BöÆöB‚“°¢Ò6F6‚†R’°¢–b‚Ö÷VçFVB’&WGW&ã°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B‚tFVÆWFRW'&÷#¢FRr’À¢’À¢“°¢Ð¢Ð ¢gWGW&SÇfö–Câ÷f–Wr„ÖÅ7G&–ærÆG–æÖ–3âFö7VÖVçB’7–æ2°¢G'’°¢f–æÂ6fVCÖv—B6VçG&Å66†ööÄ6Æ÷VBç6fVB‚“°¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÕ÷66†ööÅ&öf–ÆR—F‡&÷r7FFTW'&÷"‚u66†ööÂ6†ævVBâ&V÷VâFö7VÖVçG2âr“°¢–b‡6fVE²vÖævVBuÒ×G'VR—°¢f–æÂW&ÃÖFö7VÖVçE²vf–ÆUW&ÂuÓòçFõ7G&–ær‚“óòrs°¢–b‡W&Âæ—4V×G’—F‡&÷r7FFTW'&÷"‚tFö7VÖVçBf–ÆR—2æ÷Bf–Æ&ÆRâr“°¢‡FÖÂçv–æF÷ræ÷Vâ‡W&ÂÂuö&Ææ²r“·&WGW&ã°¢Ð¢f–æÂ'—FW3Öv—Bv–æF÷w4&6¶VæD'&–FvRæFö7VÖVçD'—FW2†Fö7VÖVçBÂ&VfW$÷F–Ö—¦VC¢G'VR“°¢–b‚Ö÷VçFVBÇÂf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÕ÷66†ööÅ&öf–ÆR—&WGW&ã°¢f–æÂÖ–ÖSÒ†Fö7VÖVçE²v÷F–Ö—¦VDÖ–ÖUG—RuÓóöFö7VÖVçE²vÖ–ÖUG—RuÓóòrr’çFõ7G&–ær‚“°¢v—B6†÷tF–ÆösÇfö–Câ†6öçFW‡C¦6öçFW‡BÆ'V–ÆFW#¢†7G‚—²v–æF÷w4V&æ6RçvF6‚†7G‚“²&WGW&âF–Æör†6†–ÆC¥6—¦VD&÷‚€¢v–GFƒ£“Æ†V–v‡C£cSÆ6†–ÆC¤6öÇVÖâ†6†–ÆG&Vã¥°¢W‡æFVB†6†–ÆC¦Ö–ÖRæ6öçF–ç2‚wFbr“ôf—GFVDFö7VÖVçE&Wf–Wr†'—FW3¦'—FW2“¤–ÖvRæÖVÖ÷'’†'—FW2Æf—C¤&÷„f—Bæ6öçF–â’’À¢FW‡D'WGFöâ†öå&W76VC¢‚“Óäæf–vF÷"ç÷†7G‚’Æ6†–ÆC¦6öç7BFW‡B‚t6Æ÷6Rr’•Ò’’“²Ò“°¢Ò6F6‚†R—¶–b†Ö÷VçFVB•66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"…6æ6´&"†6öçFVçC¥FW‡B‚tFö7VÖVçB&Wf–WrVæf–Æ&ÆS¢FRr’’“·Ð¢Ð ¢7G&–æröf÷&ÖD'—FW2†–çB'—FW2’°¢–b†'—FW2ãÒ#B¢#B’°¢&WGW&ârG²†'—FW2òƒ#B¢#B’’çFõ7G&–æt4f—†VBƒ"—ÒÔ"s°¢Ð¢–b†'—FW2ãÒ#B’&WGW&ârG²†'—FW2ò#B’çFõ7G&–æt4f—†VBƒ—Ò´"s°¢&WGW&ârF'—FW2"s°¢Ð ¢÷fW'&–FP¢v–FvWB'V–ÆB„'V–ÆD6öçFW‡B6öçFW‡B’µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢f–æÂ66åW6vRÒ7GVFVçD–çfVçF÷'•öÆ–7’çW6vR…öFö7VÖVçG2“°¢f–æÂ&F–òÒ‡66åW6vRæ'—FW2ò7GVFVçD–çfVçF÷'•öÆ–7’æÖ…66ä'—FW2’æ6Æ×ƒãÂã’çFôF÷V&ÆR‚“°¢&WGW&â66fföÆB€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc#C’’À¢&#¢&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc$33B’’À¢F—FÆS¢6öç7BFW‡B‚u7GVFVçB–çfVçF÷'’r’À¢’À¢fÆöF–æt7F–öä'WGFöã¢fÆöF–æt7F–öä'WGFöâæW‡FVæFVB€¢¶W“¢6öç7BfÇVT¶W’‚w7GVFVçBÖFö7VÖVçB×WÆöBr’À¢öå&W76VC¢÷WÆöF–æròçVÆÂ¢‚’Óâ÷WÆöB‚’À¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcƒƒB’’À¢f÷&Vw&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræöä6öçF–æW"À¢–6öã¢÷WÆöF–æp¢ò6—¦VD&÷‚€¢v–GFƒ¢rÀ¢†V–v‡C¢rÀ¢6†–ÆC¢6—&7VÆ%&öw&W74–æF–6F÷"€¢7G&ö¶Uv–GFƒ¢"Â6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢¢¢6öç7B–6öâ„–6öç2çWÆöEöf–ÆU÷&÷VæFVB’À¢Æ&VÃ¢FW‡B…÷WÆöF–æròuWÆöF–ærâââr¢uWÆöBFö7VÖVçBr’À¢’À¢&öG“¢&Vg&W6„–æF–6F÷"€¢öå&Vg&W6ƒ¢öÆöBÀ¢6†–ÆC¢Æ—7Ef–Wr€¢FF–æs¢6öç7BVFvT–ç6WG2æg&öÔÅE$"ƒbÂbÂbÂ“R’À¢6†–ÆG&Vã¢°¢6öçF–æW"€¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒb’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢w&F–VçC¢Æ–æV$w&F–VçB€¢6öÆ÷'3¢µv–æF÷w4V&æ6Rç&W6öÇfR„6öÆ÷"ƒ„dc#4C3‚’’Âv–æF÷w4V&æ6Rç&W6öÇfR„6öÆ÷"ƒ„dcs###’’•ÒÀ¢’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒb’À¢’À¢6†–ÆC¢&÷r€¢6†–ÆG&Vã¢°¢–6öâ„–6öç2æföÆFW%ö6÷•÷&÷VæFVBÀ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcC”R’’Â6—¦S¢3"’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢"’À¢W‡æFVB€¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B…öæÖRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçE6—¦S¢bÀ¢föçEvV–v‡C¢föçEvV–v‡Bçsƒ’’À¢FW‡B‚rE÷7GVFVçD6Æ72(
"&öÆÂE÷&öÆÂrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’ÂföçE6—¦S¢’’À¢ÒÀ¢’À¢’À¢ÒÀ¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢"’À¢6öçF–æW"€¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ2’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ2’À¢’À¢6†–ÆC¢6öÇVÖâ€¢6†–ÆG&Vã¢°¢&÷r€¢6†–ÆG&Vã¢°¢FW‡B‚u7F÷&vRrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçEvV–v‡C¢föçEvV–v‡Bçsƒ’’À¢6öç7B76W"‚’À¢W‡æFVB†6†–ÆC¥FW‡B‚rGµöFö7VÖVçG2æÆVæwF‡ÒFö7VÖVçG2(
"GµöFö7VÖVçG2æWfW'’‚†B“ÓæE²w6÷W&6T'—FW2uÒ—2çVÒ’òöf÷&ÖD'—FW2…öFö7VÖVçG2æföÆCÆ–çCâƒÂ‡7VÒÆB“Óç7VÒ²†E²w6÷W&6T'—FW2uÒ2çVÒ’çFô–çB‚’’’¢tæ÷BgVÆÇ’&V6÷&FVBwÒ÷&–v–æÂ(
"Gµöf÷&ÖD'—FW2…÷F÷FÄ'—FW2—Ò÷F–Ö—¦VB(
"–×÷'FVB66ç3¢G·66åW6vRçVæ¶æ÷vâòwVçfW&–f–VBr¢rG·66åW6vRçvW7Òó‚vW2wÒ(
"Gµöf÷&ÖD'—FW2‡66åW6vRæ'—FW2—ÒòS´"(
"Gµ÷WÆöF–æròt÷F–Ö—¦–æròVæF–ærr¢66åW6vRçVæ¶æ÷vâòu&Wf–Wr&WV—&VBr¢66åW6vRæ'—FW2â7GVFVçD–çfVçF÷'•öÆ–7’æÖ…66ä'—FW2òtÆ–Ö—BW†6VVFVBr¢öFö7VÖVçG2æ—4V×G’òtv—F–ærFö7VÖVçG2r¢u7F÷&vRÖV7W&VBwÒrÀ¢FW‡DÆ–vã¥FW‡DÆ–vâç&–v‡BÆÖ„Æ–æW3£2À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’ÂföçE6—¦S¢ãR’’’À¢ÒÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢Æ–æV%&öw&W74–æF–6F÷"€¢fÇVS¢&F–òÀ¢Ö–ä†V–v‡C¢rÀ¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2çv†—FS’À¢fÇVT6öÆ÷#¢Çv—57F÷VDæ–ÖF–öãÄ6öÆ÷#â€¢÷WÆöF–ærò6öÆ÷'2æÖ&W"¢66åW6vRçVæ¶æ÷vâÇÂ66åW6vRæ'—FW2â7GVFVçD–çfVçF÷'•öÆ–7’æÖ…66ä'—FW2ò6öÆ÷'2æ÷&ævT66VçB¢6öç7B6öÆ÷"ƒ„dcƒƒB’À¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢r’À¢Æ–vâ€¢Æ–væÖVçC¢Æ–væÖVçBæ6VçFW$ÆVgBÀ¢6†–ÆC¢FW‡B€¢uDbô¥rô¥Trõär(
"6÷W&6RWFòSÔ"â–×÷'FVB66ç3¢Ö‚‚vW2òS´"W"7GVFVçBâ&Wf–Wr6†÷w26fVB÷F–Ö—¦VB6÷“²÷&–v–æÇ2&WF–æVBârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’ÂföçE6—¦S¢’À¢’À¢’À¢ÒÀ¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢"’À¢–b…öW'&÷"ÒçVÆÂ¢FW‡B…öFö7VÖVçG2æ—4V×G’òöW'&÷"¢töffÆ–æRò7–æ2VæF–ærâ6†÷v–ær6fVBFö7VÖVçG2ârÂ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æ÷&ævR’’’À¢–b…öÆöF–ær¢6VçFW"€¢6†–ÆC ¢6—&7VÆ%&öw&W74–æF–6F÷"†6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcƒƒB’’’¢VÇ6R–b…öFö7VÖVçG2æ—4V×G’¢6öçF–æW"€¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ#‚’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ2’À¢’À¢6†–ÆC¢FW‡B€¢t&†’¶ö’Fö7VÖVçBWÆöBæ†’†’ârÀ¢FW‡DÆ–vã¢FW‡DÆ–vâæ6VçFW"À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’’À¢’À¢¢VÇ6P¢ââåöFö7VÖVçG2æÖ‚†Fö7VÖVçB’°¢f–æÂÖ–ÖRÒFö7VÖVçE²vÖ–ÖUG—RuÓòçFõ7G&–ær‚’óòrs°¢f–æÂ—5FbÒÖ–ÖRæ6öçF–ç2‚wFbr“°¢f–æÂ6—¦RÒ†Fö7VÖVçE²w6—¦T'—FW2uÒ2çVÓò“òçFô–çB‚’óò°¢f–æÂW&ÂÒFö7VÖVçE²vf–ÆUW&ÂuÓòçFõ7G&–ær‚’óòrs°¢&WGW&â6öçF–æW"€¢Ö&v–ã¢6öç7BVFvT–ç6WG2æöæÇ’†&÷GFöÓ¢’’À¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ"’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ2’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FS’’À¢’À¢6†–ÆC¢&÷r€¢6†–ÆG&Vã¢°¢–6öâ€¢—5F`¢ò–6öç2ç–7GW&Uö5÷Fe÷&÷VæFV@¢¢–6öç2æ–ÖvU÷&÷VæFVBÀ¢6öÆ÷#¢—5F`¢ò6öÆ÷'2ç&VD66Vç@¢¢6öç7B6öÆ÷"ƒ„dcDD4db’À¢6—¦S¢#‚À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB€¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B†Fö7VÖVçE²vFö7VÖVçDæÖRuÓòçFõ7G&–ær‚’óð¢tFö7VÖVçBrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçEvV–v‡C¢föçEvV–v‡Bçsƒ’’À¢FW‡B€¢t÷&–v–æÃ¢G¶Fö7VÖVçE²w6÷W&6T'—FW2uÒ—2çVÒòöf÷&ÖD'—FW2‚†Fö7VÖVçE²w6÷W&6T'—FW2uÒ2çVÒ’çFô–çB‚’’¢tæ÷B&V6÷&FVBwÒ(
"÷F–Ö—¦VC¢Gµöf÷&ÖD'—FW2‡6—¦R—Ò(
"6f–æw3¢G¶Fö7VÖVçE²w6÷W&6T'—FW2uÒ—2çVÒbb†Fö7VÖVçE²w6÷W&6T'—FW2uÒ2çVÒ“ãòƒ¢ƒ×6—¦Rò†Fö7VÖVçE²w6÷W&6T'—FW2uÒ2çVÒ’’’çFõ7G&–æt4f—†VBƒ’²rRr¢tæ÷B&V6÷&FVBwÒ(
"G¶Fö7VÖVçE²w7–æ57FFRuÓóòt6Æ÷VB6÷’wÒrÀ¢Ö„Æ–æW3¢2À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’ÂföçE6—¦S¢’ãR’À¢’À¢–b†Fö7VÖVçE²v6ÆVçW7FGW2uÒÖçVÆÂ’FW‡B‚rG¶Fö7VÖVçE²v6ÆVçW7FGW2u×Ò(
"G¶Fö7VÖVçE²wF&vWDÖWBuÓÓ×G'VSòuv—F†–âW"ÖFö7VÖVçBF&vWBs¢uVÆ—G’&W6W'fVC²F&vWBÖ’&RW†6VVFVBwÒrÇ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’ÆföçE6—¦S£’’À¢ÒÀ¢’À¢’À¢FW‡D'WGFöâæ–6öâ€¢öå&W76VC¢‚’Óâ÷f–Wr†Fö7VÖVçB’À¢–6öã¢6öç7B–6öâ„–6öç2çf—6–&–Æ—G•÷&÷VæFVBÂ6—¦S¢b’À¢Æ&VÃ¢6öç7BFW‡B‚uf–Wrr’À¢’À¢FW‡D'WGFöâæ–6öâ€¢öå&W76VC ¢÷WÆöF–æròçVÆÂ¢‚’Óâ÷WÆöB‡&WÆ6S¢Fö7VÖVçB’À¢–6öã¢6öç7B–6öâ„–6öç2æVF—EöFö7VÖVçBÂ6—¦S¢b’À¢Æ&VÃ¢6öç7BFW‡B‚tVF—Br’À¢’À¢–6öä'WGFöâ€¢FööÇF—¢v–æF÷w5V”ÆæwVvRçG&ç6ÆFR‚tFVÆWFRr’À¢öå&W76VC ¢÷WÆöF–æròçVÆÂ¢‚’ÓâöFVÆWFR†Fö7VÖVçB’À¢–6öã¢–6öâ„–6öç2æFVÆWFUö÷WFÆ–æU÷&÷VæFVBÀ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2ç&VD66VçB’Â6—¦S¢’’À¢’À¢ÒÀ¢’À¢“°¢Ò’À¢ÒÀ¢’À¢’À¢“°¢Ð§Ð  ¢òòÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÐ¢òòdTRE$å45D”ôâ„•5Dõ%¢òòÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÐ¦6Æ72fVUG&ç67F–öä†—7F÷'•67&VVâW‡FVæG27FFVgVÅv–FvWB°¢6öç7BfVUG&ç67F–öä†—7F÷'•67&VVâ‡·7WW"æ¶W—Ò“° ¢÷fW'&–FP¢7FFSÄfVUG&ç67F–öä†—7F÷'•67&VVãâ7&VFU7FFR‚’Óà¢ôfVUG&ç67F–öä†—7F÷'•67&VVå7FFR‚“°§Ð ¦6Æ72ôfVUG&ç67F–öä†—7F÷'•67&VVå7FFP¢W‡FVæG27FFSÄfVUG&ç67F–öä†—7F÷'•67&VVãâ°¢f–æÂ÷6V&6‚ÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢&ööÂöÆö6Å&VD6ö×ÆWFRÒfÇ6S°¢f–æÂ7G&–ærö÷&–v–å&öf–ÆRÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–C°¢7G&VÕ7V'67&—F–öãÅVW'•6æ6†÷CÄÖÅ7G&–ærÂG–æÖ–3ãããò÷7V'67&—F–öã°¢7G&–æsòöW'&÷#°¢Æ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâ÷–ÖVçG2ÒµÓ°¢7G&–ærö6Æ74f–ÇFW"ÒtÆÂ6Æ76W2s°¢7G&–æröÖöçF„f–ÇFW"ÒtÆÂÖöçF‡2s°¢–çB÷f—6–&ÆTÆ–Ö—BÒS° ¢÷fW'&–FP¢fö–B–æ—E7FFR‚’°¢7WW"æ–æ—E7FFR‚“°¢÷7V'67&—F–öâÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ6öÆÆV7F–öâ‚vfVU÷–ÖVçG2r’ç6æ6†÷G2‚’æÆ—7FVâ€¢‡6æ6†÷B’°¢–b‚Ö÷VçFVBÇÂö÷&–v–å&öf–ÆRÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–B’&WGW&ã°¢6WE7FFR‚‚’°¢÷–ÖVçG2Ò6æ6†÷BæFö72çv†W&R‚†B’ÓâBæFF‚•²u÷7–æ4FVÆWFVBuÒÒG'VRb`¢†BæFF‚•²w66†ööÄ–BuÒÓÒçVÆÂÇÂBæFF‚•²w66†ööÄ–BuÒÓÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–FVçF—G•²w66†ööÅ7–æ4–BuÒ’’æÖ‚†B’Óâ°¢ââæBæFF‚’Âw–ÖVçD–Bs¢Bæ–BÂw7GVFVçD6Æ72s¢BæFF‚•²v6Æ72uÒóòBæFF‚•²w7GVFVçD6Æ72uÒóòrrÀ¢Ò’çFôÆ—7B‚’âç6÷'B‚†Â"’Óâ†%²w&V6V—DæòuÓòçFõ7G&–ær‚’óòrr’æ6ö×&UFò†²w&V6V—DæòuÓòçFõ7G&–ær‚’óòrr’“°¢öÆö6Å&VD6ö×ÆWFRÒG'VS°¢öW'&÷"ÒçVÆÃ°¢Ò“°¢ÒÂöäW'&÷#¢„ö&¦V7BW'&÷"’°¢–b†Ö÷VçFVB’6WE7FFR‚‚’ÓâöW'&÷"ÒW'&÷"çFõ7G&–ær‚’“°¢Ò“°¢Ð ¢÷fW'&–FP¢fö–BF—7÷6R‚’°¢÷7V'67&—F–öãòæ6æ6VÂ‚“°¢÷6V&6‚æF—7÷6R‚“°¢7WW"æF—7÷6R‚“°¢Ð ¢gWGW&SÇfö–CâöÆöB‚’7–æ2°¢òòÖçVÂ&Vg&W6‚6·2F†RW†—7F–ær7–æ2÷væW#²†—7F÷'’7F—2f—6–&ÆRà¢–b…ö÷&–v–å&öf–ÆRÓÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–B¢v–æF÷w57–æ4Væv–æRæ–ç7Fæ6Rç66†VGVÆU6ööâ‚“°¢Ð ¢F÷V&ÆRöâ†G–æÖ–2fÇVR’Óà¢‡fÇVR2çVÓò“òçFôF÷V&ÆR‚’óð¢F÷V&ÆRçG'•'6R‡fÇVSòçFõ7G&–ær‚’óòrr’óð¢° ¢7G&–æröÖöæW’†G–æÖ–2fÇVR’°¢f–æÂÖ÷VçBÒöâ‡fÇVR“°¢&WGW&â~(+’G¶Ö÷VçBÓÒÖ÷VçBç&÷VæEFôF÷V&ÆR‚¢òÖ÷VçBçFõ7G&–æt4f—†VBƒ’¢Ö÷VçBçFõ7G&–æt4f—†VBƒ"—Òs°¢Ð ¢Æ—7CÅ7G&–æsâvWBö6Æ74÷F–öç2°¢f–æÂ6Æ76W2ÒÅ7G&–æsç°¢ââäÆ—7BævVæW&FRƒ"Â†’’Óât6Æ72G¶’²Òr’À¢ââå÷–ÖVçG2æÖ‚‡’Óâ²w7GVFVçD6Æ72uÓòçFõ7G&–ær‚’óòrr¢çv†W&R‚†2’Óâ2æ—4æ÷DV×G’’À¢ÒçFôÆ—7B‚’âç6÷'B‚“°¢&WGW&â²tÆÂ6Æ76W2rÂââæ6Æ76W5Ó°¢Ð ¢Æ—7CÅ7G&–æsâvWBöÖöçF‡2°¢f–æÂfÇVW2Ò÷–ÖVçG0¢æÖ‚†R’ÓâU²vÖöçF‚uÓòçFõ7G&–ær‚’óòrr¢çv†W&R‚†R’ÓâRæ—4æ÷DV×G’¢çFõ6WB‚¢çFôÆ—7B‚¢âç6÷'B‚†Â"’Óâ"æ6ö×&UFò†’“°¢&WGW&â²tÆÂÖöçF‡2rÂââçfÇVW5Ó°¢Ð ¢Æ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâvWBöf–ÇFW&VB°¢f–æÂÒ÷6V&6‚çFW‡BçG&–Ò‚’çFôÆ÷vW$66R‚“°¢&WGW&â÷–ÖVçG2çv†W&R‚‡’°¢–b…ö6Æ74f–ÇFW"ÒtÆÂ6Æ76W2rb`¢²w7GVFVçD6Æ72uÓòçFõ7G&–ær‚’Òö6Æ74f–ÇFW"’°¢&WGW&âfÇ6S°¢Ð¢–b…öÖöçF„f–ÇFW"ÒtÆÂÖöçF‡2rb`¢²vÖöçF‚uÓòçFõ7G&–ær‚’ÒöÖöçF„f–ÇFW"’°¢&WGW&âfÇ6S°¢Ð¢–b‡æ—4V×G’’&WGW&âG'VS°¢f–æÂ†—7F6²Ò°¢²w&V6V—DæòuÒÀ¢²w7GVFVçDæÖRuÒÀ¢²w&öÆÄæòuÒÀ¢²w7GVFVçD6Æ72uÒÀ¢²w–ÖVçDÖöFRuÒÀ¢²w7FGW2uÒÀ¢Òæ¦ö–â‚rr’çFôÆ÷vW$66R‚“°¢&WGW&â†—7F6²æ6öçF–ç2‡“°¢Ò’çFôÆ—7B‚“°¢Ð ¢v–FvWBöÖWG&–2€¢7G&–ærF—FÆRÂ7G&–ærfÇVRÂ–6öäFF–6öâÂ6öÆ÷"6öÆ÷"’°¢&WGW&â6öçF–æW"€¢v–GFƒ¢“À¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ2’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒB’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢6öÆ÷"çv—F„÷6—G’‚ã#R’’À¢’À¢6†–ÆC¢&÷r€¢6†–ÆG&Vã¢°¢–6öâ†–6öâÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öÆ÷"’’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’’À¢W‡æFVB€¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B‡fÇVRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçE6—¦S¢bÀ¢föçEvV–v‡C¢föçEvV–v‡Bçs“’’À¢FW‡B‡F—FÆRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’ÂföçE6—¦S¢’ãR’’À¢ÒÀ¢’À¢’À¢ÒÀ¢’À¢“°¢Ð ¢÷fW'&–FP¢v–FvWB'V–ÆB„'V–ÆD6öçFW‡B6öçFW‡B’µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢–b…ö÷&–v–å&öf–ÆRÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–B’°¢&WGW&â6öç7B66fföÆB†&öG“¢6VçFW"†6†–ÆC¢FW‡B‚u66†ööÂ6†ævVBâ&V÷Vâ†—7F÷'’âr’’“°¢Ð¢f–æÂFFÒöf–ÇFW&VC°¢f–æÂF÷FÂÒFFæföÆCÆF÷V&ÆSâ€¢Â‡7VÒÂ’Óâ7VÒ²öâ‡²v–ç7FÆÆÖVçDÖ÷VçBuÒ’“° ¢F÷V&ÆR'”ÖöFR…7G&–ærÖöFR’ÓâFF¢çv†W&R‚‡’Óà¢²w–ÖVçDÖöFRuÓòçFõ7G&–ær‚’çFôÆ÷vW$66R‚’ÓÐ¢ÖöFRçFôÆ÷vW$66R‚’¢æföÆCÆF÷V&ÆSâ€¢Â‡7VÒÂ’Óâ7VÒ²öâ‡²v–ç7FÆÆÖVçDÖ÷VçBuÒ’“° ¢&WGW&â66fföÆB€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc#C’’À¢&#¢&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc$33B’’À¢F—FÆS¢6öç7BFW‡B‚uG&ç67F–öâ†—7F÷'’r’À¢7F–öç3¢°¢–6öä'WGFöâ€¢öå&W76VC¢öÆöBÀ¢–6öã¢6öç7B–6öâ„–6öç2ç&Vg&W6…÷&÷VæFVB’À¢’À¢ÒÀ¢’À¢&öG“¢öW'&÷"ÒçVÆÂbb÷–ÖVçG2æ—4V×G¢ò6VçFW"€¢6†–ÆC¢FW‡B…öW'&÷"À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2ç&VD66VçB’’’¢¢6–ævÆT6†–ÆE67&öÆÅf–Wr€¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒb’À¢6†–ÆC¢6öÇVÖâ€¢6†–ÆG&Vã¢°¢w&€¢76–æs¢À¢'Vå76–æs¢À¢6†–ÆG&Vã¢°¢öÖWG&–2‚uG&ç67F–öç2rÂrG¶FFæÆVæwF‡ÒrÀ¢–6öç2ç&V6V—EöÆöæu÷&÷VæFVBÀ¢6öç7B6öÆ÷"ƒ„dd#3ƒ„db’’À¢öÖWG&–2‚uF÷FÂ6öÆÆV7FVBrÂöÖöæW’‡F÷FÂ’À¢–6öç2æ66÷VçEö&Ææ6U÷vÆÆWE÷&÷VæFVBÀ¢6öç7B6öÆ÷"ƒ„dcC”R’’À¢öÖWG&–2‚t66‚rÂöÖöæW’†'”ÖöFR‚t66‚r’’À¢–6öç2ç–ÖVçG5÷&÷VæFVBÂ6öÆ÷'2æw&VVä66VçB’À¢öÖWG&–2‚uU’rÂöÖöæW’†'”ÖöFR‚uU’r’’À¢–6öç2ç%ö6öFUó%÷&÷VæFVBÀ¢6öç7B6öÆ÷"ƒ„dc3„„db’’À¢öÖWG&–2‚t&æ²G&ç6fW"rÀ¢öÖöæW’†'”ÖöFR‚t&æ²G&ç6fW"r’’À¢–6öç2æ66÷VçEö&Ææ6U÷&÷VæFVBÀ¢6öÆ÷'2æ÷&ævT66VçB’À¢ÒÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢Æ–÷WD'V–ÆFW"€¢'V–ÆFW#¢†6öçFW‡BÂ2’µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢f–æÂ6ö×7BÒ2æÖ…v–GF‚Âsc°¢f–æÂ6V&6‚ÒFW‡Df–VÆB€¢6öçG&öÆÆW#¢÷6V&6‚À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢–çWDFV6÷&F–öâ€¢†–çEFW‡C ¢u6V&6‚7GVFVçBò&V6V—Bò&öÆÂòÖöFRrÀ¢†–çE7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3’’À¢&Vf—„–6öã¢–6öâ„–6öç2ç6V&6…÷&÷VæFVBÀ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcƒƒB’’’À¢f–ÆÆVC¢G'VRÀ¢f–ÆÄ6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢&÷&FW#¢÷WFÆ–æT–çWD&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ’À¢&÷&FW%6–FS¢&÷&FW%6–FRææöæRÀ¢’À¢’À¢öä6†ævVC¢…ò’Óâ6WE7FFR‚‚’Óâ÷f—6–&ÆTÆ–Ö—BÒS’À¢“°¢f–æÂ6Ç2ÒG&÷F÷vä'WGFöäf÷&Ôf–VÆCÅ7G&–æsâ€¢fÇVS¢ö6Æ74f–ÇFW"À¢G&÷F÷vä6öÆ÷#¢v–æF÷w4V&æ6Rç&W6öÇfR†6öç7B6öÆ÷"ƒ„dcs###’’’À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢–çWDFV6÷&F–öâ€¢Æ&VÅFW‡C¢t6Æ72rÀ¢Æ&VÅ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’’À¢f–ÆÆVC¢G'VRÀ¢f–ÆÄ6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷"ƒ„dcs###’’’À¢&÷&FW#¢÷WFÆ–æT–çWD&÷&FW"€¢&÷&FW%6–FS¢&÷&FW%6–FRææöæR’À¢’À¢—FV×3¢ö6Æ74÷F–öç0¢æÖ‚‡b’Óà¢G&÷F÷väÖVçT—FVÒ‡fÇVS¢bÂ6†–ÆC¢FW‡B‡b’’¢çFôÆ—7B‚’À¢öä6†ævVC¢‡b’°¢–b‡bÒçVÆÂ’°¢6WE7FFR‚‚’²ö6Æ74f–ÇFW"Òc²÷f—6–&ÆTÆ–Ö—BÒS²Ò“°¢Ð¢ÒÀ¢“°¢f–æÂÖöçF‚ÒG&÷F÷vä'WGFöäf÷&Ôf–VÆCÅ7G&–æsâ€¢fÇVS¢öÖöçF‡2æ6öçF–ç2…öÖöçF„f–ÇFW"¢òöÖöçF„f–ÇFW ¢¢tÆÂÖöçF‡2rÀ¢G&÷F÷vä6öÆ÷#¢v–æF÷w4V&æ6Rç&W6öÇfR†6öç7B6öÆ÷"ƒ„dcs###’’’À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢–çWDFV6÷&F–öâ€¢Æ&VÅFW‡C¢tÖöçF‚rÀ¢Æ&VÅ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’’À¢f–ÆÆVC¢G'VRÀ¢f–ÆÄ6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷"ƒ„dcs###’’’À¢&÷&FW#¢÷WFÆ–æT–çWD&÷&FW"€¢&÷&FW%6–FS¢&÷&FW%6–FRææöæR’À¢’À¢—FV×3¢öÖöçF‡0¢æÖ‚‡b’Óà¢G&÷F÷väÖVçT—FVÒ‡fÇVS¢bÂ6†–ÆC¢FW‡B‡b’’¢çFôÆ—7B‚’À¢öä6†ævVC¢‡b’°¢–b‡bÒçVÆÂ’°¢6WE7FFR‚‚’²öÖöçF„f–ÇFW"Òc²÷f—6–&ÆTÆ–Ö—BÒS²Ò“°¢Ð¢ÒÀ¢“°¢–b†6ö×7B’°¢&WGW&â6öÇVÖâ€¢6†–ÆG&Vã¢°¢6V&6‚À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢6Ç2À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢ÖöçF‚À¢ÒÀ¢“°¢Ð¢&WGW&â&÷r€¢6†–ÆG&Vã¢°¢W‡æFVB†fÆWƒ¢2Â6†–ÆC¢6V&6‚’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB†fÆWƒ¢"Â6†–ÆC¢6Ç2’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB†fÆWƒ¢"Â6†–ÆC¢ÖöçF‚’À¢ÒÀ¢“°¢ÒÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢–b†FFæ—4V×G’¢FF–ær€¢FF–æs¢VFvT–ç6WG2æÆÂƒ3’À¢6†–ÆC¢FW‡B…öÆö6Å&VD6ö×ÆWFRòtÖF6†–ærG&ç67F–öâæ†’Ö–Æâr¢u&VF–ær6fVB†—7F÷'’ââârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’’’À¢¢VÇ6P¢ââæFFçF¶R…÷f—6–&ÆTÆ–Ö—B’æÖ‚‡’°¢f–æÂ7FGW2Ò²w7FGW2uÓòçFõ7G&–ær‚’óòrs°¢f–æÂ–BÒ7FGW2ÓÒu”Bs°¢&WGW&â6öçF–æW"€¢Ö&v–ã¢6öç7BVFvT–ç6WG2æöæÇ’†&÷GFöÓ¢’’À¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ2’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒB’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FS’’À¢’À¢6†–ÆC¢&÷r€¢6†–ÆG&Vã¢°¢–6öâ„–6öç2ç&V6V—E÷&÷VæFVBÀ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dd#3ƒ„db’’Â6—¦S¢#‚’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB€¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC ¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B€¢²w7GVFVçDæÖRuÓòçFõ7G&–ær‚’óð¢u7GVFVçBrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçEvV–v‡C¢föçEvV–v‡Bçsƒ’À¢’À¢FW‡B€¢rG·²w7GVFVçD6Æ72uÒóòrwÒ(
"&öÆÂG·²w&öÆÄæòuÒóòrwÒ(
"G·²vÖöçF‚uÒóòrwÒrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’À¢föçE6—¦S¢’À¢’À¢FW‡B€¢u&V6V—BG·²w&V6V—DæòuÒóòrwÒ(
"G·²vFFUFW‡BuÒóòrwÒG·²wF–ÖUFW‡BuÒóòrwÒ(
"G·²w–ÖVçDÖöFRuÒóòrwÒrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3’À¢föçE6—¦S¢’ãR’À¢’À¢ÒÀ¢’À¢’À¢6öçF–æW"€¢FF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2€¢†÷&—¦öçFÃ¢‚ÂfW'F–6Ã¢B’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢‡–@¢ò6öç7B6öÆ÷"ƒ„dcƒƒB¢¢6öÆ÷'2æ÷&ævT66VçB¢çv—F„÷6—G’‚ã’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ#’À¢’À¢6†–ÆC¢FW‡B€¢7FGW2æ—4V×G’òu”ÔTåBr¢7FGW2À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢–@¢ò6öç7B6öÆ÷"ƒ„dcC”R¢¢6öÆ÷'2æ÷&ævT66VçBÀ¢föçE6—¦S¢’À¢föçEvV–v‡C¢föçEvV–v‡BçsƒÀ¢’À¢’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢"’À¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBæVæBÀ¢6†–ÆG&Vã¢°¢FW‡B€¢öÖöæW’‡²v–ç7FÆÆÖVçDÖ÷VçBuÒ’À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcC”R’’À¢föçE6—¦S¢bÀ¢föçEvV–v‡C¢föçEvV–v‡Bçs“’À¢’À¢FW‡D'WGFöâæ–6öâ€¢öå&W76VC¢‚’Óâv–æF÷w4fVU&V6V—E&Wf–Wræ÷Vâ†6öçFW‡BÂ’À¢–6öã¢6öç7B–6öâ€¢–6öç2ç–7GW&Uö5÷Fe÷&÷VæFVBÀ¢6—¦S¢R’À¢Æ&VÃ¢6öç7BFW‡B‚u&V6V—Br’À¢’À¢ÒÀ¢’À¢ÒÀ¢’À¢“°¢Ò’À¢–b†FFæÆVæwF‚â÷f—6–&ÆTÆ–Ö—B¢FW‡D'WGFöâæ–6öâ€¢öå&W76VC¢‚’Óâ6WE7FFR‚‚’Óâ÷f—6–&ÆTÆ–Ö—B³ÒS’À¢–6öã¢6öç7B–6öâ„–6öç2æW‡æEöÖ÷&U÷&÷VæFVB’À¢Æ&VÃ¢FW‡B‚tÆöBÖ÷&R‚G¶FFæÆVæwF‚Ò÷f—6–&ÆTÆ–Ö—GÒ&VÖ–æ–ær’r’À¢’À¢ÒÀ¢’À¢’À¢“°¢Ð§Ð  ¢òòÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÐ¢òòU„Ò4TåDU ¢òòÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÓÐ¦6Æ72W†Ô6VçFW%67&VVâW‡FVæG27FFVgVÅv–FvWB°¢6öç7BW†Ô6VçFW%67&VVâ‡·7WW"æ¶W—Ò“° ¢÷fW'&–FP¢7FFSÄW†Ô6VçFW%67&VVãâ7&VFU7FFR‚’ÓâôW†Ô6VçFW%67&VVå7FFR‚“°§Ð ¦6Æ72ôW†Ô6VçFW%67&VVå7FFRW‡FVæG27FFSÄW†Ô6VçFW%67&VVãâ°¢f–æÂ7G&–ærö÷&–v–å&öf–ÆRÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–C°¢f–æÂ7G&–ærö÷&–v–å66†ööÂÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6P¢æ7F—fU&öf–ÆT–FVçF—G•²w66†ööÅ7–æ4–BuÓòçFõ7G&–ær‚’óòrs° ¢&ööÂvWB÷6ÖU66†ööÂÓà¢f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÓÒö÷&–v–å&öf–ÆRb`¢„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–FVçF—G•²w66†ööÅ7–æ4–BuÐ¢òçFõ7G&–ær‚’óòrr’ÓÒö÷&–v–å66†ööÃ° ¢&ööÂöÆöF–ærÒfÇ6S°¢&ööÂ÷6f–ærÒfÇ6S°¢7G&–æsòöW'&÷#°¢–çBö6FVÖ–5–V%&öÆÆ÷fW$ÖöçF‚Ò°¢7G&–ær÷6W76–öäf–ÇFW"Òrs°¢7G&–ærö6Æ74f–ÇFW"Òrs°¢7G&–ær÷6VÆV7FVE&öÖ÷F–öäW†Ô–BÒrs° ¢Æ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâöW†×2ÒµÓ°¢Æ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâ÷&W7VÇG2ÒµÓ°¢ÖÅ7G&–ærÂ–çCâ÷7GVFVçD6÷VçG2ÒÅ7G&–ærÂ–çCç·Ó° ¢f–æÂÆ—7CÅ7G&–æsâö6Æ74Æ—7BÐ¢Æ—7BævVæW&FRƒ"Â†–æFW‚’Óât6Æ72G¶–æFW‚²Òr“° ¢÷fW'&–FP¢fö–B–æ—E7FFR‚’°¢7WW"æ–æ—E7FFR‚“° ¢f–æÂ66†VBÒôW†Ô6VçFW$FF66†Rç6æ6†÷Df÷$7W'&VçE66†ööÃ°¢–b†66†VBÒçVÆÂ’°¢öW†×2ÒÆ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâæg&öÒ†66†VBæW†×2“°¢÷&W7VÇG2ÒÆ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâæg&öÒ†66†VBç&W7VÇG2“°¢÷7GVFVçD6÷VçG2ÒÖÅ7G&–ærÂ–çCâæg&öÒ†66†VBç7GVFVçD6÷VçG2“°¢öÆöF–ærÒfÇ6S°¢ÒVÇ6R°¢öÆöF–ærÒG'VS°¢Ð ¢öÆöD6FVÖ–5–V%&öÆÆ÷fW$ÖöçF‚‚“°¢v–FvWG4&–æF–æræ–ç7Fæ6RæFE÷7Dg&ÖT6ÆÆ&6²‚…ò’°¢–b†Ö÷VçFVB’öÆöB‡6–ÆVçC¢66†VBÒçVÆÂ“°¢Ò“°¢Ð ¢gWGW&SÇfö–CâöÆöD6FVÖ–5–V%&öÆÆ÷fW$ÖöçF‚‚’7–æ2°¢f–æÂÖöçF‚Òv—Bv–æF÷w46FVÖ–5–V%6WGF–æw2æÆöB‚“°¢–b‚Ö÷VçFVB’&WGW&ã°¢6WE7FFR‚‚’Óâö6FVÖ–5–V%&öÆÆ÷fW$ÖöçF‚ÒÖöçF‚“°¢Ð ¢gWGW&SÅ7G&–æsâ÷67&—EW&Â‚’7–æ2°¢&WGW&â÷v–æF÷w4vöövÆU67&—EW&Â‚“°¢Ð ¢gWGW&SÄÖÅ7G&–ærÂG–æÖ–3ãâ÷÷7B„ÖÅ7G&–ærÂG–æÖ–3â&öG’’7–æ2°¢f–æÂ&W7VÇBÒv—Bv–æF÷w4W†Õ6W'f–6Rç&WVW7B†&öG’“°¢–b‡&W7VÇE²w7V66W72uÒÒG'VR’F‡&÷r7FFTW'&÷"‡&W7VÇE²vÖW76vRuÓòçFõ7G&–ær‚’óòtW†Ò÷W&F–öâf–ÆVBr“°¢&WGW&â&W7VÇC°¢Ð ¢gWGW&SÄÖÅ7G&–ærÂ–çCãâöÆöE7GVFVçD6÷VçG2€¢Æ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâW†×2À¢’7–æ2°¢f–æÂ6Æ76W2ÒW†×0¢æÖ‚†R’ÓâU²w7GVFVçD6Æ72uÓòçFõ7G&–ær‚’çG&–Ò‚’óòrr¢çv†W&R‚†R’ÓâRæ—4æ÷DV×G’¢çFõ6WB‚¢çFôÆ—7B‚“° ¢f–æÂVçG&–W2Òv—BgWGW&Rçv—CÄÖVçG'“Å7G&–ærÂ–çCãâ€¢6Æ76W2æÖ‚†6Æ74æÖR’7–æ2°¢f–æÂ6æ6†÷BÒv—Bf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6P¢æ6öÆÆV7F–öâ‚w7GVFVçG5öF—&V7F÷'’r¢çv†W&R‚v6Æ72rÂ—4WVÅFó¢6Æ74æÖR¢ævWB‚“°¢&WGW&âÖVçG'’†6Æ74æÖRÂ6æ6†÷BæFö72çv†W&R‚†Fö2’Óâv–æF÷w4W†ÕöÆ–7’æ7F—fU7GVFVçB†Fö2æFF‚’’’æÆVæwF‚“°¢Ò’À¢“°¢&WGW&âÖÅ7G&–ærÂ–çCâæg&öÔVçG&–W2†VçG&–W2“°¢Ð ¢gWGW&SÇfö–CâöÆöB‡¶&ööÂ6–ÆVçBÒfÇ6WÒ’7–æ2°¢f–æÂ&öf–ÆRÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–C°¢f–æÂ66†ööÂÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–FVçF—G•²w66†ööÅ7–æ4–BuÐ¢òçFõ7G&–ær‚’óòrs°¢–b‚6–ÆVçBbbÖ÷VçFVB’°¢6WE7FFR‚‚’°¢öÆöF–ærÒöW†×2æ—4V×G’bb÷&W7VÇG2æ—4V×G“°¢öW'&÷"ÒçVÆÃ°¢Ò“°¢ÒVÇ6R–b†Ö÷VçFVB’°¢6WE7FFR‚‚’ÓâöW'&÷"ÒçVÆÂ“°¢Ð ¢G'’°¢f–æÂ6æ6†÷BÒv—BôW†Ô6VçFW$FF66†Rç&Vg&W6‚†f÷&6S¢G'VR“° ¢–b‚Ö÷VçFVB’&WGW&ã°¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÒ&öf–ÆRÇÀ¢„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–FVçF—G•²w66†ööÅ7–æ4–BuÐ¢òçFõ7G&–ær‚’óòrr’Ò66†ööÂ’°¢F‡&÷r7FFTW'&÷"‚u66†ööÂ6†ævVBâ&V÷VâW†Ò6VçFW"âr“°¢Ð¢6WE7FFR‚‚’°¢öW†×2ÒÆ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâæg&öÒ‡6æ6†÷BæW†×2“°¢÷&W7VÇG2ÒÆ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâæg&öÒ‡6æ6†÷Bç&W7VÇG2“°¢÷7GVFVçD6÷VçG2ÒÖÅ7G&–ærÂ–çCâæg&öÒ‡6æ6†÷Bç7GVFVçD6÷VçG2“°¢öÆöF–ærÒfÇ6S°¢Ò“°¢Ò6F6‚†R’°¢–b‚Ö÷VçFVB’&WGW&ã°¢6WE7FFR‚‚’°¢öÆöF–ærÒfÇ6S°¢öW'&÷"ÒRçFõ7G&–ær‚“°¢Ò“°¢Ð¢Ð ¢–çBö6Æ74çVÖ&W"…7G&–ærfÇVR’Óà¢–çBçG'•'6R‡fÇVRç&WÆ6TÆÂ…&VtW‡‡"uµãÓ•Òr’Ârr’’óò““““““° ¢F÷V&ÆRöçVÖ&W"†G–æÖ–2fÇVR’Óà¢v–æF÷w4W†ÕöÆ–7’æf–æ—FTçVÖ&W"‡fÇVR’óò° ¢–çB÷F–ÖW7F×†G–æÖ–2fÇVR’ÓâfÇVR—2çVÐ¢òfÇVRçFô–çB‚¢¢–çBçG'•'6R‡fÇVSòçFõ7G&–ær‚’óòrr’óò° ¢Æ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâöf÷$W†Ò…7G&–ærW†Ô–B’Óâ÷&W7VÇG0¢çv†W&R‚†R’Óà¢U²vW†Ô–BuÓòçFõ7G&–ær‚’ÓÒW†Ô–Bb`¢U²vFVÆWFVBuÒÒG'VRb`¢U²u÷7–æ4FVÆWFVBuÒÒG'VR¢çFôÆ—7B‚“° ¢—FW&&ÆSÄÖÅ7G&–ærÂG–æÖ–3ãâvWBö7F—fTW†×2°¢f–æÂæ÷rÒFFUF–ÖRææ÷r‚“°¢&WGW&âöW†×2çv†W&R‚†W†Ò’Óà¢W†Õ²vFVÆWFVBuÒÒG'VRb`¢W†Õ²u÷7–æ4FVÆWFVBuÒÒG'VRb`¢v–æF÷w4W†ÕöÆ–7’æ&6†—fVB†W†ÒÂæ÷r’“°¢Ð ¢Æ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâvWB÷f—6–&ÆTW†×2Óâö7F—fTW†×0¢çv†W&R‚†W†Ò’Óâ÷6W76–öäf–ÇFW"æ—4V×G’ÇÀ¢W†Õ²v6FVÖ–56W76–öâuÓòçFõ7G&–ær‚’ÓÒ÷6W76–öäf–ÇFW"¢çFôÆ—7B‚“° ¢Æ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâvWB÷f—6–&ÆU&W7VÇG2°¢f–æÂW†Ô–G2Ò÷f—6–&ÆTW†×2æÖ‚†W†Ò’ÓâW†Õ²vW†Ô–BuÓòçFõ7G&–ær‚’’çFõ6WB‚“°¢&WGW&â÷&W7VÇG2çv†W&R‚‡&W7VÇB’Óà¢&W7VÇE²vFVÆWFVBuÒÒG'VRb`¢&W7VÇE²u÷7–æ4FVÆWFVBuÒÒG'VRb`¢W†Ô–G2æ6öçF–ç2‡&W7VÇE²vW†Ô–BuÓòçFõ7G&–ær‚’’’çFôÆ—7B‚“°¢Ð ¢Æ—7CÄÆ—7CÄÖÅ7G&–ærÂG–æÖ–3ããâöW†Ôw&÷W2‚’°¢f–æÂw&÷WVBÒÅ7G&–ærÂÆ—7CÄÖÅ7G&–ærÂG–æÖ–3ããç·Ó°¢f÷"†f–æÂW†Ò–â÷f—6–&ÆTW†×2’°¢f–æÂ¶W’Òv–æF÷w4W†ÕöÆ–7’æw&÷W¶W’†W†Ò“°¢w&÷WVBçWD–d'6VçB†¶W’Â‚’ÓâÄÖÅ7G&–ærÂG–æÖ–3ãåµÒ“°¢w&÷WVE¶¶W•ÒæFB†W†Ò“°¢Ð ¢f–æÂw&÷W2Òw&÷WVBçfÇVW2çFôÆ—7B‚“°¢f÷"†f–æÂw&÷W–âw&÷W2’°¢w&÷Wç6÷'B‚†Â"’Óâö6Æ74çVÖ&W"€¢²w7GVFVçD6Æ72uÓòçFõ7G&–ær‚’óòrrÀ¢’æ6ö×&UFò…ö6Æ74çVÖ&W"€¢%²w7GVFVçD6Æ72uÓòçFõ7G&–ær‚’óòrrÀ¢’’“°¢Ð ¢w&÷W2ç6÷'B‚†Â"’°¢–çBÆFW7B„Æ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâw&÷W’Óâw&÷WæföÆCÆ–çCâ€¢À¢†&W7BÂR’°¢f–æÂfÇVRÒ÷F–ÖW7F×†U²wF–ÖW7F×uÒ“°¢&WGW&âfÇVRâ&W7BòfÇVR¢&W7C°¢ÒÀ¢“°¢&WGW&âÆFW7B†"’æ6ö×&UFò†ÆFW7B†’“°¢Ò“°¢&WGW&âw&÷W3°¢Ð ¢–çBöW‡V7FVDf÷$W†Ò„ÖÅ7G&–ærÂG–æÖ–3âW†Ò’°¢f–æÂ÷&–v–æÂÒW†Õ²vW‡V7FVE7GVFVçD6÷VçBuÓ°¢–b†÷&–v–æÂ—2–çBbb÷&–v–æÂãÒ’&WGW&â÷&–v–æÃ°¢&WGW&â÷7GVFVçD6÷VçG5¶W†Õ²w7GVFVçD6Æ72uÓòçFõ7G&–ær‚’óòruÒóò°¢Ð ¢–çB÷VæF–ætf÷$W†Ò„ÖÅ7G&–ærÂG–æÖ–3âW†Ò’°¢f–æÂW‡V7FVBÒöW‡V7FVDf÷$W†Ò†W†Ò“°¢f–æÂFöæRÒöf÷$W†Ò†W†Õ²vW†Ô–BuÓòçFõ7G&–ær‚’óòrr’æÆVæwFƒ°¢f–æÂVæF–ærÒW‡V7FVBÒFöæS°¢&WGW&âVæF–ærâòVæF–ær¢°¢Ð ¢–çBöw&÷WW‡V7FVB„Æ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâw&÷W’Óâw&÷WæföÆCÆ–çCâ€¢À¢‡7VÒÂW†Ò’Óâ7VÒ²öW‡V7FVDf÷$W†Ò†W†Ò’À¢“° ¢–çBöw&÷W6ö×ÆWFVB„Æ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâw&÷W’Óâw&÷WæföÆCÆ–çCâ€¢À¢‡7VÒÂW†Ò’Óà¢7VÒ²öf÷$W†Ò†W†Õ²vW†Ô–BuÓòçFõ7G&–ær‚’óòrr’æÆVæwF‚À¢“° ¢F÷V&ÆRöw&÷W&öw&W72„Æ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâw&÷W’°¢f–æÂW‡V7FVBÒöw&÷WW‡V7FVB†w&÷W“°¢–b†W‡V7FVBÃÒ’&WGW&â°¢&WGW&â…öw&÷W6ö×ÆWFVB†w&÷W’òW‡V7FVB’æ6Æ×ƒãÂã’çFôF÷V&ÆR‚“°¢Ð ¢7G&–ærö6FVÖ–5–V"‚’°¢f–æÂæ÷rÒFFUF–ÖRææ÷r‚“°¢&WGW&âv–æF÷w46FVÖ–5–V%6WGF–æw2æf÷&ÖB€¢æ÷rÀ¢ö6FVÖ–5–V%&öÆÆ÷fW$ÖöçF‚À¢“°¢Ð ¢gWGW&SÇfö–Câö÷VäÖ&·2„ÖÅ7G&–ærÂG–æÖ–3âW†Ò’7–æ2°¢v—Bæf–vF÷"çW6‚€¢6öçFW‡BÀ¢ÖFW&–ÅvU&÷WFR€¢'V–ÆFW#¢†V&æ6T6öçFW‡B’²v–æF÷w4V&æ6RçvF6‚†V&æ6T6öçFW‡B“²&WGW&âW†ÔÖ&·4VçG'•67&VVâ€¢W†Ó¢ÖÅ7G&–ærÂG–æÖ–3âæg&öÒ†W†Ò’À¢“²ÒÀ¢’À¢“°¢–b†Ö÷VçFVB’v—BöÆöB‚“°¢Ð ¢gWGW&SÇfö–Câö7&VFTW†Ò‚’7–æ2°¢–b…÷6f–ær’&WGW&ã° ¢f–æÂW†ÔæÖRÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢f–æÂFVfVÇE7V&¦V7G2Ð¢FW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢tVævÆ—6‚ÂÖF†VÖF–72Â66–Væ6Rr“°¢f–æÂFVfVÇDgVÆÂÒFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢sr“°¢f–æÂFVfVÇE72ÒFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢s32r“° ¢f–æÂ6VÆV7FVD6Æ76W2ÒÅ7G&–æsç²t6Æ72wÓ°¢f–æÂ7V&¦V7G4'”6Æ72ÒÅ7G&–ærÂFW‡DVF—F–æt6öçG&öÆÆW#ç·Ó°¢f–æÂgVÆÄ'”6Æ72ÒÅ7G&–ærÂFW‡DVF—F–æt6öçG&öÆÆW#ç·Ó°¢f–æÂ74'”6Æ72ÒÅ7G&–ærÂFW‡DVF—F–æt6öçG&öÆÆW#ç·Ó°¢f–æÂ7W7FöÕ7V&¦V7G2ÒÅ7G&–æsç·Ó°¢f–æÂ7W7FöÔgVÆÂÒÅ7G&–æsç·Ó°¢f–æÂ7W7FöÕ72ÒÅ7G&–æsç·Ó° ¢fö–BWFFT–æ†W&—FVB€¢ÖÅ7G&–ærÂFW‡DVF—F–æt6öçG&öÆÆW#âf–VÆG2À¢6WCÅ7G&–æsâ7W7FöÖ—¦VBÀ¢7G&–ærfÇVRÀ¢’°¢f÷"†f–æÂVçG'’–âf–VÆG2æVçG&–W2’°¢–b‚7W7FöÖ—¦VBæ6öçF–ç2†VçG'’æ¶W’’’VçG'’çfÇVRçFW‡BÒfÇVS°¢Ð¢Ð ¢7G&–æsòF–ÆötW'&÷#°¢&ööÂ—4f–æÄW†ÓÖfÇ6S° ¢fö–BVç7W&T6Æ72…7G&–ær6Æ74æÖR’°¢7V&¦V7G4'”6Æ72çWD–d'6VçB€¢6Æ74æÖRÀ¢‚’ÓâFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢FVfVÇE7V&¦V7G2çFW‡B’À¢“°¢gVÆÄ'”6Æ72çWD–d'6VçB€¢6Æ74æÖRÀ¢‚’ÓâFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢FVfVÇDgVÆÂçFW‡B’À¢“°¢74'”6Æ72çWD–d'6VçB€¢6Æ74æÖRÀ¢‚’ÓâFW‡DVF—F–æt6öçG&öÆÆW"‡FW‡C¢FVfVÇE72çFW‡B’À¢“°¢Ð ¢Vç7W&T6Æ72‚t6Æ72r“° ¢f–æÂ–ÆöG2Òv—B6†÷tF–ÆösÄÆ—7CÄÖÅ7G&–ærÂG–æÖ–3ããâ€¢6öçFW‡C¢6öçFW‡BÀ¢&'&–W$F—6Ö—76–&ÆS¢fÇ6RÀ¢'V–ÆFW#¢†F–Æöt6öçFW‡B’²v–æF÷w4V&æ6RçvF6‚†F–Æöt6öçFW‡B“²&WGW&â7FFVgVÄ'V–ÆFW"€¢'V–ÆFW#¢†6öçFW‡BÂ6WDF–Æöu7FFR’µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢f–æÂ6VÆV7FVE6÷'FVBÒ6VÆV7FVD6Æ76W2çFôÆ—7B‚¢âç6÷'B‚†Â"’Óâö6Æ74çVÖ&W"†’æ6ö×&UFò…ö6Æ74çVÖ&W"†"’’“° ¢&WGW&âÆW'DF–Æör€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc##"’’À¢–ç6WEFF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ‚’À¢6†S¢&÷VæFVE&V7FævÆT&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ#"’À¢’À¢F—FÆS¢&÷r€¢6†–ÆG&Vã¢°¢6öçF–æW"€¢v–GFƒ¢CBÀ¢†V–v‡C¢CBÀ¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2æ÷&ævT66VçBçv—F„÷6—G’ƒã"’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ2’À¢’À¢6†–ÆC¢–6öâ€¢–6öç2æFE÷F6µ÷&÷VæFVBÀ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æ÷&ævT66VçB’À¢’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB€¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B€¢t7&VFRW†ÒrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçE6—¦S¢‚À¢föçEvV–v‡C¢föçEvV–v‡Bçs“À¢’À¢’À¢6—¦VD&÷‚††V–v‡C¢"’À¢FW‡B€¢töæRW†Ò(
"×VÇF—ÆR6Æ76W2(
"6Æ72×v—6R7W7FöÒ6WGF–æw2rÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’ÂföçE6—¦S¢’À¢’À¢ÒÀ¢’À¢’À¢–6öä'WGFöâ€¢öå&W76VC¢‚’Óâæf–vF÷"ç÷†F–Æöt6öçFW‡B’À¢–6öã¢–6öâ„–6öç2æ6Æ÷6U÷&÷VæFVBÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’’À¢’À¢ÒÀ¢’À¢6öçFVçC¢6—¦VD&÷‚€¢v–GFƒ¢ƒ#À¢6†–ÆC¢6–ævÆT6†–ÆE67&öÆÅf–Wr€¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢W†ÔæÖRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢öF–Æöt–çWB€¢tW†ÒæÖR(	BW†×ÆS¢f–æÂW†Ò##brÀ¢–6öç2æVF—Eöæ÷FU÷&÷VæFVBÀ¢’À¢’À¢6†V6¶&÷„Æ—7EF–ÆR‡fÇVS¦—4f–æÄW†ÒÆöä6†ævVC¢‡b“Óç6WDF–Æöu7FFR‚‚“Óæ—4f–æÄW†Ó×bóòfÇ6R’ÇF—FÆS¦6öç7BFW‡B‚tf–æÂW†Ò(	BÇ’52òd”Â&öÖ÷F–öâFV6—6–öç2r’’À¢6öç7B6—¦VD&÷‚††V–v‡C¢b’À¢FW‡B€¢u4TÄT5B4Ä54U2rÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’À¢föçE6—¦S¢À¢föçEvV–v‡C¢föçEvV–v‡BçsƒÀ¢ÆWGFW%76–æs¢ãÀ¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢w&€¢76–æs¢‚À¢'Vå76–æs¢‚À¢6†–ÆG&Vã¢ö6Æ74Æ—7BæÖ‚†6Æ74æÖR’°¢f–æÂ6VÆV7FVBÒ6VÆV7FVD6Æ76W2æ6öçF–ç2†6Æ74æÖR“°¢&WGW&âf–ÇFW$6†—€¢6VÆV7FVC¢6VÆV7FVBÀ¢Æ&VÃ¢FW‡B†6Æ74æÖR’À¢6VÆV7FVD6öÆ÷# ¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcƒƒB’çv—F„÷6—G’ƒã#‚’’À¢6†V6¶Ö&´6öÆ÷#¢v–æF÷w4V&æ6Rç&–Ö'’À¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢6–FS¢&÷&FW%6–FR€¢6öÆ÷#¢6VÆV7FV@¢ò6öç7B6öÆ÷"ƒ„dcC”R¢¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FS"’À¢’À¢Æ&VÅ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢6VÆV7FV@¢ò6öç7B6öÆ÷"ƒ„dcC”R¢¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSs’À¢föçEvV–v‡C¢föçEvV–v‡BçssÀ¢’À¢öå6VÆV7FVC¢‡fÇVR’°¢6WDF–Æöu7FFR‚‚’°¢–b‡fÇVR’°¢6VÆV7FVD6Æ76W2æFB†6Æ74æÖR“°¢Vç7W&T6Æ72†6Æ74æÖR“°¢ÒVÇ6R°¢6VÆV7FVD6Æ76W2ç&VÖ÷fR†6Æ74æÖR“°¢Ð¢Ò“°¢ÒÀ¢“°¢Ò’çFôÆ—7B‚’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢6öçF–æW"€¢v–GFƒ¢F÷V&ÆRæ–æf–æ—G’À¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒB’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcCsB’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒB’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FS’’À¢’À¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B€¢tDTdTÅB4Ä524UED”äu2rÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’À¢föçE6—¦S¢À¢föçEvV–v‡C¢föçEvV–v‡BçsƒÀ¢ÆWGFW%76–æs¢ãÀ¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢FVfVÇE7V&¦V7G2À¢öä6†ævVC¢‡fÇVR’ÓâWFFT–æ†W&—FVB‡7V&¦V7G4'”6Æ72Â7W7FöÕ7V&¦V7G2ÂfÇVR’À¢Ö–äÆ–æW3¢À¢Ö„Æ–æW3¢"À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢öF–Æöt–çWB€¢tFVfVÇB7V&¦V7G2(	B6öÖÖ6W&FVBrÀ¢–6öç2æÖVçUö&ööµ÷&÷VæFVBÀ¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢&÷r€¢6†–ÆG&Vã¢°¢W‡æFVB€¢6†–ÆC¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢FVfVÇDgVÆÂÀ¢öä6†ævVC¢‡fÇVR’ÓâWFFT–æ†W&—FVB†gVÆÄ'”6Æ72Â7W7FöÔgVÆÂÂfÇVR’À¢¶W–&ö&EG—S¢FW‡D–çWEG—RæçVÖ&W"À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢öF–Æöt–çWB€¢tgVÆÂÖ&·2ò7V&¦V7BrÀ¢–6öç2ç66÷&U÷&÷VæFVBÀ¢’À¢’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB€¢6†–ÆC¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢FVfVÇE72À¢öä6†ævVC¢‡fÇVR’ÓâWFFT–æ†W&—FVB‡74'”6Æ72Â7W7FöÕ72ÂfÇVR’À¢¶W–&ö&EG—S¢FW‡D–çWEG—RæçVÖ&W"À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢öF–Æöt–çWB€¢u72Ö&·2ò7V&¦V7BrÀ¢–6öç2çF6µöÇE÷&÷VæFVBÀ¢’À¢’À¢’À¢ÒÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢Æ–vâ€¢Æ–væÖVçC¢Æ–væÖVçBæ6VçFW%&–v‡BÀ¢6†–ÆC¢÷WFÆ–æVD'WGFöâæ–6öâ€¢öå&W76VC¢6VÆV7FVD6Æ76W2æ—4V×G¢òçVÆÀ¢¢‚’°¢f÷"†f–æÂ6Æ74æÖR–â6VÆV7FVD6Æ76W2’°¢Vç7W&T6Æ72†6Æ74æÖR“°¢7W7FöÕ7V&¦V7G2ç&VÖ÷fR†6Æ74æÖR“°¢7W7FöÔgVÆÂç&VÖ÷fR†6Æ74æÖR“°¢7W7FöÕ72ç&VÖ÷fR†6Æ74æÖR“°¢7V&¦V7G4'”6Æ75¶6Æ74æÖUÒçFW‡BÐ¢FVfVÇE7V&¦V7G2çFW‡C°¢gVÆÄ'”6Æ75¶6Æ74æÖUÒçFW‡BÐ¢FVfVÇDgVÆÂçFW‡C°¢74'”6Æ75¶6Æ74æÖUÒçFW‡BÐ¢FVfVÇE72çFW‡C°¢Ð¢6WDF–Æöu7FFR‚‚’·Ò“°¢ÒÀ¢–6öã¢6öç7B–6öâ€¢–6öç2æ6öçFVçEö6÷•÷&÷VæFVBÀ¢6—¦S¢bÀ¢’À¢Æ&VÃ¢6öç7BFW‡B‚tÇ’Fò6VÆV7FVB6Æ76W2r’À¢’À¢’À¢ÒÀ¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢b’À¢–b‡6VÆV7FVE6÷'FVBæ—4æ÷DV×G’’ââå°¢FW‡B€¢t4Ä52Õt•4R5U5DôÔ•¤D”ôârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’À¢föçE6—¦S¢À¢föçEvV–v‡C¢föçEvV–v‡BçsƒÀ¢ÆWGFW%76–æs¢ãÀ¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢ââç6VÆV7FVE6÷'FVBæÖ‚†6Æ74æÖR’°¢Vç7W&T6Æ72†6Æ74æÖR“°¢&WGW&â6öçF–æW"€¢Ö&v–ã¢6öç7BVFvT–ç6WG2æöæÇ’†&÷GFöÓ¢‚’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒB’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FS’’À¢’À¢6†–ÆC¢W‡ç6–öåF–ÆR€¢F–ÆUFF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2€¢†÷&—¦öçFÃ¢BÀ¢fW'F–6Ã¢"À¢’À¢6†–ÆG&VåFF–æs ¢6öç7BVFvT–ç6WG2æg&öÔÅE$"ƒBÂÂBÂB’À¢–6öä6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öç7B6öÆ÷"ƒ„dcC”R’’À¢6öÆÆ6VD–6öä6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’À¢F—FÆS¢FW‡B€¢6Æ74æÖRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçEvV–v‡C¢föçEvV–v‡BçsƒÀ¢’À¢’À¢7V'F—FÆS¢FW‡B€¢u7V&¦V7G2ògVÆÂÖ&·2ò72Ö&·27W7FöÖ—¦R¶&V–ârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’À¢föçE6—¦S¢À¢’À¢’À¢6†–ÆG&Vã¢°¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢7V&¦V7G4'”6Æ75¶6Æ74æÖUÒÀ¢öä6†ævVC¢…ò’²7W7FöÕ7V&¦V7G2æFB†6Æ74æÖR“²ÒÀ¢Ö–äÆ–æW3¢À¢Ö„Æ–æW3¢2À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢öF–Æöt–çWB€¢u7V&¦V7G2(	B6öÖÖ6W&FVBrÀ¢–6öç2æÖVçUö&ööµ÷&÷VæFVBÀ¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢&÷r€¢6†–ÆG&Vã¢°¢W‡æFVB€¢6†–ÆC¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢gVÆÄ'”6Æ75¶6Æ74æÖUÒÀ¢öä6†ævVC¢…ò’²7W7FöÔgVÆÂæFB†6Æ74æÖR“²ÒÀ¢¶W–&ö&EG—S¢FW‡D–çWEG—RæçVÖ&W"À¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢öF–Æöt–çWB€¢tgVÆÂÖ&·2rÀ¢–6öç2ç66÷&U÷&÷VæFVBÀ¢’À¢’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB€¢6†–ÆC¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢74'”6Æ75¶6Æ74æÖUÒÀ¢öä6†ævVC¢…ò’²7W7FöÕ72æFB†6Æ74æÖR“²ÒÀ¢¶W–&ö&EG—S¢FW‡D–çWEG—RæçVÖ&W"À¢7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢öF–Æöt–çWB€¢u72Ö&·2rÀ¢–6öç2çF6µöÇE÷&÷VæFVBÀ¢’À¢’À¢’À¢ÒÀ¢’À¢ÒÀ¢’À¢“°¢Ò’À¢ÒÀ¢–b†F–ÆötW'&÷"ÒçVÆÂ’ââå°¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢6öçF–æW"€¢v–GFƒ¢F÷V&ÆRæ–æf–æ—G’À¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçBçv—F„÷6—G’ƒã‚’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ’À¢’À¢6†–ÆC¢FW‡B€¢F–ÆötW'&÷"À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2ç&VD66VçB’À¢föçE6—¦S¢À¢’À¢’À¢’À¢ÒÀ¢ÒÀ¢’À¢’À¢’À¢7F–öç3¢°¢FW‡D'WGFöâ€¢öå&W76VC¢‚’Óâæf–vF÷"ç÷†F–Æöt6öçFW‡B’À¢6†–ÆC¢6öç7BFW‡B‚t6æ6VÂr’À¢’À¢VÆWfFVD'WGFöâæ–6öâ€¢7G–ÆS¢VÆWfFVD'WGFöâç7G–ÆTg&öÒ€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Rç&–Ö'’À¢f÷&Vw&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræöå&–Ö'’À¢’À¢öå&W76VC¢‚’°¢f–æÂæÖRÒW†ÔæÖRçFW‡BçG&–Ò‚“°¢–b†æÖRæ—4V×G’’°¢6WDF–Æöu7FFR‚‚’ÓâF–ÆötW'&÷"ÒtW†ÒæÖR&†&V–ââr“°¢&WGW&ã°¢Ð¢–b‡6VÆV7FVD6Æ76W2æ—4V×G’’°¢6WDF–Æöu7FFR‚‚’Óà¢F–ÆötW'&÷"Òt¶Ò6R¶ÒV²6Æ726VÆV7B¶&V–ââr“°¢&WGW&ã°¢Ð ¢f–æÂ6öæf–w2ÒÄÖÅ7G&–ærÂG–æÖ–3ãåµÓ°¢f÷"†f–æÂ6Æ74æÖR–â6VÆV7FVE6÷'FVB’°¢Æ—7CÅ7G&–æsâ7V&¦V7DÆ—7C°¢G'’°¢7V&¦V7DÆ—7BÒv–æF÷w4W†ÕöÆ–7’ç7V&¦V7G2€¢7V&¦V7G4'”6Æ75¶6Æ74æÖUÒçFW‡Bç7Æ—B‚rÂr’À¢“°¢Ò6F6‚†W'&÷"’°¢6WDF–Æöu7FFR‚‚’ÓâF–ÆötW'&÷"ÒrF6Æ74æÖS¢FW'&÷"r“°¢&WGW&ã°¢Ð¢f–æÂgVÆÄÖ&·2Òv–æF÷w4W†ÕöÆ–7’æf–æ—FTçVÖ&W"€¢gVÆÄ'”6Æ75¶6Æ74æÖUÒçFW‡BçG&–Ò‚’À¢“°¢f–æÂ74Ö&·2Òv–æF÷w4W†ÕöÆ–7’æf–æ—FTçVÖ&W"€¢74'”6Æ75¶6Æ74æÖUÒçFW‡BçG&–Ò‚’À¢“° ¢–b‡7V&¦V7DÆ—7Bæ—4V×G’ÇÀ¢gVÆÄÖ&·2ÓÒçVÆÂÇÀ¢gVÆÄÖ&·2ÃÒÇÀ¢74Ö&·2ÓÒçVÆÂÇÀ¢74Ö&·2ÂÇÀ¢74Ö&·2âgVÆÄÖ&·2’°¢6WDF–Æöu7FFR‚‚’ÓâF–ÆötW'&÷"Ð¢rF6Æ74æÖR¶’7V&¦V7G2ögVÆÂ÷72Ö&·26WGF–ær6†V6²¶&V–ââr“°¢&WGW&ã°¢Ð ¢6öæf–w2æFB‡°¢vW†ÔæÖRs¢æÖRÀ¢v—4f–æÂs¢—4f–æÄW†ÒÀ¢w7GVFVçD6Æ72s¢6Æ74æÖRÀ¢w7V&¦V7G2s¢7V&¦V7DÆ—7BÀ¢vgVÆÄÖ&·2s¢gVÆÄÖ&·2À¢w74Ö&·2s¢74Ö&·2À¢Ò“°¢Ð ¢æf–vF÷"ç÷†F–Æöt6öçFW‡BÂ6öæf–w2“°¢ÒÀ¢–6öã¢6öç7B–6öâ„–6öç2ç&ö6¶WEöÆVæ6…÷&÷VæFVBÂ6—¦S¢‚’À¢Æ&VÃ¢6öç7BFW‡B‚t7&VFRW†Òr’À¢’À¢ÒÀ¢“°¢ÒÀ¢“²ÒÀ¢“° ¢W†ÔæÖRæF—7÷6R‚“°¢FVfVÇE7V&¦V7G2æF—7÷6R‚“°¢FVfVÇDgVÆÂæF—7÷6R‚“°¢FVfVÇE72æF—7÷6R‚“°¢f÷"†f–æÂ2–â7V&¦V7G4'”6Æ72çfÇVW2’2æF—7÷6R‚“°¢f÷"†f–æÂ2–âgVÆÄ'”6Æ72çfÇVW2’2æF—7÷6R‚“°¢f÷"†f–æÂ2–â74'”6Æ72çfÇVW2’2æF—7÷6R‚“° ¢–b‡–ÆöG2ÓÒçVÆÂÇÂ–ÆöG2æ—4V×G’ÇÂÖ÷VçFVB’&WGW&ã° ¢6WE7FFR‚‚’Óâ÷6f–ærÒG'VR“°¢f"7&VFVBÒ°¢f–æÂ6W76–öâÒö6FVÖ–5–V"‚“°¢f–æÂw&÷W–BÒtU„u%ÒG´FFUF–ÖRææ÷r‚’æÖ–7&÷6V6öæG56–æ6TWö6‡ÒÒp¢rGµ&æFöÒç6V7W&R‚’ææW‡D–çBƒÃÂ3—Òs° ¢G'’°¢òò6V6öæBW†Òö6Æ72v—F‚F†R6ÖRF—FÆR–âF†—26FVÖ–26W76–öà¢òòv÷VÆBÖ¶RF†R&W÷'B†—7F÷'’æBf–æÂ×&öÖ÷F–öâFV6—6–öâÖ&–wV÷W2à¢f÷"†f–æÂ–ÆöB–â–ÆöG2’°¢f–æÂGWÆ–6FRÒöW†×2æç’‚†W†Ò’Óà¢†W†Õ²vW†ÔæÖRuÓòçFõ7G&–ær‚’çG&–Ò‚’çFôÆ÷vW$66R‚’óòrr’ÓÐ¢‡–ÆöE²vW†ÔæÖRuÓòçFõ7G&–ær‚’çG&–Ò‚’çFôÆ÷vW$66R‚’óòrr’b`¢W†Õ²w7GVFVçD6Æ72uÒÓÒ–ÆöE²w7GVFVçD6Æ72uÒb`¢W†Õ²v6FVÖ–56W76–öâuÒÓÒ6W76–öâb`¢W†Õ²vFVÆWFVBuÒÒG'VRbbW†Õ²u÷7–æ4FVÆWFVBuÒÒG'VR“°¢–b†GWÆ–6FR’°¢F‡&÷r7FFTW'&÷"‚tW†ÒÇ&VG’W†—7G2f÷"G·–ÆöE²w7GVFVçD6Æ72u×Òp¢v–â6FVÖ–26W76–öâG6W76–öââr“°¢Ð¢Ð¢òò6æ6†÷BF†R7F—fR6ö†÷'B&Vf÷&R6fS²æWr6Æ76W2†fRæò66†R–WBà¢f–æÂF"Òf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6S°¢f–æÂ&öf–ÆRÒF"æ7F—fU&öf–ÆT–C°¢f–æÂ66†ööÂÒF"æ7F—fU&öf–ÆT–FVçF—G•²w66†ööÅ7–æ4–BuÓòçFõ7G&–ær‚’óòrs°¢f–æÂ6ö†÷'DVçG&–W2Òv—BgWGW&Rçv—B€¢–ÆöG2æÖ‚‡–ÆöB’7–æ2°¢f–æÂ6Æ74æÖRÒ–ÆöE²w7GVFVçD6Æ72uÓòçFõ7G&–ær‚’óòrs°¢f–æÂ7GVFVçG2Òv—BF"æ6öÆÆV7F–öâ‚w7GVFVçG5öF—&V7F÷'’r¢çv†W&R‚v6Æ72rÂ—4WVÅFó¢6Æ74æÖR’ævWB‚“°¢&WGW&âÖVçG'’†6Æ74æÖRÂ7GVFVçG2æFö70¢çv†W&R‚†Fö2’Óâv–æF÷w4W†ÕöÆ–7’æ7F—fU7GVFVçB†Fö2æFF‚’’¢æÆVæwF‚“°¢Ò’À¢“°¢–b†F"æ7F—fU&öf–ÆT–BÒ&öf–ÆRÇÀ¢†F"æ7F—fU&öf–ÆT–FVçF—G•²w66†ööÅ7–æ4–BuÓòçFõ7G&–ær‚’óòrr’Ò66†ööÂ’°¢F‡&÷r7FFTW'&÷"‚u66†ööÂ6†ævVB&Vf÷&RW†Ò7&VF–öââr“°¢Ð¢f–æÂ6ö†÷'D6÷VçG2ÒÖÅ7G&–ærÆ–çCâæg&öÔVçG&–W2†6ö†÷'DVçG&–W2“°¢f–æÂ6öæf–w2ÒÄÖÅ7G&–ærÆG–æÖ–3ãå°¢f÷"†f–æÂ–ÆöB–â–ÆöG2¢°¢ââç–ÆöBÀ¢vW†Ô–Bs¢rFw&÷W–BÒG²‡–ÆöE²w7GVFVçD6Æ72uÓòçFõ7G&–ær‚’óòrr’ç&WÆ6TÆÂ‚rrÂrÒr—ÒrÀ¢vW†Ôw&÷W–Bs¢w&÷W–BÀ¢v6FVÖ–56W76–öâs¢6W76–öâÀ¢vW‡V7FVE7GVFVçD6÷VçBs ¢6ö†÷'D6÷VçG5·–ÆöE²w7GVFVçD6Æ72uÓòçFõ7G&–ær‚’óòruÒóòÀ¢v7&VFVD'’s¢f—&V&6TWF‚æ–ç7Fæ6Ræ7W'&VçEW6W#òæVÖ–ÂóòtFÖ–ârÀ¢ÒÀ¢Ó°¢òòÖævVB66†ööÂ6öÖÖ—G2ÆÂ6VÆV7FVB6Æ76W2FöÖ–6ÆÇ’Æö6ÆÇ’à¢òòæòW‡G&66†ööÅ÷6WGF–æw2W†Ò6÷’æBæòDb—2&öGV6VBà¢7&VFVBÒ†v—Bv–æF÷w4W†Õ6W'f–6Ræ7&VFT6Æ74W†Ôw&÷W†6öæf–w2’’æÆVæwFƒ°¢v—BöÆöB‚“°¢–b‚Ö÷VçFVB’&WGW&ã°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcƒƒB’’À¢6öçFVçC¢FW‡B€¢rG·–ÆöG2æf—'7E²vW†ÔæÖRu×ÒF7&VFVB6Æ726öæf–wW&F–öâ¶R6F‚7&VFR†òv–ârÀ¢’À¢’À¢“°¢Ò6F6‚†R’°¢–b‚Ö÷VçFVB’&WGW&ã°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’À¢6öçFVçC¢FW‡B€¢7&VFVBâ ¢òrF7&VFVB6Æ726fR‡V’Â&¶’6fRæ†’†ò–“¢FRp¢¢tW†Ò7&VFRW'&÷#¢FRrÀ¢’À¢’À¢“°¢Òf–æÆÇ’°¢–b†Ö÷VçFVB’6WE7FFR‚‚’Óâ÷6f–ærÒfÇ6R“°¢Ð¢Ð ¢–çWDFV6÷&F–öâöF–Æöt–çWB…7G&–ærÆ&VÂÂ–6öäFF–6öâ’Óâ–çWDFV6÷&F–öâ€¢Æ&VÅFW‡C¢Æ&VÂÀ¢Æ&VÅ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’’À¢&Vf—„–6öã¢–6öâ†–6öâÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æ÷&ævT66VçB’’À¢f–ÆÆVC¢G'VRÀ¢f–ÆÄ6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc“b’’À¢Væ&ÆVD&÷&FW#¢÷WFÆ–æT–çWD&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ’À¢&÷&FW%6–FS¢&÷&FW%6–FR†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FR’çv—F„÷6—G’ƒãr’’À¢’À¢fö7W6VD&÷&FW#¢÷WFÆ–æT–çWD&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ’À¢&÷&FW%6–FS¢&÷&FW%6–FR†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2æ÷&ævT66VçB’’À¢’À¢&÷&FW#¢÷WFÆ–æT–çWD&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ’À¢&÷&FW%6–FS¢&÷&FW%6–FRææöæRÀ¢’À¢“° ¢v–FvWBöÖWG&–46&B‡°¢&WV—&VB7G&–ærF—FÆRÀ¢&WV—&VB7G&–ærfÇVRÀ¢&WV—&VB7G&–ær7V'F—FÆRÀ¢&WV—&VB–6öäFF–6öâÀ¢&WV—&VB6öÆ÷"6öÆ÷"À¢Ò’°¢&WGW&â6öçF–æW"€¢v–GFƒ¢#RÀ¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒR’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒb’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢6öÆ÷"çv—F„÷6—G’ƒã‚’’À¢’À¢6†–ÆC¢&÷r€¢6†–ÆG&Vã¢°¢6öçF–æW"€¢v–GFƒ¢C"À¢†V–v‡C¢C"À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢6öÆ÷"çv—F„÷6—G’ƒã’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ"’À¢’À¢6†–ÆC¢–6öâ†–6öâÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öÆ÷"’Â6—¦S¢#"’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB€¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B€¢fÇVRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçE6—¦S¢#À¢föçEvV–v‡C¢föçEvV–v‡Bçs“À¢’À¢’À¢FW‡B€¢F—FÆRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSs’À¢föçE6—¦S¢ãRÀ¢föçEvV–v‡C¢föçEvV–v‡BçssÀ¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢"’À¢FW‡B€¢7V'F—FÆRÀ¢Ö„Æ–æW3¢À¢÷fW&fÆ÷s¢FW‡D÷fW&fÆ÷ræVÆÆ—6—2À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3’ÂföçE6—¦S¢‚ãR’À¢’À¢ÒÀ¢’À¢’À¢ÒÀ¢’À¢“°¢Ð ¢v–FvWB÷6ÖÆÅ–ÆÂ…7G&–ærFW‡BÂ6öÆ÷"6öÆ÷"’Óâ6öçF–æW"€¢FF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2††÷&—¦öçFÃ¢’ÂfW'F–6Ã¢R’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢6öÆ÷"çv—F„÷6—G’ƒã’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ#’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢6öÆ÷"çv—F„÷6—G’ƒã‚’’À¢’À¢6†–ÆC¢FW‡B€¢FW‡BÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öÆ÷"’À¢föçE6—¦S¢’À¢föçEvV–v‡C¢föçEvV–v‡BçsƒÀ¢’À¢’À¢“° ¢v–FvWB÷6V7F–öä†VFW"…7G&–ærF—FÆRÂ7G&–ær7V'F—FÆRÂ–6öäFF–6öâ’Óâ&÷r€¢6†–ÆG&Vã¢°¢6öçF–æW"€¢v–GFƒ¢3‚À¢†V–v‡C¢3‚À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcƒƒB’çv—F„÷6—G’ƒã’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ’À¢’À¢6†–ÆC¢–6öâ†–6öâÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öç7B6öÆ÷"ƒ„dcC”R’’Â6—¦S¢’’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB€¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B€¢F—FÆRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçE6—¦S¢RÀ¢föçEvV–v‡C¢föçEvV–v‡Bçs“À¢’À¢’À¢FW‡B€¢7V'F—FÆRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’ÂföçE6—¦S¢’ãR’À¢’À¢ÒÀ¢’À¢’À¢ÒÀ¢“°  ¢gWGW&SÇfö–Câö6ö×ÆWFTW†Ò…7G&–ærW†Ô–B’7–æ2°¢–b…÷6f–ær’&WGW&ã°¢f–æÂ&öf–ÆRÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–C°¢6WE7FFR‚‚’Óâ÷6f–ærÒG'VR“°¢G'’°¢v—Bv–æF÷w4W†Õ6W'f–6Ræ6ö×ÆWFTW†Ò†W†Ô–B“°¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÒ&öf–ÆR’&WGW&ã°¢ôW†Ô6VçFW$FF66†Ræ–çfÆ–FFTgFW$×WFF–öâ‚“°¢–b‚Ö÷VçFVB’&WGW&ã°¢v—BöÆöB‡6–ÆVçC¢G'VR“°¢–b†Ö÷VçFVB’66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"†6öç7B6æ6´&"€¢6öçFVçC¢FW‡B‚tW†Ò6ö×ÆWFVBâ—B&VÖ–ç2–âF†RW†ÒÆ—7Bf÷"RF—2âr’À¢’“°¢Ò6F6‚†W'&÷"’°¢–b†Ö÷VçFVB’66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"†6öçFVçC¢FW‡B‚t6ö×ÆWF–öâ&Æö6¶VC¢FW'&÷"r’’“°¢Òf–æÆÇ’°¢–b†Ö÷VçFVB’6WE7FFR‚‚’Óâ÷6f–ærÒfÇ6R“°¢Ð¢Ð ¢gWGW&SÇfö–CâöFVÆWFTW†Õv—F…&W7VÇG2„ÖÅ7G&–ærÂG–æÖ–3âW†Ò’7–æ2°¢–b…÷6f–ær’&WGW&ã°¢f–æÂW†Ô–BÒW†Õ²vW†Ô–BuÓòçFõ7G&–ær‚’óòrs°¢–b†W†Ô–Bæ—4V×G’’&WGW&ã°¢f–æÂF"Òf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6S°¢f–æÂ&öf–ÆRÒF"æ7F—fU&öf–ÆT–C°¢f–æÂ66†ööÂÒF"æ7F—fU&öf–ÆT–FVçF—G•²w66†ööÅ7–æ4–BuÓ°¢&ööÂ6ÖU66†ööÂ‚’ÓâF"æ7F—fU&öf–ÆT–BÓÒ&öf–ÆRb`¢F"æ7F—fU&öf–ÆT–FVçF—G•²w66†ööÅ7–æ4–BuÒÓÒ66†ööÃ°¢f–æÂæÖRÒW†Õ²vW†ÔæÖRuÓòçFõ7G&–ær‚’óòtW†Òs°¢f–æÂ6Æ74æÖRÒW†Õ²w7GVFVçD6Æ72uÓòçFõ7G&–ær‚’óòt6Æ72s°¢f–æÂ6öæf—&ÖVBÒv—B6†÷tF–ÆösÆ&ööÃâ€¢6öçFW‡C¢6öçFW‡BÀ¢&'&–W$F—6Ö—76–&ÆS¢fÇ6RÀ¢'V–ÆFW#¢†7G‚’²v–æF÷w4V&æ6RçvF6‚†7G‚“²&WGW&âÆW'DF–Æör€¢F—FÆS¢6öç7BFW‡B‚t&R–÷R7W&R–÷RvçBFòFVÆWFRF†—2W†Óòr’À¢6öçFVçC¢FW‡B‚tFVÆWFR"FæÖR"f÷"F6Æ74æÖSòp¢uF†—2Ç6òFVÆWFW26fVBÖ&·2æB&W7VÇG2f÷"F†—26Æ72W†Òâp¢uF†R6Æ÷VBæB÷F†W"72v–ÆÂ&V6V—fRF†RFVÆWF–öâF‡&÷Vv‚W†—7F–ær7–æ2âr’À¢7F–öç3¢°¢FW‡D'WGFöâ†öå&W76VC¢‚’Óâæf–vF÷"ç÷†7G‚ÂfÇ6R’À¢6†–ÆC¢6öç7BFW‡B‚t6æ6VÂr’’À¢FW‡D'WGFöâ†öå&W76VC¢‚’Óâæf–vF÷"ç÷†7G‚ÂG'VR’À¢6†–ÆC¢6öç7BFW‡B‚tFVÆWFRW†Òr’’À¢ÒÀ¢“²ÒÀ¢“°¢–b†6öæf—&ÖVBÒG'VRÇÂÖ÷VçFVB’&WGW&ã°¢6WE7FFR‚‚’Óâ÷6f–ærÒG'VR“°¢G'’°¢–b‚6ÖU66†ööÂ‚’’&WGW&ã°¢f–æÂF&vWBÒvW†×2òFW†Ô–Bs°¢f–æÂ&÷fÂÒv—B&WVW7Ev–æF÷w4FÖ–ä&÷fÂ€¢6öçFW‡BÂ66÷S¢w&÷FV7FVB×6WGF–æw2rÂF&vWC¢F&vWBÀ¢“°¢–b†&÷fÂÓÒçVÆÂÇÂÖ÷VçFVBÇÂ6ÖU66†ööÂ‚’’&WGW&ã°¢v—Bv–æF÷w4FÖ–å6V7W&—G’æ6öç7VÖT&÷fÂ€¢Fö¶Vã¢&÷fÂÂ66÷S¢w&÷FV7FVB×6WGF–æw2rÂF&vWC¢F&vWBÀ¢“°¢–b‚Ö÷VçFVBÇÂ6ÖU66†ööÂ‚’’&WGW&ã°¢v—Bv–æF÷w4W†Õ6W'f–6RæFVÆWFTW†Õv—F…&W7VÇG2†W†Ô–B“°¢–b‚6ÖU66†ööÂ‚’’&WGW&ã°¢ôW†Ô6VçFW$FF66†Ræ–çfÆ–FFTgFW$×WFF–öâ‚“°¢–b‚Ö÷VçFVB’&WGW&ã°¢6WE7FFR‚‚’°¢öW†×2ç&VÖ÷fUv†W&R‚‡&÷r’Óâ&÷u²vW†Ô–BuÓòçFõ7G&–ær‚’ÓÒW†Ô–B“°¢÷&W7VÇG2ç&VÖ÷fUv†W&R‚‡&÷r’Óâ&÷u²vW†Ô–BuÓòçFõ7G&–ær‚’ÓÒW†Ô–B“°¢–b…÷6VÆV7FVE&öÖ÷F–öäW†Ô–BÓÒW†Ô–B’÷6VÆV7FVE&öÖ÷F–öäW†Ô–BÒrs°¢Ò“°¢v—BöÆöB‡6–ÆVçC¢G'VR“°¢–b†Ö÷VçFVB’66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6öç7B6æ6´&"†6öçFVçC¢FW‡B‚tW†ÒæB6fVB&W7VÇG2FVÆWFVBöâF†—22â7–æ2—2VæF–ærâr’’“°¢Ò6F6‚†W'&÷"’°¢–b†Ö÷VçFVB’66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"…6æ6´&"€¢6öçFVçC¢FW‡B‚tFVÆWFR&Æö6¶VC¢FW'&÷"r’’“°¢Òf–æÆÇ’°¢–b†Ö÷VçFVB’6WE7FFR‚‚’Óâ÷6f–ærÒfÇ6R“°¢Ð¢Ð ¢gWGW&SÇfö–Câö÷VäW†Ôw&÷W„Æ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâw&÷W’7–æ2°¢–b†w&÷Wæ—4V×G’’&WGW&ã°¢f–æÂW†ÔæÖRÒw&÷Wæf—'7E²vW†ÔæÖRuÓòçFõ7G&–ær‚’óòtW†Òs° ¢v—B6†÷tF–ÆösÇfö–Câ€¢6öçFW‡C¢6öçFW‡BÀ¢'V–ÆFW#¢†F–Æöt6öçFW‡B’²v–æF÷w4V&æ6RçvF6‚†F–Æöt6öçFW‡B“²&WGW&âÆW'DF–Æör€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc##"’’À¢–ç6WEFF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ‚’À¢6†S¢&÷VæFVE&V7FævÆT&÷&FW"†&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ#’’À¢F—FÆS¢&÷r€¢6†–ÆG&Vã¢°¢6öçF–æW"€¢v–GFƒ¢C"À¢†V–v‡C¢C"À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2æ÷&ævT66VçBçv—F„÷6—G’ƒã’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ"’À¢’À¢6†–ÆC¢–6öâ„–6öç2ç66†ööÅ÷&÷VæFVBÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æ÷&ævT66VçB’’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB€¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B€¢W†ÔæÖRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçE6—¦S¢rÀ¢föçEvV–v‡C¢föçEvV–v‡Bçs“À¢’À¢’À¢FW‡B€¢rG¶w&÷WæÆVæwF‡Ò6Æ726öæf–wW&F–öâG¶w&÷WæÆVæwF‚ÓÒòrr¢w2wÒrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’ÂföçE6—¦S¢’À¢’À¢ÒÀ¢’À¢’À¢–6öä'WGFöâ€¢öå&W76VC¢‚’Óâæf–vF÷"ç÷†F–Æöt6öçFW‡B’À¢–6öã¢–6öâ„–6öç2æ6Æ÷6U÷&÷VæFVBÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’’À¢’À¢ÒÀ¢’À¢6öçFVçC¢6—¦VD&÷‚€¢v–GFƒ¢ƒcÀ¢6†–ÆC¢6öç7G&–æVD&÷‚€¢6öç7G&–çG3¢6öç7B&÷„6öç7G&–çG2†Ö„†V–v‡C¢c’À¢6†–ÆC¢6–ævÆT6†–ÆE67&öÆÅf–Wr€¢6†–ÆC¢6öÇVÖâ€¢6†–ÆG&Vã¢w&÷WæÖ‚†W†Ò’°¢f–æÂ–BÒW†Õ²vW†Ô–BuÓòçFõ7G&–ær‚’óòrs°¢f–æÂ6Æ74æÖRÒW†Õ²w7GVFVçD6Æ72uÓòçFõ7G&–ær‚’óòrs°¢f–æÂ&W7VÇG2Òöf÷$W†Ò†–B“°¢f–æÂW‡V7FVBÒöW‡V7FVDf÷$W†Ò†W†Ò“°¢f–æÂ&öw&W72ÒW‡V7FVBâ ¢ò‡&W7VÇG2æÆVæwF‚òW‡V7FVB’æ6Æ×ƒãÂã’çFôF÷V&ÆR‚¢¢ã°¢f–æÂ7V&¦V7G2ÒW†Õ²w7V&¦V7G2uÒ—2Æ—7@¢òÆ—7CÆG–æÖ–3âæg&öÒ†W†Õ²w7V&¦V7G2uÒ2Æ—7B¢¢ÆG–æÖ–3åµÓ° ¢&WGW&â6öçF–æW"€¢Ö&v–ã¢6öç7BVFvT–ç6WG2æöæÇ’†&÷GFöÓ¢’À¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒB’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒB’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FS’’À¢’À¢6†–ÆC¢6öÇVÖâ€¢6†–ÆG&Vã¢°¢&÷r€¢6†–ÆG&Vã¢°¢6öçF–æW"€¢v–GFƒ¢C"À¢†V–v‡C¢C"À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcƒƒB’çv—F„÷6—G’ƒã’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ"’À¢’À¢6†–ÆC¢6VçFW"€¢6†–ÆC¢FW‡B€¢6Æ74æÖRç&WÆ6TÆÂ‚t6Æ72rÂrr’À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcC”R’’À¢föçE6—¦S¢bÀ¢föçEvV–v‡C¢föçEvV–v‡Bçs“À¢’À¢’À¢’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB€¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B€¢6Æ74æÖRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçE6—¦S¢2À¢föçEvV–v‡C¢föçEvV–v‡BçsƒÀ¢’À¢’À¢FW‡B€¢rG·7V&¦V7G2æÆVæwF‡Ò7V&¦V7G2(
"gVÆÂG¶W†Õ²vgVÆÄÖ&·2uÒóòÒ(
"72G¶W†Õ²w74Ö&·2uÒóòÒrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’À¢föçE6—¦S¢’ãRÀ¢’À¢’À¢ÒÀ¢’À¢’À¢VÆWfFVD'WGFöâæ–6öâ€¢7G–ÆS¢VÆWfFVD'WGFöâç7G–ÆTg&öÒ€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Rç&–Ö'’À¢f÷&Vw&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræöå&–Ö'’À¢’À¢öå&W76VC¢‚’°¢æf–vF÷"ç÷†F–Æöt6öçFW‡B“°¢ö÷VäÖ&·2†W†Ò“°¢ÒÀ¢–6öã¢6öç7B–6öâ„–6öç2æVF—Eöæ÷FU÷&÷VæFVBÂ6—¦S¢r’À¢Æ&VÃ¢6öç7BFW‡B‚tÖ&·2b&W7VÇG2r’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢‚’À¢–b†W†Õ²v6ö×ÆWFVDBuÒÒçVÆÂ¢6öç7BFW‡B‚t6ö×ÆWFVBr¢VÇ6RFW‡D'WGFöâ€¢öå&W76VC¢÷6f–ærÇÂ&W7VÇG2æ—4V×G’òçVÆÂ¢‚’°¢æf–vF÷"ç÷†F–Æöt6öçFW‡B“°¢ö6ö×ÆWFTW†Ò†–B“°¢ÒÀ¢6†–ÆC¢6öç7BFW‡B‚tÖ&²26ö×ÆWFVBr’À¢’À¢–6öä'WGFöâ€¢¶W“¢fÇVT¶W’‚vFVÆWFRÖW†ÒÒF–Br’À¢FööÇF—¢tFVÆWFR6Æ72W†ÒæB—G2&W7VÇG2rÀ¢öå&W76VC¢÷6f–æp¢òçVÆÀ¢¢‚’°¢æf–vF÷"ç÷†F–Æöt6öçFW‡B“°¢öFVÆWFTW†Õv—F…&W7VÇG2†W†Ò“°¢ÒÀ¢–6öã¢6öç7B–6öâ„–6öç2æFVÆWFUö÷WFÆ–æU÷&÷VæFVBÀ¢6öÆ÷#¢6öÆ÷'2ç&VD66VçB’À¢’À¢ÒÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢&÷r€¢6†–ÆG&Vã¢°¢W‡æFVB€¢6†–ÆC¢6Æ—%&V7B€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ#’À¢6†–ÆC¢Æ–æV%&öw&W74–æF–6F÷"€¢Ö–ä†V–v‡C¢rÀ¢fÇVS¢&öw&W72À¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2çv†—FS’À¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öç7B6öÆ÷"ƒ„dcC”R’’À¢’À¢’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢FW‡B€¢W‡V7FVBÃÒ ¢òrG·&W7VÇG2æÆVæwF‡ÒVçFW&VBp¢¢rG·&W7VÇG2æÆVæwF‡ÒòFW‡V7FVBrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’À¢föçE6—¦S¢’ãRÀ¢föçEvV–v‡C¢föçEvV–v‡BçssÀ¢’À¢’À¢ÒÀ¢’À¢ÒÀ¢’À¢“°¢Ò’çFôÆ—7B‚’À¢’À¢’À¢’À¢’À¢“²ÒÀ¢“°¢Ð ¢v–FvWBöW†Ôw&÷W6&B„Æ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâw&÷W’°¢f–æÂW†ÔæÖRÒw&÷Wæf—'7E²vW†ÔæÖRuÓòçFõ7G&–ær‚’óòtW†Òs°¢f–æÂÆÅ&W7VÇG2ÒÄÖÅ7G&–ærÂG–æÖ–3ãåµÓ°¢f–æÂ7V&¦V7E6WBÒÅ7G&–æsç·Ó° ¢f÷"†f–æÂW†Ò–âw&÷W’°¢ÆÅ&W7VÇG2æFDÆÂ…öf÷$W†Ò†W†Õ²vW†Ô–BuÓòçFõ7G&–ær‚’óòrr’“°¢–b†W†Õ²w7V&¦V7G2uÒ—2Æ—7B’°¢f÷"†f–æÂ7V&¦V7B–âW†Õ²w7V&¦V7G2uÒ2Æ—7B’°¢f–æÂfÇVRÒ7V&¦V7BçFõ7G&–ær‚’çG&–Ò‚“°¢–b‡fÇVRæ—4æ÷DV×G’’7V&¦V7E6WBæFB‡fÇVR“°¢Ð¢Ð¢Ð ¢f–æÂ72ÒÆÅ&W7VÇG2çv†W&R‚†R’ÓâU²w&W7VÇBuÒÓÒu52r’æÆVæwFƒ°¢f–æÂf–ÂÒÆÅ&W7VÇG2çv†W&R‚†R’ÓâU²w&W7VÇBuÒÓÒtd”Âr’æÆVæwFƒ° ¢ÖÅ7G&–ærÂG–æÖ–3ãòF÷W#°¢f÷"†f–æÂ&W7VÇB–âÆÅ&W7VÇG2’°¢–b‡F÷W"ÓÒçVÆÂÇÀ¢öçVÖ&W"‡&W7VÇE²wW&6VçFvRuÒ’âöçVÖ&W"‡F÷W%²wW&6VçFvRuÒ’’°¢F÷W"Ò&W7VÇC°¢Ð¢Ð ¢f–æÂ&öw&W72Òöw&÷W&öw&W72†w&÷W“°¢f–æÂW‡V7FVBÒöw&÷WW‡V7FVB†w&÷W“°¢f–æÂ6ö×ÆWFVBÒöw&÷W6ö×ÆWFVB†w&÷W“°¢f–æÂ6Æ76W2Òw&÷W ¢æÖ‚†R’ÓâU²w7GVFVçD6Æ72uÓòçFõ7G&–ær‚’óòrr¢çv†W&R‚†R’ÓâRæ—4æ÷DV×G’¢çFôÆ—7B‚“° ¢&WGW&â–æµvVÆÂ€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ‚’À¢öåF¢‚’Óâö÷VäW†Ôw&÷W†w&÷W’À¢6†–ÆC¢–æ²€¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒb’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ‚’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2æ÷&ævT66VçBçv—F„÷6—G’ƒãR’’’À¢’À¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢&÷r€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢6öçF–æW"€¢v–GFƒ¢C‚À¢†V–v‡C¢C‚À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢w&F–VçC¢Æ–æV$w&F–VçB€¢6öÆ÷'3¢v–æF÷w4V&æ6Ræw&F–VçD6öÆ÷'2…´6öÆ÷"ƒ„dddds#b’Â6öÆ÷"ƒ„dddcsC2•Ò’À¢&Vv–ã¢Æ–væÖVçBçF÷ÆVgBÀ¢VæC¢Æ–væÖVçBæ&÷GFöÕ&–v‡BÀ¢’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒB’À¢’À¢6†–ÆC¢–6öâ€¢–6öç2æf7Eö6†V6µ÷&÷VæFVBÀ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æ&Æ6²’À¢6—¦S¢#RÀ¢’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢"’À¢W‡æFVB€¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B€¢W†ÔæÖRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçE6—¦S¢bÀ¢föçEvV–v‡C¢föçEvV–v‡Bçs“À¢’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢2’À¢FW‡B€¢rG¶w&÷WæÆVæwF‡Ò6Æ72G¶w&÷WæÆVæwF‚ÓÒòrr¢vW2wÒ(
"G·7V&¦V7E6WBæÆVæwF‡ÒVæ—VR7V&¦V7G2rÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’À¢föçE6—¦S¢À¢’À¢’À¢ÒÀ¢’À¢’À¢÷6ÖÆÅ–ÆÂ€¢W‡V7FVBâbb6ö×ÆWFVBãÒW‡V7FV@¢òt4ôÕÄUDRp¢¢6ö×ÆWFVBâ ¢òt”â$ôu$U52p¢¢u$TE’rÀ¢W‡V7FVBâbb6ö×ÆWFVBãÒW‡V7FV@¢ò6öç7B6öÆ÷"ƒ„dcC”R¢¢6ö×ÆWFVBâ ¢ò6öÆ÷'2æ÷&ævT66Vç@¢¢6öç7B6öÆ÷"ƒ„dc3„„db’À¢’À¢ÒÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢w&€¢76–æs¢bÀ¢'Vå76–æs¢bÀ¢6†–ÆG&Vã¢6Æ76W0¢æÖ€¢†6Æ74æÖR’Óâ6öçF–æW"€¢FF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2€¢†÷&—¦öçFÃ¢‚À¢fW'F–6Ã¢RÀ¢’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc“b’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ#’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FS’’À¢’À¢6†–ÆC¢FW‡B€¢6Æ74æÖRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSc’À¢föçE6—¦S¢‚ãRÀ¢föçEvV–v‡C¢föçEvV–v‡BçssÀ¢’À¢’À¢’À¢¢çFôÆ—7B‚’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢&÷r€¢6†–ÆG&Vã¢°¢W‡æFVB€¢6†–ÆC¢6Æ—%&V7B€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ#’À¢6†–ÆC¢Æ–æV%&öw&W74–æF–6F÷"€¢Ö–ä†V–v‡C¢‚À¢fÇVS¢&öw&W72À¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2çv†—FS’À¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öç7B6öÆ÷"ƒ„dcC”R’’À¢’À¢’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢FW‡B€¢W‡V7FVBÃÒòrF6ö×ÆWFVB&W7VÇG2r¢rF6ö×ÆWFVBòFW‡V7FVBrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’À¢föçE6—¦S¢’ãRÀ¢föçEvV–v‡C¢föçEvV–v‡BçsƒÀ¢’À¢’À¢ÒÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢"’À¢w&€¢76–æs¢rÀ¢'Vå76–æs¢rÀ¢6†–ÆG&Vã¢°¢÷6ÖÆÅ–ÆÂ‚u&W7VÇG2G¶ÆÅ&W7VÇG2æÆVæwF‡ÒrÂ6öç7B6öÆ÷"ƒ„dc3„„db’’À¢÷6ÖÆÅ–ÆÂ‚u72G72rÂ6öç7B6öÆ÷"ƒ„dcC”R’’À¢÷6ÖÆÅ–ÆÂ‚tf–ÂFf–ÂrÂ6öÆ÷'2ç&VD66VçB’À¢–b‡F÷W"ÒçVÆÂ¢÷6ÖÆÅ–ÆÂ€¢uF÷G·F÷W%²w7GVFVçDæÖRuÒóòrwÒ(
"GµöçVÖ&W"‡F÷W%²wW&6VçFvRuÒ’çFõ7G&–æt4f—†VBƒ—ÒRrÀ¢6öÆ÷'2æÖ&W$66VçBÀ¢’À¢ÒÀ¢’À¢–b‡7V&¦V7E6WBæ—4æ÷DV×G’’ââå°¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢FW‡B€¢u7V&¦V7G3¢G·7V&¦V7E6WBçF¶Rƒ‚’æ¦ö–â‚r(
"r—ÒG·7V&¦V7E6WBæÆVæwF‚â‚òr(
"²G·7V&¦V7E6WBæÆVæwF‚Ò‡Òr¢rwÒrÀ¢Ö„Æ–æW3¢"À¢÷fW&fÆ÷s¢FW‡D÷fW&fÆ÷ræVÆÆ—6—2À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3’À¢föçE6—¦S¢’ã"À¢†V–v‡C¢ã3RÀ¢’À¢’À¢ÒÀ¢6öç7B6—¦VD&÷‚††V–v‡C¢"’À¢Æ–vâ€¢Æ–væÖVçC¢Æ–væÖVçBæ6VçFW%&–v‡BÀ¢6†–ÆC¢VÆWfFVD'WGFöâæ–6öâ€¢7G–ÆS¢VÆWfFVD'WGFöâç7G–ÆTg&öÒ€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Rç&–Ö'’À¢f÷&Vw&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræöå&–Ö'’À¢’À¢öå&W76VC¢‚’Óâö÷VäW†Ôw&÷W†w&÷W’À¢–6öã¢6öç7B–6öâ„–6öç2æF6†&ö&Eö7W7FöÖ—¦U÷&÷VæFVBÂ6—¦S¢r’À¢Æ&VÃ¢6öç7BFW‡B‚tÖævR6Æ76W2r’À¢’À¢’À¢ÒÀ¢’À¢’À¢“°¢Ð ¢v–FvWB÷W&f÷&Öæ6T÷fW'f–Wr‚’°¢f–æÂ'”6Æ72ÒÅ7G&–ærÂÆ—7CÆF÷V&ÆSãç·Ó°¢f÷"†f–æÂ&W7VÇB–â÷f—6–&ÆU&W7VÇG2’°¢f–æÂ6Æ74æÖRÒ&W7VÇE²w7GVFVçD6Æ72uÓòçFõ7G&–ær‚’çG&–Ò‚’óòrs°¢–b†6Æ74æÖRæ—4V×G’’6öçF–çVS°¢'”6Æ72çWD–d'6VçB†6Æ74æÖRÂ‚’ÓâÆF÷V&ÆSåµÒ“°¢'”6Æ75¶6Æ74æÖUÒæFB…öçVÖ&W"‡&W7VÇE²wW&6VçFvRuÒ’“°¢Ð ¢f–æÂ6Æ76W2Ò'”6Æ72æ¶W—2çFôÆ—7B‚¢âç6÷'B‚†Â"’Óâö6Æ74çVÖ&W"†’æ6ö×&UFò…ö6Æ74çVÖ&W"†"’’“° ¢&WGW&â6öçF–æW"€¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒb’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ‚’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FS’’À¢’À¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢÷6V7F–öä†VFW"€¢uW&f÷&Öæ6R÷fW'f–WrrÀ¢tfW&vRW&6VçFvR'’6Æ72rÀ¢–6öç2æ&%ö6†'E÷&÷VæFVBÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢–b†6Æ76W2æ—4V×G’¢FF–ær€¢FF–æs¢VFvT–ç6WG2ç7–ÖÖWG&–2‡fW'F–6Ã¢#b’À¢6†–ÆC¢6VçFW"€¢6†–ÆC¢FW‡B€¢tÖ&·26fR†öæR¶R&B6Æ72W&f÷&Öæ6R–†âF–¶†VvârÀ¢FW‡DÆ–vã¢FW‡DÆ–vâæ6VçFW"À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’ÂföçE6—¦S¢ãR’À¢’À¢’À¢¢VÇ6P¢ââæ6Æ76W2æÖ‚†6Æ74æÖR’°¢f–æÂfÇVW2Ò'”6Æ75¶6Æ74æÖUÒ°¢f–æÂfW&vRÒfÇVW2æ—4V×G¢òã ¢¢fÇVW2æföÆCÆF÷V&ÆSâƒÂ‡7VÒÂfÇVR’Óâ7VÒ²fÇVR’ð¢fÇVW2æÆVæwFƒ°¢f–æÂf7F÷"Ò†fW&vRò’æ6Æ×ƒãÂã’çFôF÷V&ÆR‚“° ¢&WGW&âFF–ær€¢FF–æs¢6öç7BVFvT–ç6WG2æöæÇ’†&÷GFöÓ¢’À¢6†–ÆC¢&÷r€¢6†–ÆG&Vã¢°¢6—¦VD&÷‚€¢v–GFƒ¢S‚À¢6†–ÆC¢FW‡B€¢6Æ74æÖRÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSc’À¢föçE6—¦S¢’ãRÀ¢föçEvV–v‡C¢föçEvV–v‡BçssÀ¢’À¢’À¢’À¢W‡æFVB€¢6†–ÆC¢Æ–÷WD'V–ÆFW"€¢'V–ÆFW#¢†6öçFW‡BÂ6öç7G&–çG2’²v–æF÷w4V&æ6RçvF6‚†6öçFW‡B“²&WGW&â7F6²€¢6†–ÆG&Vã¢°¢6öçF–æW"€¢†V–v‡C¢‚À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2çv†—FS’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ#’À¢’À¢’À¢6öçF–æW"€¢v–GFƒ¢6öç7G&–çG2æÖ…v–GF‚¢f7F÷"À¢†V–v‡C¢‚À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcC”R’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ#’À¢’À¢’À¢ÒÀ¢“²ÒÀ¢’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢‚’À¢6—¦VD&÷‚€¢v–GFƒ¢CbÀ¢6†–ÆC¢FW‡B€¢rG¶fW&vRçFõ7G&–æt4f—†VBƒ—ÒRrÀ¢FW‡DÆ–vã¢FW‡DÆ–vâç&–v‡BÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSs’À¢föçE6—¦S¢’ãRÀ¢föçEvV–v‡C¢föçEvV–v‡BçsƒÀ¢’À¢’À¢’À¢ÒÀ¢’À¢“°¢Ò’À¢ÒÀ¢’À¢“°¢Ð ¢v–FvWB÷&V6VçE&W7VÇG2‚’°¢f–æÂ&V6VçBÒÆ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâæg&öÒ…÷f—6–&ÆU&W7VÇG2¢âç6÷'B‚†Â"’Óà¢÷F–ÖW7F×†%²wF–ÖW7F×uÒ’æ6ö×&UFò…÷F–ÖW7F×†²wF–ÖW7F×uÒ’’“°¢f–æÂ—FV×2Ò&V6VçBçF¶Rƒb’çFôÆ—7B‚“° ¢&WGW&â6öçF–æW"€¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒb’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ‚’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FS’’À¢’À¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢÷6V7F–öä†VFW"€¢u&V6VçB&W7VÇG2rÀ¢tÆFW7B6fVB7GVFVçB&W7VÇG2rÀ¢–6öç2æ†—7F÷'•öVGU÷&÷VæFVBÀ¢’À¢6öç7B6—¦VD&÷‚††V–v‡C¢"’À¢–b†—FV×2æ—4V×G’¢FF–ær€¢FF–æs¢VFvT–ç6WG2ç7–ÖÖWG&–2‡fW'F–6Ã¢#B’À¢6†–ÆC¢6VçFW"€¢6†–ÆC¢FW‡B€¢t&†’¶ö’&W7VÇB6fRæ†’‡VârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’ÂföçE6—¦S¢ãR’À¢’À¢’À¢¢VÇ6P¢ââæ—FV×2æÖ‚‡&W7VÇB’°¢f–æÂ76VBÒ&W7VÇE²w&W7VÇBuÒÓÒu52s°¢&WGW&â6öçF–æW"€¢Ö&v–ã¢6öç7BVFvT–ç6WG2æöæÇ’†&÷GFöÓ¢‚’À¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc“b’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ"’À¢’À¢6†–ÆC¢&÷r€¢6†–ÆG&Vã¢°¢–6öâ€¢76VBò–6öç2æ6†V6µö6—&6ÆU÷&÷VæFVB¢–6öç2æ6æ6VÅ÷&÷VæFVBÀ¢6öÆ÷#¢76V@¢ò6öç7B6öÆ÷"ƒ„dcC”R¢¢6öÆ÷'2ç&VD66VçBÀ¢6—¦S¢‚À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’’À¢W‡æFVB€¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B€¢&W7VÇE²w7GVFVçDæÖRuÓòçFõ7G&–ær‚’óòu7GVFVçBrÀ¢Ö„Æ–æW3¢À¢÷fW&fÆ÷s¢FW‡D÷fW&fÆ÷ræVÆÆ—6—2À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçE6—¦S¢ãRÀ¢föçEvV–v‡C¢föçEvV–v‡BçsƒÀ¢’À¢’À¢FW‡B€¢rG·&W7VÇE²w7GVFVçD6Æ72uÒóòrwÒ(
"G·&W7VÇE²vW†ÔæÖRuÒóòtW†ÒwÒrÀ¢Ö„Æ–æW3¢À¢÷fW&fÆ÷s¢FW‡D÷fW&fÆ÷ræVÆÆ—6—2À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’À¢föçE6—¦S¢’À¢’À¢’À¢ÒÀ¢’À¢’À¢FW‡B€¢rGµöçVÖ&W"‡&W7VÇE²wW&6VçFvRuÒ’çFõ7G&–æt4f—†VBƒ—ÒRrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSs’À¢föçE6—¦S¢À¢föçEvV–v‡C¢föçEvV–v‡Bçs“À¢’À¢’À¢–b‡&W7VÇBæ—4æ÷DV×G’¢–6öä'WGFöâ€¢FööÇF—¢v–æF÷w5V”ÆæwVvRçG&ç6ÆFR‚t÷Vâ&W÷'B6&Br’À¢öå&W76VC¢‚’7–æ2°¢v—Bv–æF÷w4Fö7VÖVçEFV×ÆFW2ç&Wf–Wu&W÷'B†6öçFW‡BÇ&W7VÇB“°¢ÒÀ¢–6öã¢–6öâ€¢–6öç2çf—6–&–Æ—G•÷&÷VæFVBÀ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æ÷&ævT66VçB’À¢6—¦S¢‚À¢’À¢’À¢ÒÀ¢’À¢“°¢Ò’À¢ÒÀ¢’À¢“°¢Ð ¢v–FvWBöW†ÔÆ—7EæVÂ„Æ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâW†×2Â7G&–ær6VÆV7FVD–BÀ¢Æ—7CÄÆ—7CÄÖÅ7G&–ærÂG–æÖ–3ããâw&÷W2’°¢f–æÂ†47F—fTW†×2Òö7F—fTW†×2æ—4æ÷DV×G“°¢f–æÂ6å6†÷t7&VFRÒöÆöF–ærbböW'&÷"ÓÒçVÆÃ°¢f–æÂv†—FRÒv–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR“°¢f–æÂ6VÆV7FVBÒW†×2çv†W&R‚†W†Ò’ÓâW†Õ²vW†Ô–BuÓòçFõ7G&–ær‚’ÓÒ6VÆV7FVD–B’çFôÆ—7B‚“°¢f–æÂ7W'&VçBÒ6VÆV7FVBæ—4V×G’òçVÆÂ¢6VÆV7FVBæf—'7C°¢&WGW&â6öçF–æW"€¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒB’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc#4#S’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒr’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FS3’’À¢’À¢6†–ÆC¢6öÇVÖâ†7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7G&WF6‚Â6†–ÆG&Vã¢°¢&÷r†6†–ÆG&Vã¢°¢–6öâ„–6öç2æÆ–W'5÷&÷VæFVBÂ6—¦S¢#2À¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öç7B6öÆ÷"ƒ„dc“4D4Sr’’’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢‚’À¢W‡æFVB†6†–ÆC¢FW‡B‚tW†ÒÆ—7BrÂ7G–ÆS¢FW‡E7G–ÆR€¢föçE6—¦S¢‚ÂföçEvV–v‡C¢föçEvV–v‡BçsƒÂ6öÆ÷#¢v†—FR’’’À¢–b†6å6†÷t7&VFRbb†47F—fTW†×2’–6öä'WGFöâ€¢FööÇF—¢t7&VFRW†ÒrÂöå&W76VC¢÷6f–æròçVÆÂ¢ö7&VFTW†ÒÀ¢–6öã¢–6öâ„–6öç2æFEö6—&6ÆUö÷WFÆ–æU÷&÷VæFVBÀ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öç7B6öÆ÷"ƒ„dc”TD$S‚’’’’À¢Ò’À¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢FW‡B‚u6VÆV7B6Æ72W†ÒFòÖævRÖ&·2æB&öÖ÷F–öâârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçE6—¦S¢ãRÀ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSc’’’À¢6öç7B6—¦VD&÷‚††V–v‡C¢"’À¢W‡æFVB†6†–ÆC¢W†×2æ—4V×G¢ò6VçFW"†6†–ÆC¢6öÇVÖâ†Ö–ä†—56—¦S¢Ö–ä†—56—¦RæÖ–âÂ6†–ÆG&Vã¢°¢–6öâ„–6öç2æWfVçEöæ÷FU÷&÷VæFVBÂ6—¦S¢C"À¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öç7B6öÆ÷"ƒ„dc”dDDSb’’’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢FW‡B††47F—fTW†×2òtæòW†×2ÖF6‚F†W6Rf–ÇFW'2r¢tæò7F—fRW†×2rÂ7G–ÆS¢FW‡E7G–ÆR€¢6öÆ÷#¢v†—FRÂföçE6—¦S¢RÂföçEvV–v‡C¢föçEvV–v‡Bæ&öÆB’’À¢–b†6å6†÷t7&VFRbb†47F—fTW†×2’ââå°¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢f–ÆÆVD'WGFöâæ–6öâ†öå&W76VC¢÷6f–æròçVÆÂ¢ö7&VFTW†ÒÀ¢–6öã¢6öç7B–6öâ„–6öç2æFE÷&÷VæFVB’À¢Æ&VÃ¢6öç7BFW‡B‚t7&VFRW†Òr’’À¢ÒÀ¢Ò’¢¢Æ—7Ef–Wrç6W&FVB€¢—FVÔ6÷VçC¢W†×2æÆVæwF‚À¢6W&F÷$'V–ÆFW#¢…òÂõò’Óâ6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢—FVÔ'V–ÆFW#¢†6öçFW‡BÂ–æFW‚’°¢f–æÂW†ÒÒW†×5¶–æFW…ÒÂ–BÒW†Õ²vW†Ô–BuÓòçFõ7G&–ær‚’óòrs°¢f–æÂ6÷VçBÒöf÷$W†Ò†–B’æÆVæwFƒ°¢f–æÂ7F—fRÒ–BÓÒ6VÆV7FVD–C°¢f–æÂÆ&VÂÒ6÷VçBÓÒòtæòÖ&·2r ¢÷VæF–ætf÷$W†Ò†W†Ò’ÓÒòtÖ&·2&VG’r¢t–â&öw&W72s°¢&WGW&â–æµvVÆÂ€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ"’À¢öåF¢‚’Óâ6WE7FFR‚‚’Óâ÷6VÆV7FVE&öÖ÷F–öäW†Ô–BÒ–B’À¢6†–ÆC¢6öçF–æW"€¢FF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2††÷&—¦öçFÃ¢"ÂfW'F–6Ã¢"’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†7F—fP¢ò6öç7B6öÆ÷"ƒ„dc$#Ssc‚’¢6öç7B6öÆ÷"ƒ„dc#sC#S‚’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ"’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR†7F—fP¢ò6öç7B6öÆ÷"ƒ„dc„4C”Sb’¢6öÆ÷'2çv†—FS#B’À¢v–GFƒ¢7F—fRòãR¢’À¢’À¢6†–ÆC¢&÷r†6†–ÆG&Vã¢°¢–6öâ„–6öç2æFW67&—F–öåö÷WFÆ–æVBÂ6—¦S¢#À¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB€¢7F—fRò6öç7B6öÆ÷"ƒ„dc”dStT"’¢6öÆ÷'2çv†—FSs’’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’’À¢W‡æFVB†6†–ÆC¢6öÇVÖâ†7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B†W†Õ²vW†ÔæÖRuÓòçFõ7G&–ær‚’óòtW†ÒrÀ¢Ö„Æ–æW3¢Â÷fW&fÆ÷s¢FW‡D÷fW&fÆ÷ræVÆÆ—6—2À¢7G–ÆS¢FW‡E7G–ÆR†föçE6—¦S¢"ã2ÂföçEvV–v‡C¢föçEvV–v‡BçssÀ¢6öÆ÷#¢v†—FR’’À¢6öç7B6—¦VD&÷‚††V–v‡C¢B’À¢FW‡B‚†W†Õ²w7GVFVçD6Æ72uÓòçFõ7G&–ær‚’óòt6Æ72r’°¢†W†Õ²v—4f–æÂuÒÓÒG'VRòr(
"f–æÂW†Òr¢rr’À¢7G–ÆS¢FW‡E7G–ÆR†föçE6—¦S¢ãRÀ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSc’’’À¢Ò’’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢B’À¢6öçF–æW"€¢FF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2††÷&—¦öçFÃ¢‚ÂfW'F–6Ã¢R’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc34DB’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ’’À¢6†–ÆC¢FW‡B†Æ&VÂÂ7G–ÆS¢FW‡E7G–ÆR†föçE6—¦S¢’ãRÀ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öç7B6öÆ÷"ƒ„dd4DTSb’’’’À¢’À¢Ò’À¢’À¢“°¢ÒÀ¢’’À¢–b†7W'&VçBÒçVÆÂ’ââå°¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢÷WFÆ–æVD'WGFöâæ–6öâ€¢öå&W76VC¢÷6f–æròçVÆÂ¢‚’°¢f–æÂw&÷WÒw&÷W2çv†W&R‚†r’Óà¢ræç’‚†R’ÓâU²vW†Ô–BuÒÓÒ7W'&VçE²vW†Ô–BuÒ’’çFôÆ—7B‚“°¢ö÷VäW†Ôw&÷W†w&÷Wæ—4æ÷DV×G’òw&÷Wæf—'7B¢¶7W'&VçEÒ“°¢ÒÀ¢–6öã¢6öç7B–6öâ„–6öç2ç6WGF–æw5ö÷WFÆ–æVBÂ6—¦S¢r’À¢Æ&VÃ¢6öç7BFW‡B‚tÖævRW†Ò6Æ76W2r’À¢’À¢ÒÀ¢Ò’À¢“°¢Ð ¢gWGW&SÇfö–Câ÷6†÷t–ç6–v‡G2‚’7–æ2°¢v—B6†÷tF–ÆösÇfö–Câ†6öçFW‡C¢6öçFW‡BÂ'V–ÆFW#¢†7G‚’Óà¢ÆW'DF–Æör€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcC3CC’’’À¢F—FÆS¢6öç7BFW‡B‚tW†ÒW&f÷&Öæ6Rb&V6VçB&W7VÇG2r’À¢6öçFVçC¢6—¦VD&÷‚‡v–GFƒ¢ƒSÂ6†–ÆC¢6–ævÆT6†–ÆE67&öÆÅf–Wr€¢6†–ÆC¢6öÇVÖâ†6†–ÆG&Vã¢°¢÷W&f÷&Öæ6T÷fW'f–Wr‚’À¢6öç7B6—¦VD&÷‚††V–v‡C¢"’À¢÷&V6VçE&W7VÇG2‚’À¢Ò’À¢’’À¢7F–öç3¢µFW‡D'WGFöâ†öå&W76VC¢‚’Óâæf–vF÷"ç÷†7G‚’À¢6†–ÆC¢6öç7BFW‡B‚t6Æ÷6Rr’•ÒÀ¢’“°¢Ð ¢÷fW'&–FP¢v–FvWB'V–ÆB„'V–ÆD6öçFW‡B6öçFW‡B’²v–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢–b‚÷6ÖU66†ööÂ’&WGW&â6öç7B66fföÆB€¢&öG“¢6VçFW"†6†–ÆC¢FW‡B‚u66†ööÂ6†ævVBâ&V÷VâW†Ò6VçFW"âr’’“°¢f–æÂw&÷W2ÒöW†Ôw&÷W2‚“°¢f–æÂW†×2Ò÷f—6–&ÆTW†×3°¢f–æÂ&W7VÇG2Ò÷f—6–&ÆU&W7VÇG3°¢f–æÂ6W76–öç2ÒöW†×2æÖ‚†R’ÓâU²v6FVÖ–56W76–öâuÓòçFõ7G&–ær‚’óòrr¢çv†W&R‚‡2’Óâ2æ—4æ÷DV×G’’çFõ6WB‚’çFôÆ—7B‚’âç6÷'B‚†Æ"’Óâ"æ6ö×&UFò†’“°¢f–æÂ6Æ76W2ÒW†×2æÖ‚†R’ÓâU²w7GVFVçD6Æ72uÓòçFõ7G&–ær‚’óòrr¢çv†W&R‚‡2’Óâ2æ—4æ÷DV×G’’çFõ6WB‚’çFôÆ—7B‚¢âç6÷'B‚†Æ"’Óâö6Æ74çVÖ&W"†’æ6ö×&UFò…ö6Æ74çVÖ&W"†"’’“°¢f–æÂ6æF–FFW2ÒW†×2çv†W&R‚†R’Óà¢ö6Æ74f–ÇFW"æ—4V×G’ÇÂU²w7GVFVçD6Æ72uÓòçFõ7G&–ær‚’ÓÒö6Æ74f–ÇFW"’çFôÆ—7B‚“°¢f–æÂ6VÆV7FVD—FV×2Ò6æF–FFW2çv†W&R‚†R’ÓâU²vW†Ô–BuÓòçFõ7G&–ær‚’ÓÒ÷6VÆV7FVE&öÖ÷F–öäW†Ô–B’çFôÆ—7B‚“°¢f–æÂ6VÆV7FVDW†ÒÒ6VÆV7FVD—FV×2æ—4æ÷DV×G’ò6VÆV7FVD—FV×2æf—'7B ¢6æF–FFW2çv†W&R‚†R’ÓâU²v—4f–æÂuÒÓÒG'VR’æ—4æ÷DV×G¢ò6æF–FFW2æf—'7Ev†W&R‚†R’ÓâU²v—4f–æÂuÒÓÒG'VR¢¢6æF–FFW2æ—4V×G’òçVÆÂ¢6æF–FFW2æf—'7C°¢f–æÂ6VÆV7FVD–BÒ6VÆV7FVDW†Óõ²vW†Ô–BuÓòçFõ7G&–ær‚’óòrs°¢f–æÂf–æÇ2ÒW†×2çv†W&R‚†R’ÓâU²v—4f–æÂuÒÓÒG'VR’çFôÆ—7B‚“°¢f–æÂf–æÄ–G2Òf–æÇ2æÖ‚†R’ÓâU²vW†Ô–BuÓòçFõ7G&–ær‚’’çFõ6WB‚“°¢f–æÂf–æÅ&W7VÇG2Ò&W7VÇG2çv†W&R‚‡"’Óâf–æÄ–G2æ6öçF–ç2‡%²vW†Ô–BuÓòçFõ7G&–ær‚’’b`¢²u52rÂtd”ÂwÒæ6öçF–ç2‡%²w&W7VÇBuÒ’’æÆVæwFƒ°¢f–æÂVæF–ærÒW†×2æföÆCÆ–çCâƒÂ‡7VÒÆR’Óâ7VÒ²÷VæF–ætf÷$W†Ò†R’“°¢f–æÂæVÅ&W7VÇG2Ò&W7VÇG2çv†W&R‚‡"’Óâ%²vW†Ô–BuÓòçFõ7G&–ær‚’ÓÒ6VÆV7FVD–B’çFôÆ—7B‚“°¢&WGW&â66fföÆB€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc33CC’’’À¢&#¢&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc#4#S’’À¢F—FÆS¢6öç7BFW‡B‚tW†Ò6VçFW"rÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÆföçEvV–v‡C¤föçEvV–v‡Bçsƒ’’À¢VÆWfF–öã¢À¢7F–öç3¢°¢G&÷F÷vä'WGFöãÅ7G&–æsâ€¢fÇVS¢6W76–öç2æ6öçF–ç2…÷6W76–öäf–ÇFW"’ò÷6W76–öäf–ÇFW"¢rrÀ¢VæFW&Æ–æS¢6öç7B6—¦VD&÷‚ç6‡&–æ²‚’À¢—FV×3¢°¢6öç7BG&÷F÷väÖVçT—FVÒ‡fÇVS¢rrÆ6†–ÆC¥FW‡B‚tÆÂ6W76–öç2r’’À¢f÷"†f–æÂ6W76–öâ–â6W76–öç2¢G&÷F÷väÖVçT—FVÒ‡fÇVS§6W76–öâÆ6†–ÆC¥FW‡B‡6W76–öâ’’À¢ÒÀ¢öä6†ævVC¢‡fÇVR“Óç6WE7FFR‚‚’°¢÷6W76–öäf–ÇFW#×fÇVSóòrs²ö6Æ74f–ÇFW#Òrs²÷6VÆV7FVE&öÖ÷F–öäW†Ô–CÒrs°¢Ò’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ£’À¢FW‡D'WGFöâæ–6öâ€¢öå&W76VC¢÷6†÷t–ç6–v‡G2À¢–6öã¢6öç7B–6öâ„–6öç2æ–ç6–v‡G5÷&÷VæFVBÇ6—¦S£r’À¢Æ&VÃ¢6öç7BFW‡B‚t–ç6–v‡G2r’À¢’À¢FW‡D'WGFöâæ–6öâ€¢öå&W76VC¢‚“Óäæf–vF÷"æöb†6öçFW‡B’çW6‚„ÖFW&–ÅvU&÷WFSÇfö–Câ€¢'V–ÆFW#¢…ò“Óæ6öç7Bv–æF÷w4W†Ô†—7F÷'•67&VVâ‚’’’À¢–6öã¦6öç7B–6öâ„–6öç2æ†—7F÷'•÷&÷VæFVBÇ6—¦S£r’À¢Æ&VÃ¦6öç7BFW‡B‚t†—7F÷'’r’À¢’À¢–6öä'WGFöâ‡FööÇF—¢u&Vg&W6‚rÆöå&W76VC¥öÆöF–æsöçVÆÃ¥öÆöBÀ¢–6öã¦6öç7B–6öâ„–6öç2ç&Vg&W6…÷&÷VæFVB’’À¢ÒÀ¢’À¢&öG“¢öÆöF–ærò6VçFW"†6†–ÆC¢6—&7VÆ%&öw&W74–æF–6F÷"€¢6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öç7B6öÆ÷"ƒ„dc„4D$Sr’’’¢¢Æ–÷WD'V–ÆFW"†'V–ÆFW#¢†6öçFW‡BÆ÷WFW"’°¢f–æÂæ'&÷sÖ÷WFW"æÖ…v–GFƒÃ“3°¢&WGW&âFF–ær‡FF–æs¦6öç7BVFvT–ç6WG2æg&öÔÅE$"ƒbÃ"ÃbÃ"’À¢6†–ÆC¤6öÇVÖâ†7&÷74†—4Æ–væÖVçC¤7&÷74†—4Æ–væÖVçBç7G&WF6‚Æ6†–ÆG&Vã¥°¢–b…öW'&÷"ÒçVÆÂ’FF–ær€¢FF–æs¦6öç7BVFvT–ç6WG2æöæÇ’†&÷GFöÓ£‚’À¢6†–ÆC¥FW‡B…öW'&÷"Ç7G–ÆS¦6öç7BFW‡E7G–ÆR†6öÆ÷#¤6öÆ÷'2æ÷&ævT66VçB’’’À¢–b†6Æ76W2æ—4æ÷DV×G’•&÷r†Ö–ä†—4Æ–væÖVçC¤Ö–ä†—4Æ–væÖVçBæVæBÆ6†–ÆG&Vã¥°¢–b†6Æ76W2æ—4æ÷DV×G’’ââå°¢6öç7B6—¦VD&÷‚‡v–GFƒ£‚’À¢G&÷F÷vä'WGFöãÅ7G&–æsâ€¢fÇVS¦6Æ76W2æ6öçF–ç2…ö6Æ74f–ÇFW"“õö6Æ74f–ÇFW#¢rrÀ¢VæFW&Æ–æS¦6öç7B6—¦VD&÷‚ç6‡&–æ²‚’À¢—FV×3¥°¢6öç7BG&÷F÷väÖVçT—FVÒ‡fÇVS¢rrÆ6†–ÆC¥FW‡B‚tÆÂ6Æ76W2r’’À¢f÷"†f–æÂ6Æ74æÖR–â6Æ76W2¢G&÷F÷väÖVçT—FVÒ‡fÇVS¦6Æ74æÖRÆ6†–ÆC¥FW‡B†6Æ74æÖR’’À¢ÒÀ¢öä6†ævVC¢‡b“Óç6WE7FFR‚‚—°¢ö6Æ74f–ÇFW#×cóòrs²÷6VÆV7FVE&öÖ÷F–öäW†Ô–CÒrs°¢Ò’À¢’À¢ÒÀ¢Ò’À¢6öç7B6—¦VD&÷‚††V–v‡C£"’À¢Æ–÷WD'V–ÆFW"†'V–ÆFW#¢†6öçFW‡BÇv–GF‚’°¢f–æÂ6&Ev–GFƒÒ‡v–GF‚æÖ…v–GF‚Ó3’óC°¢–b†6&Ev–GFƒÃsR—&WGW&âw&‡76–æs£’Ç'Vå76–æs£’Æ6†–ÆG&Vã¥°¢öÖWG&–46&B‡F—FÆS¢uF÷FÂW†×2rÇfÇVS¦w&÷W2æÆVæwF‚çFõ7G&–ær‚’À¢7V'F—FÆS¢tW†Òw&÷W2rÆ–6öã¤–6öç2æ6ÆVæF%öÖöçF…÷&÷VæFVBÀ¢6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öç7B6öÆ÷"ƒ„dc„dCtS‚’’’À¢öÖWG&–46&B‡F—FÆS¢uVæF–ærÖ&·2rÇfÇVS§VæF–ærçFõ7G&–ær‚’À¢7V'F—FÆS¢u&W7VÇG2&VÖ–æ–ærrÆ–6öã¤–6öç2çVæF–æuö7F–öç5÷&÷VæFVBÀ¢6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öç7B6öÆ÷"ƒ„dd$D”SB’’’À¢öÖWG&–46&B‡F—FÆS¢tf–æÂW†×2rÇfÇVS¦f–æÇ2æÆVæwF‚çFõ7G&–ær‚’À¢7V'F—FÆS¢t6Æ726öæf–wW&F–öç2rÆ–6öã¤–6öç2æVÖö¦•öWfVçG5ö÷WFÆ–æVBÀ¢6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öç7B6öÆ÷"ƒ„ddcCƒ’’’’À¢öÖWG&–46&B‡F—FÆS¢tf–æÂ&W7VÇG2rÇfÇVS¦f–æÅ&W7VÇG2çFõ7G&–ær‚’À¢7V'F—FÆS¢u6fVBf÷"&Wf–WrrÆ–6öã¤–6öç2çfW&–f–VEö÷WFÆ–æVBÀ¢6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öç7B6öÆ÷"ƒ„dcƒTD$$"’’’À¢Ò“°¢&WGW&â&÷r†6†–ÆG&Vã¥°¢W‡æFVB†6†–ÆC¥öÖWG&–46&B‡F—FÆS¢uF÷FÂW†×2rÇfÇVS¦w&÷W2æÆVæwF‚çFõ7G&–ær‚’À¢7V'F—FÆS¢tW†Òw&÷W2rÆ–6öã¤–6öç2æ6ÆVæF%öÖöçF…÷&÷VæFVBÀ¢6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öç7B6öÆ÷"ƒ„dc„dCtS‚’’’’À¢6öç7B6—¦VD&÷‚‡v–GFƒ£’À¢W‡æFVB†6†–ÆC¥öÖWG&–46&B‡F—FÆS¢uVæF–ærÖ&·2rÇfÇVS§VæF–ærçFõ7G&–ær‚’À¢7V'F—FÆS¢u&W7VÇG2&VÖ–æ–ærrÆ–6öã¤–6öç2çVæF–æuö7F–öç5÷&÷VæFVBÀ¢6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öç7B6öÆ÷"ƒ„dd$D”SB’’’’À¢6öç7B6—¦VD&÷‚‡v–GFƒ£’À¢W‡æFVB†6†–ÆC¥öÖWG&–46&B‡F—FÆS¢tf–æÂW†×2rÇfÇVS¦f–æÇ2æÆVæwF‚çFõ7G&–ær‚’À¢7V'F—FÆS¢t6Æ726öæf–wW&F–öç2rÆ–6öã¤–6öç2æVÖö¦•öWfVçG5ö÷WFÆ–æVBÀ¢6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öç7B6öÆ÷"ƒ„ddcCƒ’’’’’À¢6öç7B6—¦VD&÷‚‡v–GFƒ£’À¢W‡æFVB†6†–ÆC¥öÖWG&–46&B‡F—FÆS¢tf–æÂ&W7VÇG2rÇfÇVS¦f–æÅ&W7VÇG2çFõ7G&–ær‚’À¢7V'F—FÆS¢u6fVBf÷"&Wf–WrrÆ–6öã¤–6öç2çfW&–f–VEö÷WFÆ–æVBÀ¢6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öç7B6öÆ÷"ƒ„dcƒTD$$"’’’’À¢Ò“°¢Ò’À¢6öç7B6—¦VD&÷‚††V–v‡C£B’À¢W‡æFVB†6†–ÆC¦æ'&÷p¢ò6–ævÆT6†–ÆE67&öÆÅf–Wr†6†–ÆC¤6öÇVÖâ†6†–ÆG&Vã¥°¢6—¦VD&÷‚††V–v‡C£3Æ6†–ÆC¥öW†ÔÆ—7EæVÂ†6æF–FFW2Ç6VÆV7FVD–BÆw&÷W2’’À¢6öç7B6—¦VD&÷‚††V–v‡C£’À¢6—¦VD&÷‚††V–v‡C£ScÆ6†–ÆC¥v–æF÷w4W†Õ&öÖ÷F–öä6VçFW"€¢¶W“¥fÇVT¶W’‡6VÆV7FVD–B’ÆW†Ó§6VÆV7FVDW†ÒÇ&W7VÇG3§æVÅ&W7VÇG2À¢öä÷VäÖ&·3¢‚’²–b‡6VÆV7FVDW†ÒÒçVÆÂ’ö÷VäÖ&·2‡6VÆV7FVDW†Ò“²ÒÀ¢öå&Vg&W6ƒ¥öÆöB’’À¢Ò’¢¢&÷r†7&÷74†—4Æ–væÖVçC¤7&÷74†—4Æ–væÖVçBç7G&WF6‚Æ6†–ÆG&Vã¥°¢6—¦VD&÷‚‡v–GFƒ¢†÷WFW"æÖ…v–GF‚¢ã#r’æ6Æ×ƒ#sRãÃ3CRã’çFôF÷V&ÆR‚’À¢6†–ÆC¥öW†ÔÆ—7EæVÂ†6æF–FFW2Ç6VÆV7FVD–BÆw&÷W2’’À¢6öç7B6—¦VD&÷‚‡v–GFƒ£"’À¢W‡æFVB†6†–ÆC¥v–æF÷w4W†Õ&öÖ÷F–öä6VçFW"€¢¶W“¥fÇVT¶W’‡6VÆV7FVD–B’ÆW†Ó§6VÆV7FVDW†ÒÇ&W7VÇG3§æVÅ&W7VÇG2À¢öä÷VäÖ&·3¢‚’²–b‡6VÆV7FVDW†ÒÒçVÆÂ’ö÷VäÖ&·2‡6VÆV7FVDW†Ò“²ÒÀ¢öå&Vg&W6ƒ¥öÆöB’’À¢Ò’’À¢Ò’“°¢Ò’À¢“°¢Ð§Ð ¦6Æ72W†ÔÖ&·4VçG'•67&VVâW‡FVæG27FFVgVÅv–FvWB°¢f–æÂÖÅ7G&–ærÂG–æÖ–3âW†Ó° ¢6öç7BW†ÔÖ&·4VçG'•67&VVâ‡°¢7WW"æ¶W’À¢&WV—&VBF†—2æW†ÒÀ¢Ò“° ¢÷fW'&–FP¢7FFSÄW†ÔÖ&·4VçG'•67&VVãâ7&VFU7FFR‚’Óà¢ôW†ÔÖ&·4VçG'•67&VVå7FFR‚“°§Ð ¦6Æ72ôW†ÔÖ&·4VçG'•67&VVå7FFP¢W‡FVæG27FFSÄW†ÔÖ&·4VçG'•67&VVãâ°¢f–æÂ7G&–ærö÷&–v–å&öf–ÆRÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–C°¢f–æÂ7G&–ærö÷&–v–å66†ööÂÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6P¢æ7F—fU&öf–ÆT–FVçF—G•²w66†ööÅ7–æ4–BuÓòçFõ7G&–ær‚’óòrs° ¢&ööÂvWB÷6ÖU66†ööÂÓà¢f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÓÒö÷&–v–å&öf–ÆRb`¢„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–FVçF—G•²w66†ööÅ7–æ4–BuÐ¢òçFõ7G&–ær‚’óòrr’ÓÒö÷&–v–å66†ööÃ° ¢&ööÂöÆöF–ærÒG'VS°¢7G&–æsòöW'&÷#°¢Æ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâ÷&W7VÇG2ÒµÓ° ¢7G&–ærvWBöW†Ô–BÓà¢v–FvWBæW†Õ²vW†Ô–BuÓòçFõ7G&–ær‚’óòrs°¢7G&–ærvWBöW†ÔæÖRÓà¢v–FvWBæW†Õ²vW†ÔæÖRuÓòçFõ7G&–ær‚’óòtW†Òs°¢7G&–ærvWB÷7GVFVçD6Æ72Óà¢v–FvWBæW†Õ²w7GVFVçD6Æ72uÓòçFõ7G&–ær‚’óòrs° ¢F÷V&ÆRvWBögVÆÄÖ&·2Óà¢‡v–FvWBæW†Õ²vgVÆÄÖ&·2uÒ2çVÓò“òçFôF÷V&ÆR‚’óð¢F÷V&ÆRçG'•'6R‡v–FvWBæW†Õ²vgVÆÄÖ&·2uÓòçFõ7G&–ær‚’óòrr’óð¢° ¢F÷V&ÆRvWB÷74Ö&·2Óà¢‡v–FvWBæW†Õ²w74Ö&·2uÒ2çVÓò“òçFôF÷V&ÆR‚’óð¢F÷V&ÆRçG'•'6R‡v–FvWBæW†Õ²w74Ö&·2uÓòçFõ7G&–ær‚’óòrr’óð¢° ¢Æ—7CÅ7G&–æsâvWB÷7V&¦V7G2°¢f–æÂ&rÒv–FvWBæW†Õ²w7V&¦V7G2uÓ°¢&WGW&â&r—2Æ—7@¢ò&p¢æÖ‚†R’ÓâRçFõ7G&–ær‚’çG&–Ò‚’¢çv†W&R‚†R’ÓâRæ—4æ÷DV×G’¢çFôÆ—7B‚¢¢Å7G&–æsåµÓ°¢Ð ¢÷fW'&–FP¢fö–B–æ—E7FFR‚’°¢7WW"æ–æ—E7FFR‚“°¢öÆöB‚“°¢Ð ¢gWGW&SÅ7G&–æsâ÷67&—EW&Â‚’7–æ2°¢&WGW&â÷v–æF÷w4vöövÆU67&—EW&Â‚“°¢Ð ¢gWGW&SÄÖÅ7G&–ærÂG–æÖ–3ãâ÷÷7B„ÖÅ7G&–ærÂG–æÖ–3â&öG’’7–æ2°¢f–æÂ&W7VÇBÒv—Bv–æF÷w4W†Õ6W'f–6Rç&WVW7B†&öG’“°¢–b‡&W7VÇE²w7V66W72uÒÒG'VR’F‡&÷r7FFTW'&÷"‡&W7VÇE²vÖW76vRuÓòçFõ7G&–ær‚’óòtW†Ò÷W&F–öâf–ÆVBr“°¢&WGW&â&W7VÇC°¢Ð ¢gWGW&SÇfö–CâöÆöB‚’7–æ2°¢6WE7FFR‚‚’°¢öÆöF–ærÒG'VS°¢öW'&÷"ÒçVÆÃ°¢Ò“°¢G'’°¢f–æÂ&W7VÇBÒv—B÷÷7B‡²v7F–öâs¢vÆ—7EöW†Õö6VçFW"wÒ“°¢f–æÂ&rÒ&W7VÇE²w&W7VÇG2uÓ°¢f–æÂÆÂÒ&r—2Æ—7@¢ò&p¢çv†W&UG—SÄÖâ‚¢æÖ‚†R’ÓâÖÅ7G&–ærÂG–æÖ–3âæg&öÒ†R’¢çFôÆ—7B‚¢¢ÄÖÅ7G&–ærÂG–æÖ–3ãåµÓ°¢–b‚Ö÷VçFVB’&WGW&ã°¢6WE7FFR‚‚’°¢÷&W7VÇG2ÒÆÀ¢çv†W&R‚†R’ÓâU²vW†Ô–BuÓòçFõ7G&–ær‚’ÓÒöW†Ô–B¢çFôÆ—7B‚“°¢öÆöF–ærÒfÇ6S°¢Ò“°¢Ò6F6‚†R’°¢–b‚Ö÷VçFVB’&WGW&ã°¢6WE7FFR‚‚’°¢öÆöF–ærÒfÇ6S°¢öW'&÷"ÒRçFõ7G&–ær‚“°¢Ò“°¢Ð¢Ð ¢ÖÅ7G&–ærÂG–æÖ–3ãò÷&W7VÇDf÷"…7G&–ær7GVFVçD–B’°¢f÷"†f–æÂ&W7VÇB–â÷&W7VÇG2’°¢–b‡&W7VÇE²w7GVFVçD–BuÓòçFõ7G&–ær‚’ÓÒ7GVFVçD–B’&WGW&â&W7VÇC°¢Ð¢&WGW&âçVÆÃ°¢Ð ¢gWGW&SÇfö–CâöVçFW$Ö&·2€¢VW'”Fö7VÖVçE6æ6†÷CÄÖÅ7G&–ærÂG–æÖ–3ãâFö2’7–æ2°¢f–æÂ7GVFVçBÒv—B66†ööÅW'6öä–FVçF—G’æVç7W&R‚w7GVFVçG5öF—&V7F÷'’rÆFö2æ–B“°¢f–æÂW†—7F–ærÒ÷&W7VÇDf÷"†Fö2æ–B“°¢f–æÂW†—7F–ætÖ&·2ÒW†—7F–æsõ²vÖ&·2uÒ—2Ö ¢òÖÅ7G&–ærÂG–æÖ–3âæg&öÒ†W†—7F–ær²vÖ&·2uÒ2Ö¢¢Å7G&–ærÂG–æÖ–3ç·Ó° ¢f–æÂ6öçG&öÆÆW'2ÒÅ7G&–ærÂFW‡DVF—F–æt6öçG&öÆÆW#ç°¢f÷"†f–æÂ7V&¦V7B–â÷7V&¦V7G2¢7V&¦V7C¢FW‡DVF—F–æt6öçG&öÆÆW"€¢FW‡C¢v–æF÷w4W†ÕöÆ–7’æÖ&´VçG'•FW‡B†W†—7F–ætÖ&·5·7V&¦V7EÒ’À¢’À¢Ó° ¢7G&–æsòF–ÆötW'&÷#°¢&ööÂ6f–ærÒfÇ6S° ¢f"6fVDöffÆ–æRÒfÇ6S°¢f–æÂ6fVBÒv—B6†÷tF–ÆösÆ&ööÃâ€¢6öçFW‡C¢6öçFW‡BÀ¢&'&–W$F—6Ö—76–&ÆS¢fÇ6RÀ¢'V–ÆFW#¢†7G‚’²v–æF÷w4V&æ6RçvF6‚†7G‚“²&WGW&â7FFVgVÄ'V–ÆFW"€¢'V–ÆFW#¢†6öçFW‡BÂ6WDF–Æöu7FFR’²v–æF÷w4V&æ6RçvF6‚†6öçFW‡B“²&WGW&âÆW'DF–Æör€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢F—FÆS¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B‡7GVFVçE²væÖRuÓòçFõ7G&–ær‚’óòu7GVFVçBrÂG&ç6ÆFS¢fÇ6RÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçE6—¦S¢rÀ¢föçEvV–v‡C¢föçEvV–v‡Bçs“À¢’À¢’À¢FW‡B€¢rE÷7GVFVçD6Æ72(
"&öÆÂG·7GVFVçE²w&öÆÄæòuÒóòrwÒ(
"EöW†ÔæÖRrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’ÂföçE6—¦S¢’À¢’À¢ÒÀ¢’À¢6öçFVçC¢6—¦VD&÷‚€¢v–GFƒ¢SCÀ¢6†–ÆC¢6–ævÆT6†–ÆE67&öÆÅf–Wr€¢6†–ÆC¢6öÇVÖâ€¢Ö–ä†—56—¦S¢Ö–ä†—56—¦RæÖ–âÀ¢6†–ÆG&Vã¢°¢ââå÷7V&¦V7G2æÖ€¢‡7V&¦V7B’ÓâFF–ær€¢FF–æs¢6öç7BVFvT–ç6WG2æöæÇ’†&÷GFöÓ¢’À¢6†–ÆC¢FW‡Df–VÆB€¢6öçG&öÆÆW#¢6öçG&öÆÆW'5·7V&¦V7EÒÀ¢¶W–&ö&EG—S¢FW‡D–çWEG—RæçVÖ&W"À¢–çWDf÷&ÖGFW'3¢µFW‡D–çWDf÷&ÖGFW"çv—F„gVæ7F–öâ‚†öÆEfÇVRÂæWufÇVR’Óà¢v–æF÷w4W†ÕöÆ–7’çfÆ–DÖ&´VçG'’†æWufÇVRçFW‡BÂögVÆÄÖ&·2ÂÆÆ÷tV×G“¢G'VR¢òæWufÇVR¢öÆEfÇVR•ÒÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢FV6÷&F–öã¢–çWDFV6÷&F–öâ€¢Æ&VÅFW‡C ¢rG7V&¦V7BƒÒGµögVÆÄÖ&·2çFõ7G&–æt4f—†VBƒ—Ò’rÀ¢Æ&VÅ7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’’À¢7Vff—…FW‡C¢ròGµögVÆÄÖ&·2çFõ7G&–æt4f—†VBƒ—ÒrÀ¢7Vff—…7G–ÆS ¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’’À¢f–ÆÆVC¢G'VRÀ¢f–ÆÄ6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc“b’’À¢&÷&FW#¢÷WFÆ–æT–çWD&÷&FW"€¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ’À¢&÷&FW%6–FS¢&÷&FW%6–FRææöæRÀ¢’À¢’À¢’À¢’À¢’À¢6öçF–æW"€¢v–GFƒ¢F÷V&ÆRæ–æf–æ—G’À¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2æ÷&ævT66VçBçv—F„÷6—G’‚ãr’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ’À¢’À¢6†–ÆC¢FW‡B€¢u72'VÆS¢†"7V&¦V7BÖRÖ–æ–×VÒGµ÷74Ö&·2çFõ7G&–æt4f—†VBƒ—ÒÖ&·2â6fR"Ö&·2†’7–æ2†öævRâ&W÷'B6&BDb6—&bF÷væÆöBDb"&æVvârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’À¢föçE6—¦S¢À¢†V–v‡C¢ãB’À¢’À¢’À¢–b†F–ÆötW'&÷"ÒçVÆÂ’ââå°¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢Æ–vâ€¢Æ–væÖVçC¢Æ–væÖVçBæ6VçFW$ÆVgBÀ¢6†–ÆC¢FW‡B€¢F–ÆötW'&÷"À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2ç&VD66VçB’ÂföçE6—¦S¢’À¢’À¢’À¢ÒÀ¢ÒÀ¢’À¢’À¢’À¢7F–öç3¢°¢FW‡D'WGFöâ€¢öå&W76VC¢6f–æròçVÆÂ¢‚’Óâæf–vF÷"ç÷†7G‚ÂfÇ6R’À¢6†–ÆC¢6öç7BFW‡B‚t6æ6VÂr’À¢’À¢VÆWfFVD'WGFöâæ–6öâ€¢7G–ÆS¢VÆWfFVD'WGFöâç7G–ÆTg&öÒ€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Rç&–Ö'’’À¢öå&W76VC¢6f–æp¢òçVÆÀ¢¢‚’7–æ2°¢f–æÂÖ&·2ÒÅ7G&–ærÂF÷V&ÆSç·Ó°¢f÷"†f–æÂ7V&¦V7B–â÷7V&¦V7G2’°¢f–æÂ&rÒ6öçG&öÆÆW'5·7V&¦V7EÒçFW‡C°¢–b‚v–æF÷w4W†ÕöÆ–7’çfÆ–DÖ&´VçG'’‡&rÂögVÆÄÖ&·2’’°¢6WDF–Æöu7FFR‚‚’ÓâF–ÆötW'&÷"Ð¢rG7V&¦V7BÖ&·2–çfÆ–B†–ââr“°¢&WGW&ã°¢Ð¢Ö&·5·7V&¦V7EÒÒ–çBç'6R‡&r’çFôF÷V&ÆR‚“°¢Ð ¢6WDF–Æöu7FFR‚‚’°¢6f–ærÒG'VS°¢F–ÆötW'&÷"ÒçVÆÃ°¢Ò“° ¢G'’°¢Fö2ç&VfW&Væ6Rç&WV—&T÷&–v–å&öf–ÆR‚“°¢f–æÂfÆ–FFVBÒv–æF÷w4W†ÕöÆ–7’çfÆ–FFTÖ&·2€¢Ö&·2À¢7V&¦V7G3¢÷7V&¦V7G2À¢gVÆÄÖ&·3¢ögVÆÄÖ&·2À¢74Ö&·3¢÷74Ö&·2À¢“°¢f–æÂ&W7VÇE7FGW2Ð¢v–æF÷w4W†ÕöÆ–7’æFV6—6–öâ‡fÆ–FFVBÂ÷74Ö&·2“°¢f–æÂ—4f–æÃÖv—B66†ööÅ&öÖ÷F–öå6W'f–6Ræ—4f–æÂ‡v–FvWBæW†Ò“°¢f–æÂF÷FÃÖÖ&·2çfÇVW2æföÆCÆF÷V&ÆSâƒÂ†Æ"“Óæ¶"“°¢f–æÂÖ†–×VÒÒ÷7V&¦V7G2æÆVæwF‚¢ögVÆÄÖ&·3°¢f–æÂ&W7VÇDFF×°¢vW†Ô–Bs¥öW†Ô–BÂvW†ÔæÖRs¥öW†ÔæÖRÀ¢w7GVFVçD–Bs¦Fö2æ–BÀ¢wW'6öä–Bs§7GVFVçE²vÖö&–ÆU7F&ÆT–BuÒóòFö2æ–BÀ¢w7GVFVçDæÖRs§7GVFVçE²væÖRuÒóòrrÀ¢w7GVFVçD6Æ72s¥÷7GVFVçD6Æ72À¢v6FVÖ–56W76–öâs§v–FvWBæW†Õ²v6FVÖ–56W76–öâuÒÀ¢w&öÆÄæòs§7GVFVçE²w&öÆÄæòuÒóòrrÀ¢vÖ&·2s§fÆ–FFVBÂvgVÆÄÖ&·2s¥ögVÆÄÖ&·2À¢w74Ö&·2s¥÷74Ö&·2ÂwF÷FÄÖ&·2s§F÷FÂÀ¢vÖ†–×VÒs¦Ö†–×VÒÀ¢wW&6VçFvRs¦Ö†–×VÓÃÓò¢F÷FÂöÖ†–×VÒ£À¢w&W7VÇBs§&W7VÇE7FGW2Âv—4f–æÂs¦—4f–æÂÀ¢wF–ÖW7F×s¤FFUF–ÖRææ÷r‚’æÖ–ÆÆ—6V6öæG56–æ6TWö6€¢Ó°¢òò&V6÷&BÖöæÇ’6fS¢Db—2âW‡Æ–6—BF÷væÆöB7F–öâà¢Fö2ç&VfW&Væ6Rç&WV—&T÷&–v–å&öf–ÆR‚“°¢f–æÂ6fVE&W7VÇBÒv—B÷÷7B‡°¢v7F–öâs¢w6fUöW†Õ÷&W7VÇBrÀ¢ââç&W7VÇDFFÀ¢vW†Ô–Bs¢öW†Ô–BÀ¢w7GVFVçD–Bs¢Fö2æ–BÀ¢w7GVFVçDæÖRs ¢7GVFVçE²væÖRuÓòçFõ7G&–ær‚’óòrrÀ¢w7GVFVçD6Æ72s¢÷7GVFVçD6Æ72À¢w&öÆÄæòs¢7GVFVçE²w&öÆÄæòuÓòçFõ7G&–ær‚’óòrrÀ¢vÖ&·2s¢Ö&·2À¢wWFFVD'’s ¢f—&V&6TWF‚æ–ç7Fæ6Ræ7W'&VçEW6W#òæVÖ–Âóð¢tFÖ–ârÀ¢Ò“°¢Fö2ç&VfW&Væ6Rç&WV—&T÷&–v–å&öf–ÆR‚“°¢òòF†RW†Ò6VçFW"&V6÷&BÇ&VG’&W6–FW2–à¢òòW†Õö6VçFW%÷&W7VÇG2âFòæ÷B7&VFR6V6öæ@¢òò–æFWVæFVçB7–æ2–âÆVv7’W†Õ÷&W7VÇG2à¢6fVDöffÆ–æRÒ6fVE&W7VÇE²wv–æF÷w4Æö6ÄfÆÆ&6²uÒÓÒG'VS°¢–b‚7G‚æÖ÷VçFVB’&WGW&ã°¢æf–vF÷"ç÷†7G‚ÂG'VR“°¢Ò6F6‚†R’°¢6WDF–Æöu7FFR‚‚’°¢6f–ærÒfÇ6S°¢F–ÆötW'&÷"Òu6fRW'&÷#¢FRs°¢Ò“°¢Ð¢ÒÀ¢–6öã¢6f–æp¢ò6—¦VD&÷‚€¢v–GFƒ¢bÀ¢†V–v‡C¢bÀ¢6†–ÆC¢6—&7VÆ%&öw&W74–æF–6F÷"€¢7G&ö¶Uv–GFƒ¢"Â6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’À¢¢¢–6öâ„–6öç2ç6fU÷&÷VæFVBÀ¢6öÆ÷#¢çVÆÂÂ6—¦S¢r’À¢Æ&VÃ¢FW‡B€¢6f–æròu6f–ærâââr¢u6fRÖ&·2rÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢çVÆÂ’À¢’À¢’À¢ÒÀ¢“²ÒÀ¢“²ÒÀ¢“° ¢f÷"†f–æÂ6öçG&öÆÆW"–â6öçG&öÆÆW'2çfÇVW2’°¢6öçG&öÆÆW"æF—7÷6R‚“°¢Ð ¢–b‡6fVBÓÒG'VRbbÖ÷VçFVB’°¢v—BöÆöB‚“°¢–b‚Ö÷VçFVB’&WGW&ã°¢66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcƒƒB’’À¢6öçFVçC¢FW‡B€¢6fVDöffÆ–æRòtÖ&·26fVBÆö6ÆÇ’â6Æ÷VFfÆ&R7–æ2VæF–ærâæòDbvVæW&FVBâp¢¢tÖ&·26fVBâ6Æ÷VFfÆ&R7–æ2VæF–ærâæòDbvVæW&FVBâr’À¢’À¢“°¢Ð¢Ð ¢v–FvWBöÖWG&–2…7G&–ærÆ&VÂÂ7G&–ærfÇVRÂ6öÆ÷"6öÆ÷"’Óâ6öçF–æW"€¢FF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2††÷&—¦öçFÃ¢ÂfW'F–6Ã¢r’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢6öÆ÷"çv—F„÷6—G’‚ã‚’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢6öÆ÷"çv—F„÷6—G’‚ã‚’’À¢’À¢6†–ÆC¢FW‡B€¢rFÆ&VÃ¢GfÇVRrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öÆ÷"’ÂföçE6—¦S¢ÂföçEvV–v‡C¢föçEvV–v‡Bçsƒ’À¢’À¢“° ¢÷fW'&–FP¢v–FvWB'V–ÆB„'V–ÆD6öçFW‡B6öçFW‡B’µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢–b‚÷6ÖU66†ööÂ’°¢&WGW&â6öç7B66fföÆB€¢&öG“¢6VçFW"†6†–ÆC¢FW‡B‚u66†ööÂ6†ævVBâ&V÷VâÖ&·2VçG'’âr’’À¢“°¢Ð¢f–æÂ72Ð¢÷&W7VÇG2çv†W&R‚†R’ÓâU²w&W7VÇBuÒÓÒu52r’æÆVæwFƒ°¢f–æÂf–ÂÐ¢÷&W7VÇG2çv†W&R‚†R’ÓâU²w&W7VÇBuÒÓÒtd”Âr’æÆVæwFƒ°¢f–æÂfW&vRÒ÷&W7VÇG2æ—4V×G¢òã ¢¢÷&W7VÇG2æföÆCÆF÷V&ÆSâ€¢À¢‡7VÒÂR’Óà¢7VÒ°¢‚†U²wW&6VçFvRuÒ2çVÓò“òçFôF÷V&ÆR‚’óò’À¢’ð¢÷&W7VÇG2æÆVæwFƒ° ¢&WGW&â66fföÆB€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc#C’’À¢&#¢&"€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc$33B’’À¢F—FÆS¢FW‡B‚rEöW†ÔæÖR(
"E÷7GVFVçD6Æ72r’À¢7F–öç3¢°¢–6öä'WGFöâ€¢öå&W76VC¢öÆöF–æròçVÆÂ¢öÆöBÀ¢–6öã¢6öç7B–6öâ„–6öç2ç&Vg&W6…÷&÷VæFVB’’À¢ÒÀ¢’À¢&öG“¢6öÇVÖâ€¢6†–ÆG&Vã¢°¢6öçF–æW"€¢v–GFƒ¢F÷V&ÆRæ–æf–æ—G’À¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc#c#b’’À¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ’À¢6†–ÆC¢w&€¢76–æs¢’À¢'Vå76–æs¢‚À¢6†–ÆG&Vã¢°¢öÖWG&–2‚u&W7VÇG2rÂrGµ÷&W7VÇG2æÆVæwF‡ÒrÀ¢6öç7B6öÆ÷"ƒ„dc3„„db’’À¢öÖWG&–2‚u72rÂrG72rÂ6öç7B6öÆ÷"ƒ„dcC”R’’À¢öÖWG&–2‚tf–ÂrÂrFf–ÂrÂ6öÆ÷'2ç&VD66VçB’À¢öÖWG&–2‚tfW&vRrÂrG¶fW&vRçFõ7G&–æt4f—†VBƒ—ÒRrÀ¢6öÆ÷'2æ÷&ævT66VçB’À¢ÒÀ¢’À¢’À¢–b…öÆöF–ær¢W‡æFVB€¢6†–ÆC¢6VçFW"€¢6†–ÆC¢6—&7VÆ%&öw&W74–æF–6F÷"€¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcƒƒB’’’’À¢¢VÇ6R–b…öW'&÷"ÒçVÆÂ¢W‡æFVB€¢6†–ÆC¢6VçFW"€¢6†–ÆC¢FW‡B…öW'&÷"À¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2ç&VD66VçB’’’À¢’À¢¢VÇ6P¢W‡æFVB€¢6†–ÆC¢7G&VÔ'V–ÆFW#À¢VW'•6æ6†÷CÄÖÅ7G&–ærÂG–æÖ–3ããâ€¢7G&VÓ¢f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6P¢æ6öÆÆV7F–öâ‚w7GVFVçG5öF—&V7F÷'’r¢çv†W&R‚v6Æ72rÂ—4WVÅFó¢÷7GVFVçD6Æ72¢ç6æ6†÷G2‚’À¢'V–ÆFW#¢†6öçFW‡BÂ6æ6†÷B’µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢–b‡6æ6†÷Bæ6öææV7F–öå7FFRÓÐ¢6öææV7F–öå7FFRçv—F–ærb`¢6æ6†÷Bæ†4FF’°¢&WGW&â6VçFW"€¢6†–ÆC¢6—&7VÆ%&öw&W74–æF–6F÷"€¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcƒƒB’’’À¢“°¢Ð ¢f–æÂ7GVFVçG2Ò‡6æ6†÷BæFFòæFö72çFôÆ—7B‚’óòµÒ¢çv†W&R‚†Fö2’Óâv–æF÷w4W†ÕöÆ–7’æ7F—fU7GVFVçB†Fö2æFF‚’’¢çFôÆ—7B‚“°¢7GVFVçG2ç6÷'B‚†Â"’°¢f–æÂ"Ò–çBçG'•'6R€¢æFF‚•²w&öÆÄæòuÓòçFõ7G&–ær‚’óòrr’óð¢““““““°¢f–æÂ'"Ò–çBçG'•'6R€¢"æFF‚•²w&öÆÄæòuÓòçFõ7G&–ær‚’óòrr’óð¢““““““°¢&WGW&â"æ6ö×&UFò†'"“°¢Ò“° ¢–b‡7GVFVçG2æ—4V×G’’°¢&WGW&â6VçFW"€¢6†–ÆC¢FW‡B‚t—26Æ72ÖR¶ö’7GVFVçBæ†’Ö–ÆârÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’’’À¢“°¢Ð ¢&WGW&âÆ—7Ef–Wrç6W&FVB€¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ"’À¢—FVÔ6÷VçC¢7GVFVçG2æÆVæwF‚À¢6W&F÷$'V–ÆFW#¢…òÂõò’Óà¢6öç7B6—¦VD&÷‚††V–v‡C¢‚’À¢—FVÔ'V–ÆFW#¢†6öçFW‡BÂ–æFW‚’°¢f–æÂFö2Ò7GVFVçG5¶–æFW…Ó°¢f–æÂ7GVFVçBÒFö2æFF‚“°¢f–æÂ&W7VÇBÒ÷&W7VÇDf÷"†Fö2æ–B“°¢f–æÂ76VBÒ&W7VÇCõ²w&W7VÇBuÒÓÒu52s° ¢&WGW&â6öçF–æW"€¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒ2’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒB’À¢&÷&FW#¢&÷&FW"æÆÂ†6öÆ÷#¢v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FS’’À¢’À¢6†–ÆC¢&÷r€¢6†–ÆG&Vã¢°¢6—&6ÆTfF"€¢&6¶w&÷VæD6öÆ÷# ¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcƒƒB’çv—F„÷6—G’‚ã2’’À¢f÷&Vw&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræöå&–Ö'’À¢6†–ÆC¢FW‡B€¢7GVFVçE²væÖRuÐ¢òçFõ7G&–ær‚¢æ—4æ÷DV×G’ÓÐ¢G'VP¢ò7GVFVçE²væÖRuÐ¢çFõ7G&–ær‚¢ç7V'7G&–ærƒÂ¢çFõWW$66R‚¢¢u2rÀ¢’À¢’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB€¢6†–ÆC¢6öÇVÖâ€¢7&÷74†—4Æ–væÖVçC ¢7&÷74†—4Æ–væÖVçBç7F'BÀ¢6†–ÆG&Vã¢°¢FW‡B€¢7GVFVçE²væÖRuÓòçFõ7G&–ær‚’óð¢u7GVFVçBrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’À¢föçEvV–v‡C¢föçEvV–v‡Bçsƒ’À¢’À¢FW‡B€¢u&öÆÂG·7GVFVçE²w&öÆÄæòuÒóòrwÒp¢rG·&W7VÇBÓÒçVÆÂòr(
"Ö&·2VæF–ærr¢r(
"G·&W7VÇE²wF÷FÄÖ&·2uÒóò&W7VÇE²wF÷FÂuÒóòÒòG·&W7VÇE²vÖ†–×VÒuÒóò…÷7V&¦V7G2æÆVæwF‚¢ögVÆÄÖ&·2—Ò(
"G²…v–æF÷w4W†ÕöÆ–7’æf–æ—FTçVÖ&W"‡&W7VÇE²wW&6VçFvRuÒ’óò’çFõ7G&–æt4f—†VBƒ"—ÒRwÒrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’À¢föçE6—¦S¢’À¢’À¢ÒÀ¢’À¢’À¢–b‡&W7VÇBÒçVÆÂ¢6öçF–æW"€¢FF–æs¢6öç7BVFvT–ç6WG2ç7–ÖÖWG&–2€¢†÷&—¦öçFÃ¢‚ÂfW'F–6Ã¢B’À¢FV6÷&F–öã¢&÷„FV6÷&F–öâ€¢6öÆ÷#¢‡76V@¢ò6öç7B6öÆ÷"ƒ„dcƒƒB¢¢6öÆ÷'2ç&VD66VçB¢çv—F„÷6—G’‚ã’À¢&÷&FW%&F—W3¢&÷&FW%&F—W2æ6—&7VÆ"ƒ#’À¢’À¢6†–ÆC¢FW‡B€¢&W7VÇE²w&W7VÇBuÓòçFõ7G&–ær‚’óòrrÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢76V@¢ò6öç7B6öÆ÷"ƒ„dcC”R¢¢6öÆ÷'2ç&VD66VçBÀ¢föçE6—¦S¢’À¢föçEvV–v‡C¢föçEvV–v‡Bçs“’À¢’À¢’À¢–b‡&W7VÇBÒçVÆÂ¢–6öä'WGFöâ€¢FööÇF—¢v–æF÷w5V”ÆæwVvRçG&ç6ÆFR‚u&Wf–Wr&W÷'B6&Br’À¢öå&W76VC¢‚’7–æ2°¢v—Bv–æF÷w4Fö7VÖVçEFV×ÆFW2ç&Wf–Wu&W÷'B†6öçFW‡BÇ&W7VÇB“°¢ÒÀ¢–6öã¢–6öâ€¢–6öç2çf—6–&–Æ—G•÷&÷VæFVBÀ¢6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æ÷&ævT66VçB’’À¢’À¢VÆWfFVD'WGFöâæ–6öâ€¢7G–ÆS¢VÆWfFVD'WGFöâç7G–ÆTg&öÒ€¢&6¶w&÷VæD6öÆ÷# ¢v–æF÷w4V&æ6Rç&–Ö'’’À¢öå&W76VC¢‚’ÓâöVçFW$Ö&·2†Fö2’À¢–6öã¢–6öâ€¢&W7VÇBÓÒçVÆÀ¢ò–6öç2æFE÷&÷VæFV@¢¢–6öç2æVF—E÷&÷VæFVBÀ¢6öÆ÷#¢çVÆÂÀ¢6—¦S¢bÀ¢’À¢Æ&VÃ¢FW‡B€¢&W7VÇBÓÒçVÆÀ¢òtVçFW"Ö&·2p¢¢tVF—BÖ&·2rÀ¢7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ ¢6öÆ÷#¢çVÆÂ’À¢’À¢’À¢ÒÀ¢’À¢“°¢ÒÀ¢“°¢ÒÀ¢’À¢’À¢ÒÀ¢’À¢“°¢Ð§Ð    ¦6Æ72v–æF÷w566†ööÄW‡Vç6W567&VVâW‡FVæG27FFVgVÅv–FvWB°¢6öç7Bv–æF÷w566†ööÄW‡Vç6W567&VVâ‡·7WW"æ¶W’ÂF†—2æ6ÆÂÂF†—2æ†—7F÷'’ÒfÇ6WÒ“°¢f–æÂ&ööÂ†—7F÷'“°¢f–æÂgWGW&SÄÖÅ7G&–ærÂG–æÖ–3ãâgVæ7F–öâ„ÖÅ7G&–ærÂG–æÖ–3â&öG’“ò6ÆÃ° ¢÷fW'&–FP¢7FFSÅv–æF÷w566†ööÄW‡Vç6W567&VVãâ7&VFU7FFR‚’Óâõv–æF÷w566†ööÄW‡Vç6W567&VVå7FFR‚“°§Ð ¦6Æ72õv–æF÷w566†ööÄW‡Vç6W567&VVå7FFRW‡FVæG27FFSÅv–æF÷w566†ööÄW‡Vç6W567&VVãâ°¢f–æÂÆ—7CÄÖÅ7G&–ærÂG–æÖ–3ãâö—FV×2ÒµÓ°¢ÆFRf–æÂ7G&–æröW‡Vç6U&öf–ÆS°¢ÆFRf–æÂ7G&–æröW‡Vç6U66†ööÃ°¢–çBöW‡Vç6TÆöDvVæW&F–öâÒ°¢fö–Bö6†V6´W‡Vç6U&öf–ÆR‚’°¢f–æÂF"Òf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6S°¢–b†F"æ7F—fU&öf–ÆT–BÒöW‡Vç6U&öf–ÆRÇÀ¢†F"æ7F—fU&öf–ÆT–FVçF—G•²w66†ööÅ7–æ4–BuÓòçFõ7G&–ær‚’óòrr’ÒöW‡Vç6U66†ööÂ¢F‡&÷r7FFTW'&÷"‚u66†ööÂ6†ævVBâ&V÷VâW‡Vç6W2âr“°¢Ð¢&ööÂöÆöF–ærÒG'VS°¢7G&–æsòöW'&÷#°¢7G&–ærö†—7F÷'•VW'’Òrs°¢7G&VÕ7V'67&—F–öãÅVW'•6æ6†÷CÄÖÅ7G&–ærÆG–æÖ–3ãããòöW‡Vç6U7V'67&—F–öã° ¢÷fW'&–FP¢fö–B–æ—E7FFR‚’°¢7WW"æ–æ—E7FFR‚“°¢öW‡Vç6U&öf–ÆRÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–C°¢öW‡Vç6U66†ööÂÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–FVçF—G•²w66†ööÅ7–æ4–BuÓòçFõ7G&–ær‚’óòrs°¢öÆöB‚“°¢Væv—FVB…÷vF6„ÖævVDW‡Vç6W2‚’“°¢Ð ¢gWGW&SÇfö–Câ÷vF6„ÖævVDW‡Vç6W2‚’7–æ2°¢G'’°¢–b‡v–FvWBæ6ÆÂÒçVÆÂÇÂv—Bv–æF÷w566†ööÄW‡Vç6U7–æ2æVæ&ÆVBÇÂÖ÷VçFVB’&WGW&ã°¢ö6†V6´W‡Vç6U&öf–ÆR‚“°¢öW‡Vç6U7V'67&—F–öâÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ6öÆÆV7F–öâ‚w66†ööÅöW‡Vç6W2r’ç6æ6†÷G2‚’æÆ—7FVâ‚‡6æ6†÷B’°¢–b‚Ö÷VçFVB’&WGW&ã°¢G'’²ö6†V6´W‡Vç6U&öf–ÆR‚“²Ò6F6‚…ò’²&WGW&ã²Ð¢6WE7FFR‚‚’²ö—FV×2âæ6ÆV"‚’âæFDÆÂ‡6æ6†÷BæFö72æÖ‚†B’Óâ²ââæBæFF‚’ÂvW‡Vç6T–Bs¢Bæ–GÒ’“²öÆöF–ærÒfÇ6S²Ò“°¢ÒÂöäW'&÷#¢„ö&¦V7BW'&÷"’²–b†Ö÷VçFVB’6WE7FFR‚‚’ÓâöW'&÷"ÒtW‡Vç6R&Vg&W6‚Væf–Æ&ÆRâW6R&Vg&W6‚Fò&WG'’âr“²Ò“°¢Ò6F6‚…ò’²ò¢ÖçVÂ&Vg&W6‚&VÖ–ç2f–Æ&ÆR¢òÐ¢Ð ¢÷fW'&–FP¢fö–BF—7÷6R‚’²öW‡Vç6U7V'67&—F–öãòæ6æ6VÂ‚“²7WW"æF—7÷6R‚“²Ð ¢gWGW&SÄÖÅ7G&–ærÂG–æÖ–3ãâö6ÆÂ„ÖÅ7G&–ærÂG–æÖ–3â&öG’’7–æ2°¢ö6†V6´W‡Vç6U&öf–ÆR‚“°¢–b‡v–FvWBæ6ÆÂÒçVÆÂ’°¢f–æÂ&W7VÇBÒv—Bv–FvWBæ6ÆÂ„ÖÅ7G&–ærÂG–æÖ–3âæg&öÒ†&öG’’“°¢ö6†V6´W‡Vç6U&öf–ÆR‚“°¢–b‡&W7VÇE²w7V66W72uÒÒG'VR’F‡&÷r7FFTW'&÷"‚tW‡Vç6R÷W&F–öâæ÷BfW&–f–VBâr“°¢&WGW&â&W7VÇC°¢Ð¢òòÖævVB66†ööÇ26öÖÖ—BöæÇ’6–ævÆRGW&&ÆRÆö6Â&V6÷&BâF†Ræ÷&ÖÀ¢òòvöövÆRôG&—fR7–æ2÷væW"V&Æ—6†W2F†BFVÇFæBfW&–f–W26Æ÷VB4²à¢–b†&öG•²v7F–öâuÒÓÒw6fU÷66†ööÅöW‡Vç6Rrb`¢v—Bv–æF÷w566†ööÄW‡Vç6U7–æ2æVæ&ÆVB’°¢&WGW&âv–æF÷w566†ööÄW‡Vç6U7–æ2ç6fR€¢öW‡Vç6U&öf–ÆRÂöW‡Vç6U66†ööÂÂÖÅ7G&–ærÆG–æÖ–3âæg&öÒ†&öG’’“°¢Ð¢f–æÂ67&—EW&ÂÒv—B÷v–æF÷w4vöövÆU67&—EW&Â‚“°¢ö6†V6´W‡Vç6U&öf–ÆR‚“°¢f–æÂ&W7öç6RÒv—Bv–æF÷w4&6¶VæD'&–FvRç÷7B€¢W&’ç'6R‡67&—EW&Â’À¢†VFW'3¢6öç7B²t6öçFVçBÕG—Rs¢wFW‡B÷Æ–ã¶6†'6WC×WFbÓ‚wÒÀ¢&öG“¢§6öäVæ6öFR†&öG’’À¢“°¢ö6†V6´W‡Vç6U&öf–ÆR‚“°¢f–æÂFV6öFVBÒ§6öäFV6öFR‡&W7öç6Ræ&öG’“°¢–b†FV6öFVB—2Ö’F‡&÷r7FFTW'&÷"‚tW‡Vç6R&6¶VæB&W7öç6R–çfÆ–B†’âr“°¢f–æÂ&W7VÇBÒÖÅ7G&–ærÂG–æÖ–3âæg&öÒ†FV6öFVB“°¢–b‡&W7VÇE²w7V66W72uÒÒG'VR’F‡&÷r7FFTW'&÷"‡&W7VÇE²vÖW76vRuÓòçFõ7G&–ær‚’óòtW‡Vç6R÷W&F–öâf–ÆVBâr“°¢&WGW&â&W7VÇC°¢Ð ¢gWGW&SÇfö–CâöÆöB‚’7–æ2°¢–b‚Ö÷VçFVB’&WGW&ã°¢f–æÂvVæW&F–öâÒ²µöW‡Vç6TÆöDvVæW&F–öã°¢6WE7FFR‚‚’²öÆöF–ærÒö—FV×2æ—4V×G“²öW'&÷"ÒçVÆÃ²Ò“°¢G'’°¢ö6†V6´W‡Vç6U&öf–ÆR‚“°¢f–æÂÆö6ÂÒv—Bf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ6öÆÆV7F–öâ‚w66†ööÅöW‡Vç6W2r’ævWB‚“°¢ö6†V6´W‡Vç6U&öf–ÆR‚“°¢–b‚Ö÷VçFVBÇÂvVæW&F–öâÒöW‡Vç6TÆöDvVæW&F–öâ’&WGW&ã°¢6WE7FFR‚‚’°¢ö—FV×2âæ6ÆV"‚’âæFDÆÂ†Æö6ÂæFö72æÖ‚†B’Óâ²ââæBæFF‚’ÂvW‡Vç6T–Bs¢Bæ–GÒ’“°¢öÆöF–ærÒfÇ6S°¢Ò“°¢òò6Æ÷VBÖf—'7BÆ—7B&WÆ6VÖVçBv÷VÆB†–FRâVç7–æ6VBÆö6ÂW‡Vç6Rà¢òòÖævVB66†ööÇ2Ç&VG’&V6V—fRfW&–f–VBFVÇFF÷væÆöG2–âF†P¢òò66†ööÂ×66÷VB7F÷&S²ÆVfRVæF–ær&÷w2f—6–&ÆRVçF–Â4²à¢–b‡v–FvWBæ6ÆÂÓÒçVÆÂbbv—Bv–æF÷w566†ööÄW‡Vç6U7–æ2æVæ&ÆVB’°¢ö6†V6´W‡Vç6U&öf–ÆR‚“°¢&WGW&ã°¢Ð¢f–æÂ&W7VÇBÒv—Bö6ÆÂ†6öç7B²v7F–öâs¢vÆ—7E÷66†ööÅöW‡Vç6W2wÒ’çF–ÖV÷WB†6öç7BGW&F–öâ‡6V6öæG3¢#’“°¢f–æÂ&rÒ&W7VÇE²vW‡Vç6W2uÓ°¢f–æÂÆ—7BÒ&r—2Æ—7@¢ò&rçv†W&UG—SÄÖâ‚’æÖ‚†R’ÓâÖÅ7G&–ærÂG–æÖ–3âæg&öÒ†R’’çFôÆ—7B‚¢¢ÄÖÅ7G&–ærÂG–æÖ–3ãåµÓ°¢Æ—7Bç6÷'B‚†Æ"’Óâ†%²wF–ÖW7F×uÒ2çVÓòóò’æ6ö×&UFò†²wF–ÖW7F×uÒ2çVÓòóò’“°¢–b‚Ö÷VçFVBÇÂvVæW&F–öâÒöW‡Vç6TÆöDvVæW&F–öâ’&WGW&ã°¢6WE7FFR‚‚’²ö—FV×2âæ6ÆV"‚’âæFDÆÂ†Æ—7B“²öÆöF–ærÒfÇ6S²Ò“°¢Ò6F6‚†R’°¢–b‚Ö÷VçFVBÇÂvVæW&F–öâÒöW‡Vç6TÆöDvVæW&F–öâ’&WGW&ã°¢6WE7FFR‚‚’²öW'&÷"ÒrFRs²öÆöF–ærÒfÇ6S²Ò“°¢Ð¢Ð ¢gWGW&SÇfö–Câö÷Vä†—7F÷'’‚’7–æ2°¢ö6†V6´W‡Vç6U&öf–ÆR‚“°¢v—Bæf–vF÷"æöb†6öçFW‡B’çW6‚„ÖFW&–ÅvU&÷WFSÇfö–Câ€¢'V–ÆFW#¢…ò’Óâv–æF÷w566†ööÄW‡Vç6W567&VVâ†6ÆÃ¢v–FvWBæ6ÆÂÂ†—7F÷'“¢G'VR’À¢’“°¢–b†Ö÷VçFVB’v—BöÆöB‚“°¢Ð  ¢gWGW&SÇfö–CâöFDW‡Vç6R‚’7–æ2°¢ö6†V6´W‡Vç6U&öf–ÆR‚“°¢f–æÂ–çFVçBÒv–æF÷w4W‡Vç6T–çFVçB‚“°¢FFUF–ÖRW‡Vç6TFFRÒFFUF–ÖRææ÷r‚“°¢7G&–æsòfÆ–FF–öäW'&÷#°¢f–æÂF—FÆRÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢f–æÂÖ÷VçBÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢f–æÂ–EFòÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢f–æÂæ÷FRÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢7G&–ær6FVv÷'’ÒtvVæW&Âs°¢&ööÂ6f–ærÒfÇ6S°¢f–æÂ&÷WFRÒF–Æöu&÷WFSÆ&ööÃâ€¢6öçFW‡C¢6öçFW‡BÀ¢&'&–W$F—6Ö—76–&ÆS¢fÇ6RÀ¢'V–ÆFW#¢†7G‚’²v–æF÷w4V&æ6RçvF6‚†7G‚“²&WGW&â7FFVgVÄ'V–ÆFW"€¢'V–ÆFW#¢†6öçFW‡BÂ6WDFÆr’²v–æF÷w4V&æ6RçvF6‚†6öçFW‡B“²&WGW&âÆW'DF–Æör€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcs###’’’À¢F—FÆS¢FW‡B‚tFB66†ööÂW‡Vç6RrÂ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’’À¢6öçFVçC¢6—¦VD&÷‚€¢v–GFƒ¢S#À¢6†–ÆC¢6öÇVÖâ€¢Ö–ä†—56—¦S¢Ö–ä†—56—¦RæÖ–âÀ¢6†–ÆG&Vã¢°¢FW‡Df–VÆB†6öçG&öÆÆW#¢F—FÆRÂVæ&ÆVC¢6f–ærÂÖ„ÆVæwFƒ¢cÂFV6÷&F–öã¢6öç7B–çWDFV6÷&F–öâ†Æ&VÅFW‡C¢tW‡Vç6RF—FÆRr’’À¢6öç7B6—¦VD&÷‚††V–v‡C¢b’À¢Æ–vâ†Æ–væÖVçC¢Æ–væÖVçBæ6VçFW$ÆVgBÂ6†–ÆC¢÷WFÆ–æVD'WGFöâæ–6öâ€¢–6öã¢6öç7B–6öâ„–6öç2æ6ÆVæF%÷FöF•ö÷WFÆ–æVB’À¢Æ&VÃ¢FW‡B‚tW‡Vç6RFFS¢G¶W‡Vç6TFFRçFô—6óƒc7G&–ær‚’ç7Æ—B‚uBr’æf—'7GÒr’À¢öå&W76VC¢6f–æròçVÆÂ¢‚’7–æ2°¢f–æÂæ÷rÒFFUF–ÖRææ÷r‚“°¢f–æÂ6VÆV7FVBÒv—B6†÷tFFU–6¶W"†6öçFW‡C¢7G‚Â–æ—F–ÄFFS¢W‡Vç6TFFRÀ¢f—'7DFFS¢FFUF–ÖRƒ#’ÂÆ7DFFS¢æ÷r“°¢–b‡6VÆV7FVBÒçVÆÂbb7G‚æÖ÷VçFVB’6WDFÆr‚‚’ÓâW‡Vç6TFFRÒ6VÆV7FVB“°¢ÒÀ¢’’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢&÷r†6†–ÆG&Vã¢°¢W‡æFVB†6†–ÆC¢FW‡Df–VÆB†6öçG&öÆÆW#¢Ö÷VçBÂVæ&ÆVC¢6f–ærÂ¶W–&ö&EG—S¢6öç7BFW‡D–çWEG—RæçVÖ&W%v—F„÷F–öç2†FV6–ÖÃ¢G'VR’ÂFV6÷&F–öã¢6öç7B–çWDFV6÷&F–öâ†Æ&VÅFW‡C¢tÖ÷VçB(+’rÂ†–çEFW‡C¢sãr’’’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢’À¢W‡æFVB†6†–ÆC¢G&÷F÷vä'WGFöäf÷&Ôf–VÆCÅ7G&–æsâ€¢fÇVS¢6FVv÷'’À¢FV6÷&F–öã¢6öç7B–çWDFV6÷&F–öâ†Æ&VÅFW‡C¢t6FVv÷'’r’À¢—FV×3¢6öç7B²tvVæW&ÂrÂtVÆV7G&–6—G’rÂu6Æ'’rÂtÖ–çFVææ6RrÂu7FF–öæW'’rÂuG&ç7÷'BrÂtWfVçBrÂt÷F†W"uÐ¢æÖ‚†R’ÓâG&÷F÷väÖVçT—FVÒ‡fÇVS¦RÂ6†–ÆC¥FW‡B†R’’’çFôÆ—7B‚’À¢öä6†ævVC¢6f–æròçVÆÂ¢‡b’²–b‡bÒçVÆÂ’6WDFÆr‚‚’Óâ6FVv÷'’Òb“²ÒÀ¢’’À¢Ò’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢FW‡Df–VÆB†6öçG&öÆÆW#¢–EFòÂVæ&ÆVC¢6f–ærÂFV6÷&F–öã¢6öç7B–çWDFV6÷&F–öâ†Æ&VÅFW‡C¢u–BFòòfVæF÷"r’’À¢6öç7B6—¦VD&÷‚††V–v‡C¢’À¢FW‡Df–VÆB†6öçG&öÆÆW#¢æ÷FRÂVæ&ÆVC¢6f–ærÂÖ„Æ–æW3¢"ÂFV6÷&F–öã¢6öç7B–çWDFV6÷&F–öâ†Æ&VÅFW‡C¢tæ÷FRr’’À¢–b‡fÆ–FF–öäW'&÷"ÒçVÆÂ’FW‡B‡fÆ–FF–öäW'&÷"Â7G–ÆS¢FW‡E7G–ÆR†6öÆ÷#¢F†VÖRæöb†7G‚’æ6öÆ÷%66†VÖRæW'&÷"’’À¢ÒÀ¢’À¢’À¢7F–öç3¢°¢FW‡D'WGFöâ†öå&W76VC¢6f–æròçVÆÂ¢‚’Óâæf–vF÷"ç÷†7G‚ÂfÇ6R’Â6†–ÆC¢6öç7BFW‡B‚t6æ6VÂr’’À¢f–ÆÆVD'WGFöâ€¢öå&W76VC¢6f–æròçVÆÂ¢‚’7–æ2°¢f–æÂfÇVRÒF÷V&ÆRçG'•'6R†Ö÷VçBçFW‡BçG&–Ò‚’“°¢–b‡F—FÆRçFW‡BçG&–Ò‚’æ—4V×G’ÇÂfÇVRÓÒçVÆÂÇÂv–æF÷w4W‡Vç6T–çFVçBçfÆ–DÖ÷VçB‡fÇVR’’°¢6WDFÆr‚‚’ÓâfÆ–FF–öäW'&÷"ÒtVçFW"F—FÆRæB÷6—F—fRÖ÷VçBv—F‚WFòGvòFV6–ÖÂÆ6W2âr“°¢&WGW&ã°¢Ð¢6WDFÆr‚‚’²6f–ærÒG'VS²fÆ–FF–öäW'&÷"ÒçVÆÃ²Ò“°¢G'’°¢ö6†V6´W‡Vç6U&öf–ÆR‚“°¢f–æÂ&W7VÇCÖv—Bö6ÆÂ†–çFVçBç&W&R‡F—FÆS¢F—FÆRçFW‡BÂ6FVv÷'“¢6FVv÷'’À¢Ö÷VçC¢fÇVRÂ–EFó¢–EFòçFW‡BÂæ÷FS¢æ÷FRçFW‡BÂW‡Vç6TFFS¢W‡Vç6TFFR’“°¢–b†7G‚æÖ÷VçFVB’æf–vF÷"ç÷†7G‚ÂG'VR“°¢–b†Ö÷VçFVBbb&W7VÇE²v6Æ÷VE7–æ5VæF–æruÒÓÒG'VR’°¢66fföÆDÖW76VævW"æöb‡F†—2æ6öçFW‡B’ç6†÷u6æ6´&"€¢6öç7B6æ6´&"†6öçFVçC¢FW‡B€¢tW‡Vç6R6fVBÆö6ÆÇ’â6Æ÷VB7–æ26öæf—&ÖF–öâVæF–ærâr’’“°¢Ð¢Ò6F6‚†R’°¢–b†7G‚æÖ÷VçFVB’°¢66fföÆDÖW76VævW"æöb†7G‚’ç6†÷u6æ6´&"…6æ6´&"†&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷'2ç&VD66VçB’Â6öçFVçC¢FW‡B‚rFRr’’“°¢6WDFÆr‚‚’Óâ6f–ærÒfÇ6R“°¢Ð¢Ð¢ÒÀ¢6†–ÆC¢FW‡B‡6f–æròu6f–ærâââr¢u6fRW‡Vç6Rr’À¢’À¢ÒÀ¢“²ÒÀ¢“²ÒÀ¢“°¢f–æÂ6fVBÒv—Bæf–vF÷"æöb†6öçFW‡BÂ&ö÷Dæf–vF÷#¢G'VR’çW6‚‡&÷WFR“°¢òòF†R÷VBF–Æör&VÖ–ç2Ö÷VçFVBGW&–ær—G2W†—BG&ç6—F–öâà¢òò¶VW6öçG&öÆÆW'2Æ—fRVçF–Â—G2v–FvWG2†fR7GVÆÇ’&VVâ&VÖ÷fVBà¢v—B&÷WFRæ6ö×ÆWFVC°¢F—FÆRæF—7÷6R‚“²Ö÷VçBæF—7÷6R‚“²–EFòæF—7÷6R‚“²æ÷FRæF—7÷6R‚“°¢–b‡6fVBÓÒG'VR’v—BöÆöB‚“°¢Ð ¢gWGW&SÇfö–Câö÷Vå&V6V—B„ÖÅ7G&–ærÆG–æÖ–3â—FVÒ’7–æ2°¢ö6†V6´W‡Vç6U&öf–ÆR‚“°¢G'’°¢v—Bv–æF÷w4W‡Vç6U&V6V—E&Wf–Wræ÷Vâ†6öçFW‡BÂ—FVÒ“°¢Ò6F6‚†R’°¢–b†Ö÷VçFVB’66fföÆDÖW76VævW"æöb†6öçFW‡B’ç6†÷u6æ6´&"€¢6æ6´&"†6öçFVçC¢FW‡B‚tW‡Vç6R&V6V—BVæf–Æ&ÆS¢FRr’’“°¢Ð¢Ð ¢÷fW'&–FP¢v–FvWB'V–ÆB„'V–ÆD6öçFW‡B6öçFW‡B’µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÒöW‡Vç6U&öf–ÆRÇÀ¢„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–FVçF—G•²w66†ööÅ7–æ4–BuÓòçFõ7G&–ær‚’óòrr’ÒöW‡Vç6U66†ööÂ’°¢&WGW&â66fföÆB†&#¢&"‡F—FÆS¢6öç7BFW‡B‚u66†ööÂW‡Vç6W2r’’À¢&öG“¢6öç7B6VçFW"†6†–ÆC¢FW‡B‚u66†ööÂ6†ævVBâ&V÷VâW‡Vç6W2âr’’“°¢Ð¢f–æÂ—FV×2Òv–æF÷w4W‡Vç6T†—7F÷'’…ö—FV×2Â66†ööÄ–C¢öW‡Vç6U66†ööÂÀ¢VW'“¢ö†—7F÷'•VW'’“°¢f–æÂF÷FÂÒ—FV×2æföÆCÆ–çCâƒÂ‡7VÒÂ—FVÒ’Óâ7VÒ²v–æF÷w4W‡Vç6U—6R†—FVÒ’’ò°¢&WGW&â66fföÆB€¢&6¶w&÷VæD6öÆ÷#¢v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc#C’’À¢&#¢&"€¢F—FÆS¢FW‡B‡v–FvWBæ†—7F÷'’òu66†ööÂW‡Vç6R†—7F÷'’r¢v–æF÷w5G"‚vW‡Vç6W2r’’À¢7F–öç3¥°¢–b‚v–FvWBæ†—7F÷'’’FW‡D'WGFöâæ–6öâ†öå&W76VC¢ö÷Vä†—7F÷'’À¢–6öã¢6öç7B–6öâ„–6öç2æ†—7F÷'•÷&÷VæFVB’ÂÆ&VÃ¢6öç7BFW‡B‚t†—7F÷'’r’’À¢–6öä'WGFöâ‡FööÇF—¢u&Vg&W6‚W‡Vç6W2rÂöå&W76VC¥öÆöBÂ–6öã¦6öç7B–6öâ„–6öç2ç&Vg&W6…÷&÷VæFVB’’À¢6öç7B6—¦VD&÷‚‡v–GFƒ£b’À¢–b‚v–FvWBæ†—7F÷'’’FF–ær€¢FF–æs¢6öç7BVFvT–ç6WG2æöæÇ’‡&–v‡C£"’À¢6†–ÆC¢f–ÆÆVD'WGFöâæ–6öâ†öå&W76VC¥öFDW‡Vç6RÂ–6öã¦6öç7B–6öâ„–6öç2æFE÷&÷VæFVB’ÂÆ&VÃ¦6öç7BFW‡B‚tFBW‡Vç6Rr’’À¢’À¢ÒÀ¢’À¢&öG“¢öÆöF–æp¢ò6öç7B6VçFW"†6†–ÆC¤6—&7VÆ%&öw&W74–æF–6F÷"‚’¢¢FF–ær€¢FF–æs¢6öç7BVFvT–ç6WG2æÆÂƒb’À¢6†–ÆC¢6öÇVÖâ€¢6†–ÆG&Vã¥°¢&÷r†6†–ÆG&Vã¥°¢õv–æF÷w4ÖWG&–46&B†–6öã¤–6öç2æ66÷VçEö&Ææ6U÷vÆÆWE÷&÷VæFVBÂÆ&VÃ¥ö†—7F÷'•VW'’çG&–Ò‚’æ—4æ÷DV×G’òtÖF6†–ærW‡Vç6W2r¢uF÷FÂW‡Vç6W2rÂfÇVS¢~(+’G·F÷FÂçFõ7G&–æt4f—†VBƒ"—ÒrÂ6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æÖ&W$66VçB’’À¢6öç7B6—¦VD&÷‚‡v–GFƒ£"’À¢õv–æF÷w4ÖWG&–46&B†–6öã¤–6öç2ç&V6V—EöÆöæu÷&÷VæFVBÂÆ&VÃ¥ö†—7F÷'•VW'’çG&–Ò‚’æ—4æ÷DV×G’òtÖF6†–ærVçG&–W2r¢tVçG&–W2rÂfÇVS¢rG¶—FV×2æÆVæwF‡ÒrÂ6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öç7B6öÆ÷"ƒ„dcc”3$db’’’À¢Ò’À¢–b…öW'&÷"ÒçVÆÂ’FF–ær‡FF–æs¦6öç7BVFvT–ç6WG2æÆÂƒ’Â6†–ÆC¥FW‡B…öW'&÷"Â7G–ÆS¥FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2ç&VD66VçB’’’’À¢6öç7B6—¦VD&÷‚††V–v‡C£B’À¢FF–ær€¢FF–æs¢6öç7BVFvT–ç6WG2æöæÇ’†&÷GFöÓ¢B’À¢6†–ÆC¢FW‡Df–VÆB€¢FV6÷&F–öã¢6öç7B–çWDFV6÷&F–öâ‡&Vf—„–6öã¢–6öâ„–6öç2ç6V&6…÷&÷VæFVB’À¢Æ&VÅFW‡C¢u6V&6‚W‡Vç6W2rÂ†–çEFW‡C¢uF—FÆRÂ6FVv÷'’ÂfVæF÷"ÂFFR÷"æ÷FRr’À¢öä6†ævVC¢‡fÇVR’Óâ6WE7FFR‚‚’Óâö†—7F÷'•VW'’ÒfÇVR’À¢’À¢’À¢W‡æFVB€¢6†–ÆC¢—FV×2æ—4V×G¢ò6VçFW"†6†–ÆC¥FW‡B‡v–FvWBæ†—7F÷'’ò…ö†—7F÷'•VW'’çG&–Ò‚’æ—4V×G’òtæò6fVBW‡Vç6W2–âF†—266†ööÂ–WBâr¢tæòW‡Vç6W2ÖF6‚–÷W"6V&6‚âr’¢t&†’¶ö’66†ööÂW‡Vç6RVçG'’æ†’†’ârÂ7G–ÆS¥FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’’’¢¢Æ—7Ef–Wrç6W&FVB€¢—FVÔ6÷VçC¦—FV×2æÆVæwF‚À¢6W&F÷$'V–ÆFW#¢…òÅõò“Óæ6öç7B6—¦VD&÷‚††V–v‡C£‚’À¢—FVÔ'V–ÆFW#¢†6öçFW‡BÆ–æFW‚—°¢f–æÂSÖ—FV×5¶–æFW…Ó°¢&WGW&â6öçF–æW"€¢FF–æs¦6öç7BVFvT–ç6WG2æÆÂƒB’À¢FV6÷&F–öã¤&÷„FV6÷&F–öâ†6öÆ÷#¥v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc##’’Â&÷&FW%&F—W3¤&÷&FW%&F—W2æ6—&7VÆ"ƒB’Â&÷&FW#¤&÷&FW"æÆÂ†6öÆ÷#¥v–æF÷w4V&æ6Ræ÷WFÆ–æR„6öÆ÷'2çv†—FS’’’À¢6†–ÆC¥&÷r†6†–ÆG&Vã¥°¢6—&6ÆTfF"†&6¶w&÷VæD6öÆ÷#¥v–æF÷w4V&æ6Ræ&6¶w&÷VæB„6öÆ÷"ƒƒ33#3“„"’’Â6†–ÆC¤–6öâ„–6öç2ç–ÖVçG5÷&÷VæFVBÆ6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷"ƒ„dcC”R’’’’À¢6öç7B6—¦VD&÷‚‡v–GFƒ£"’À¢W‡æFVB†6†–ÆC¤6öÇVÖâ†7&÷74†—4Æ–væÖVçC¤7&÷74†—4Æ–væÖVçBç7F'BÆ6†–ÆG&Vã¥°¢FW‡B†U²wF—FÆRuÓòçFõ7G&–ær‚’óòtW‡Vç6RrÂ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’ÆföçEvV–v‡C¤föçEvV–v‡Bçsƒ’’À¢6öç7B6—¦VD&÷‚††V–v‡C£B’À¢FW‡B‚rG¶U²v6FVv÷'’uÒóòtvVæW&ÂwÒ(
"G¶U²vFFUFW‡BuÒóòrwÒG²†U²w–EFòuÓòçFõ7G&–ær‚’çG&–Ò‚’æ—4æ÷DV×G’óòfÇ6R’òr(
"G¶U²w–EFòu×Òr¢rwÒrÂ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’ÆföçE6—¦S£ãR’’À¢–b†U²væ÷FRuÓòçFõ7G&–ær‚’çG&–Ò‚’æ—4æ÷DV×G’ÓÒG'VR’FW‡B†U²væ÷FRuÒçFõ7G&–ær‚’Â7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’ÆföçE6—¦S£ãR’’À¢Ò’’À¢FW‡B‚~(+’G²†F÷V&ÆRçG'•'6R†U²vÖ÷VçBuÓòçFõ7G&–ær‚’óòrr’óò’çFõ7G&–æt4f—†VBƒ"—ÒrÂ7G–ÆS¥FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2æÖ&W$66VçB’ÆföçE6—¦S£bÆföçEvV–v‡C¤föçEvV–v‡Bçs“’’À¢6öç7B6—¦VD&÷‚‡v–GFƒ¢"’À¢÷WFÆ–æVD'WGFöâæ–6öâ€¢¶W“¢fÇVT¶W’‚vW‡Vç6R×&V6V—BÒG¶U²vW‡Vç6T–BuÒóò–æFW‡Òr’À¢öå&W76VC¢‚’Óâö÷Vå&V6V—B†R’À¢–6öã¢6öç7B–6öâ„–6öç2ç&V6V—EöÆöæu÷&÷VæFVBÂ6—¦S¢r’À¢Æ&VÃ¢6öç7BFW‡B‚u&V6V—Br’À¢’À¢Ò’À¢“°¢ÒÀ¢’À¢’À¢ÒÀ¢’À¢’À¢“°¢Ð§Ð ¦6Æ72v–æF÷w4GFVæFæ6U67&VVâW‡FVæG27FFVgVÅv–FvWB°¢6öç7Bv–æF÷w4GFVæFæ6U67&VVâ‡·7WW"æ¶W—Ò“° ¢÷fW'&–FP¢7FFSÅv–æF÷w4GFVæFæ6U67&VVãâ7&VFU7FFR‚’Óâõv–æF÷w4GFVæFæ6U67&VVå7FFR‚“°§Ð ¦6Æ72õv–æF÷w4GFVæFæ6U67&VVå7FFRW‡FVæG27FFSÅv–æF÷w4GFVæFæ6U67&VVãâ°¢f–æÂFW‡DVF—F–æt6öçG&öÆÆW"÷"ÒFW‡DVF—F–æt6öçG&öÆÆW"‚“°¢&ööÂö'W7’ÒfÇ6S°¢7G&–æröÖöFRÒvVçG'’s°¢7G&–ær÷7FGW2Òu"66â÷7FR¶&V–ââs°¢F÷V&ÆSòöF—7Fæ6S° ¢÷fW'&–FP¢fö–BF—7÷6R‚—²÷"æF—7÷6R‚“²7WW"æF—7÷6R‚“²Ð ¢gWGW&SÄÖÅ7G&–ærÆG–æÖ–3ãâö6ÆÂ„ÖÅ7G&–ærÆG–æÖ–3â&öG’’7–æ2°¢f–æÂ÷&–v–âÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–C°¢f–æÂ67&—EW&ÂÒv—B÷v–æF÷w4vöövÆU67&—EW&Â‚“°¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÖ÷&–v–â’F‡&÷r7FFTW'&÷"‚u66†ööÂ6†ævVBâ&V÷VâGFVæFæ6Râr“°¢f–æÂ&W7öç6RÒv—Bv–æF÷w4&6¶VæD'&–FvRç÷7B€¢W&’ç'6R‡67&—EW&Â’À¢†VFW'3¢6öç7B²t6öçFVçBÕG—Rs¢wFW‡B÷Æ–ã¶6†'6WC×WFbÓ‚wÒÀ¢&öG“¢§6öäVæ6öFR†&öG’’À¢“°¢f–æÂFV6öFVBÒ§6öäFV6öFR‡&W7öç6Ræ&öG’“°¢–b†FV6öFVB—2Ö’F‡&÷r7FFTW'&÷"‚tGFVæFæ6R&6¶VæB&W7öç6R–çfÆ–Bâr“°¢f–æÂ&W7VÇBÒÖÅ7G&–ærÆG–æÖ–3âæg&öÒ†FV6öFVB“°¢–b‡&W7VÇE²w7V66W72uÒÒG'VR’F‡&÷r7FFTW'&÷"‡&W7VÇE²vÖW76vRuÓòçFõ7G&–ær‚’óòtGFVæFæ6Rf–ÆVBâr“°¢&WGW&â&W7VÇC°¢Ð ¢gWGW&SÇfö–CâöÖ&²‚’7–æ2°¢–b…ö'W7’’&WGW&ã°¢f–æÂ–ÆöBÒ÷v–æF÷w5'6UW'6öå"…÷"çFW‡B“°¢–b‡–ÆöBÓÒçVÆÂ—²6WE7FFR‚‚“Óå÷7FGW3Òt–çfÆ–Bf–G–6'F†’"âr“²&WGW&ã²Ð¢f–æÂ÷&–v–âÒf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–C°¢6WE7FFR‚‚—µö'W7“×G'VS²öF—7Fæ6SÖçVÆÃ²÷7FGW3Òu66†ööÂ²u2fW&–g’†ò&††’âââs·Ò“°¢G'—°¢f–æÂ7F—fU&öf–ÆRÒv—B÷v–æF÷w47F—fU66†ööÅ&öf–ÆT–B‚“°¢f–æÂ6öæf–wW&VBÒv—B6VçG&Å66†ööÄ6Æ÷VBç6fVB‚“°¢–b†6öæf–wW&VE²vÖævVBuÓÓ×G'VRb`¢‡–ÆöE²vÖævVBuÒ×G'VRÇÂ–ÆöE²w66†ööÄ–BuÒÖ6öæf–wW&VE²w66†ööÄ–BuÒ’’°¢F‡&÷r7FFTW'&÷"‚uF†—2"&VÆöæw2Fòæ÷F†W"66†ööÂâGFVæFæ6R&Æö6¶VBâr“°¢Ð¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÖ÷&–v–â’F‡&÷r7FFTW'&÷"‚u66†ööÂ6†ævVBâ&V÷VâGFVæFæ6Râr“°¢f–æÂ%&öf–ÆRÒ–ÆöE²w66†ööÅ&öf–ÆT–BuÓòçFõ7G&–ær‚’çG&–Ò‚’óòrs°¢–b‡%&öf–ÆRæ—4æ÷DV×G’bb%&öf–ÆRÒ7F—fU&öf–ÆR—°¢F‡&÷r7FFTW'&÷"‚u–R"¶—6’Fö÷7&R66†ööÂ¶†’âGFVæFæ6R&Æö6¶VBâr“°¢Ð ¢f–æÂG—RÒ–ÆöE²wG—RuÓòçFõ7G&–ær‚’çG&–Ò‚’óòrs°¢f–æÂW'6öä–BÒ–ÆöE²wW'6öä–BuÓòçFõ7G&–ær‚’çG&–Ò‚’óòrs°¢f–æÂ%Fö¶VâÒ–ÆöE²vÆ–æµFö¶VâuÓòçFõ7G&–ær‚’çG&–Ò‚’óòrs°¢f–æÂ%fW'6–öâÒ–çBçG'•'6R‡–ÆöE²wbuÓòçFõ7G&–ær‚’óòrr’óò°¢–b‡W'6öä–Bæ—4V×G’’F‡&÷r7FFTW'&÷"‚u"W'6öâ”BÖ—76–ær†’âr“°¢–b‡%fW'6–öâÂ"ÇÂ%Fö¶Vâæ—4V×G’’°¢F‡&÷r7FFTW'&÷"‚töÆB÷Vç6fR"GFVæFæ6R¶RÆ—–RÆÆ÷vVBæ†’âæ–”B6&B"vVæW&FR¶&V–ââr“°¢Ð¢–b‡G—RÒw7GVFVçBrbbG—RÒwFV6†W"r’°¢F‡&÷r7FFTW'&÷"‚u"7GVFVçBõFV6†W"G—R–çfÆ–B†’âr“°¢Ð ¢f–æÂW'6öä6öÆÆV7F–öâÐ¢G—RÓÒwFV6†W"ròwFV6†W'5öF—&V7F÷'’r¢w7GVFVçG5öF—&V7F÷'’s°¢f–æÂW'6öäFö2Òv—Bf—&V&6Tf—&W7F÷&Ræ–ç7Fæ6P¢æ6öÆÆV7F–öâ‡W'6öä6öÆÆV7F–öâ¢æFö2‡W'6öä–B¢ævWB‚“°¢–b‚W'6öäFö2æW†—7G2’°¢F‡&÷r7FFTW'&÷"‚t—2"¶&V6÷&B7F—fR66†ööÂÖRæ†’Ö–Æâr“°¢Ð¢f–æÂ6fVEFö¶VâÒW'6öäFö2æFF‚“õ²vÖö&–ÆTÆ–æµFö¶VâuÓòçFõ7G&–ær‚’çG&–Ò‚’óòrs°¢–b‡6fVEFö¶Vâæ—4V×G’ÇÂ6fVEFö¶VâÒ%Fö¶Vâ’°¢F‡&÷r7FFTW'&÷"‚u"6V7W&—G’Fö¶VâÖF6‚æ†’‡Vâ”B6&B&VvVæW&FR¶&V–ââr“°¢Ð ¢f–æÂÆö6F–öâÒv—B÷v–æF÷w566†ööÄÆö6F–öäFF‚“°¢f–æÂ66†ööÄÆBÒF÷V&ÆRçG'•'6R†Æö6F–öå²vÆF—GVFRuÓòçFõ7G&–ær‚’óòrr“°¢f–æÂ66†ööÄÆærÒF÷V&ÆRçG'•'6R†Æö6F–öå²vÆöæv—GVFRuÓòçFõ7G&–ær‚’óòrr“°¢f–æÂ&F—W2Ò'6U66†ööÄGFVæFæ6U&F—W2†Æö6F–öå²w&F—W4ÖWFW'2uÒóò66†ööÄGFVæFæ6U&F—W4ÖWFW'2“°¢–b‡&F—W2ÓÒçVÆÂ’°¢F‡&÷r7FFTW'&÷"‚u66†ööÂ6WGF–æw2ÖRGFVæFæ6R&ævR#^(	3#ÖWG&R6fR¶&V–ââr“°¢Ð¢–b‡66†ööÄÆBÓÒçVÆÂÇÂ66†ööÄÆærÓÒçVÆÂ—°¢F‡&÷r7FFTW'&÷"‚u66†ööÂ6WGF–æw2ÖR66†ööÂÆö6F–öâ6fR¶&V–ââr“°¢Ð¢f–æÂ7W'&VçBÒv—B÷v–æF÷w47W'&VçE÷6—F–öâ‚“°¢f–æÂF—7Fæ6RÒ66†ööÄF—7Fæ6TÖWFW'2…66†ööÄÖ–â†7W'&VçBæÆF—GVFRÂ7W'&VçBæÆöæv—GVFR’Â66†ööÄÖ–â‡66†ööÄÆBÂ66†ööÄÆær’“°¢öF—7Fæ6RÒF—7Fæ6S°¢–b‚66†ööÄGFVæFæ6U÷6—F–öäÆÆ÷vVB…66†ööÄÖ–â‡66†ööÄÆBÂ66†ööÄÆær’À¢66†ööÄÖ–â†7W'&VçBæÆF—GVFRÂ7W'&VçBæÆöæv—GVFR’Â67W&7”ÖWFW'3¢7W'&VçBæ67W&7’Â&F—W4ÖWFW'3¢&F—W2’’°¢F‡&÷r7FFTW'&÷"‚tGFVæFæ6R&Æö6¶VC¢66†ööÂ6RG¶F—7Fæ6RçFõ7G&–æt4f—†VBƒ—ÖÒÂu267W&7’+G¶7W'&VçBæ67W&7’çFõ7G&–æt4f—†VBƒ—ÖÒâÆÆ÷vVBG·&F—W2çFõ7G&–æt4f—†VBƒ—ÖÒâ67W&FRu2Æö6F–öâÆV¶"&WG'’¶&V–ââr“°¢Ð ¢–b„f—&V&6Tf—&W7F÷&Ræ–ç7Fæ6Ræ7F—fU&öf–ÆT–BÖ÷&–v–â’F‡&÷r7FFTW'&÷"‚u66†ööÂ6†ævVBâ&V÷VâGFVæFæ6Râr“°¢ÖÅ7G&–ærÆG–æÖ–3â&öG“°¢–b‡G—RÓÒwFV6†W"r—°¢&öG“×°¢v7F–öâs¢vÖ&µ÷FV6†W%öGFVæFæ6RrÀ¢–b‡–ÆöE²vÖævVBuÓÓ×G'VR’w66†ööÄ–Bs§–ÆöE²w66†ööÄ–BuÒÀ¢wFV6†W$–Bs§W'6öäFö2æFF‚“õ²wFV6†W$–BuÒóòW'6öä–BÀ¢wFV6†W$æÖRs§W'6öäFö2æFF‚“õ²væÖRuÒóòrrÀ¢vÖöFRs¥öÖöFRÀ¢w6÷W&6Rs¢ut”äDõu5õ%ôtTôdTä4RrÀ¢vÖ&¶VD'’s¢uv–æF÷w2FÖ–ârÀ¢vFWf–6TÆF—GVFRs¦7W'&VçBæÆF—GVFRÀ¢vFWf–6TÆöæv—GVFRs¦7W'&VçBæÆöæv—GVFRÀ¢vF—7Fæ6TÖWFW'2s¦F—7Fæ6RÀ¢Ó°¢ÒVÇ6R–b‡G—RÓÒw7GVFVçBr—°¢&öG“×°¢v7F–öâs¢vÖ&µ÷7GVFVçEöGFVæFæ6RrÀ¢–b‡–ÆöE²vÖævVBuÓÓ×G'VR’w66†ööÄ–Bs§–ÆöE²w66†ööÄ–BuÒÀ¢w7GVFVçD–Bs§W'6öä–BÀ¢w7GVFVçDæÖRs§W'6öäFö2æFF‚“õ²væÖRuÒóòrrÀ¢w7GVFVçD6Æ72s§W'6öäFö2æFF‚“õ²v6Æ72uÒóòrrÀ¢w&öÆÄæòs§W'6öäFö2æFF‚“õ²w&öÆÄæòuÒóòrrÀ¢vÖöFRs¥öÖöFRÀ¢w6÷W&6Rs¢ut”äDõu5õ%ôtTôdTä4RrÀ¢vÖ&¶VD'’s¢uv–æF÷w2FÖ–ârÀ¢vFWf–6TÆF—GVFRs¦7W'&VçBæÆF—GVFRÀ¢vFWf–6TÆöæv—GVFRs¦7W'&VçBæÆöæv—GVFRÀ¢vF—7Fæ6TÖWFW'2s¦F—7Fæ6RÀ¢Ó°¢ÒVÇ6R°¢F‡&÷r7FFTW'&÷"‚u"7GVFVçBõFV6†W"G—R–çfÆ–B†’âr“°¢Ð¢f–æÂ&W7VÇCÖv—Bö6ÆÂ†&öG’“°¢–b‚Ö÷VçFVB’&WGW&ã°¢6WE7FFR‚‚“Óå÷7FGW3ÒrG·&W7VÇE²vÖW76vRuÒóòtGFVæFæ6RÖ&¶VBwÒ(
"G¶F—7Fæ6RçFõ7G&–æt4f—†VBƒ—ÖÒr“°¢÷"æ6ÆV"‚“°¢Ö6F6‚†R—°¢–b‚Ö÷VçFVB’&WGW&ã°¢6WE7FFR‚‚“Óå÷7FGW3ÖRçFõ7G&–ær‚’ç&WÆ6Tf—'7B‚t&B7FFS¢rÂrr’“°¢Öf–æÆÇ—°¢–b†Ö÷VçFVB’6WE7FFR‚‚“Óåö'W7“ÖfÇ6R“°¢Ð¢Ð ¢÷fW'&–FP¢v–FvWB'V–ÆB„'V–ÆD6öçFW‡B6öçFW‡B—µv–æF÷w4V&æ6RçvF6‚†6öçFW‡B“°¢&WGW&â66fföÆB€¢&6¶w&÷VæD6öÆ÷#¥v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc#C’’À¢&#¤&"‡F—FÆS¥FW‡B‡v–æF÷w5G"‚vGFVæFæ6Rr’’’À¢&öG“¤6VçFW"€¢6†–ÆC¤6öç7G&–æVD&÷‚€¢6öç7G&–çG3¦6öç7B&÷„6öç7G&–çG2†Ö…v–GFƒ£ƒ#’À¢6†–ÆC¤Æ—7Ef–Wr€¢FF–æs¦6öç7BVFvT–ç6WG2æÆÂƒ#’À¢6†–ÆG&Vã¥°¢6öçF–æW"€¢FF–æs¦6öç7BVFvT–ç6WG2æÆÂƒ‚’À¢FV6÷&F–öã¤&÷„FV6÷&F–öâ†6öÆ÷#¥v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc##’’Æ&÷&FW%&F—W3¤&÷&FW%&F—W2æ6—&7VÆ"ƒ‚’Æ&÷&FW#¤&÷&FW"æÆÂ†6öÆ÷#¥v–æF÷w4V&æ6Ræ÷WFÆ–æR†6öç7B6öÆ÷"ƒ„dcc”3$db’çv—F„÷6—G’‚ã"’’’’À¢6†–ÆC¤6öÇVÖâ†7&÷74†—4Æ–væÖVçC¤7&÷74†—4Æ–væÖVçBç7F'BÆ6†–ÆG&Vã¥°¢FW‡B‚u7GVFVçBòFV6†W""GFVæFæ6RrÇ7G–ÆS¥FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’ÆföçE6—¦S£#ÆföçEvV–v‡C¤föçEvV–v‡Bçs“’’À¢6öç7B6—¦VD&÷‚††V–v‡C£b’À¢FW‡B‚uU4""66ææW"6R66â¶&V–â–"FW‡B7FR¶&V–ââ7F—fR66†ööÂ–FVçF—G’²v–æF÷w2u266†ööÂ¶’6fVBGFVæFæ6R&ævRfW&–g’¶&VvârÇ7G–ÆS¥FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’Æ†V–v‡C£ãB’’À¢6öç7B6—¦VD&÷‚††V–v‡C£b’À¢6VvÖVçFVD'WGFöãÅ7G&–æsâ€¢6VvÖVçG3¢6öç7B°¢'WGFöå6VvÖVçB‡fÇVS¢vVçG'’rÆÆ&VÃ¥FW‡B‚tVçG'’r’Æ–6öã¤–6öâ„–6öç2æÆöv–å÷&÷VæFVB’’À¢'WGFöå6VvÖVçB‡fÇVS¢vW†—BrÆÆ&VÃ¥FW‡B‚tW†—Br’Æ–6öã¤–6öâ„–6öç2æÆöv÷WE÷&÷VæFVB’’À¢ÒÀ¢6VÆV7FVC§µöÖöFWÒÀ¢öå6VÆV7F–öä6†ævVC¢‡b“Óç6WE7FFR‚‚“ÓåöÖöFS×bæf—'7B’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C£B’À¢FW‡Df–VÆB€¢6öçG&öÆÆW#¥÷"À¢Ö–äÆ–æW3£2À¢Ö„Æ–æW3£bÀ¢WFöfö7W3§G'VRÀ¢FV6÷&F–öã¦6öç7B–çWDFV6÷&F–öâ†Æ&VÅFW‡C¢u66âò7FR”B6&B"rÇ&Vf—„–6öã¤–6öâ„–6öç2ç%ö6öFU÷66ææW%÷&÷VæFVB’’À¢öå7V&Ö—GFVC¢…ò“ÓåöÖ&²‚’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C£"’À¢6—¦VD&÷‚‡v–GFƒ¦F÷V&ÆRæ–æf–æ—G’Æ6†–ÆC¤f–ÆÆVD'WGFöâæ–6öâ†öå&W76VC¥ö'W7“öçVÆÃ¥öÖ&²Æ–6öã¥ö'W7“ò6—¦VD&÷‚‡v–GFƒ£bÆ†V–v‡C£bÆ6†–ÆC¤6—&7VÆ%&öw&W74–æF–6F÷"‡7G&ö¶Uv–GFƒ£"Æ6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FR’’“¦6öç7B–6öâ„–6öç2çfW&–f–VE÷&÷VæFVB’ÆÆ&VÃ¥FW‡B…ö'W7“òufW&–g––ærâââs¢ufW&–g’Æö6F–öâbÖ&²GFVæFæ6Rr’’’À¢6öç7B6—¦VD&÷‚††V–v‡C£"’À¢6öçF–æW"€¢v–GFƒ¦F÷V&ÆRæ–æf–æ—G’À¢FF–æs¦6öç7BVFvT–ç6WG2æÆÂƒ"’À¢FV6÷&F–öã¤&÷„FV6÷&F–öâ†6öÆ÷#¥v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dcc“b’’Æ&÷&FW%&F—W3¤&÷&FW%&F—W2æ6—&7VÆ"ƒ"’’À¢6†–ÆC¥FW‡B…÷7FGW2Ç7G–ÆS¥FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB…÷7FGW2çFôÆ÷vW$66R‚’æ6öçF–ç2‚v&Æö6¶VBr—ÇÅ÷7FGW2çFôÆ÷vW$66R‚’æ6öçF–ç2‚v–çfÆ–Br“ô6öÆ÷'2ç&VD66VçC¦6öç7B6öÆ÷"ƒ„dcC”R’’’’À¢’À¢Ò’À¢’À¢6öç7B6—¦VD&÷‚††V–v‡C£B’À¢FW‡B‚u6V7W&—G“¢"¶RæF"Æö6F–öâ†öæR6RGFVæFæ6R&÷fRæ†’†÷F’â7GVÂv–æF÷w2FWf–6Ru266†ööÂÆö6F–öâ6RF—7Fæ6R6Æ7VÆFR¶'F†’ârÇ7G–ÆS¥FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FS3‚’ÆföçE6—¦S£ãR’’À¢ÒÀ¢’À¢’À¢’À¢“°¢Ð§Ð ¦6Æ72v–æF÷w5FV×ÆFW567&VVâW‡FVæG27FFVÆW75v–FvWB°¢6öç7Bv–æF÷w5FV×ÆFW567&VVâ‡·7WW"æ¶W—Ò“°¢÷fW'&–FP¢v–FvWB'V–ÆB„'V–ÆD6öçFW‡B6öçFW‡B’²v–æF÷w4V&æ6RçvF6‚†6öçFW‡B“²&WGW&â6öç7B66†ööÄFö7VÖVçEFV×ÆFW567&VVâ‚“²Ð§Ð ¦6Æ72õv–æF÷w4ÖWG&–46&BW‡FVæG27FFVÆW75v–FvWG°¢6öç7Bõv–æF÷w4ÖWG&–46&B‡·&WV—&VBF†—2æ–6öâÇ&WV—&VBF†—2æÆ&VÂÇ&WV—&VBF†—2çfÇVRÇ&WV—&VBF†—2æ6öÆ÷'Ò“°¢f–æÂ–6öäFF–6öã²f–æÂ7G&–ærÆ&VÃ²f–æÂ7G&–ærfÇVS²f–æÂ6öÆ÷"6öÆ÷#°¢÷fW'&–FP¢v–FvWB'V–ÆB„'V–ÆD6öçFW‡B6öçFW‡B—²v–æF÷w4V&æ6RçvF6‚†6öçFW‡B“²&WGW&âW‡æFVB†6†–ÆC¤6öçF–æW"‡FF–æs¦6öç7BVFvT–ç6WG2æÆÂƒb’ÆFV6÷&F–öã¤&÷„FV6÷&F–öâ†6öÆ÷#¥v–æF÷w4V&æ6Ræ&6¶w&÷VæB†6öç7B6öÆ÷"ƒ„dc##’’Æ&÷&FW%&F—W3¤&÷&FW%&F—W2æ6—&7VÆ"ƒB’Æ&÷&FW#¤&÷&FW"æÆÂ†6öÆ÷#¦6öÆ÷"çv—F„÷6—G’‚ã‚’’’Æ6†–ÆC¥&÷r†6†–ÆG&Vã¥´–6öâ†–6öâÆ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öÆ÷"’Ç6—¦S£#‚’Æ6öç7B6—¦VD&÷‚‡v–GFƒ£"’Ä6öÇVÖâ†7&÷74†—4Æ–væÖVçC¤7&÷74†—4Æ–væÖVçBç7F'BÆ6†–ÆG&Vã¥µFW‡B†Æ&VÂÇ7G–ÆS¢FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¥v–æF÷w4V&æ6Ræf÷&Vw&÷VæB„6öÆ÷'2çv†—FSSB’ÆföçE6—¦S£’’Æ6öç7B6—¦VD&÷‚††V–v‡C£2’ÅFW‡B‡fÇVRÇ7G–ÆS¥FW‡E7G–ÆR†föçDfÖ–Ç“¢u6VvöRT’rÂ6öÆ÷#¢v–æF÷w4V&æ6Ræf÷&Vw&÷VæB†6öÆ÷"’ÆföçE6—¦S£‚ÆföçEvV–v‡C¤föçEvV–v‡Bçs“’•Ò•Ò’’“²Ð§Ð