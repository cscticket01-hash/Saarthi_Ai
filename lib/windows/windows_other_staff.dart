/// Teachers & Other Office Staff directory UI and persistence helpers.
import 'windows_admin_sidebar.dart';
import 'windows_gender_ratio.dart';
import 'windows_person_fields.dart';
import 'windows_person_profile_screen.dart';
import 'windows_employment_salary_profile.dart';
import 'windows_admin_security.dart';
import 'windows_school_identity.dart';
import 'windows_appearance.dart';
import '../shared/aadhaar_input_field.dart';
import '../shared/aadhaar_validator.dart';
import '../shared/india_address_fields.dart';
import 'windows_document_templates.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'windows_bulk_id_download.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../windows_local_firestore.dart';
import '../windows_sync_engine.dart';
import 'windows_school_image_cache.dart';
import '../windows_connect/school_drive_images.dart';
import '../windows_connect/central_school_cloud.dart';
import '../sync/school_qr_link.dart';

/// The existing payroll directory remains the single non-teacher staff source.
class OtherStaffDirectory {
  // Keep legacy role values readable without migrating historical records.
  static const roles = ['Office staff', 'Other staff'];
  static const legacyOtherRoles = ['Driver', 'Guard', 'Support staff', 'Other'];

  static String categoryFor(Map<String, dynamic> person) =>
      person['role'] == 'Office staff' ? 'Office staff' : 'Other staff';

  static String suggestedDesignation(Map<String, dynamic> person) {
    final designation = person['designation']?.toString().trim() ?? '';
    if (designation.isNotEmpty) return designation;
    final role = person['role']?.toString() ?? '';
    return legacyOtherRoles.contains(role) && role != 'Other' ? role : '';
  }
  static Future<void> _tail = Future<void>.value();
  static void requireSchool(String profile) {
    if (FirebaseFirestore.instance.activeProfileId != profile)
      throw StateError('School changed. Reopen Staff Directory.');
  }

  static Future<List<Map<String, dynamic>>> load(String profile) async {
    requireSchool(profile);
    final data =
        (await FirebaseFirestore.instance
                .collection('school_settings')
                .doc('staff_payroll_directory')
                .get())
            .data();
    requireSchool(profile);
    return (data?['staff'] as List? ?? [])
        .whereType<Map>()
        .map((s) => Map<String, dynamic>.from(s))
        .where((s) => s['deleted'] != true && s['_syncDeleted'] != true)
        .toList();
  }

  static Future<String> attendanceQr(String profile, String staffId) async {
    requireSchool(profile);
    final db = FirebaseFirestore.instance;
    final ref = db.collection('school_settings').doc('staff_payroll_directory');
    final before = await ref.get();
    requireSchool(profile);
    final rows = (before.data()?['staff'] as List? ?? [])
        .whereType<Map>().map((row) => Map<String,dynamic>.from(row)).toList();
    final matches = rows.where((row) => row['id'] == staffId).toList();
    if (matches.length != 1 || matches.single['active'] == false)
      throw StateError('Only one active staff record can receive an attendance QR.');
    final person = matches.single;
    final stable = person['mobileStableId']?.toString() ?? '';
    final generation = RegExp(r'^p-[a-f0-9]{32,64}$').hasMatch(stable)
        ? stable : SchoolPersonIdentity.newGeneration();
    var token = person['mobileLinkToken']?.toString() ?? '';
    if (!RegExp(r'^[A-Za-z0-9_-]{32,128}$').hasMatch(token)) {
      token = base64UrlEncode(List.generate(32, (_) => Random.secure().nextInt(256))).replaceAll('=', '');
    }
    if (generation != stable || token != person['mobileLinkToken'] || person['mobileIdentityVersion'] != 1) {
      final index = rows.indexWhere((row) => row['id'] == staffId);
      rows[index] = {...person, 'mobileStableId':generation, 'mobileLinkToken':token,
        'mobileIdentityVersion':1, 'mobileLinkUpdatedAt':DateTime.now().millisecondsSinceEpoch};
      requireSchool(profile);
      final batch = db.batch();
      batch.requireUnchanged(ref, before.data());
      batch.set(ref, {'staff':rows}, const SetOptions(merge:true));
      await batch.commit();
    }
    requireSchool(profile);
    final school = db.activeProfileIdentity['schoolSyncId']?.toString() ?? '';
    final connection = await CentralSchoolCloud.saved();
    requireSchool(profile);
    if (connection['managed'] != true || connection['schoolId'] != school ||
        connection['endpoint'] is! String) {
      throw StateError('Connect this school to its verified School Cloud before issuing a mobile attendance QR.');
    }
    final role = categoryFor(person) == 'Office staff' ? 'office_staff' : 'other_staff';
    return SchoolLink.encodeCompact({'managed':true, 'schoolId':school,
      'centralEndpoint':connection['endpoint'], 'type':role,
      'personId':generation, 'linkToken':token});
  }

  static Future<void> save(String profile, Map<String, dynamic> person) {
    final next = _tail.then((_) async {
      requireSchool(profile);
      final name = person['name']?.toString().trim() ?? '',
          employee = person['employeeId']?.toString().trim() ?? '';
      if (name.isEmpty ||
          name.length > 120 ||
          employee.isEmpty ||
          employee.length > 60 ||
          !(roles.contains(person['role']) ||
              legacyOtherRoles.contains(person['role'])))
        throw ArgumentError(
          'Name, unique Employee ID and staff category are required.',
        );
      final salaryRaw=person['salaryProfile'];
      if(salaryRaw is! Map)throw ArgumentError('Employment and salary details are required when adding staff.');
      final salaryProfile=Map<String,dynamic>.from(salaryRaw);
      final designation = person['designation']?.toString().trim() ?? '';
      if (categoryFor(person) == 'Other staff' && designation.isEmpty) {
        throw ArgumentError('Enter a designation for Other Staff.');
      }
      final directoryRef = FirebaseFirestore.instance.collection('school_settings').doc('staff_payroll_directory');
      final originalDirectory = (await directoryRef.get()).data();
      final people = (originalDirectory?['staff'] as List? ?? []).whereType<Map>()
          .map((s) => Map<String, dynamic>.from(s)).toList();
      final teachers = await FirebaseFirestore.instance
          .collection('teachers_directory')
          .get();
      requireSchool(profile);
      if (people.any(
            (p) =>
                p['deleted'] != true &&
                p['_syncDeleted'] != true &&
                p['id'] != person['id'] &&
                p['employeeId']?.toString().toLowerCase() ==
                    employee.toLowerCase(),
          ) ||
          teachers.docs.any(
            (d) =>
                d.data()['deleted'] != true &&
                d.data()['_syncDeleted'] != true &&
                (d.data()['teacherId'] ?? d.id).toString().toLowerCase() ==
                employee.toLowerCase(),
          ))
        throw StateError('This Employee ID is already assigned.');
      final id =
          person['id']?.toString() ??
          'staff:${SchoolPersonIdentity.newGeneration()}';
      final index = people.indexWhere((p) => p['id'] == id);
      final previous = index < 0 ? null : people[index];
      if (previous != null && (previous['employeeId']?.toString().trim() ?? '').isNotEmpty &&
          previous['employeeId'] != employee) {
        throw StateError('Existing Employee ID is permanent. Retain the original payroll identity.');
      }
      final cleanPerson=Map<String,dynamic>.from(person)..remove('salaryProfile');
      final record = {
        ...?previous,
        ...cleanPerson,
        if (previous?['mobileStableId'] != null) 'mobileStableId': previous!['mobileStableId']
        else if (index < 0) 'mobileStableId': SchoolPersonIdentity.newGeneration(),
        'id': id,
        'name': name,
        'employeeId': employee,
        'designation': designation,
        'joiningDate':WindowsEmploymentSalaryProfile.formatDate(WindowsEmploymentSalaryProfile.parseDate(salaryProfile['joiningDate'])!),
        'employmentType':salaryProfile['employmentType'],
        'contractEndDate':salaryProfile['contractEndDate'],
        'active': person['active'] != false,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      };
      if (index < 0)
        people.add(record);
      else
        people[index] = record;
      requireSchool(profile);
      final salaryRef=FirebaseFirestore.instance.collection('school_settings')
          .doc(WindowsEmploymentSalaryProfile.structureId(id));
      final oldSalary=(await salaryRef.get()).data();
      requireSchool(profile);
      if(oldSalary!=null&&oldSalary['staffId']!=id)throw StateError('Salary structure identity mismatch.');
      final batch = FirebaseFirestore.instance.batch();
      batch.requireUnchanged(directoryRef, originalDirectory);
      batch.requireUnchanged(salaryRef, oldSalary);
      batch.set(directoryRef, {'staff': people}, SetOptions(merge: true));
      batch.set(salaryRef,{...salaryProfile,'staffId':id,
        'updatedAt':DateTime.now().millisecondsSinceEpoch});
      await batch.commit();
    });
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }
}

class SchoolStaffDirectory extends StatefulWidget {
  const SchoolStaffDirectory({super.key, required this.teachers});
  final Widget teachers;
  @override
  State<SchoolStaffDirectory> createState() => _SchoolStaffDirectoryState();
}

class _SchoolStaffDirectoryState extends State<SchoolStaffDirectory> {
  late final String profile;
  String category = 'Teachers', search = '';
  List<Map<String, dynamic>> staff = [];
  final Map<String, String> _confirmedUids = {};
  Timer? _uidRetry;
  bool _checkingUids = false;
  String? error;
  @override
  void initState() {
    super.initState();
    profile = FirebaseFirestore.instance.activeProfileId;
    _load();
    _uidRetry = Timer.periodic(const Duration(minutes: 2), (_) {
      unawaited(_resolveUids());
    });
  }

  @override
  void dispose() {
    _uidRetry?.cancel();
    _staffSearchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final value = await OtherStaffDirectory.load(profile);
      if (mounted)
        setState(() {
          staff = value;
          error = null;
        });
      unawaited(_resolveUids());
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  Future<void> _resolveUids() async {
    if (!mounted || _checkingUids) return;
    final quotaUntil = WindowsSyncEngine.instance.providerQuotaRetryAt;
    if (quotaUntil != null && quotaUntil.isAfter(DateTime.now())) return;
    final pending = staff.where((person) {
      final generation = person['mobileStableId'];
      return generation is String &&
          RegExp(r'^p-[a-f0-9]{32,64}$').hasMatch(generation) &&
          !_confirmedUids.containsKey(generation);
    }).toList();
    if (pending.isEmpty) return;
    _checkingUids = true;
    CentralSchoolCloud? cloud;
    try {
      final db = FirebaseFirestore.instance;
      OtherStaffDirectory.requireSchool(profile);
      final school = db.activeProfileIdentity['schoolSyncId'];
      if (school is! String || school.isEmpty) return;
      final preferences = await SharedPreferences.getInstance();
      OtherStaffDirectory.requireSchool(profile);
      String cacheKey(Object? generation) => 'universalUid.staff.$school.$generation';
      final cached = <String, String>{};
      for (final person in pending) {
        final generation = person['mobileStableId'] as String;
        final uid = preferences.getString(cacheKey(generation));
        if (uid != null && uid.isNotEmpty) cached[generation] = uid;
      }
      if (!mounted) return;
      if (cached.isNotEmpty) {
        setState(() => _confirmedUids.addAll(cached));
        pending.removeWhere((person) => cached.containsKey(person['mobileStableId']));
      }
      pending.removeWhere((person) => person['active'] == false);
      if (pending.isEmpty) return;
      final saved = await CentralSchoolCloud.saved();
      OtherStaffDirectory.requireSchool(profile);
      if (saved['managed'] != true || saved['schoolId'] != school) return;
      cloud = CentralSchoolCloud(
        expectedSchoolId: school,
        endpoint: saved['endpoint'].toString(),
      );
      final token = await CentralSchoolCloud.firebaseToken();
      for (final person in pending.take(5)) {
        if (!mounted) break;
        OtherStaffDirectory.requireSchool(profile);
        final generation = person['mobileStableId'];
        try {
          final result = await cloud.api({
            'action': 'managed/live/uid-reserve',
            'schoolId': school,
            'liveProtocol': 1,
            'collection': 'staff_payroll_directory',
            'id': person['id'],
            'generation': generation,
          }, token: token);
          OtherStaffDirectory.requireSchool(profile);
          final uid = result['universalUid'];
          if (mounted && result['success'] == true &&
              result['schoolId'] == school && result['uidProtocol'] == 1 &&
              result['personId'] == generation &&
              result['reservationId'] == 'universal_uid_v1_$generation' &&
              uid is String && uid.trim().isNotEmpty) {
            setState(() => _confirmedUids[generation as String] = uid);
            await preferences.setString(cacheKey(generation), uid);
          }
        } on CentralCloudException catch (error) {
          if (error.diagnosticCode != 'UID_OWNER_CHANGED') break;
        }
      }
    } catch (error) {
      debugPrint('Staff UID confirmation deferred: $error');
    } finally {
      cloud?.close();
      _checkingUids = false;
    }
  }

  String _uidLabel(Map<String, dynamic> person) {
    final generation = person['mobileStableId'];
    return _confirmedUids[generation] ??
        (person['active'] != false && generation is String &&
            RegExp(r'^p-[a-f0-9]{32,64}$').hasMatch(generation)
            ? 'UID Pending' : '');
  }

  Future<void> _idCard(Map<String, dynamic> person) async {
    try {
      OtherStaffDirectory.requireSchool(profile);
      if (!mounted) return;
      await WindowsDocumentTemplates.previewNativePerson(context,'otherStaffId', {
        ...person,
        'contact': person['mobile'] ?? '',
        'rollNo': person['employeeId'] ?? '',
      },filename:'staff-id.pdf');
      OtherStaffDirectory.requireSchool(profile);
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _attendanceQr(Map<String,dynamic> person) async {
    try {
      OtherStaffDirectory.requireSchool(profile);
      final qr = await OtherStaffDirectory.attendanceQr(profile, person['id'].toString());
      if (!mounted) return;
      await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(
        title:Text('${OtherStaffDirectory.categoryFor(person)} • Mobile attendance'),
        content:SizedBox(width:320,child:Column(mainAxisSize:MainAxisSize.min,children:[
          QrImageView(data:qr,size:230,backgroundColor:Colors.white,padding:const EdgeInsets.all(10)),
          const SizedBox(height:12),
          Text(person['name']?.toString() ?? '',style:const TextStyle(fontWeight:FontWeight.bold)),
          Text('Employee ID: ${person['employeeId'] ?? person['id']}'),
          const Text('Scan this QR in the Vidya Saarthi mobile app. Keep it private; it authorizes this staff account.'),
        ])),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))],
      ));
    } catch(e) {
      if(mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:Text(e.toString().replaceFirst('Bad state: ',''))));
    }
  }

  Future<void> _edit([Map<String, dynamic>? existing]) async {
    final oldSalary=existing==null?null:(await FirebaseFirestore.instance.collection('school_settings')
        .doc(WindowsEmploymentSalaryProfile.structureId(existing['id'].toString())).get()).data();
    OtherStaffDirectory.requireSchool(profile);
    final existingJoining=existing?['joiningDate']?.toString().trim()??'';
    final joinedDefault=WindowsEmploymentSalaryProfile.parseDate(existingJoining)??DateTime.now();
    final defaultIncrement=DateTime(joinedDefault.year+1,joinedDefault.month,joinedDefault.day);
    final name = TextEditingController(
          text: existing?['name']?.toString() ?? '',
        ),
        employee = TextEditingController(
          text: existing?['employeeId']?.toString() ?? '',
        ),
        department = TextEditingController(
          text: existing == null
              ? ''
              : OtherStaffDirectory.suggestedDesignation(existing),
        ),
        mobile = TextEditingController(
          text: existing?['mobile']?.toString() ?? '',
        ),
        email = TextEditingController(
          text: (existing?['email'] ?? existing?['emailAddress'] ?? '').toString(),
        ),
        joining = TextEditingController(
          text: existingJoining.isNotEmpty
              ? (WindowsEmploymentSalaryProfile.parseDate(existingJoining)==null ? existingJoining : WindowsEmploymentSalaryProfile.formatDate(WindowsEmploymentSalaryProfile.parseDate(existingJoining)!))
              : WindowsEmploymentSalaryProfile.formatDate(joinedDefault),
        );
    final birth = TextEditingController(text: existing?['dateOfBirth']?.toString() ?? '');
    final fatherName = TextEditingController(text: (existing?['fatherName'] ?? existing?['parentName'] ?? '').toString());
    final pinCode = TextEditingController(text: (existing?['pinCode'] ?? existing?['pin'] ?? existing?['pincode'] ?? '').toString());
    final address = TextEditingController(text: existing?['address']?.toString() ?? '');
    final country = TextEditingController(text: existing?['country']?.toString().trim().isNotEmpty == true ? existing!['country'].toString() : 'India');
    final state = TextEditingController(text: existing?['state']?.toString() ?? '');
    final district = TextEditingController(text: existing?['district']?.toString() ?? '');
    final religion = TextEditingController(text: existing?['religion']?.toString() ?? '');
    final caste = TextEditingController(text: existing?['caste']?.toString() ?? '');
    final aadhaar = TextEditingController(text: existing?['aadhaarNumber']?.toString() ?? '');
    final pan = TextEditingController(text: existing?['panNumber']?.toString() ?? '');
    final contractEnd=TextEditingController(text:WindowsEmploymentSalaryProfile.parseDate(oldSalary?['contractEndDate'])==null?'':WindowsEmploymentSalaryProfile.formatDate(WindowsEmploymentSalaryProfile.parseDate(oldSalary?['contractEndDate'])!));
    final basic=TextEditingController(text:oldSalary?['basicPaise'] is int?WindowsEmploymentSalaryProfile.formatPaise(oldSalary!['basicPaise'] as int):'');
    final allowance=TextEditingController(text:oldSalary?['allowancePaise'] is int?WindowsEmploymentSalaryProfile.formatPaise(oldSalary!['allowancePaise'] as int):'0');
    final recurringDeduction=TextEditingController(text:oldSalary?['deductionPaise'] is int?WindowsEmploymentSalaryProfile.formatPaise(oldSalary!['deductionPaise'] as int):'0');
    final incrementValue=TextEditingController(text:oldSalary?['incrementType']=='Fixed Amount'
      ?WindowsEmploymentSalaryProfile.formatPaise((oldSalary?['incrementAmountPaise'] as num?)?.toInt()??0)
      :oldSalary?['incrementType']=='Percentage'?(((oldSalary?['incrementPercentBps'] as num?)?.toInt()??1000)/100).toStringAsFixed(2):'10');
    final firstIncrement=TextEditingController(text:WindowsEmploymentSalaryProfile.parseDate(oldSalary?['firstIncrementDate'])==null
      ?WindowsEmploymentSalaryProfile.formatDate(defaultIncrement)
      :WindowsEmploymentSalaryProfile.formatDate(WindowsEmploymentSalaryProfile.parseDate(oldSalary?['firstIncrementDate'])!));
    var employmentType='';
    try{employmentType=WindowsEmploymentSalaryProfile.normalizeEmploymentType(oldSalary?['employmentType']?.toString()??'');}catch(_){}
    var incrementType='';
    try{incrementType=WindowsEmploymentSalaryProfile.normalizeIncrementType(oldSalary?['incrementType']?.toString()??'');}catch(_){}
    var role = existing?['role']?.toString() ?? category,
        active = existing?['active'] != false;
    if (!OtherStaffDirectory.roles.contains(role) &&
        !OtherStaffDirectory.legacyOtherRoles.contains(role)) {
      role = 'Other staff';
    }
    var photo = existing?['photoUrl']?.toString() ?? '', saving = false;
    var gender = windowsNormalizeGender(existing?['gender']);
    String? problem;
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => PopScope(
          canPop: !saving,
          child: AlertDialog(
            backgroundColor: WindowsAppearance.background(const Color(0xFF1F2C34)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            titlePadding: const EdgeInsets.fromLTRB(22, 16, 22, 8),
            contentPadding: const EdgeInsets.fromLTRB(22, 8, 22, 10),
            actionsPadding: const EdgeInsets.fromLTRB(22, 4, 22, 16),
            title: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: WindowsAppearance.background(const Color(0xFF10191F)),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: photo.isNotEmpty
                          ? const Color(0xFF00A884)
                          : WindowsAppearance.outline(Colors.white).withValues(alpha: 0.22),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: photo.isNotEmpty
                      ? schoolNetworkImage(photo, width: 52, height: 52, fit: BoxFit.cover)
                      : Icon(Icons.person_outline_rounded, color: WindowsAppearance.foreground(Colors.white54), size: 26),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.person_add_alt_1, color: WindowsAppearance.primary, size: 20),
                          const SizedBox(width: 8),
                          Text(
                            existing == null ? 'Add New Staff' : 'Edit Staff',
                            style: TextStyle(
                              fontFamily: 'Segoe UI',
                              color: WindowsAppearance.foreground(Colors.white),
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        photo.isNotEmpty ? 'Staff portrait ready' : 'Staff photo (optional)',
                        style: TextStyle(
                          fontFamily: 'Segoe UI',
                          color: WindowsAppearance.foreground(Colors.white54),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: saving
                      ? null
                      : () async {
                          try {
                            final file = await ImagePicker().pickImage(
                              source: ImageSource.gallery,
                              maxWidth: 600,
                              imageQuality: 80,
                            );
                            if (file == null) return;
                            final bytes = await file.readAsBytes();
                            OtherStaffDirectory.requireSchool(profile);
                            if (bytes.length > 5 * 1024 * 1024)
                              throw StateError(
                                'Select a photo smaller than 5 MB.',
                              );
                            if (ctx.mounted)
                              setD(
                                () => photo =
                                    WindowsSchoolImageCache.dataUrl(bytes),
                              );
                          } catch (e) {
                            if (ctx.mounted) setD(() => problem = '$e');
                          }
                        },
                  icon: Icon(photo.isNotEmpty ? Icons.check_circle : Icons.photo_camera_outlined, size: 17),
                  label: Text(photo.isEmpty ? 'Upload Photo' : 'Photo Selected'),
                ),
              ],
            ),
            content: SizedBox(
              width: 1020,
              child: Theme(
                data: Theme.of(ctx).copyWith(
                  inputDecorationTheme: InputDecorationTheme(
                    filled: true,
                    fillColor: WindowsAppearance.background(const Color(0xFF10191F)),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.22)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: WindowsAppearance.primary, width: 1.5),
                    ),
                  ),
                ),
                child: IndiaAddressFields(
                  country: country,
                  state: state,
                  district: district,
                  enabled: !saving,
                  builder: (countryField, stateField, districtField, helperText) => SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  TextField(
                                    controller: name,
                                    inputFormatters: const [UpperCaseTextFormatter()],
                                    decoration: const InputDecoration(labelText: 'Staff Full Name *'),
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Builder(
                                          builder: (context) {
                                            const baseDesignations = <String>[
                                              'Office Staff',
                                              'Other Staff',
                                              'Driver',
                                              'Peon',
                                              'Guard',
                                              'Support Staff',
                                              'Other',
                                            ];
                                            final currentDesig = department.text.trim();
                                            final matched = baseDesignations.firstWhere(
                                              (d) => d.toLowerCase() == currentDesig.toLowerCase(),
                                              orElse: () => '',
                                            );
                                            final options = <String>[
                                              ...baseDesignations,
                                              if (currentDesig.isNotEmpty && matched.isEmpty) currentDesig,
                                            ];
                                            final selectedVal = matched.isNotEmpty
                                                ? matched
                                                : (currentDesig.isNotEmpty ? currentDesig : null);
                                            return DropdownButtonFormField<String>(
                                              isExpanded: true,
                                              initialValue: selectedVal,
                                              decoration: const InputDecoration(labelText: 'Designation *'),
                                              hint: const Text('Select'),
                                              items: [
                                                for (final d in options)
                                                  DropdownMenuItem(value: d, child: Text(d)),
                                              ],
                                              onChanged: saving
                                                  ? null
                                                  : (v) {
                                                      if (v == null) return;
                                                      setD(() {
                                                        department.text = v.toUpperCase();
                                                        role = v == 'Office Staff'
                                                            ? 'Office staff'
                                                            : 'Other staff';
                                                      });
                                                    },
                                            );
                                          },
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: TextField(
                                          controller: pinCode,
                                          keyboardType: TextInputType.number,
                                          inputFormatters: postalPinInputFormatters,
                                          decoration: const InputDecoration(labelText: 'PIN Code (6 digits)'),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  TextField(
                                    controller: address,
                                    inputFormatters: const [TitleCaseAddressFormatter()],
                                    decoration: const InputDecoration(labelText: 'Address'),
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: DropdownButtonFormField<String>(
                                          isExpanded: true,
                                          initialValue: const ['Hindu', 'Muslim', 'Christian', 'Sikh', 'Buddhist', 'Jain', 'Other'].contains(religion.text.trim())
                                              ? religion.text.trim()
                                              : null,
                                          decoration: const InputDecoration(labelText: 'Religion'),
                                          items: [
                                            for (final r in ['Hindu', 'Muslim', 'Christian', 'Sikh', 'Buddhist', 'Jain', 'Other'])
                                              DropdownMenuItem(value: r, child: Text(r)),
                                          ],
                                          onChanged: saving ? null : (v) => setD(() => religion.text = v ?? ''),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: DropdownButtonFormField<String>(
                                          isExpanded: true,
                                          initialValue: const ['General', 'OBC', 'SC', 'ST', 'EWS', 'Other'].contains(caste.text.trim())
                                              ? caste.text.trim()
                                              : null,
                                          decoration: const InputDecoration(labelText: 'Caste'),
                                          items: [
                                            for (final c in ['General', 'OBC', 'SC', 'ST', 'EWS', 'Other'])
                                              DropdownMenuItem(value: c, child: Text(c)),
                                          ],
                                          onChanged: saving ? null : (v) => setD(() => caste.text = v ?? ''),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  WindowsDateOfBirthField(
                                    controller: joining,
                                    isBirthDate: false,
                                    enabled: !saving,
                                    decoration: const InputDecoration(labelText: 'Joining Date *'),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  TextField(
                                    controller: fatherName,
                                    inputFormatters: const [UpperCaseTextFormatter()],
                                    decoration: const InputDecoration(labelText: 'Father Name'),
                                  ),
                                  const SizedBox(height: 10),
                                  TextField(
                                    controller: mobile,
                                    keyboardType: TextInputType.phone,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.digitsOnly,
                                      LengthLimitingTextInputFormatter(10),
                                    ],
                                    decoration: const InputDecoration(labelText: 'Mobile (10 digits)'),
                                  ),
                                  const SizedBox(height: 10),
                                  TextField(
                                    controller: email,
                                    keyboardType: TextInputType.emailAddress,
                                    decoration: const InputDecoration(labelText: 'Email Address (for OTP)'),
                                  ),
                                  const SizedBox(height: 10),
                                  AadhaarInputField(
                                    controller: aadhaar,
                                    decorationBuilder: (err, valid) => InputDecoration(
                                      labelText: 'Aadhaar Number',
                                      errorText: err,
                                      suffixIcon: valid
                                          ? const Icon(Icons.verified_outlined, color: Color(0xFF00D9A5), size: 18)
                                          : null,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  TextField(
                                    controller: pan,
                                    inputFormatters: [
                                      const UpperCaseTextFormatter(),
                                      FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')),
                                      LengthLimitingTextInputFormatter(10),
                                    ],
                                    decoration: const InputDecoration(labelText: 'PAN Number'),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  WindowsDateOfBirthField(controller: birth, enabled: !saving),
                                  const SizedBox(height: 10),
                                  WindowsGenderDropdownField(
                                    value: gender,
                                    enabled: !saving,
                                    onChanged: (v) => setD(() => gender = v),
                                  ),
                                  const SizedBox(height: 10),
                                  countryField,
                                  const SizedBox(height: 10),
                                  stateField,
                                  const SizedBox(height: 10),
                                  districtField,
                                  if (helperText != null) ...[
                                    const SizedBox(height: 6),
                                    Align(
                                      alignment: Alignment.centerLeft,
                                      child: Text(helperText, style: TextStyle(fontFamily: 'Segoe UI', fontSize: 11, color: WindowsAppearance.foreground(Colors.white54))),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: WindowsAppearance.background(const Color(0xFF10191F)),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.14)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Text('Employment & Salary Details *', style: TextStyle(fontWeight: FontWeight.w800)),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: DropdownButtonFormField<String>(
                                      isExpanded: true,
                                      value: employmentType.isEmpty ? null : employmentType,
                                      decoration: const InputDecoration(labelText: 'Employment Type *'),
                                      hint: const Text('Select employment type'),
                                      items: const [
                                        DropdownMenuItem(value: 'Permanent', child: Text('Permanent')),
                                        DropdownMenuItem(value: 'Contractual', child: Text('Contractual')),
                                        DropdownMenuItem(value: 'Guest', child: Text('Guest')),
                                      ],
                                      onChanged: saving ? null : (v) => setD(() => employmentType = v ?? employmentType),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: TextField(
                                      controller: basic,
                                      enabled: !saving,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      decoration: const InputDecoration(labelText: 'Fixed Monthly Salary (₹) *'),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: DropdownButtonFormField<String>(
                                      isExpanded: true,
                                      value: incrementType.isEmpty ? null : incrementType,
                                      decoration: const InputDecoration(labelText: 'Yearly Increment Policy *'),
                                      hint: const Text('Select increment policy'),
                                      items: const [
                                        DropdownMenuItem(value: 'Percentage', child: Text('Percentage')),
                                        DropdownMenuItem(value: 'Fixed Amount', child: Text('Fixed Amount')),
                                        DropdownMenuItem(value: 'No Increment', child: Text('No Increment')),
                                      ],
                                      onChanged: saving ? null : (v) => setD(() {
                                        incrementType = v ?? incrementType;
                                        incrementValue.text = incrementType == 'Percentage' ? '10' : '';
                                      }),
                                    ),
                                  ),
                                ],
                              ),
                              if ((employmentType.isNotEmpty && employmentType != 'Permanent') ||
                                  (incrementType.isNotEmpty && incrementType != 'No Increment')) ...[
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    if (employmentType.isNotEmpty && employmentType != 'Permanent') ...[
                                      Expanded(
                                        child: WindowsDateOfBirthField(
                                          controller: contractEnd,
                                          isBirthDate: false,
                                          enabled: !saving,
                                          decoration: const InputDecoration(labelText: 'Contract End Date *'),
                                        ),
                                      ),
                                      if (incrementType.isNotEmpty && incrementType != 'No Increment')
                                        const SizedBox(width: 12),
                                    ],
                                    if (incrementType.isNotEmpty && incrementType != 'No Increment') ...[
                                      Expanded(
                                        child: TextField(
                                          controller: incrementValue,
                                          enabled: !saving,
                                          keyboardType: incrementType == 'Percentage'
                                              ? TextInputType.number
                                              : const TextInputType.numberWithOptions(decimal: true),
                                          inputFormatters: incrementType == 'Percentage'
                                              ? [
                                                  FilteringTextInputFormatter.digitsOnly,
                                                  LengthLimitingTextInputFormatter(3),
                                                ]
                                              : null,
                                          decoration: InputDecoration(
                                            labelText: incrementType == 'Percentage' ? 'Yearly Increment (%) *' : 'Yearly Increment Amount (₹) *',
                                            suffixText: incrementType == 'Percentage' ? '%' : null,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: WindowsDateOfBirthField(
                                          controller: firstIncrement,
                                          isBirthDate: false,
                                          enabled: !saving,
                                          decoration: const InputDecoration(labelText: 'First Increment Date *'),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (problem != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            problem!,
                            style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.orangeAccent)),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        setD(() => saving = true);
                        try {
                          final cleanMobile = mobile.text.trim();
                          if (cleanMobile.isNotEmpty && cleanMobile.length != 10) {
                            throw const FormatException('Mobile number must be exactly 10 digits.');
                          }
                          final datesProblem = validateTeacherOptionalFields(email: email.text.trim(), birthDate: birth.text, joiningDate: joining.text, previous: existing);
                          if (datesProblem != null) throw FormatException(datesProblem);
                          final aadhaarText = aadhaar.text.trim();
                          if (aadhaarText.isNotEmpty && !AadhaarValidator.isValid(aadhaarText)) {
                            throw const FormatException('Enter a valid 12-digit Aadhaar Number.');
                          }
                          final panText = pan.text.trim().toUpperCase();
                          if (panText.isNotEmpty && !RegExp(r'^[A-Z]{5}[0-9]{4}[A-Z]$').hasMatch(panText)) {
                            throw const FormatException('Enter a valid 10-character PAN Number (e.g. ABCDE1234F).');
                          }
                          if(existing != null && existing['active'] != false && !active) {
                            final approved=await requestWindowsAdminApproval(ctx,
                              scope:'protected-settings',
                              target:'school_settings/staff_payroll_directory/${existing['id']}');
                            if(approved==null) {
                              if(ctx.mounted)setD(() => saving=false);
                              return;
                            }
                            await WindowsAdminSecurity.consumeApproval(
                              token:approved,scope:'protected-settings',
                              target:'school_settings/staff_payroll_directory/${existing['id']}');
                          }
                          final salaryProfile=WindowsEmploymentSalaryProfile.build(
                            staffId:existing?['id']?.toString()??'pending-staff',
                            employmentType:employmentType,joiningDate:joining.text,
                            contractEndDate:contractEnd.text,
                            basicPaise:WindowsEmploymentSalaryProfile.moneyPaise(basic.text),
                            allowancePaise:WindowsEmploymentSalaryProfile.moneyPaise(allowance.text),
                            deductionPaise:WindowsEmploymentSalaryProfile.moneyPaise(recurringDeduction.text),
                            incrementType:incrementType,incrementValue:incrementValue.text,
                            firstIncrementDate:firstIncrement.text,
                          );
                          if(existing!=null){
                            const salaryKeys=['employmentType','joiningDate','contractEndDate','basicPaise',
                              'allowancePaise','deductionPaise','incrementType','incrementPercentBps',
                              'incrementAmountPaise','firstIncrementDate'];
                            final salaryChanged=oldSalary==null||salaryKeys.any((key)=>oldSalary[key]!=salaryProfile[key]);
                            if(salaryChanged){
                              final target='school_settings/${WindowsEmploymentSalaryProfile.structureId(existing['id'].toString())}';
                              final approved=await requestWindowsAdminApproval(ctx,scope:'protected-settings',target:target);
                              if(approved==null){if(ctx.mounted)setD(()=>saving=false);return;}
                              await WindowsAdminSecurity.consumeApproval(token:approved,scope:'protected-settings',target:target);
                            }
                          }
                          final internalEmployeeId = employee.text.trim().isNotEmpty
                              ? employee.text.trim()
                              : (existing?['employeeId']?.toString().trim().isNotEmpty == true
                                  ? existing!['employeeId'].toString().trim()
                                  : 'STF-${DateTime.now().millisecondsSinceEpoch}');
                          await OtherStaffDirectory.save(profile, {
                            ...?existing,
                            'salaryProfile':salaryProfile,
                            'name': name.text,
                            if (fatherName.text.trim().isNotEmpty) 'fatherName': toUpperPersonField(fatherName.text),
                            if (pinCode.text.trim().isNotEmpty) 'pinCode': pinCode.text.trim(),
                            if (gender.isNotEmpty) 'gender': gender,
                            'employeeId': internalEmployeeId,
                            'role': role,
                            'designation': department.text,
                            'mobile': mobile.text,
                            'email': email.text.trim(),
                            'joiningDate': joining.text,
                            'dateOfBirth': birth.text.trim(),
                            'address': address.text.trim(),
                            'country': country.text.trim(),
                            'state': state.text.trim(),
                            'district': district.text.trim(),
                            'basicSalary': basic.text.trim(),
                            'incrementType': incrementType,
                            if (incrementValue.text.trim().isNotEmpty) 'incrementValue': incrementValue.text.trim(),
                            if (firstIncrement.text.trim().isNotEmpty) 'firstIncrementDate': firstIncrement.text.trim(),
                            if (contractEnd.text.trim().isNotEmpty) 'contractEndDate': contractEnd.text.trim(),
                            if (religion.text.trim().isNotEmpty) 'religion': religion.text.trim(),
                            if (caste.text.trim().isNotEmpty) 'caste': caste.text.trim(),
                            if (aadhaarText.isNotEmpty) 'aadhaarNumber': aadhaarText,
                            if (panText.isNotEmpty) 'panNumber': panText,
                            'active': active,
                            'photoUrl': photo,
                          });
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        } catch (e) {
                          if (ctx.mounted)
                            setD(() {
                              saving = false;
                              problem = '$e';
                            });
                        }
                      },
                child: Text(saving ? 'Saving…' : 'Save'),
              ),
            ],
          ),
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 250));
    for (final c in [name, employee, department, mobile, email, joining, birth, address, country, state, district, religion, caste, aadhaar, pan, contractEnd, basic, allowance, recurringDeduction, incrementValue, firstIncrement]) c.dispose();
    if (changed == true && mounted) await _load();
  }

  String _staffFilter = 'All';
  final TextEditingController _staffSearchController = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final query = _staffSearchController.text.trim().toLowerCase();
    final visibleStaff = staff.where((p) {
      if (p['deleted'] == true || p['_syncDeleted'] == true) return false;
      final status = (p['status'] ?? '').toString().trim().toLowerCase();
      if (_staffFilter == 'Active' && (p['active'] == false || status == 'on leave')) return false;
      if (_staffFilter == 'On Leave' && status != 'on leave') return false;
      if (_staffFilter == 'Inactive' && p['active'] != false) return false;
      if (query.isEmpty) return true;
      final name = (p['name'] ?? '').toString().toLowerCase();
      final desig = OtherStaffDirectory.suggestedDesignation(p).toLowerCase();
      final cat = OtherStaffDirectory.categoryFor(p).toLowerCase();
      return name.contains(query) || desig.contains(query) || cat.contains(query);
    }).toList();
    return Scaffold(
    appBar: AppBar(
      automaticallyImplyLeading: windowsAdminLeadingButton(context) == null,
      leadingWidth: windowsAdminLeadingButton(context) != null ? 64 : null,
      leading: windowsAdminLeadingButton(context),
      title: const Text('Teachers & Other Staff'),
    ),
    body: Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final r in const ['Teachers', 'Other Office Staff'])
                Padding(
                  padding: const EdgeInsets.all(6),
                  child: ChoiceChip(
                    label: Text(r),
                    selected: category == r,
                    onSelected: (_) => setState(() => category = r),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: category == 'Teachers' ? 0 : 1,
            children: [
              widget.teachers,
              Column(
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                      color: WindowsAppearance.background(const Color(0xFF111B21)),
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        runSpacing: 10,
                        children: [
                          Wrap(
                            spacing: 7,
                            runSpacing: 7,
                            children: [
                              for (final f in const ['All', 'Active', 'On Leave', 'Inactive'])
                                ChoiceChip(
                                  label: Text(f),
                                  selected: _staffFilter == f,
                                  selectedColor: WindowsAppearance.background(Colors.purpleAccent),
                                  backgroundColor: WindowsAppearance.background(const Color(0xFF172229)),
                                  labelStyle: TextStyle(
                                    fontFamily: 'Segoe UI',
                                    color: _staffFilter == f
                                        ? WindowsAppearance.resolve(Colors.white)
                                        : WindowsAppearance.foreground(Colors.white54),
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  onSelected: (_) => setState(() => _staffFilter = f),
                                ),
                            ],
                          ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 38),
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                ),
                                onPressed: () {
                                  final rows = staff.where((p) =>
                                      p['active'] != false &&
                                      p['deleted'] != true &&
                                      p['_syncDeleted'] != true).toList();
                                  WindowsBulkIdDownloader.download(
                                    context,
                                    kind: 'otherStaffId',
                                    title: 'Download Other Office Staff ID Cards',
                                    rows: rows,
                                    defaultFilename: 'Other_Office_Staff_ID_Cards.pdf',
                                    buildQr: (row) => OtherStaffDirectory.attendanceQr(
                                      profile,
                                      row['id']?.toString() ?? '',
                                    ),
                                  );
                                },
                                icon: const Icon(Icons.badge_outlined, size: 18),
                                label: const Text('Bulk ID Cards'),
                              ),
                              ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  minimumSize: const Size(0, 38),
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                  backgroundColor: WindowsAppearance.primary,
                                  foregroundColor: WindowsAppearance.onPrimary,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(11),
                                  ),
                                ),
                                onPressed: () => _edit(),
                                icon: const Icon(Icons.person_add_alt_1_rounded, size: 18),
                                label: const Text(
                                  'Add Staff',
                                  style: TextStyle(
                                    fontFamily: 'Segoe UI',
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        child: Text(error!, style: TextStyle(color: WindowsAppearance.foreground(Colors.redAccent))),
                      ),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final wide = constraints.maxWidth >= 880;
                          final ratioCard = WindowsGenderRatioCard(
                            records: staff,
                            title: 'Gender Ratio',
                            subtitle: '',
                            compact: true,
                          );
                          final listView = ListView(
                            padding: EdgeInsets.all(wide ? 0 : 14),
                            children: [
                          for (final person in visibleStaff)
                            Material(
                              color: Colors.transparent,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => WindowsPersonProfileScreen(
                                        kind: WindowsPersonProfileKind.staff,
                                        personId: person['id']?.toString() ?? '',
                                        personData: person,
                                        onBuildQr: () => OtherStaffDirectory.attendanceQr(
                                          profile,
                                          person['id']?.toString() ?? '',
                                        ),
                                        onShowAttendanceQr: person['active'] == false
                                            ? null
                                            : () => _attendanceQr(person),
                                      ),
                                    ),
                                  );
                                },
                                child: Container(
                                  margin: const EdgeInsets.only(bottom: 10),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: WindowsAppearance.background(const Color(0xFF111B21)),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.22),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 52,
                                        height: 52,
                                        padding: const EdgeInsets.all(2),
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: WindowsAppearance.outline(Colors.purpleAccent),
                                            width: 1.5,
                                          ),
                                        ),
                                        child: ClipOval(
                                          child: (person['photoUrl']?.toString().isNotEmpty ?? false)
                                              ? schoolNetworkImage(
                                                  person['photoUrl'],
                                                  width: 48,
                                                  height: 48,
                                                  fit: BoxFit.cover,
                                                )
                                              : Container(
                                                  color: WindowsAppearance.primary.withValues(alpha: 0.16),
                                                  child: Icon(Icons.person, color: WindowsAppearance.primary),
                                                ),
                                        ),
                                      ),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              person['name']?.toString() ?? '',
                                              style: TextStyle(
                                                fontFamily: 'Segoe UI',
                                                color: WindowsAppearance.foreground(Colors.white),
                                                fontWeight: FontWeight.w800,
                                                fontSize: 15,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            const SizedBox(height: 3),
                                            Text(
                                              OtherStaffDirectory.suggestedDesignation(person).isNotEmpty
                                                  ? OtherStaffDirectory.suggestedDesignation(person)
                                                  : OtherStaffDirectory.categoryFor(person),
                                              style: TextStyle(
                                                fontFamily: 'Segoe UI',
                                                color: WindowsAppearance.foreground(Colors.white60),
                                                fontSize: 12,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ],
                                        ),
                                      ),
                                      Icon(
                                        Icons.chevron_right_rounded,
                                        color: WindowsAppearance.foreground(Colors.white54),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                          if (wide) {
                            return Padding(
                              padding: const EdgeInsets.all(14),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(width: 310, child: ratioCard),
                                  const SizedBox(width: 16),
                                  Expanded(child: listView),
                                ],
                              ),
                            );
                          }
                          return Column(
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                                child: ratioCard,
                              ),
                              Expanded(child: listView),
                            ],
                          );
                        },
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
}
