import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'core/widgets/brand.dart';
import 'features/about/about_screen.dart';
import 'features/chat/chat_screen.dart';
import 'features/conversations/conversations_screen.dart';
import 'features/entity/entity_screen.dart';
import 'features/explorer/explorer_screen.dart';
import 'features/home/home_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/statistics/statistics_screen.dart';
import 'features/layout/app_shell.dart';

/// Builds the single navigation graph for the whole app.
///
/// Every screen renders inside [AppScaffold] so the sidebar/drawer, theme
/// toggle and responsive breakpoints stay consistent while routes change.
/// Exposed as a factory so widget tests can create an isolated router.
GoRouter createAppRouter({String initialLocation = '/'}) {
  return GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => const HomeScreen(),
      ),
      GoRoute(
        path: '/chat',
        builder: (context, state) => ChatScreen(
          initialQuestion: state.uri.queryParameters['q'],
          initialConversationId: state.uri.queryParameters['c'],
        ),
      ),
      GoRoute(
        path: '/conversations',
        builder: (context, state) => ConversationsScreen(
          focusSearch: state.uri.queryParameters['focus'] == 'search',
        ),
      ),
      GoRoute(
        path: '/explorer',
        builder: (context, state) => ExplorerScreen(
          initialId: state.uri.queryParameters['id'],
        ),
      ),
      GoRoute(
        path: '/statistics',
        builder: (context, state) => const StatisticsScreen(),
      ),
      GoRoute(
        path: '/settings',
        builder: (context, state) => const SettingsScreen(),
      ),
      GoRoute(
        path: '/about',
        builder: (context, state) => const AboutScreen(),
      ),
      GoRoute(
        path: '/entity',
        builder: (context, state) => EntityScreen(
          entityId: state.uri.queryParameters['id'] ?? '',
        ),
      ),
    ],
    errorBuilder: (context, state) => _NotFoundScreen(location: state.uri.toString()),
  );
}

/// Production router instance.
final appRouter = createAppRouter();

class _NotFoundScreen extends StatelessWidget {
  const _NotFoundScreen({required this.location});

  final String location;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppScaffold(
      title: 'Not found',
      selectedPath: '',
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CyberGraphMark(size: 54),
                const SizedBox(height: 16),
                Text('This page does not exist', style: theme.textTheme.titleLarge),
                const SizedBox(height: 6),
                Text(
                  location,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: () => context.go('/'),
                  icon: const Icon(Icons.home_outlined),
                  label: const Text('Back to home'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
