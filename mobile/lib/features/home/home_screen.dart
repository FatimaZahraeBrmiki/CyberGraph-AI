import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config.dart';
import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/brand.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/section_header.dart';
import '../../core/widgets/stat_card.dart';
import '../../core/widgets/status_pill.dart';
import '../../data/models/conversation.dart';
import '../../data/models/stats.dart';
import '../layout/app_shell.dart';
import 'home_controller.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  late final TextEditingController _quickAsk;

  @override
  void initState() {
    super.initState();
    _quickAsk = TextEditingController(text: ref.read(homeSearchQueryProvider));
  }

  @override
  void dispose() {
    _quickAsk.dispose();
    super.dispose();
  }

  void _ask(String question) {
    final trimmed = question.trim();
    if (trimmed.isEmpty) return;
    _quickAsk.clear();
    ref.read(homeSearchQueryProvider.notifier).clear();
    context.push('/chat?q=${Uri.encodeComponent(trimmed)}');
  }

  Future<void> _refresh() async {
    ref.invalidate(healthProvider);
    ref.invalidate(statisticsProvider);
    try {
      await ref.read(healthProvider.future);
    } catch (_) {
      // The error surface is rendered by the status strip.
    }
    try {
      await ref.read(statisticsProvider.future);
    } catch (_) {
      // The error surface is rendered by the statistics section.
    }
  }

  @override
  Widget build(BuildContext context) {
    final statistics = ref.watch(statisticsProvider);
    final health = ref.watch(healthProvider);
    final recent = ref.watch(recentConversationsProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return AppScaffold(
      title: AppConfig.appName,
      subtitle: 'Grounded cybersecurity intelligence',
      selectedPath: '/',
      actions: [
        IconButton(
          tooltip: 'Refresh live data',
          onPressed: _refresh,
          icon: const Icon(Icons.refresh_rounded, size: 20),
        ),
      ],
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 30),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1120),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Hero(
                      controller: _quickAsk,
                      onAsk: _ask,
                      onStartChat: () => context.push('/chat'),
                      onExplore: () => context.push('/explorer'),
                    ),
                    const SizedBox(height: 14),
                    _ServiceStrip(health: health),
                    const SizedBox(height: 24),
                    SectionHeader(
                      title: 'Knowledge graph',
                      subtitle: 'Live counts and coverage from the statistics endpoint',
                      icon: Icons.hub_outlined,
                      actionLabel: 'Open statistics',
                      onAction: () => context.push('/statistics'),
                    ),
                    const SizedBox(height: 9),
                    statistics.when(
                      loading: () => const _StatsSkeleton(),
                      error: (error, _) => ErrorStateCard(
                        error: error,
                        onRetry: () => ref.invalidate(statisticsProvider),
                        onSettings: () => context.push('/settings'),
                      ),
                      data: (stats) => _StatsOverview(stats: stats),
                    ),
                    const SizedBox(height: 24),
                    SectionHeader(
                      title: 'Suggested questions',
                      subtitle: 'Real prompts the Graph RAG pipeline is designed to answer',
                      icon: Icons.bolt_outlined,
                      actionLabel: 'Open chat',
                      onAction: () => context.push('/chat'),
                    ),
                    const SizedBox(height: 9),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final question in AppConfig.suggestedQuestions.take(8))
                          ActionChip(
                            avatar: Icon(Icons.arrow_outward_rounded,
                                size: 14, color: scheme.primary),
                            label: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 330),
                              child: Text(
                                question,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            onPressed: () => _ask(question),
                          ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    SectionHeader(
                      title: 'Recent conversations',
                      subtitle: recent.isEmpty
                          ? 'Conversations you start are saved on this device'
                          : '${recent.length} conversation${recent.length == 1 ? '' : 's'} saved locally',
                      icon: Icons.history_rounded,
                      actionLabel: recent.isEmpty ? null : 'View all',
                      onAction: recent.isEmpty
                          ? null
                          : () => context.push('/conversations'),
                    ),
                    const SizedBox(height: 9),
                    if (recent.isEmpty)
                      _EmptyHistory(onStart: () => context.push('/chat'))
                    else
                      _RecentList(
                        conversations: recent,
                        onOpen: (conversation) => context.push(
                          '/chat?c=${Uri.encodeComponent(conversation.id)}',
                        ),
                        onClear: _confirmClear,
                        onViewAll: () => context.push('/conversations'),
                      ),
                    const SizedBox(height: 24),
                    const _DataLimitationsCard(),
                    const SizedBox(height: 14),
                    Text(
                      'Evidence is grounded in NVD, MITRE CWE/CAPEC/ATT&CK, CISA KEV, '
                      'FIRST EPSS and OSV. This assistant is educational and defensive; '
                      'it is not an operational exploit guide.',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.outline,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmClear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Clear local history?'),
        content: const Text(
          'This removes every conversation transcript stored on this device. '
          'The backend does not keep a copy, so deleted transcripts cannot be restored.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Clear history'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(conversationsProvider.notifier).clear();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Local conversation history cleared')),
      );
    }
  }
}

class _Hero extends StatelessWidget {
  const _Hero({
    required this.controller,
    required this.onAsk,
    required this.onStartChat,
    required this.onExplore,
  });

  final TextEditingController controller;
  final ValueChanged<String> onAsk;
  final VoidCallback onStartChat;
  final VoidCallback onExplore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? const [Color(0xFF10233C), Color(0xFF0A1626)]
              : const [Color(0xFFEAF4FF), Color(0xFFF7FBFF)],
        ),
        border: Border.all(
          color: scheme.primary.withValues(alpha: isDark ? 0.28 : 0.16),
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(
          children: [
            Positioned(
              right: -70,
              top: -80,
              child: Container(
                width: 250,
                height: 250,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.primary.withValues(alpha: isDark ? 0.10 : 0.06),
                ),
              ),
            ),
            Positioned(
              right: 80,
              bottom: -110,
              child: Container(
                width: 230,
                height: 230,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF22D3EE).withValues(alpha: isDark ? 0.07 : 0.05),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const CyberGraphMark(size: 40),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Grounded cybersecurity answers',
                              style: theme.textTheme.headlineSmall?.copyWith(
                                fontSize: 23,
                                height: 1.15,
                              ),
                            ),
                            Text(
                              'Every fact cites graph evidence.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 13),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: Text(
                      'Ask about vulnerabilities, weaknesses, attack patterns, ATT&CK '
                      'techniques, mitigations, groups and packages. CyberGraph retrieves '
                      'the relevant graph slice, answers with citations, and shows the '
                      'relationship path it used.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.55,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: TextField(
                      controller: controller,
                      onSubmitted: onAsk,
                      textInputAction: TextInputAction.send,
                      decoration: InputDecoration(
                        hintText: 'Ask a question, e.g. Is CVE-2021-44228 known to be exploited?',
                        prefixIcon: const Icon(Icons.search_rounded, size: 20),
                        filled: true,
                        fillColor: isDark ? const Color(0xFF0B1322) : Colors.white,
                        suffixIcon: Padding(
                          padding: const EdgeInsets.only(right: 5),
                          child: IconButton.filled(
                            tooltip: 'Ask in chat',
                            onPressed: () => onAsk(controller.text),
                            icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: onStartChat,
                        icon: const Icon(Icons.chat_bubble_outline, size: 18),
                        label: const Text('Start a chat'),
                      ),
                      OutlinedButton.icon(
                        onPressed: onExplore,
                        icon: const Icon(Icons.hub_outlined, size: 18),
                        label: const Text('Explore knowledge graph'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ServiceStrip extends StatelessWidget {
  const _ServiceStrip({required this.health});

  final AsyncValue<HealthStatus> health;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    void openSettings() => context.push('/settings');
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        children: [
          Expanded(
            child: health.when(
              loading: () => const Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  StatusPill(label: 'Backend', health: ServiceHealth.unknown, detail: 'checking…'),
                  StatusPill(label: 'Neo4j', health: ServiceHealth.unknown),
                  StatusPill(label: 'Ollama', health: ServiceHealth.unknown),
                ],
              ),
              error: (error, _) => Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  StatusPill(
                    label: 'Backend offline',
                    health: ServiceHealth.offline,
                    detail: error is AppException ? error.title : null,
                    onTap: openSettings,
                  ),
                  const StatusPill(label: 'Neo4j', health: ServiceHealth.unknown),
                  const StatusPill(label: 'Ollama', health: ServiceHealth.unknown),
                ],
              ),
              data: (status) => Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  StatusPill(
                    label: status.healthy ? 'Backend online' : 'Backend degraded',
                    health: status.healthy ? ServiceHealth.ok : ServiceHealth.warning,
                    detail: 'v${status.version}',
                    onTap: openSettings,
                  ),
                  StatusPill(
                    label: 'Neo4j',
                    health: status.neo4j ? ServiceHealth.ok : ServiceHealth.offline,
                  ),
                  StatusPill(
                    label: 'Ollama',
                    health: status.ollama ? ServiceHealth.ok : ServiceHealth.offline,
                    detail: status.llmModel,
                  ),
                  StatusPill(
                    label: 'Vector indexes',
                    health: status.vectorIndexes.isEmpty
                        ? ServiceHealth.warning
                        : ServiceHealth.ok,
                    detail: status.vectorIndexes.isEmpty
                        ? 'not ready'
                        : '${status.vectorIndexes.length}',
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: 'Configure backend',
            visualDensity: VisualDensity.compact,
            onPressed: openSettings,
            icon: Icon(Icons.settings_outlined, size: 18, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _StatsOverview extends StatelessWidget {
  const _StatsOverview({required this.stats});

  final GraphStatistics stats;

  @override
  Widget build(BuildContext context) {
    final ordered = _orderedNodeCounts(stats);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 920
                ? 4
                : constraints.maxWidth >= 560
                    ? 2
                    : 1;
            const gap = 8.0;
            final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                SizedBox(
                  width: width,
                  child: StatCard(
                    label: 'Nodes',
                    value: stats.nodeTotal.toString(),
                    icon: Icons.hub_outlined,
                    color: const Color(0xFF0EA5E9),
                    caption: 'across ${stats.nodes.length} types',
                  ),
                ),
                SizedBox(
                  width: width,
                  child: StatCard(
                    label: 'Relationships',
                    value: stats.relationshipTotal.toString(),
                    icon: Icons.share_outlined,
                    color: const Color(0xFF14B8A6),
                    caption: '${stats.relationships.length} relationship types',
                  ),
                ),
                SizedBox(
                  width: width,
                  child: StatCard(
                    label: 'Data sources',
                    value: stats.sources.length.toString(),
                    icon: Icons.dataset_outlined,
                    color: const Color(0xFFF59E0B),
                    caption: 'ingestion manifests',
                  ),
                ),
                SizedBox(
                  width: width,
                  child: StatCard(
                    label: 'Last ingestion',
                    value: formatDate(stats.lastIngestion),
                    icon: Icons.schedule_rounded,
                    color: const Color(0xFF8B5CF6),
                    caption: stats.lastIngestion == null
                        ? 'no ingestion recorded'
                        : formatTimestamp(stats.lastIngestion).split(' ').last,
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 9),
        if (ordered.isEmpty)
          const InlineNotice(
            icon: Icons.inbox_outlined,
            title: 'The graph is empty',
            message: 'No nodes are loaded yet. Run the ingestion pipeline on the backend, '
                'then refresh this page. The app never fills in mock graph data.',
          )
        else
          Card(
            child: Padding(
              padding: const EdgeInsets.all(13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Node coverage',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 9),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: [
                      for (final entry in ordered)
                        Container(
                          padding: const EdgeInsets.fromLTRB(8, 5, 9, 5),
                          decoration: BoxDecoration(
                            color: entityColor(entry.key).withValues(alpha: isDark ? 0.13 : 0.07),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: entityColor(entry.key).withValues(alpha: 0.26),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(entityIcon(entry.key),
                                  size: 13, color: entityColor(entry.key)),
                              const SizedBox(width: 5),
                              Text(
                                entry.key,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: entityColor(entry.key),
                                ),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                compactNumber(entry.value),
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: Theme.of(context).colorScheme.onSurface,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Counts come directly from GET /api/statistics. '
                    'Data freshness depends on the last ingestion run.',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: Theme.of(context).colorScheme.outline,
                          fontSize: 9.5,
                        ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

List<MapEntry<String, int>> _orderedNodeCounts(GraphStatistics stats) {
  final ordered = <MapEntry<String, int>>[];
  for (final label in AppConfig.nodeTypeOrder) {
    final count = stats.nodes[label] ?? 0;
    if (count > 0) ordered.add(MapEntry(label, count));
  }
  for (final entry in stats.nodes.entries) {
    if (!AppConfig.nodeTypeOrder.contains(entry.key) && entry.value > 0) {
      ordered.add(entry);
    }
  }
  return ordered;
}

class _StatsSkeleton extends StatelessWidget {
  const _StatsSkeleton();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns =
            constraints.maxWidth >= 920 ? 4 : constraints.maxWidth >= 560 ? 2 : 1;
        const gap = 8.0;
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Column(
          children: [
            Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (var index = 0; index < 4; index++)
                  SizedBox(
                    width: width,
                    child: const SkeletonBox(height: 72, radius: 16),
                  ),
              ],
            ),
            const SizedBox(height: 9),
            const SkeletonBox(height: 90, radius: 16),
          ],
        );
      },
    );
  }
}

class _RecentList extends StatelessWidget {
  const _RecentList({
    required this.conversations,
    required this.onOpen,
    required this.onClear,
    required this.onViewAll,
  });

  final List<Conversation> conversations;
  final ValueChanged<Conversation> onOpen;
  final VoidCallback onClear;
  final VoidCallback onViewAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      child: Column(
        children: [
          for (var index = 0; index < conversations.length; index++) ...[
            ListTile(
              leading: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  Icons.chat_bubble_outline_rounded,
                  size: 17,
                  color: scheme.onPrimaryContainer,
                ),
              ),
              title: Text(
                conversations[index].title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                '${conversations[index].preview}\n'
                '${formatRelative(conversations[index].updatedAt)} · '
                '${conversations[index].messageCount} messages',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              isThreeLine: true,
              trailing: const Icon(Icons.chevron_right, size: 18),
              onTap: () => onOpen(conversations[index]),
            ),
            if (index < conversations.length - 1) const Divider(height: 1),
          ],
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: Row(
              children: [
                TextButton.icon(
                  onPressed: onClear,
                  icon: const Icon(Icons.delete_sweep_outlined, size: 17),
                  label: const Text('Clear local history'),
                ),
                const Spacer(),
                TextButton(
                  onPressed: onViewAll,
                  child: const Text('All conversations'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyHistory extends StatelessWidget {
  const _EmptyHistory({required this.onStart});

  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      color: scheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(Icons.forum_outlined, color: scheme.onSurfaceVariant, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('No conversations yet', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text(
                    'Ask your first question. Transcripts stay on this device; '
                    'the backend only receives the conversation ID.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            FilledButton.tonalIcon(
              onPressed: onStart,
              icon: const Icon(Icons.add_comment_outlined, size: 17),
              label: const Text('New chat'),
            ),
          ],
        ),
      ),
    );
  }
}

class _DataLimitationsCard extends StatelessWidget {
  const _DataLimitationsCard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.policy_outlined, size: 18, color: scheme.primary),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    'How to read grounded answers',
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Mapping gaps are real: not every CVE has a CWE, not every CWE has CAPEC '
              'entries, and not every CAPEC maps to ATT&CK. Missing links are reported as '
              'gaps rather than invented. A model-authored "Inferred conclusions" section '
              'is labelled separately and is not an official graph fact. Group→technique '
              'links describe reported usage, not attribution of a specific CVE.',
              style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
            ),
          ],
        ),
      ),
    );
  }
}
