import 'windows_mobile_login_codes.dart';
import 'windows_appearance.dart';
import '../shared/liquid_glass_theme.dart';
import 'package:flutter/material.dart';
import 'windows_ui_localization.dart' as ui;

enum WindowsAdminPage {
  dashboard, students, fees, storeExtra, exams, teachers, salary, support,
  expenses, attendance, templates, mobileLoginCodes,
}

class WindowsAdminDrawerScope extends InheritedWidget {
  const WindowsAdminDrawerScope({
    super.key,
    required this.openDrawer,
    required super.child,
  });

  final VoidCallback openDrawer;

  static VoidCallback? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WindowsAdminDrawerScope>()?.openDrawer;

  @override
  bool updateShouldNotify(WindowsAdminDrawerScope oldWidget) =>
      openDrawer != oldWidget.openDrawer;
}

Widget windowsAdminDrawerMenuButton(VoidCallback onPressed) => Material(
      color: WindowsAppearance.background(Colors.transparent),
      child: InkWell(
        borderRadius: BorderRadius.circular(13),
        onTap: onPressed,
        child: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: WindowsAppearance.gradientColors(
                const [Color(0xFF00A884), Color(0xFF00C896)],
              ),
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(13),
            boxShadow: [
              BoxShadow(
                color: WindowsAppearance.shadow(
                  const Color(0xFF00A884).withValues(alpha: 0.22),
                ),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Icon(
            Icons.menu_rounded,
            color: WindowsAppearance.foreground(Colors.white),
            size: 25,
          ),
        ),
      ),
    );

Widget? windowsAdminLeadingButton(BuildContext context) {
  final openDrawer = WindowsAdminDrawerScope.maybeOf(context);
  if (openDrawer == null) return null;
  return Align(
    alignment: Alignment.centerLeft,
    child: Padding(
      padding: const EdgeInsets.only(left: 16),
      child: windowsAdminDrawerMenuButton(openDrawer),
    ),
  );
}

/// Both the dashboard drawer and analytics rail use this exact navigation.
class WindowsAdminSidebar extends StatelessWidget {
  const WindowsAdminSidebar({super.key, required this.header,
    required this.onSelected, required this.onLogout, this.activePage});
  static const double width = 320;
  final Widget header;
  final ValueChanged<WindowsAdminPage> onSelected;
  final VoidCallback onLogout;
  final WindowsAdminPage? activePage;
  static const entries = <(WindowsAdminPage, String, String, IconData, Color)>[
    (WindowsAdminPage.dashboard, 'Dashboard', 'School overview & notices', Icons.dashboard_rounded, Color(0xFF00D9A5)),
    (WindowsAdminPage.students, 'Student Records', 'Students, profiles & ID cards', Icons.people_alt_rounded, Color(0xFF00A884)),
    (WindowsAdminPage.fees, 'Fees Collection', 'Collect fees, receipts & dues', Icons.payments_rounded, Colors.greenAccent),
    (WindowsAdminPage.storeExtra, 'Store & Extra Fees', 'Books, uniform, bag & event fees', Icons.shopping_bag_rounded, Colors.tealAccent),
    (WindowsAdminPage.exams, 'Exam Center', 'Marks, results & report cards', Icons.fact_check_rounded, Colors.orangeAccent),
    (WindowsAdminPage.teachers, 'Teachers', 'Directory, profiles & schedules', Icons.school_rounded, Colors.purpleAccent),
    (WindowsAdminPage.salary, 'Staff Salary', 'Teachers, staff & workers', Icons.account_balance_wallet_rounded, Colors.purpleAccent),
    (WindowsAdminPage.support, 'App Support', 'Report a Windows app problem', Icons.support_agent_rounded, Color(0xFF00D9A5)),
    (WindowsAdminPage.expenses, 'School Expenses', 'Expense entry, ledger & reports', Icons.receipt_long_rounded, Colors.amberAccent),
    (WindowsAdminPage.attendance, 'Attendance', 'Student / teacher records & calendar', Icons.event_available_rounded, Color(0xFF69C2FF)),
    (WindowsAdminPage.templates, 'Templates', 'ID cards, report cards & receipts', Icons.dashboard_customize_rounded, Color(0xFFCE93D8)),
  ];
  @override
  Widget build(BuildContext context) { WindowsAppearance.watch(context); return SizedBox(
    width: width,
    child: Material(
      color: WindowsAppearance.background(const Color(0xFF06131A)),
      clipBehavior: Clip.hardEdge,
      child: SafeArea(
        child: Column(children: [
          header,
          const Divider(height: 1),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(top: 4, bottom: 8),
              physics: const ClampingScrollPhysics(),
              children: [
                for (final entry in const <(WindowsAdminPage, String, String, IconData, Color)>[
                  ...entries,
                  (WindowsAdminPage.mobileLoginCodes, 'Mobile Login Codes', 'Active school code requests', Icons.password_rounded, Colors.tealAccent),
                ]) ...[
                  Builder(
                    builder: (context) {
                      final isActive = entry.$1 == activePage;
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        child: Material(
                          color: WindowsAppearance.primary.withValues(alpha: isActive ? .24 : .07),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: BorderSide(
                              color: WindowsAppearance.primary.withValues(alpha: isActive ? .85 : .18),
                              width: isActive ? 1.6 : 1.0,
                            ),
                          ),
                          child: ListTile(
                            key: ValueKey('admin-nav-${entry.$1.name}'),
                            selected: isActive,
                            leading: Icon(entry.$4, color: WindowsAppearance.primary),
                            title: ui.Text(entry.$2, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: 'Segoe UI', fontSize: 12.5, fontWeight: isActive ? FontWeight.w900 : FontWeight.w800, color: isActive ? WindowsAppearance.foreground(Colors.white) : null)),
                            subtitle: ui.Text(entry.$3, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: 'Segoe UI', fontSize: 10, color: WindowsAppearance.foreground(isActive ? Colors.white70 : Colors.white54))),
                            trailing: Icon(isActive ? Icons.check_circle_rounded : Icons.chevron_right_rounded, color: WindowsAppearance.primary, size: isActive ? 19 : 22),
                            onTap: () => onSelected(entry.$1),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: ui.Text('Vidya Saarthi • School Management', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: 'Segoe UI', color: WindowsAppearance.foreground(Colors.white38), fontSize: 10)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
            child: SizedBox(
              width: double.infinity,
              child: TextButton.icon(
                key: const ValueKey('admin-logout'),
                onPressed: onLogout,
                style: TextButton.styleFrom(foregroundColor: WindowsAppearance.primary),
                icon: const Icon(Icons.logout_rounded),
                label: const ui.Text('Logout'),
              ),
            ),
          ),
        ]),
      ),
    ),
  ); }
}
