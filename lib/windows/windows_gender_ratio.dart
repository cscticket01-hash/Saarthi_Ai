import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'windows_appearance.dart';

const List<String> kWindowsGenderOptions = ['Male', 'Female', 'Other'];

/// Normalizes stored gender strings into canonical display values.
String windowsNormalizeGender(dynamic raw) {
  final text = raw?.toString().trim().toLowerCase() ?? '';
  if (text == 'male' || text == 'm' || text == 'boy') return 'Male';
  if (text == 'female' || text == 'f' || text == 'girl') return 'Female';
  if (text == 'other' || text == 'o' || text == 'non-binary' || text == 'transgender') {
    return 'Other';
  }
  return '';
}

/// Reusable gender dropdown for student, teacher, staff, and management forms.
class WindowsGenderDropdownField extends StatelessWidget {
  const WindowsGenderDropdownField({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.decoration,
    this.dropdownColor,
    this.style,
  });

  final String value;
  final ValueChanged<String> onChanged;
  final bool enabled;
  final InputDecoration? decoration;
  final Color? dropdownColor;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final normalized = windowsNormalizeGender(value);
    return DropdownButtonFormField<String>(
      value: normalized.isEmpty ? null : normalized,
      dropdownColor: dropdownColor ?? WindowsAppearance.resolve(const Color(0xFF1F2C34)),
      style: style ??
          TextStyle(
            fontFamily: 'Segoe UI',
            color: WindowsAppearance.foreground(Colors.white),
          ),
      decoration: decoration ??
          const InputDecoration(
            labelText: 'Gender',
            hintText: 'Select gender',
          ),
      items: const [
        DropdownMenuItem(value: 'Male', child: Text('Male')),
        DropdownMenuItem(value: 'Female', child: Text('Female')),
        DropdownMenuItem(value: 'Other', child: Text('Other')),
      ],
      onChanged: enabled
          ? (next) {
              if (next != null) onChanged(next);
            }
          : null,
    );
  }
}

/// Developer-crafted donut ratio card showing Male / Female distribution.
class WindowsGenderRatioCard extends StatelessWidget {
  const WindowsGenderRatioCard({
    super.key,
    required this.records,
    required this.title,
    this.subtitle = 'Gender Ratio',
    this.compact = false,
  });

  final List<Map<String, dynamic>> records;
  final String title;
  final String subtitle;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    var male = 0;
    var female = 0;
    var other = 0;
    var unset = 0;

    for (final row in records) {
      if (row['deleted'] == true ||
          row['isDeleted'] == true ||
          row['archived'] == true ||
          row['_syncDeleted'] == true) {
        continue;
      }
      switch (windowsNormalizeGender(row['gender'])) {
        case 'Male':
          male++;
          break;
        case 'Female':
          female++;
          break;
        case 'Other':
          other++;
          break;
        default:
          unset++;
          break;
      }
    }

    final total = male + female + other + unset;
    String pct(int count) =>
        total == 0 ? '0%' : '${((count * 100) / total).round()}%';

    const maleColor = Color(0xFF38BDF8);
    const femaleColor = Color(0xFFF472B6);
    const otherColor = Color(0xFFFBBF24);
    const unsetColor = Color(0xFF475569);

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 14 : 18,
        vertical: compact ? 12 : 14,
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            WindowsAppearance.background(const Color(0xFF13222B)),
            WindowsAppearance.background(const Color(0xFF0F1920)),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: WindowsAppearance.outline(Colors.white).withValues(alpha: 0.22),
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: compact ? 74 : 88,
            height: compact ? 74 : 88,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CustomPaint(
                  size: Size.square(compact ? 74 : 88),
                  painter: _GenderDonutPainter(
                    male: male,
                    female: female,
                    other: other,
                    unset: unset,
                    maleColor: maleColor,
                    femaleColor: femaleColor,
                    otherColor: otherColor,
                    unsetColor: unsetColor,
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$total',
                      style: TextStyle(
                        fontFamily: 'Segoe UI',
                        color: WindowsAppearance.foreground(Colors.white),
                        fontSize: compact ? 16 : 19,
                        fontWeight: FontWeight.w900,
                        height: 1.0,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'TOTAL',
                      style: TextStyle(
                        fontFamily: 'Segoe UI',
                        color: WindowsAppearance.foreground(Colors.white54),
                        fontSize: 8.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontFamily: 'Segoe UI',
                        color: WindowsAppearance.foreground(Colors.white),
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (subtitle.trim().isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFF00A884).withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          subtitle,
                          style: const TextStyle(
                            fontFamily: 'Segoe UI',
                            color: Color(0xFF00D9A5),
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    _RatioStatChip(
                      label: 'Male',
                      count: male,
                      percent: pct(male),
                      color: maleColor,
                    ),
                    _RatioStatChip(
                      label: 'Female',
                      count: female,
                      percent: pct(female),
                      color: femaleColor,
                    ),
                    if (other > 0)
                      _RatioStatChip(
                        label: 'Other',
                        count: other,
                        percent: pct(other),
                        color: otherColor,
                      ),
                    if (unset > 0)
                      _RatioStatChip(
                        label: 'Not Set',
                        count: unset,
                        percent: pct(unset),
                        color: unsetColor,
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

class _RatioStatChip extends StatelessWidget {
  const _RatioStatChip({
    required this.label,
    required this.count,
    required this.percent,
    required this.color,
  });

  final String label;
  final int count;
  final String percent;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              '$label: $count ($percent)',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'Segoe UI',
                color: WindowsAppearance.foreground(Colors.white),
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GenderDonutPainter extends CustomPainter {
  _GenderDonutPainter({
    required this.male,
    required this.female,
    required this.other,
    required this.unset,
    required this.maleColor,
    required this.femaleColor,
    required this.otherColor,
    required this.unsetColor,
  });

  final int male;
  final int female;
  final int other;
  final int unset;
  final Color maleColor;
  final Color femaleColor;
  final Color otherColor;
  final Color unsetColor;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.14;
    final rect = Rect.fromCircle(
      center: Offset(size.width / 2, size.height / 2),
      radius: (size.width - stroke) / 2,
    );
    final trackPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.08)
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawArc(rect, 0, math.pi * 2, false, trackPaint);

    final total = male + female + other + unset;
    if (total <= 0) return;

    final segments = <(int, Color)>[
      if (male > 0) (male, maleColor),
      if (female > 0) (female, femaleColor),
      if (other > 0) (other, otherColor),
      if (unset > 0) (unset, unsetColor),
    ];

    final gap = segments.length > 1 ? 0.08 : 0.0;
    var startAngle = -math.pi / 2;
    for (final seg in segments) {
      final rawSweep = (seg.$1 / total) * math.pi * 2;
      final sweep = math.max(0.02, rawSweep - gap);
      final paint = Paint()
        ..color = seg.$2
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(rect, startAngle + gap / 2, sweep, false, paint);
      startAngle += rawSweep;
    }
  }

  @override
  bool shouldRepaint(covariant _GenderDonutPainter oldDelegate) =>
      oldDelegate.male != male ||
      oldDelegate.female != female ||
      oldDelegate.other != other ||
      oldDelegate.unset != unset;
}
