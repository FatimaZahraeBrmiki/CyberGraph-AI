import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config.dart';
import '../../core/format.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/brand.dart';
import '../../data/models/stats.dart';
import '../chat/chat_controller.dart';

class SidebarCollapsed extends Notifier<bool> {
  @override
  bool build() => false;

  void toggle() => state = !state;

  void set(bool value) => state = value;
}

final sidebarCollapsedProvider =
    NotifierProvider<SidebarCollapsed, bool>(SidebarCollapsed.new);

class Sidebar extends ConsumerWidget {
  const Sidebar({
    super.key,
    required this.selectedPath,
    this.collapsed = false,
    this.inDrawer = false,
    this.activeConversationId,
  });

  final String selectedPath;
  final bool collapsed;
  final bool inDrawer;
  final String? activeConversationId;

  void _closeDrawerIfNeeded(BuildContext context) {
    if (inDrawer) Navigator.of(context).pop();
  }

  void _go(BuildContext context, String path) {
    _closeDrawerIfNeeded(context);
    context.go(path);
  }

  void _newChat(BuildContext context, WidgetRef ref) {
    ref.read(chatProvider.notifier).reset();
    _closeDrawerIfNeeded(context);
    context.go('/chat');
  }

  bool _selected(String path) {
    if (path == '/') return selectedPath == '/';
    if (path == '/conversations?focus=search') {
      return selectedPath.startsWith('/conversations?focus=search');
    }
    if (path == '/conversations') {
      return selectedPath == '/conversations';
    }
    return selectedPath == path || selectedPath.startsWith('$path?');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recent = ref.watch(recentConversationsProvider);
    final health = ref.watch(healthProvider);

    return Material(
      color: Colors.transparent,
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [CyberGraphTheme.sidebarStart, CyberGraphTheme.sidebarEnd],
          ),
        ),
        child: SafeArea(
          right: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(collapsed ? 16 : 18, 16, collapsed ? 10 : 10, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: CyberGraphBrand(
                        compact: collapsed,
                        light: true,
                        onTap: () => _go(context, '/'),
                      ),
                    ),
                    if (!collapsed && !inDrawer)
                      IconButton(
                        tooltip: 'Collapse sidebar',
                        onPressed: () =>
                            ref.read(sidebarCollapsedProvider.notifier).set(true),
                        icon: const Icon(Icons.keyboard_double_arrow_left_rounded,
                            color: Colors.white54, size: 20),
                      ),
                    if (!collapsed && inDrawer)
                      IconButton(
                        tooltip: 'Close navigation',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close, color: Colors.white54, size: 20),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(collapsed ? 13 : 14, 6, collapsed ? 13 : 14, 10),
                child: collapsed
                    ? Tooltip(
                        message: 'New chat',
                        child: InkWell(
                          onTap: () => _newChat(context, ref),
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            height: 46,
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [Color(0xFF0EA5E9), Color(0xFF0891B2)],
                              ),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(Icons.add_comment_outlined,
                                color: Colors.white, size: 20),
                          ),
                        ),
                      )
                    : SizedBox(
                        height: 46,
                        child: FilledButton.icon(
                          onPressed: () => _newChat(context, ref),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF0EA5E9),
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          icon: const Icon(Icons.add_comment_outlined, size: 19),
                          label: const Text('New chat'),
                        ),
                      ),
              ),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.symmetric(horizontal: collapsed ? 10 : 12),
                  children: [
                    if (!collapsed)
                      const _SidebarLabel('WORKSPACE')
                    else
                      const SizedBox(height: 4),
                    _NavItem(
                      icon: Icons.home_outlined,
                      selectedIcon: Icons.home_rounded,
                      label: 'Home',
                      collapsed: collapsed,
                      selected: _selected('/'),
                      onTap: () => _go(context, '/'),
                    ),
                    _NavItem(
                      icon: Icons.chat_bubble_outline_rounded,
                      selectedIcon: Icons.chat_bubble_rounded,
                      label: 'Chat',
                      collapsed: collapsed,
                      selected: _selected('/chat'),
                      onTap: () => _go(context, '/chat'),
                    ),
                    _NavItem(
                      icon: Icons.history_rounded,
                      label: 'Chat history',
                      collapsed: collapsed,
                      selected: _selected('/conversations'),
                      onTap: () => _go(context, '/conversations'),
                    ),
                    _NavItem(
                      icon: Icons.manage_search_rounded,
                      label: 'Search conversations',
                      collapsed: collapsed,
                      selected: _selected('/conversations?focus=search'),
                      onTap: () => _go(context, '/conversations?focus=search'),
                    ),
                    _NavItem(
                      icon: Icons.hub_outlined,
                      selectedIcon: Icons.hub_rounded,
                      label: 'Knowledge graph',
                      collapsed: collapsed,
                      selected: _selected('/explorer'),
                      onTap: () => _go(context, '/explorer'),
                    ),
                    _NavItem(
                      icon: Icons.query_stats_outlined,
                      selectedIcon: Icons.query_stats_rounded,
                      label: 'Statistics',
                      collapsed: collapsed,
                      selected: _selected('/statistics'),
                      onTap: () => _go(context, '/statistics'),
                    ),
                    _NavItem(
                      icon: Icons.settings_outlined,
                      selectedIcon: Icons.settings_rounded,
                      label: 'Settings',
                      collapsed: collapsed,
                      selected: _selected('/settings'),
                      onTap: () => _go(context, '/settings'),
                    ),
                    if (!collapsed) ...[
                      const SizedBox(height: 18),
                      const _SidebarLabel('RECENT'),
                      if (recent.isEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                          child: Text(
                            'Conversations you start appear here. History stays on this device.',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.36),
                              fontSize: 10.5,
                              height: 1.4,
                            ),
                          ),
                        )
                      else
                        for (final conversation in recent)
                          _RecentTile(
                            title: conversation.title,
                            time: formatRelative(conversation.updatedAt),
                            active: activeConversationId == conversation.id,
                            onTap: () {
                              _closeDrawerIfNeeded(context);
                              context.go('/chat?c=${Uri.encodeComponent(conversation.id)}');
                            },
                          ),
                      const SizedBox(height: 10),
                    ],
                  ],
                ),
              ),
              if (collapsed)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
                  child: Tooltip(
                    message: 'Expand sidebar',
                    child: IconButton(
                      onPressed: () =>
                          ref.read(sidebarCollapsedProvider.notifier).set(false),
                      icon: const Icon(Icons.keyboard_double_arrow_right_rounded,
                          color: Colors.white54, size: 20),
                    ),
                  ),
                ),
              _SidebarFooter(
                health: health,
                collapsed: collapsed,
                onTap: () => _go(context, '/settings'),
              ),
              if (!collapsed)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
                  child: Row(
                    children: [
                      Text(
                        'v${AppConfig.appVersion}',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.28),
                          fontSize: 9.5,
                        ),
                      ),
                      const Spacer(),
                      GestureDetector(
                        onTap: () => _go(context, '/about'),
                        child: Text(
                          'About',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.44),
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarLabel extends StatelessWidget {
  const _SidebarLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 7),
      child: Text(
        label,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.30),
          fontSize: 9,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.2,
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.collapsed,
    required this.selected,
    required this.onTap,
    this.selectedIcon,
  });

  final IconData icon;
  final IconData? selectedIcon;
  final String label;
  final bool collapsed;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF67E8F9);
    final content = AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      margin: const EdgeInsets.only(bottom: 3),
      decoration: BoxDecoration(
        color: selected ? accent.withValues(alpha: 0.13) : Colors.transparent,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: selected ? accent.withValues(alpha: 0.22) : Colors.transparent,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: SizedBox(
          height: 44,
          child: Row(
            mainAxisAlignment:
                collapsed ? MainAxisAlignment.center : MainAxisAlignment.start,
            children: [
              if (!collapsed) const SizedBox(width: 12),
              Icon(
                selected ? (selectedIcon ?? icon) : icon,
                size: 18,
                color: selected ? accent : Colors.white.withValues(alpha: 0.58),
              ),
              if (!collapsed) ...[
                const SizedBox(width: 11),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selected ? Colors.white : Colors.white.withValues(alpha: 0.68),
                      fontSize: 12.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
                if (selected)
                  Container(
                    width: 3,
                    height: 15,
                    margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
    return collapsed ? Tooltip(message: label, child: content) : content;
  }
}

class _RecentTile extends StatelessWidget {
  const _RecentTile({
    required this.title,
    required this.time,
    required this.active,
    required this.onTap,
  });

  final String title;
  final String time;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: active ? Colors.white.withValues(alpha: 0.08) : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            children: [
              Icon(Icons.chat_bubble_outline,
                  size: 13, color: Colors.white.withValues(alpha: 0.38)),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: active ? 0.88 : 0.66),
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      time,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.28),
                        fontSize: 8.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarFooter extends StatelessWidget {
  const _SidebarFooter({
    required this.health,
    required this.collapsed,
    required this.onTap,
  });

  final AsyncValue<HealthStatus> health;
  final bool collapsed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (color, label) = health.when(
      loading: () => (const Color(0xFF78909C), 'Checking backend'),
      error: (error, _) => (const Color(0xFFEF5350), 'Backend offline'),
      data: (value) => value.healthy
          ? (const Color(0xFF4ADE80), 'Backend online')
          : (const Color(0xFFFBBF24), 'Backend degraded'),
    );

    return Padding(
      padding: EdgeInsets.fromLTRB(collapsed ? 14 : 16, 4, collapsed ? 14 : 16, 10),
      child: Tooltip(
        message: '$label — open settings',
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(9),
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: collapsed ? 0 : 10, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.045),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
            ),
            child: Row(
              mainAxisAlignment:
                  collapsed ? MainAxisAlignment.center : MainAxisAlignment.start,
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(color: color.withValues(alpha: 0.35), blurRadius: 5),
                    ],
                  ),
                ),
                if (!collapsed) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.58),
                        fontSize: 10,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
