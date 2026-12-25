import 'windows_appearance.dart';

import 'package:flutter/material.dart' hide Text, InputDecoration;

import 'windows_ui_localization.dart';

/// Settings-only decoration. No timers, services or network image dependencies.
class WindowsSettingsBody extends StatelessWidget {
  const WindowsSettingsBody({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    return Container(
      width: double.infinity,
      height: double.infinity,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            WindowsAppearance.resolve(Color(0xFF0B141A)),
            WindowsAppearance.resolve(Color(0xFF10191F)),
            WindowsAppearance.resolve(Color(0xFF0B141A)),
          ],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          WindowsAppearance.watch(context);
          final inset = constraints.maxWidth < 700 ? 16.0 : 24.0;
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(inset, 20, inset, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1450),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class WindowsSettingsCard extends StatelessWidget {
  const WindowsSettingsCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.sync,
    required this.success,
    required this.content,
    required this.actions,
    this.trailing,
    this.fullWidthBar,
  });
  final String title, subtitle;
  final IconData icon;
  final bool sync, success;
  final Widget content, actions;
  final Widget? trailing;
  final Widget? fullWidthBar;

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: WindowsAppearance.outline(const Color(0xFF34434C)),
        ),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            WindowsAppearance.resolve(Color(0xFF1F2C34)),
            WindowsAppearance.resolve(Color(0xFF172229)),
            WindowsAppearance.resolve(Color(0xFF1A252D)),
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: WindowsAppearance.shadow(Color(0x30000000)),
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          WindowsAppearance.watch(context);
          final compact = constraints.maxWidth < 480;
          final scheme = Theme.of(context).colorScheme;
          final accent = scheme.primary;
          final heading = Text(
            title,
            style: TextStyle(fontFamily: 'Segoe UI',
              color: WindowsAppearance.foreground(Colors.white),
              fontSize: compact ? 18 : 20,
              fontWeight: FontWeight.w700,
            ),
          );
          final headingRow = Row(
            children: [
              Expanded(child: heading),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                trailing!,
              ],
            ],
          );
          final description = Text(
            subtitle,
            style: TextStyle(fontFamily: 'Segoe UI', 
              color: WindowsAppearance.foreground(Color(0xFFB7C3DA)),
              fontSize: 15,
              height: 1.4,
            ),
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: compact ? 40 : 48,
                    height: compact ? 40 : 48,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(compact ? 14 : 18),
                      border: Border.all(color: accent.withValues(alpha: .55)),
                      color: scheme.primaryContainer,
                      boxShadow: [
                        BoxShadow(
                          color: accent.withValues(alpha: .08),
                          blurRadius: 24,
                        ),
                      ],
                    ),
                    child: Icon(
                      icon,
                      color: scheme.onPrimaryContainer,
                      size: compact ? 22 : 26,
                    ),
                  ),
                  SizedBox(width: compact ? 12 : 20),
                  Expanded(
                    child: compact
                        ? headingRow
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              headingRow,
                              const SizedBox(height: 8),
                              description,
                              const SizedBox(height: 12),
                              content,
                            ],
                          ),
                  ),
                ],
              ),
              if (compact) ...[
                const SizedBox(height: 12),
                description,
                const SizedBox(height: 12),
                content,
              ],
              if (fullWidthBar != null) ...[
                const SizedBox(height: 12),
                fullWidthBar!,
              ],
              const SizedBox(height: 12),
              actions,
            ],
          );
        },
      ),
    );
  }
}

class WindowsSettingsButton extends StatelessWidget {
  const WindowsSettingsButton({
    super.key,
    required this.onPressed,
    required this.icon,
    required this.label,
    this.purple = false,
  });
  final VoidCallback? onPressed;
  final Widget icon;
  final String label;
  final bool purple;

  @override
  Widget build(BuildContext context) {
    WindowsAppearance.watch(context);
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: Theme.of(context).colorScheme.onSurface,
        backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
        disabledForegroundColor: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.38),
        minimumSize: const Size(double.infinity, 40),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          icon,
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(fontFamily: 'Segoe UI', fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
