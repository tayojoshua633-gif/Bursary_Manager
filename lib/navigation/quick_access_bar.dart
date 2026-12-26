// lib/navigation/quick_access_bar.dart
import 'package:flutter/material.dart';

import '../screens/menus/school_management_menu.dart';
import '../screens/menus/student_management_menu.dart';
import '../screens/menus/bills_payment_menu.dart';
import '../screens/menus/parents_management_menu.dart';
import '../screens/menus/staff_management_menu.dart';
import '../screens/menus/transportation_menu.dart';
import '../screens/menus/reports_menu.dart';
import '../screens/menus/stock_sales_menu.dart';
import '../screens/menus/expenditure_menu.dart';
import '../screens/menus/preferences_menu.dart';
import '../screens/examinations/examination_menu_screen.dart';
import 'sidebar_scaffold.dart';

/// Height of the quick-access bar (excluding the status-bar inset).
const double kQuickAccessBarHeight = 60.0;

/// One tab in the shared quick-access bar.
class _QuickTab {
  final String pageId;
  final String label;
  final IconData icon;
  final Color color;

  /// Null for the Home tab (it pops back to the dashboard instead of pushing).
  final Widget Function()? builder;

  const _QuickTab({
    required this.pageId,
    required this.label,
    required this.icon,
    required this.color,
    this.builder,
  });
}

/// The app-wide quick-access tab bar shown at the very top of every page
/// wrapped in [SidebarScaffold]. Each page's own AppBar (title, back arrow,
/// action buttons) sits directly underneath it.
class QuickAccessBar extends StatelessWidget {
  final Map<String, dynamic> currentUser;
  final String? currentPageId;

  const QuickAccessBar({
    super.key,
    required this.currentUser,
    this.currentPageId,
  });

  /// The route holding the Home dashboard, recorded by [SidebarScaffold] when
  /// it builds with page id 'home'. Tabs pop back to it before opening a menu,
  /// so the navigation stack never keeps growing.
  static Route<dynamic>? homeRoute;

  List<_QuickTab> _tabs() {
    final user = currentUser;
    return [
      const _QuickTab(
        pageId: 'home',
        label: 'Home',
        icon: Icons.home_outlined,
        color: Colors.blue,
      ),
      _QuickTab(
        pageId: 'school_management',
        label: 'School',
        icon: Icons.account_balance_outlined,
        color: Colors.deepPurple,
        builder: () => SchoolManagementMenu(currentUser: user),
      ),
      _QuickTab(
        pageId: 'student_management',
        label: 'Students',
        icon: Icons.people_outlined,
        color: Colors.green,
        builder: () => StudentManagementMenu(currentUser: user),
      ),
      _QuickTab(
        pageId: 'bills_payment',
        label: 'Bills & Payment',
        icon: Icons.receipt_long_outlined,
        color: Colors.indigo,
        builder: () => BillsPaymentMenu(currentUser: user),
      ),
      _QuickTab(
        pageId: 'parents_management',
        label: 'Parents',
        icon: Icons.family_restroom_outlined,
        color: Colors.teal,
        builder: () => ParentsManagementMenu(currentUser: user),
      ),
      _QuickTab(
        pageId: 'staff_management',
        label: 'Staff',
        icon: Icons.badge_outlined,
        color: Colors.amber,
        builder: () => StaffManagementMenu(currentUser: user),
      ),
      _QuickTab(
        pageId: 'transportation',
        label: 'Transport',
        icon: Icons.directions_bus_outlined,
        color: Colors.lightBlue,
        builder: () => TransportationMenu(currentUser: user),
      ),
      _QuickTab(
        pageId: 'reports',
        label: 'Reports',
        icon: Icons.bar_chart_outlined,
        color: Colors.deepOrange,
        builder: () => ReportsMenu(currentUser: user),
      ),
      _QuickTab(
        pageId: 'stock_sales',
        label: 'Stock & Sales',
        icon: Icons.inventory_2_outlined,
        color: Colors.brown,
        builder: () => StockSalesMenu(currentUser: user),
      ),
      _QuickTab(
        pageId: 'expenditure',
        label: 'Expenditure',
        icon: Icons.money_off_outlined,
        color: Colors.purple,
        builder: () => ExpenditureMenu(currentUser: user),
      ),
      _QuickTab(
        pageId: 'external_examinations',
        label: 'External Exams',
        icon: Icons.assignment_outlined,
        color: Colors.cyan,
        builder: () => ExaminationMenuScreen(currentUser: user),
      ),
      _QuickTab(
        pageId: 'preferences',
        label: 'Preferences',
        icon: Icons.settings_outlined,
        color: Colors.blueGrey,
        builder: () => PreferencesMenu(currentUser: user),
      ),
    ];
  }

  /// The tab whose section the current page belongs to (longest matching
  /// page-id prefix).
  String? _activeTabId(List<_QuickTab> tabs) {
    final current = currentPageId;
    if (current == null) return null;
    String? best;
    for (final t in tabs) {
      final matches = current == t.pageId || current.startsWith('${t.pageId}/');
      if (matches && (best == null || t.pageId.length > best.length)) {
        best = t.pageId;
      }
    }
    return best;
  }

  Future<void> _open(BuildContext context, _QuickTab tab) async {
    final navigator = Navigator.of(context);
    final home = homeRoute;

    // Walk back to the Home dashboard, but stop at any page that guards
    // against leaving (e.g. unsaved changes) and let it ask the user first.
    Route<dynamic>? blocked;
    navigator.popUntil((route) {
      if (route == home || route.isFirst) return true;
      if (route is ModalRoute &&
          route.popDisposition == RoutePopDisposition.doNotPop) {
        blocked = route;
        return true;
      }
      return false;
    });
    if (blocked != null) {
      await navigator.maybePop();
      return;
    }

    final builder = tab.builder;
    if (builder == null) return; // Home tab — already there
    navigator.push(
      MaterialPageRoute(
        builder: (_) => SidebarScaffold(
          currentUser: currentUser,
          currentPageId: tab.pageId,
          child: builder(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // A shade darker than the Home AppBar so the two bars read as separate.
    final barColor = Color.lerp(Colors.indigo.shade700, Colors.black, 0.28)!;
    final tabs = _tabs();
    final activeId = _activeTabId(tabs);

    return Material(
      color: barColor,
      elevation: 2,
      child: Padding(
        padding: EdgeInsets.only(top: MediaQuery.of(context).padding.top),
        child: SizedBox(
          height: kQuickAccessBarHeight,
          child: LayoutBuilder(
            builder: (context, constraints) {
              const minTabWidth = 96.0;
              final fits = constraints.maxWidth / tabs.length >= minTabWidth;

              Widget tabFor(_QuickTab t) => _QuickTabButton(
                tab: t,
                selected: t.pageId == activeId,
                onTap: () => _open(context, t),
              );

              if (fits) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [for (final t in tabs) Expanded(child: tabFor(t))],
                );
              }
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final t in tabs)
                      SizedBox(width: minTabWidth, child: tabFor(t)),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _QuickTabButton extends StatelessWidget {
  final _QuickTab tab;
  final bool selected;
  final VoidCallback onTap;

  const _QuickTabButton({
    required this.tab,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // Lightened section colour stays readable on the dark bar.
    final accent = Color.lerp(tab.color, Colors.white, 0.45)!;
    final fg = selected ? Colors.white : Colors.white.withValues(alpha: 0.85);

    return Tooltip(
      message: tab.label,
      waitDuration: const Duration(milliseconds: 600),
      child: Material(
        color: selected
            ? Colors.white.withValues(alpha: 0.22)
            : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: selected
                      ? Colors.white
                      : accent.withValues(alpha: 0.6),
                  width: selected ? 4 : 2,
                ),
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(tab.icon, size: 22, color: selected ? fg : accent),
                const SizedBox(height: 3),
                Text(
                  tab.label,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.bold : FontWeight.w600,
                    color: fg,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
