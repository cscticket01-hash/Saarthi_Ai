import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../id_card/id_card_catalog.dart';
import '../id_card/id_card_engine.dart';
import '../id_card/id_card_manifest.dart';
import '../id_card/id_card_native_preview.dart';
import '../shared/school_image_input.dart';
import '../shared/template_loading_skeleton.dart';
import '../windows/windows_student_id_cards.dart' show studentIdTemplateId;
import 'school_session.dart';
import 'school_notifications.dart';

typedef _Card = ({
  String selection,
  Object? packageHash,
  IdCardManifest template,
  Map<String, dynamic> data,
  Map<String, Uint8List> images,
  Map<String, Uint8List> backgrounds,
  String qr,
});

class MobileCurrentIdCard extends StatefulWidget {
  const MobileCurrentIdCard({super.key, required this.session});
  final SchoolSession session;

  @override
  State<MobileCurrentIdCard> createState() => _MobileCurrentIdCardState();
}

class _MobileCurrentIdCardState extends State<MobileCurrentIdCard>
    with WidgetsBindingObserver {
  static const _artworkDeadline = Duration(seconds: 5);
  static const _downloads = MethodChannel('vidyasaarthi/id_card_download');
  late final SchoolLink _link;
  late final StreamSubscription<RemoteMessage> _signals;
  static final Map<String, _Card> _memoryCardCache = {};
  _Card? _card;
  bool _loading = true;
  bool _refreshing = false;
  bool _refreshQueued = false;
  String? _loadFailure;
  bool _artworkLoading = false;
  Object? _dashboardRevision;

  SchoolSession get _session => widget.session;
  bool get _current =>
      mounted && _session.loggedIn && identical(_link, _session.link);
  String get _kind => switch (_link.role) {
    'student' => 'studentId',
    'teacher' => 'teacherId',
    _ => 'otherStaffId',
  };

  @override
  void initState() {
    super.initState();
    _link = _session.link!;
    _dashboardRevision = _session.dashboard['revision'];
    WidgetsBinding.instance.addObserver(this);
    _session.connectionChanges.addListener(_dashboardChanged);
    _signals = FirebaseMessaging.onMessage.listen((message) {
      if (SchoolNotifications.belongsToSession(message.data, _link.projectId)) {
        unawaited(_refresh());
      }
    });
    _card = _memoryCardCache['${_link.projectId}:${_link.personId}'];
    if (_card != null) _loading = false;
    unawaited(_refreshOnOpen());
  }

  String _todayStamp() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  Future<bool> _claimDailyPing() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key =
          'saarthi_id_card_ping_${_link.projectId}_${_link.personId}';
      final today = _todayStamp();
      if (prefs.getString(key) == today) return false;
      await prefs.setString(key, today);
      return true;
    } catch (_) {
      return true;
    }
  }

  Future<void> _refreshOnOpen() async {
    final shouldPing = await _claimDailyPing();
    if (_card == null || shouldPing) {
      await _refresh();
    }
  }

  @override
  void dispose() {
    unawaited(_signals.cancel());
    WidgetsBinding.instance.removeObserver(this);
    _session.connectionChanges.removeListener(_dashboardChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(() async {
        if (_card == null || await _claimDailyPing()) {
          await _refresh();
        }
      }());
    }
  }

  void _dashboardChanged() {
    final revision = _session.dashboard['revision'];
    if (_dashboardRevision == revision && _current) return;
    _dashboardRevision = revision;
    if (!_current) {
      if (mounted) setState(() => _card = null);
      return;
    }
    unawaited(_refresh());
  }

  Future<Map<String, dynamic>> _selection({bool package = false}) async {
    if (!_link.managed) {
      final cachedTemplates = _session.dashboard['templates'];
      final templates = (cachedTemplates is Map &&
              cachedTemplates['deleted'] != true &&
              cachedTemplates['_syncDeleted'] != true)
          ? cachedTemplates
          : (await _session.refreshDashboard(afterSignal: true))['templates'];
      return {
        'selection':
            templates is Map &&
                templates['deleted'] != true &&
                templates['_syncDeleted'] != true
            ? templates[_kind]
            : null,
      };
    }
    final reply = await _session.schoolCall('mobile_current_id_template', {
      if (package) 'includePackage': true,
    });
    if (reply['success'] != true ||
        reply['schoolId'] != _link.schoolId ||
        reply['kind'] != _kind) {
      throw const FormatException('School ID template response is invalid.');
    }
    return reply;
  }

  Future<Uint8List?> _asset(String kind) async {
    final reply = await _session.schoolCall('mobile_asset', {'kind': kind});
    final encoded = reply['base64'];
    if (reply['available'] == false || encoded is! String) return null;
    final bytes = base64Decode(encoded);
    SchoolImageInput.validate(bytes);
    return bytes;
  }

  Future<Uint8List?> _cardArtwork(String kind) async {
    try {
      return await (() async {
        if (kind == 'photo' &&
            _session.dashboard['atomicPortraitBundle'] is Map) {
          try {
            final portrait = await _session.publishedAtomicPortrait().timeout(
              const Duration(seconds: 2),
            );
            if (portrait != null) return portrait;
          } on SchoolAccessDenied {
            rethrow;
          } catch (_) {
            // Fall back to the signed school photo endpoint.
          }
        }
        return _asset(kind);
      })().timeout(_artworkDeadline);
    } on SchoolAccessDenied {
      rethrow;
    } catch (_) {
      // Older Apps Script versions reject absent artwork. The verified layout
      // can still render, and required-field checks continue to gate export.
      return null;
    }
  }

  String? _supportedSelection(Object? value) {
    if (value is String && value.startsWith('manifest:') && value.length > 9) {
      return value;
    }
    if (value == 'plain') return 'manifest:school-id-v1';
    if (_kind == 'studentId' &&
        value is num &&
        value.isFinite &&
        value >= 0 &&
        value == value.truncate()) {
      return 'manifest:$studentIdTemplateId';
    }
    // An empty or deleted selection cannot authorize a previously used card.
    return null;
  }

  Future<void> _refresh({bool showSkeleton = false}) async {
    if (!_current) return;
    if (_refreshing) {
      _refreshQueued = true;
      return;
    }
    _refreshing = true;
    if (showSkeleton) setState(() => _loading = true);
    var failure = 'Could not verify the school ID template.';
    var loadingDesign = false;
    try {
      final previous = _card;
      final current = await _selection();
      if (!_current) return;
      final selected = _supportedSelection(current['selection']);
      if (selected == null) {
        setState(() {
          _card = null;
          _loadFailure = current['selection'] == null
              ? 'No ID card template is synced for your role yet.'
              : 'The school’s selected ID template cannot be displayed.';
        });
        return;
      }
      final id = selected.substring(9);
      final packageHash = current['packageSha256'];
      final matches =
          previous?.selection == selected &&
          previous?.packageHash == packageHash;
      if (previous != null && !matches) {
        setState(() => _card = null);
      }
      failure = 'Could not load the verified ID card design.';
      loadingDesign = true;
      final IdCardManifest manifest;
      final Map<String, Uint8List> backgrounds;
      if (previous != null && matches) {
        manifest = previous.template;
        backgrounds = previous.backgrounds;
      } else if (IdCardCatalog.isGlobalId(id)) {
        final response = await _selection(package: true);
        if (!_current) return;
        if (response['selection'] != selected ||
            response['packageSha256'] != packageHash) {
          throw StateError('School changed its ID template.');
        }
        final metadata = response['template'];
        final encoded = response['packageBase64'];
        if (metadata is! Map ||
            metadata['id'] != id ||
            metadata['kind'] != _kind ||
            encoded is! String ||
            encoded.length > 11200000) {
          throw const FormatException('School ID artwork is unavailable.');
        }
        final bytes = base64Decode(encoded);
        if (sha256.convert(bytes).toString() != response['packageSha256']) {
          throw const FormatException('School ID artwork checksum mismatch.');
        }
        final json = jsonDecode(utf8.decode(bytes)) as Map;
        manifest = IdCardManifest.fromJson(
          Map<String, dynamic>.from(json['manifest'] as Map),
        );
        final raw = json['backgrounds'] as Map;
        if (manifest.id != id ||
            !raw.containsKey('front') ||
            raw.containsKey('back') != manifest.hasBack ||
            raw.length != (manifest.hasBack ? 2 : 1)) {
          throw const FormatException('School ID artwork sides do not match.');
        }
        backgrounds = {
          for (final item in raw.entries)
            item.key as String: base64Decode(item.value as String),
        };
        for (final image in backgrounds.values) {
          SchoolImageInput.validate(image);
        }
      } else {
        final entry = await IdCardCatalog.find(id);
        final explicitPlain = current['selection'] == 'plain';
        if (!entry.kinds.contains(_kind) && !explicitPlain) {
          throw const FormatException('School ID template role mismatch.');
        }
        manifest = await entry.manifest();
        backgrounds = await entry.backgrounds();
      }
      if (!_current) return;
      final person = Map<String, dynamic>.of(_session.person);
      final school = _session.dashboard['school'];
      final schoolMap = school is Map
          ? Map<String, dynamic>.from(school)
          : const <String, dynamic>{};
      final keys = manifest.regions
          .where((region) => region.kind == 'image')
          .map((region) => region.key)
          .where(const {'photo', 'logo', 'signature', 'seal'}.contains)
          .toSet()
          .toList();
      setState(() {
        _loadFailure = null;
        _loading = false;
        _artworkLoading = keys.isNotEmpty;
        _card = (
          selection: selected,
          packageHash: packageHash,
          template: manifest,
          data: {
            ...schoolMap,
            'schoolName': _session.schoolName,
            'schoolAddress': schoolMap['schoolAddress'] ?? schoolMap['address'] ?? '',
            'schoolLocation': schoolMap['schoolLocation'] ?? schoolMap['address'] ?? '',
            'schoolEmail': schoolMap['schoolEmail'] ?? schoolMap['email'] ?? '',
            ...person,
            'streetAddress': person['streetAddress'] ?? person['address'] ?? '',
            'pinCode': person['pinCode'] ?? person['pin'] ?? person['pincode'] ?? '',
            'parentName': person['parentName'] ?? person['fatherName'] ?? '',
            'contact': person['contact'] ?? person['mobile'] ?? person['mobileNumber'] ?? person['parentContact'] ?? '',
            'rollNo': person['rollNo'] ?? person['roll'] ?? person['employeeId'] ?? person['teacherId'] ?? '',
            'designation': person['designation'] ?? person['role'] ?? (_link.role == 'student' ? 'Student' : 'Teacher'),
            '_greenBlueVerifiedUid': current['verifiedStudentUid'] ?? '',
            'role': _link.role,
          },
          images: const <String, Uint8List>{},
          backgrounds: backgrounds,
          qr: _link.rawQr,
        );
        _memoryCardCache['${_link.projectId}:${_link.personId}'] = _card!;
      });
      final layout = _card!;
      await Future.wait(
        keys.map((key) async {
          final bytes = await _cardArtwork(key);
          final visible = _card;
          if (!_current ||
              bytes == null ||
              visible == null ||
              !identical(visible.data, layout.data))
            return;
          setState(
            () => _card = (
              selection: visible.selection,
              packageHash: visible.packageHash,
              template: visible.template,
              data: visible.data,
              images: {...visible.images, key: bytes},
              backgrounds: visible.backgrounds,
              qr: visible.qr,
            ),
          );
          if (_card != null) {
            _memoryCardCache['${_link.projectId}:${_link.personId}'] = _card!;
          }
        }),
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          _card = null;
          _loadFailure = switch (error) {
            TimeoutException() =>
              loadingDesign
                  ? 'The ID card design download timed out. Try again.'
                  : 'The school took too long to verify the ID template. Try again.',
            SchoolAccessDenied() =>
              'School access expired. Sign in again to view the ID card.',
            SchoolIdTemplateUnavailable() => 'The selected ID card design is unavailable. Ask your school to check the template.',
            _ => failure,
          };
        });
      }
    } finally {
      _refreshing = false;
      if (mounted && (_loading || _artworkLoading)) {
        setState(() {
          _loading = false;
          _artworkLoading = false;
        });
      }
      if (_refreshQueued) {
        _refreshQueued = false;
        unawaited(_refresh());
      }
    }
  }

  Future<void> _download(_Card card) async {
    final latest = await _selection();
    if (!_current ||
        _supportedSelection(latest['selection']) != card.selection ||
        latest['packageSha256'] != card.packageHash ||
        !identical(_card, card)) {
      unawaited(_refresh());
      throw StateError(
        'School ID changed. Wait for the updated card and retry.',
      );
    }
    final bytes = await IdCardEngine.renderLocalDownload(
      card.template,
      card.data,
      images: card.images,
      backgrounds: card.backgrounds,
      qr: card.qr,
    );
    if (!_current || !identical(_card, card)) return;
    final saved = await _downloads.invokeMethod<bool>('save', bytes);
    if (saved == true && _current) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('ID card downloaded.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final card = _card;
    if (!_current) {
      return const Text('The current school ID card is unavailable.');
    }
    if (_loading) {
      return const TemplateSkeleton(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SkeletonBlock(width: 130, height: 16),
            SizedBox(height: 14),
            AspectRatio(
              aspectRatio: 1.58,
              child: SkeletonBlock(
                width: double.infinity,
                height: double.infinity,
                radius: 14,
              ),
            ),
            SizedBox(height: 14),
            SkeletonBlock(width: 146, height: 36, radius: 12),
          ],
        ),
      );
    }
    if (card == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_loadFailure ?? 'The school ID card is unavailable.'),
          TextButton.icon(
            onPressed: () => _refresh(showSkeleton: true),
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
          ),
        ],
      );
    }
    return NativeIdCardPreview(
      inline: true,
      template: card.template,
      data: card.data,
      images: card.images,
      backgrounds: card.backgrounds,
      qr: card.qr,
      actionsEnabled: !_artworkLoading,
      onDownload: () => _download(card),
    );
  }
}
