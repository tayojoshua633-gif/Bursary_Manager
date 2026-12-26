// lib/navigation/sidebar_scaffold.dart
import 'package:flutter/material.dart';
import 'quick_access_bar.dart';
import 'sidebar_navigation.dart';
import 'sidebar_state_provider.dart';

/// A scaffold wrapper that conditionally shows the sidebar on large screens
class SidebarScaffold extends StatelessWidget {
  final Widget child;
  final Map<String, dynamic> currentUser;
  final String? currentPageId;

  const SidebarScaffold({
    super.key,
    required this.child,
    required this.currentUser,
    this.currentPageId,
  });

  /// Pages that need the full screen width (wide tables), so they never show
  /// the left sidebar. The quick-access bar is still shown.
  static const fullWidthPageIds = {
    'student_management/data_sheet',
    'bills_payment/virtual_ledger',
  };

  /// Wraps [page] in a [SidebarScaffold] using the user and section of the
  /// page that [context] belongs to, so pages opened from inside the app keep
  /// the quick-access bar without needing the current user passed down.
  /// Returns [page] unchanged when [context] isn't inside a SidebarScaffold
  /// (e.g. before login).
  static Widget inherit(BuildContext context, Widget page) {
    final scope = context.getInheritedWidgetOfExactType<_QuickAccessScope>();
    if (scope == null) return page;
    return SidebarScaffold(
      currentUser: scope.currentUser,
      currentPageId: scope.currentPageId,
      child: page,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (currentPageId == 'home') {
      QuickAccessBar.homeRoute = ModalRoute.of(context);
    }

    final page = _buildPage(context);

    // Quick-access tabs are the top bar of every page; the page's own AppBar
    // sits underneath. Skipped when nested inside another SidebarScaffold.
    if (context.dependOnInheritedWidgetOfExactType<_QuickAccessScope>() !=
        null) {
      return page;
    }

    return _QuickAccessScope(
      currentUser: currentUser,
      currentPageId: currentPageId,
      child: Column(
        children: [
          QuickAccessBar(
            currentUser: currentUser,
            currentPageId: currentPageId,
          ),
          Expanded(
            // The bar already consumed the status-bar inset.
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: page,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPage(BuildContext context) {
    // Check screen size using MediaQuery
    final screenSize = MediaQuery.of(context).size;
    final shortestSide = screenSize.shortestSide;

    // Show sidebar only on 10+ inch displays (shortestSide >= 700)
    final showSidebar = shortestSide >= 700 && !fullWidthPageIds.contains(currentPageId);

    if (!showSidebar) {
      // On smaller screens, just return the child directly
      return child;
    }

    // On larger screens, show sidebar + content
    return Row(
      children: [
        // Sidebar
        SidebarNavigation(
          currentUser: currentUser,
          currentPageId: currentPageId,
          onNavigate: (pageId, page) {
            // Navigate to the selected page using push to maintain back stack
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => SidebarScaffold(
                  currentUser: currentUser,
                  currentPageId: pageId,
                  child: page,
                ),
              ),
            );
          },
        ),

        // Main content area
        Expanded(child: child),
      ],
    );
  }
}

/// Marks a subtree that already shows the quick-access bar, so a nested
/// [SidebarScaffold] doesn't draw a second one, and carries the user and
/// section for [SidebarScaffold.inherit].
class _QuickAccessScope extends InheritedWidget {
  final Map<String, dynamic> currentUser;
  final String? currentPageId;

  const _QuickAccessScope({
    required this.currentUser,
    required this.currentPageId,
    required super.child,
  });

  @override
  bool updateShouldNotify(_QuickAccessScope oldWidget) => false;
}

/// Navigation helper for sidebar-aware navigation
class SidebarNavigator {
  /// Navigate to a page with sidebar support
  static void push(
    BuildContext context,
    String pageId,
    Widget screen,
    Map<String, dynamic> currentUser,
  ) {
    // Update sidebar state if available
    final sidebarState = SidebarStateProvider.maybeOf(context);
    sidebarState?.setSelectedPage(pageId);

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SidebarScaffold(
          currentUser: currentUser,
          currentPageId: pageId,
          child: screen,
        ),
      ),
    );
  }

  /// Navigate and replace current page with sidebar support
  static void pushReplacement(
    BuildContext context,
    String pageId,
    Widget screen,
    Map<String, dynamic> currentUser,
  ) {
    // Update sidebar state if available
    final sidebarState = SidebarStateProvider.maybeOf(context);
    sidebarState?.setSelectedPage(pageId);

    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => SidebarScaffold(
          currentUser: currentUser,
          currentPageId: pageId,
          child: screen,
        ),
      ),
    );
  }

  /// Navigate and remove all previous routes
  static void pushAndRemoveUntil(
    BuildContext context,
    String pageId,
    Widget screen,
    Map<String, dynamic> currentUser,
  ) {
    // Update sidebar state if available
    final sidebarState = SidebarStateProvider.maybeOf(context);
    sidebarState?.setSelectedPage(pageId);

    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(
        builder: (_) => SidebarScaffold(
          currentUser: currentUser,
          currentPageId: pageId,
          child: screen,
        ),
      ),
      (route) => false,
    );
  }
}
