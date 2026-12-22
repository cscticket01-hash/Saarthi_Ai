import 'package:flutter/material.dart';

import 'windows_appearance.dart';

/// Geometric "VS" monogram logo for Vidya Saarthi AI, harmonized with the active theme.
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
                'VIDYA SAARTHI AI',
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
