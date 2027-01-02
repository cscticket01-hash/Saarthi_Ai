import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../windows/windows_sync_translations.dart';
import '../windows/windows_ui_translations.dart';

const _mobileExtraCatalogue = <String, Map<String, String>>{
  'Settings': {'hi': 'सेटिंग्स', 'bn': 'সেটিংস', 'as': 'ছেটিংছ'},
  'About': {'hi': 'ऐप के बारे में', 'bn': 'অ্যাপ সম্পর্কে', 'as': 'এপৰ বিষয়ে'},
  'App Update': {'hi': 'ऐप अपडेट', 'bn': 'অ্যাপ আপডেট', 'as': 'এপ আপডেট'},
  'Language': {'hi': 'भाषा', 'bn': 'ভাষা', 'as': 'ভাষা'},
  "What's New": {'hi': 'नया क्या है', 'bn': 'নতুন কী আছে', 'as': 'নতুন কি আছে'},
  'Scan school ID card': {
    'hi': 'स्कूल आईडी कार्ड स्कैन करें',
    'bn': 'স্কুল আইডি কার্ড স্ক্যান করুন',
    'as': 'বিদ্যালয়ৰ পৰিচয় পত্ৰ স্কেন কৰক',
  },
  'Students': {'hi': 'छात्र', 'bn': 'ছাত্রছাত্রী', 'as': 'ছাত্ৰ-ছাত্ৰী'},
  'Attendance': {'hi': 'उपस्थिति', 'bn': 'উপস্থিতি', 'as': 'উপস্থিতি'},
  'Notices': {'hi': 'सूचनाएँ', 'bn': 'নোটিশ', 'as': 'জাননী'},
  'Fees': {'hi': 'फ़ीस', 'bn': 'ফি', 'as': 'মাচুল'},
  'Complaints': {'hi': 'शिकायतें', 'bn': 'অভিযোগ', 'as': 'অভিযোগ'},
  'Homework': {'hi': 'गृहकार्य', 'bn': 'হোমওয়ার্ক', 'as': 'গৃহকৰ্ম'},
  'Leave Request': {'hi': 'अवकाश अनुरोध', 'bn': 'ছুটির আবেদন', 'as': 'ছুটীৰ আৱেদন'},
  'Logout': {'hi': 'लॉगआउट', 'bn': 'লগআউট', 'as': 'লগআউট'},
};

final Map<String, Map<String, String>> _sharedTranslations = {
  ...windowsUiTranslations,
  ...windowsSyncTranslations,
  ..._mobileExtraCatalogue,
};

/// Cross-platform UI language preference (`en`, `hi`, `bn`, `as`) for mobile
/// and shared widgets, reusing the Windows translation catalogue.
class SharedUiLanguage {
  SharedUiLanguage._();

  static const String prefKey = 'vidya_shared_language_v1';
  static const List<String> supportedCodes = ['en', 'hi', 'bn', 'as'];
  static const Map<String, String> labels = {
    'en': 'English',
    'hi': 'हिन्दी (Hindi)',
    'bn': 'বাংলা (Bengali)',
    'as': 'অসমীয়া (Assamese)',
  };

  static final ValueNotifier<String> changed = ValueNotifier<String>('en');

  static String get current => changed.value;

  static Future<void> initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(prefKey);
      if (saved != null && supportedCodes.contains(saved)) {
        changed.value = saved;
      }
    } catch (_) {}
  }

  static Future<void> change(String language) async {
    if (!supportedCodes.contains(language)) return;
    changed.value = language;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, language);
    } catch (_) {}
  }

  static String tr(String value) {
    final lang = current;
    if (lang == 'en') return value;
    final exact = (_sharedTranslations[value] ??
        _sharedTranslations[value.trim()] ??
        _sharedTranslations[value.replaceAll(' *', '')])?[lang];
    if (exact != null) return exact;
    for (final separator in const [' • ', ': ', '\n']) {
      if (value.contains(separator)) {
        return value.split(separator).map(tr).join(separator);
      }
    }
    return value;
  }
}
