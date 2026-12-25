import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../windows/windows_appearance.dart';

/// Configures the Windows native title bar: removes "saarthi_ai" text,
/// merges the white title bar with #121722 dark navy, and sets the VS icon.
Future<void> applyWindowsNativeTitleBar() async {
  if (!Platform.isWindows) return;
  try {
    final dir = await getApplicationSupportDirectory();
    final icoFile = File(p.join(dir.path, 'vs_monogram_v1.ico'));
    if (!await icoFile.exists()) {
      final canvas = img.Image(width: 64, height: 64, numChannels: 4);
      img.fill(canvas, color: img.ColorRgba8(0x12, 0x17, 0x22, 0xFF));
      // Draw crisp angular VS ribbon in Coral (#E87A5D) -> Crimson (#C94A38)
      final coral = img.ColorRgba8(0xE8, 0x7A, 0x5D, 0xFF);
      final crimson = img.ColorRgba8(0xC9, 0x4A, 0x38, 0xFF);
      img.fillPolygon(canvas, vertices: [
        img.Point(4, 15),
        img.Point(11, 6),
        img.Point(32, 43),
        img.Point(42, 26),
        img.Point(24, 8),
        img.Point(34, 8),
        img.Point(52, 27),
        img.Point(36, 56),
        img.Point(26, 56),
      ], color: coral);
      img.fillPolygon(canvas, vertices: [
        img.Point(28, 6),
        img.Point(54, 6),
        img.Point(60, 15),
        img.Point(36, 15),
      ], color: crimson);
      final icoBytes = img.encodeIco(canvas);
      await icoFile.writeAsBytes(Uint8List.fromList(icoBytes), flush: true);
    }

    final currentPid = pid;
    final escapedPath = icoFile.path.replaceAll("'", "''");
    await Process.run('powershell.exe', [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      '''
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class WinTitle {
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern bool SetWindowTextW(IntPtr hWnd, string lpString);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr LoadImageW(IntPtr hInst, string name, uint type, int cx, int cy, uint fuLoad);
  [DllImport("user32.dll")] public static extern IntPtr SendMessageW(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
  [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);
}
"@
\$p = Get-Process -Id $currentPid -ErrorAction SilentlyContinue
for (\$i = 0; \$i -lt 15; \$i++) {
  if (\$p) { \$p.Refresh() }
  if (\$p -and \$p.MainWindowHandle -ne [IntPtr]::Zero) { break }
  Start-Sleep -Milliseconds 120
  \$p = Get-Process -Id $currentPid -ErrorAction SilentlyContinue
}
if (\$p -and \$p.MainWindowHandle -ne [IntPtr]::Zero) {
  \$h = \$p.MainWindowHandle
  [WinTitle]::SetWindowTextW(\$h, " ") | Out-Null
  \$dark = 1
  [WinTitle]::DwmSetWindowAttribute(\$h, 20, [ref]\$dark, 4) | Out-Null
  \$caption = 0x00221712
  [WinTitle]::DwmSetWindowAttribute(\$h, 35, [ref]\$caption, 4) | Out-Null
  \$icoSm = [WinTitle]::LoadImageW([IntPtr]::Zero, '$escapedPath', 1, 16, 16, 0x0010)
  \$icoLg = [WinTitle]::LoadImageW([IntPtr]::Zero, '$escapedPath', 1, 32, 32, 0x0010)
  if (\$icoSm -ne [IntPtr]::Zero) { [WinTitle]::SendMessageW(\$h, 0x0080, [IntPtr]0, \$icoSm) | Out-Null }
  if (\$icoLg -ne [IntPtr]::Zero) { [WinTitle]::SendMessageW(\$h, 0x0080, [IntPtr]1, \$icoLg) | Out-Null }
}
''',
    ]);
  } catch (_) {}
}
class VidyaSaarthiLogo extends StatelessWidget {
  const VidyaSaarthiLogo({super.key, this.size = 34});

  final double size;

  @override
  Widget build(BuildContext context) {
    final isLight = WindowsAppearance.mode.value == ThemeMode.light;
    final topColor = isLight ? const Color(0xFFB83B2A) : const Color(0xFFE87A5D);
    final bottomColor = isLight ? const Color(0xFF2D5A88) : const Color(0xFFC94A38);
    return SizedBox(
      width: size,
      height: size * 0.86,
      child: CustomPaint(
        painter: _VsMonogramPainter(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [topColor, bottomColor],
          ),
        ),
      ),
    );
  }
}

class _VsMonogramPainter extends CustomPainter {
  const _VsMonogramPainter({required this.gradient});

  final Gradient gradient;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final paint = Paint()
      ..shader = gradient.createShader(Offset.zero & size)
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    // Left V-ribbon arm sweeping down into the bottom vertex and up-right into S
    final vRibbon = Path()
      ..moveTo(w * 0.04, h * 0.24)
      ..lineTo(w * 0.16, h * 0.06)
      ..lineTo(w * 0.50, h * 0.72)
      ..lineTo(w * 0.65, h * 0.44)
      ..lineTo(w * 0.36, h * 0.10)
      ..lineTo(w * 0.52, h * 0.10)
      ..lineTo(w * 0.82, h * 0.46)
      ..lineTo(w * 0.57, h * 0.94)
      ..lineTo(w * 0.41, h * 0.94)
      ..close();

    // Upper-right S top bar completing the angular VS monogram
    final sTop = Path()
      ..moveTo(w * 0.44, h * 0.06)
      ..lineTo(w * 0.85, h * 0.06)
      ..lineTo(w * 0.96, h * 0.23)
      ..lineTo(w * 0.58, h * 0.23)
      ..close();

    canvas.drawPath(vRibbon, paint);
    canvas.drawPath(sTop, paint);
  }

  @override
  bool shouldRepaint(covariant _VsMonogramPainter oldDelegate) =>
      oldDelegate.gradient != gradient;
}

/// Branded startup splash animation shown immediately on launch using the local theme.
class VidyaSaarthiStartupSplash extends StatefulWidget {
  const VidyaSaarthiStartupSplash({super.key});

  @override
  State<VidyaSaarthiStartupSplash> createState() =>
      _VidyaSaarthiStartupSplashState();
}

class _VidyaSaarthiStartupSplashState extends State<VidyaSaarthiStartupSplash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    final bg = WindowsAppearance.background(const Color(0xFF0B141A));
    final primary = WindowsAppearance.primary;
    final titleColor = WindowsAppearance.foreground(Colors.white);
    final subColor = WindowsAppearance.foreground(Colors.white60);

    return Scaffold(
      backgroundColor: bg,
      body: Center(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.92, end: 1.0),
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeOutCubic,
          builder: (context, enterScale, child) => Transform.scale(
            scale: enterScale,
            child: child,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedBuilder(
                animation: _controller,
                builder: (context, child) => Transform.scale(
                  scale: 0.96 + (_controller.value * 0.06),
                  child: child,
                ),
                child: const VidyaSaarthiLogo(size: 86),
              ),
              const SizedBox(height: 18),
              Text(
                'VIDYA SAARTHI',
                style: TextStyle(
                  fontFamily: 'Segoe UI',
                  color: titleColor,
                  fontSize: 21,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 2.2,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'SCHOOL MANAGEMENT',
                style: TextStyle(
                  fontFamily: 'Segoe UI',
                  color: subColor,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2.6,
                ),
              ),
              const SizedBox(height: 22),
              SizedBox(
                width: 170,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    minHeight: 3.5,
                    color: primary,
                    backgroundColor: primary.withValues(alpha: 0.16),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
