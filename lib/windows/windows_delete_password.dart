import 'package:flutter/material.dart';

import '../shared/app_resilience.dart';
import 'windows_local_settings.dart';

/// Shared verification gate for delete actions across the Windows app.
/// Uses the dedicated Delete Password (from Password Management) when enabled;
/// otherwise falls back to App Lock verification if configured.
class WindowsDeletePassword {
  WindowsDeletePassword._();

  static final AccountBackoffGuard _backoff = AccountBackoffGuard(freeAttempts: 3);
  static Future<bool> Function()? isDeleteLockEnabled;
  static Future<bool> Function(String password)? verifyDeleteLock;

  static Future<bool> verifyWithDialog(BuildContext context) async {
    final deleteLockOn =
        isDeleteLockEnabled != null ? await isDeleteLockEnabled!() : false;
    if (!context.mounted) return false;

    if (deleteLockOn && verifyDeleteLock != null) {
      return _showDialog(
        context,
        title: 'Delete Password Verification',
        subtitle: 'Delete confirm karne ke liye Delete Password dalein.',
        label: 'Delete Password',
        verify: verifyDeleteLock!,
      );
    }

    await WindowsLocalSecurity.initialize();
    if (!context.mounted) return false;
    if (!WindowsLocalSecurity.configured) return true;

    return _showDialog(
      context,
      title: 'App Lock Verification',
      subtitle: 'Delete confirm karne ke liye App Lock password dalein.',
      label: 'App Lock Password',
      verify: (password) async => WindowsLocalSecurity.verifyPassword(password),
    );
  }

  static Future<bool> _showDialog(
    BuildContext context, {
    required String title,
    required String subtitle,
    required String label,
    required Future<bool> Function(String password) verify,
  }) async {
    final passCtrl = TextEditingController();
    String? passErr;
    var checking = false;
    try {
      final unlocked = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDlg) {
            Future<void> submit() async {
              if (checking) return;
              final wait = _backoff.remainingWaitSeconds(label);
              if (wait > 0) {
                setDlg(() => passErr = 'Too many wrong attempts. Wait ${wait}s.');
                return;
              }
              setDlg(() {
                checking = true;
                passErr = null;
              });
              try {
                final ok = await verify(passCtrl.text);
                if (!ctx.mounted) return;
                if (ok) {
                  _backoff.recordSuccess(label);
                  Navigator.pop(ctx, true);
                } else {
                  final cooldown = _backoff.recordFailure(label);
                  setDlg(() {
                    checking = false;
                    passErr = cooldown > 0
                        ? 'Incorrect password. Wait ${cooldown}s before retrying.'
                        : 'Incorrect password.';
                  });
                }
              } catch (_) {
                if (!ctx.mounted) return;
                setDlg(() {
                  checking = false;
                  passErr = 'Could not verify password.';
                });
              }
            }

            return AlertDialog(
              title: Text(title),
              content: SizedBox(
                width: 340,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(subtitle, style: const TextStyle(fontSize: 13)),
                    const SizedBox(height: 12),
                    TextField(
                      controller: passCtrl,
                      obscureText: true,
                      autofocus: true,
                      enabled: !checking,
                      decoration: InputDecoration(
                        labelText: label,
                        errorText: passErr,
                        border: const OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => submit(),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: checking ? null : () => Navigator.pop(ctx, false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.redAccent,
                  ),
                  onPressed: checking ? null : submit,
                  child: const Text('Verify & Delete'),
                ),
              ],
            );
          },
        ),
      );
      return unlocked == true;
    } finally {
      passCtrl.dispose();
    }
  }
}
