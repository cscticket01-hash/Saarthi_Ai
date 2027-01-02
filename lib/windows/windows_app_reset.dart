import '../windows_secure_storage.dart';
import 'windows_ui_localization.dart';
import 'windows_local_settings.dart';
import 'windows_local_admin_security.dart';
import 'windows_admin_setup.dart';
import 'windows_local_storage.dart';
import 'windows_local_session.dart';
import 'windows_local_auth.dart';
import 'windows_firebase_sync.dart';
import '../windows_sync_engine.dart';
import 'windows_connection_center.dart';
import 'windows_platform_client.dart';
import 'windows_license_gate.dart';
import '../windows_connect/central_school_cloud.dart';
import '../windows_local_firestore.dart';
import '../shared/school_cloud_engine.dart';
import 'windows_html_shim.dart' as html;

class WindowsAppReset {
  static bool _busy = false;
  /// No school database, pending outbox, media file or Drive resource is deleted.
  /// Preserve data folder/mode and immutable device/trial/denial evidence.
  static Future<void> reset() async {
    if (_busy) throw StateError('Reset is already running.');
    _busy = true;
    try {
      await WindowsSyncEngine.instance.pauseForAppReset();
      await WindowsConnectionCenter.finishInitialization();
      await WindowsPlatformClient.instance.resetAppActivation();
      await WindowsExternalConnections.save(googleScriptUrl: '', googleEmail: '', firebaseLink: '');
      await WindowsFirebaseRemote.disconnect();
      const secure = WindowsSecureStorage();
      final settings = await secure.readAll();
      for (final key in settings.keys.toList()) {
        if (key.startsWith('vidya_saarthi_windows_')) await secure.delete(key: key);
      }
      await WindowsLocalSecurity.clearAppLock();
      await WindowsLocalAdminSecurity.clearAll();
      WindowsAdminSetup.clearMemoryCache();
      await FirebaseAuth.instance.signOut();
      await secure.delete(key: CentralSchoolCloud.key);
      CentralSchoolCloud.clearFirebaseToken();
      await WindowsLocalSession.resetAppSession();
      await html.clearAppLoginSessions();
      WindowsUiLanguage.change('en');
      await WindowsPlatformClient.instance.clearLicenseSkipped();
      WindowsLicenseGate.reopenAfterReset();
      await WindowsConnectionCenter.initialize();
      await SchoolCloudEngine.current.restore();
    } finally {
      WindowsPlatformClient.instance.resumeAfterAppReset();
      _busy = false;
    }
  }

  /// Optionally creates a sealed local backup, clears school Google Drive
  /// folders and cloud data, resets credentials/sessions, and wipes local DB.
  static Future<String?> eraseLocalTestData({
    bool createBackup = false,
    void Function(double progress, String label)? onProgress,
  }) async {
    String? backupPath;
    if (createBackup) {
      onProgress?.call(0.15, 'Saving sealed local backup…');
      backupPath = await WindowsLocalStorage.createBackup();
    }
    onProgress?.call(0.30, 'Cleaning Google Drive & cloud school data…');
    try {
      await CentralSchoolCloud.eraseSchoolDriveAndCloudData(onProgress: onProgress);
    } catch (_) {}
    onProgress?.call(0.75, 'Resetting app locks and sessions…');
    await reset();
    onProgress?.call(0.90, 'Wiping local school database and cache…');
    await FirebaseFirestore.instance.closeForErase();
    await WindowsLocalStorage.eraseAllLocalData();
    await WindowsAdminSetup.clearForErase();
    onProgress?.call(1.0, 'Complete!');
    return backupPath;
  }
}
