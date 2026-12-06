import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers.dart';
import 'sidebar.dart';

/// Responsive application chrome shared by every screen.
///
/// Wide layouts keep a collapsible sidebar next to the main content. Compact
/// layouts use the same sidebar as a navigation drawer. This mirrors the
/// conversational workspace pattern without duplicating navigation per screen.
class AppScaffold extends ConsumerWidget {
  const AppScaffold({
    super.key,
    required this.title,
    required this.body,
    required this.selectedPath,
    this.subtitle,
    this.actions = const [],
    this.floatingActionButton,
    this.activeConversationId,
    this.resizeToAvoidBottomInset = true,
  });

  final String title;
  final String? subtitle;
  final Widget body;
  final String selectedPath;
  final List<Widget> actions;
  final Widget? floatingActionButton;
  final String? activeConversationId;
  final bool resizeToAvoidBottomInset;

  static const _wideBreakpoint = 980.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= _wideBreakpoint;
    final collapsed = ref.watch(sidebarCollapsedProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              width: collapsed ? 86 : 280,
              child: Sidebar(
                selectedPath: selectedPath,
                collapsed: collapsed,
                activeConversationId: activeConversationId,
              ),
            ),
            VerticalDivider(width: 1, color: scheme.outlineVariant),
            Expanded(
              child: Scaffold(
                backgroundColor: theme.scaffoldBackgroundColor,
                resizeToAvoidBottomInset: resizeToAvoidBottomInset,
                appBar: _buildAppBar(context, ref, canPop: context.canPop()),
                body: body,
                floatingActionButton: floatingActionButton,
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      resizeToAvoidBottomInset: resizeToAvoidBottomInset,
      drawer: Drawer(
        child: Sidebar(
          selectedPath: selectedPath,
          inDrawer: true,
          activeConversationId: activeConversationId,
        ),
      ),
      appBar: _buildAppBar(context, ref, canPop: context.canPop(), drawer: true),
      body: body,
      floatingActionButton: floatingActionButton,
    );
  }

  AppBar _buildAppBar(
    BuildContext context,
    WidgetRef ref, {
    required bool canPop,
    bool drawer = false,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return AppBar(
      // On compact layouts the drawer is the only persistent navigation, so it
      // must stay reachable even on pushed routes. System/browser back still
      // handles the route stack; wide layouts keep a regular back button.
      leading: drawer
          ? Builder(
              builder: (buttonContext) => IconButton(
                tooltip: 'Open navigation',
                onPressed: () => Scaffold.of(buttonContext).openDrawer(),
                icon: const Icon(Icons.menu_rounded, size: 22),
              ),
            )
          : canPop
              ? IconButton(
                  tooltip: 'Back',
                  onPressed: () => context.pop(),
                  icon: const Icon(Icons.arrow_back_rounded, size: 21),
                )
              : null,
      titleSpacing: 16,
      title: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleLarge?.copyWith(fontSize: 18),
          ),
          if (subtitle != null)
            Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
        ],
      ),
      actions: [
        ...actions,
        IconButton(
          tooltip: isDark ? 'Switch to light theme' : 'Switch to dark theme',
          onPressed: () => ref
              .read(settingsProvider.notifier)
              .setThemeMode(isDark ? 'light' : 'dark'),
          icon: Icon(isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined, size: 20),
        ),
        const SizedBox(width: 6),
      ],
    );
  }
}
