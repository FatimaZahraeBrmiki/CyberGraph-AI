import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config.dart';
import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/stat_card.dart';
import '../../core/widgets/status_pill.dart';
import '../../data/models/stats.dart';
import '../layout/app_shell.dart';

class StatisticsScreen extends ConsumerWidget {
  const StatisticsScreen({super.key});

  Future<void> _refresh(WidgetRef ref) async {
    ref.invalidate(healthProvider);
    ref.invalidate(statisticsProvider);
    try {
      await ref.read(statisticsProvider.future);
    } catch (_) {
      // The section below renders the typed error.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statistics = ref.watch(statisticsProvider);
    final health = ref.watch(healthProvider);

    return AppScaffold(
      title: 'Statistics',
      subtitle: 'Live graph metrics and data provenance',
      selectedPath: '/statistics',
      actions: [
        IconButton(
          tooltip: 'Refresh statistics',
          onPressed: () => _refresh(ref),
          icon: const Icon(Icons.refresh_rounded, size: 20),
        ),
      ],
      body: RefreshIndicator(
        onRefresh: () => _refresh(ref),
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
                    _LiveHeader(statistics: statistics),
                    const SizedBox(height: 14),
                    statistics.when(
                      loading: () => const _StatisticsSkeleton(),
                      error: (error, _) => ErrorStateCard(
                        error: error,
                        onRetry: () => ref.invalidate(statisticsProvider),
                        onSettings: () => context.push('/settings'),
                        title: error is AuthorizationException
                            ? 'API key required for statistics'
                            : null,
                      ),
                      data: (stats) => _StatisticsBody(stats: stats, health: health),
                    ),
                    const SizedBox(height: 20),
                    const _ProvenanceNote(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LiveHeader extends StatelessWidget {
  const _LiveHeader({required this.statistics});

  final AsyncValue<GraphStatistics> statistics;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.24),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.22)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.query_stats_rounded, color: scheme.primary, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Neo4j graph overview',
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  statistics.hasValue
                      ? 'Last ingestion ${formatTimestamp(statistics.value!.lastIngestion)} · '
                          '${statistics.value!.sources.length} source snapshot'
                          '${statistics.value!.sources.length == 1 ? '' : 's'}'
                      : 'Reading the live backend. No values are cached or simulated.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: const Text(
              'GET /api/statistics',
              style: TextStyle(fontSize: 9, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatisticsBody extends StatelessWidget {
  const _StatisticsBody({required this.stats, required this.health});

  final GraphStatistics stats;
  final AsyncValue<HealthStatus> health;

  @override
  Widget build(BuildContext context) {
    final orderedNodes = _orderedCounts(stats.nodes, AppConfig.nodeTypeOrder);
    final relationships = stats.relationships.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final columns =
                constraints.maxWidth >= 920 ? 4 : constraints.maxWidth >= 560 ? 2 : 1;
            const gap = 8.0;
            final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                SizedBox(
                  width: width,
                  child: StatCard(
                    label: 'Total nodes',
                    value: compactNumber(stats.nodeTotal),
                    icon: Icons.hub_outlined,
                    color: const Color(0xFF0EA5E9),
                    caption: '${stats.nodes.length} node labels',
                  ),
                ),
                SizedBox(
                  width: width,
                  child: StatCard(
                    label: 'Relationships',
                    value: compactNumber(stats.relationshipTotal),
                    icon: Icons.share_outlined,
                    color: const Color(0xFF14B8A6),
                    caption: '${stats.relationships.length} relation types',
                  ),
                ),
                SizedBox(
                  width: width,
                  child: StatCard(
                    label: 'Sources',
                    value: stats.sources.length.toString(),
                    icon: Icons.dataset_outlined,
                    color: const Color(0xFFF59E0B),
                    caption: 'checked snapshots',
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
                        ? 'never'
                        : formatTimestamp(stats.lastIngestion).split(' ').last,
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        _ResponsiveColumns(
          left: _DistributionCard(
            title: 'Nodes by type',
            subtitle: 'Every loaded node label, counted by Neo4j',
            icon: Icons.category_outlined,
            emptyMessage: 'No nodes are loaded. Run ingestion on the backend to populate '
                'CVEs, weaknesses, attack patterns, techniques and mitigations.',
            rows: [
              for (final entry in orderedNodes)
                _BarData(
                  label: entry.key,
                  value: entry.value,
                  color: entityColor(entry.key),
                  icon: entityIcon(entry.key),
                ),
            ],
            total: stats.nodeTotal,
          ),
          right: _DistributionCard(
            title: 'Relationships by type',
            subtitle: 'Provenance-backed edges only',
            icon: Icons.account_tree_outlined,
            emptyMessage: 'No relationships are loaded in the graph yet.',
            rows: [
              for (final entry in relationships)
                _BarData(
                  label: entry.key.replaceAll('_', ' '),
                  value: entry.value,
                  color: _relationshipColor(entry.key),
                  icon: Icons.arrow_forward_rounded,
                  monospace: true,
                ),
            ],
            total: stats.relationshipTotal,
          ),
        ),
        const SizedBox(height: 16),
        _ResponsiveColumns(
          left: _ModelsCard(stats: stats, health: health),
          right: _SourcesCard(stats: stats),
        ),
      ],
    );
  }
}

class _ResponsiveColumns extends StatelessWidget {
  const _ResponsiveColumns({required this.left, required this.right});

  final Widget left;
  final Widget right;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 860) {
          return Column(
            children: [
              left,
              const SizedBox(height: 12),
              right,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: left),
            const SizedBox(width: 12),
            Expanded(child: right),
          ],
        );
      },
    );
  }
}

class _BarData {
  const _BarData({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
    this.monospace = false,
  });

  final String label;
  final int value;
  final Color color;
  final IconData icon;
  final bool monospace;
}

class _DistributionCard extends StatelessWidget {
  const _DistributionCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.rows,
    required this.total,
    required this.emptyMessage,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final List<_BarData> rows;
  final int total;
  final String emptyMessage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final maxValue = rows.fold<int>(0, (max, row) => row.value > max ? row.value : max);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 13, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 17, color: scheme.primary),
                const SizedBox(width: 7),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleSmall),
                      Text(
                        subtitle,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (rows.isNotEmpty)
                  Text(
                    compactNumber(total),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: scheme.primary,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 11),
            if (rows.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Text(
                  emptyMessage,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
              )
            else
              for (final row in rows)
                _BarRow(
                  data: row,
                  maxValue: maxValue == 0 ? 1 : maxValue,
                  total: total,
                ),
          ],
        ),
      ),
    );
  }
}

class _BarRow extends StatelessWidget {
  const _BarRow({required this.data, required this.maxValue, required this.total});

  final _BarData data;
  final int maxValue;
  final int total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fraction = maxValue == 0 ? 0.0 : (data.value / maxValue).clamp(0.0, 1.0);
    final share = total <= 0 ? 0.0 : data.value / total;
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(data.icon, size: 12, color: data.color),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  data.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurface,
                    fontFamily: data.monospace ? 'monospace' : null,
                    fontSize: data.monospace ? 9.5 : 10.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                '${compactNumber(data.value)}  ·  ${formatPercent(share)}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontSize: 9.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: SizedBox(
              height: 5,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: ColoredBox(color: scheme.surfaceContainerHighest),
                  ),
                  TweenAnimationBuilder<double>(
                    duration: const Duration(milliseconds: 480),
                    curve: Curves.easeOutCubic,
                    tween: Tween(begin: 0, end: fraction == 0 ? 0.01 : fraction),
                    builder: (context, value, child) => FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: value,
                      heightFactor: 1,
                      child: ColoredBox(color: data.color.withValues(alpha: 0.82)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ModelsCard extends StatelessWidget {
  const _ModelsCard({required this.stats, required this.health});

  final GraphStatistics stats;
  final AsyncValue<HealthStatus> health;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final llm = stats.models['llm'] ?? 'unavailable';
    final embedding = stats.models['embedding'] ?? 'unavailable';
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 13, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.memory_rounded, size: 17, color: scheme.primary),
                const SizedBox(width: 7),
                Text('Models & services', style: theme.textTheme.titleSmall),
              ],
            ),
            const SizedBox(height: 10),
            _InfoRow(
              label: 'LLM',
              value: llm,
              icon: Icons.psychology_alt_outlined,
            ),
            const SizedBox(height: 7),
            _InfoRow(
              label: 'Embeddings',
              value: embedding,
              icon: Icons.scatter_plot_outlined,
            ),
            const SizedBox(height: 10),
            const Divider(height: 1),
            const SizedBox(height: 10),
            health.when(
              loading: () => const Row(
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 8),
                  Text('Checking service health…', style: TextStyle(fontSize: 10.5)),
                ],
              ),
              error: (error, _) => StatusPill(
                label: 'Health endpoint unreachable',
                health: ServiceHealth.offline,
                detail: error is AppException ? error.message : null,
              ),
              data: (status) => Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  StatusPill(
                    label: 'Neo4j',
                    health: status.neo4j ? ServiceHealth.ok : ServiceHealth.offline,
                  ),
                  StatusPill(
                    label: 'Ollama',
                    health: status.ollama ? ServiceHealth.ok : ServiceHealth.offline,
                  ),
                  StatusPill(
                    label: 'Vectors',
                    health: status.vectorIndexes.isEmpty
                        ? ServiceHealth.warning
                        : ServiceHealth.ok,
                    detail: status.vectorIndexes.isEmpty
                        ? 'not ready'
                        : '${status.vectorIndexes.length} indexes',
                  ),
                  StatusPill(
                    label: 'API v${status.version}',
                    health: status.healthy ? ServiceHealth.ok : ServiceHealth.warning,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Generation is local via Ollama. The app reports the models configured '
              'by the backend; it does not claim a model is loaded unless health says so.',
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.outline,
                fontSize: 9.5,
                height: 1.45,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value, required this.icon});

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 14, color: scheme.onSurfaceVariant),
        const SizedBox(width: 6),
        SizedBox(
          width: 76,
          child: Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
        Expanded(
          child: SelectableText(
            value,
            style: theme.textTheme.bodySmall?.copyWith(
              fontFamily: 'monospace',
              fontSize: 10.5,
              color: scheme.onSurface,
            ),
          ),
        ),
      ],
    );
  }
}

class _SourcesCard extends StatelessWidget {
  const _SourcesCard({required this.stats});

  final GraphStatistics stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 13, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.verified_outlined, size: 17, color: scheme.primary),
                const SizedBox(width: 7),
                Text('Source snapshots', style: theme.textTheme.titleSmall),
                const Spacer(),
                Text(
                  '${stats.sources.length}',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: scheme.primary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Version/date and SHA-256 checksums reported by the ingestion manifest.',
              style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            if (stats.sources.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  'No ingestion manifest is available. Statistics still reflect the '
                  'current graph, but source provenance cannot be shown.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
              )
            else
              for (var index = 0; index < stats.sources.length; index++) ...[
                _SourceRow(source: stats.sources[index]),
                if (index < stats.sources.length - 1) const Divider(height: 11),
              ],
          ],
        ),
      ),
    );
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({required this.source});

  final DataSourceInfo source;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(
            _sourceIcon(source.name),
            size: 13,
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                source.name,
                style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 1),
              Text(
                formatTimestamp(source.versionOrDate),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontSize: 9.5,
                ),
              ),
              if (source.sha256 != null)
                Tooltip(
                  message: source.sha256!,
                  child: SelectableText(
                    'sha256 ${shortHash(source.sha256)}',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 8.5,
                      color: scheme.outline,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  IconData _sourceIcon(String name) {
    return switch (name.toLowerCase()) {
      'nvd' => Icons.security_outlined,
      'cwe' => Icons.account_tree_outlined,
      'capec' => Icons.gpp_maybe_outlined,
      'attack' => Icons.terminal_outlined,
      'kev' => Icons.warning_amber_rounded,
      'epss' => Icons.trending_up_rounded,
      'osv' => Icons.inventory_2_outlined,
      _ => Icons.archive_outlined,
    };
  }
}

class _ProvenanceNote extends StatelessWidget {
  const _ProvenanceNote();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 16, color: scheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'All metrics are read from the live backend. Node and relationship counts '
              'describe the currently loaded Neo4j graph; empty categories mean the data '
              'has not been ingested, not that the category does not exist. '
              'Ingestion runs are recorded with their source snapshot hashes.',
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.5,
                fontSize: 9.8,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatisticsSkeleton extends StatelessWidget {
  const _StatisticsSkeleton();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final columns =
                constraints.maxWidth >= 920 ? 4 : constraints.maxWidth >= 560 ? 2 : 1;
            const gap = 8.0;
            final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (var index = 0; index < 4; index++)
                  SizedBox(
                    width: width,
                    child: const SkeletonBox(height: 72, radius: 16),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        const Row(
          children: [
            Expanded(child: SkeletonBox(height: 240, radius: 16)),
            SizedBox(width: 12),
            Expanded(child: SkeletonBox(height: 240, radius: 16)),
          ],
        ),
      ],
    );
  }
}

List<MapEntry<String, int>> _orderedCounts(Map<String, int> counts, List<String> order) {
  final entries = <MapEntry<String, int>>[];
  for (final label in order) {
    final value = counts[label] ?? 0;
    if (value > 0) entries.add(MapEntry(label, value));
  }
  for (final entry in counts.entries) {
    if (!order.contains(entry.key) && entry.value > 0) entries.add(entry);
  }
  return entries;
}

Color _relationshipColor(String type) {
  return switch (type.toUpperCase()) {
    'HAS_WEAKNESS' => const Color(0xFFE53935),
    'EXPLOITED_BY' => const Color(0xFFF57C00),
    'MAPS_TO' => const Color(0xFF8E24AA),
    'MITIGATED_BY' => const Color(0xFF2E7D32),
    'USED_BY' => const Color(0xFF00897B),
    'AFFECTS' => const Color(0xFF607D8B),
    _ => const Color(0xFF0EA5E9),
  };
}
