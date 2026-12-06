import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/links.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/badges.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/section_header.dart';
import '../../data/models/entity.dart';
import '../layout/app_shell.dart';

final entityDetailsProvider =
    FutureProvider.autoDispose.family<EntityDetails?, String>((ref, id) {
  return ref.watch(graphRepositoryProvider).entity(id);
});

class EntityScreen extends ConsumerWidget {
  const EntityScreen({super.key, required this.entityId});

  final String entityId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final clean = entityId.trim();
    if (clean.isEmpty) {
      return AppScaffold(
        title: 'Entity',
        selectedPath: '/explorer',
        body: EmptyState(
          icon: Icons.search_off_rounded,
          title: 'No entity selected',
          message: 'Open an entity from chat evidence, the graph explorer or search '
              'results to see its properties and relationships.',
          actionLabel: 'Open graph explorer',
          onAction: () => context.push('/explorer'),
        ),
      );
    }

    final entity = ref.watch(entityDetailsProvider(clean));

    return AppScaffold(
      title: clean,
      subtitle: 'Entity details and graph relationships',
      selectedPath: '/explorer',
      actions: [
        IconButton(
          tooltip: 'Explore in graph',
          onPressed: () =>
              context.push('/explorer?id=${Uri.encodeComponent(clean)}'),
          icon: const Icon(Icons.hub_outlined, size: 20),
        ),
        IconButton(
          tooltip: 'Refresh entity',
          onPressed: () => ref.invalidate(entityDetailsProvider(clean)),
          icon: const Icon(Icons.refresh_rounded, size: 20),
        ),
      ],
      body: entity.when(
        loading: () => const _EntitySkeleton(),
        error: (error, _) => ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: ErrorStateCard(
                  error: error,
                  onRetry: () => ref.invalidate(entityDetailsProvider(clean)),
                  onSettings: () => context.push('/settings'),
                  title: error is AuthorizationException
                      ? 'API key required for entity data'
                      : null,
                ),
              ),
            ),
          ],
        ),
        data: (details) {
          if (details == null) {
            return Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: EmptyState(
                    icon: Icons.search_off_rounded,
                    title: 'Entity not found',
                    message: '"$clean" is not in the currently loaded graph. '
                        'This may mean the source data does not contain it, or the '
                        'ingestion run has not loaded that category yet. The app does not '
                        'fabricate entity properties.',
                    actionLabel: 'Search the graph',
                    onAction: () => context.push('/explorer'),
                  ),
                ),
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: () => ref.refresh(entityDetailsProvider(clean).future),
            child: _EntityBody(details: details),
          );
        },
      ),
    );
  }
}

class _EntityBody extends StatelessWidget {
  const _EntityBody({required this.details});

  final EntityDetails details;

  static const _preferred = [
    'cvss_score',
    'cvss_severity',
    'cvss_vector',
    'kev_status',
    'kev_date_added',
    'kev_due_date',
    'kev_ransomware_status',
    'kev_vendor',
    'kev_product',
    'epss_score',
    'epss_percentile',
    'epss_date',
    'published_date',
    'modified_date',
    'abstraction',
    'status',
    'likelihood_of_exploit',
    'tactics',
    'platforms',
    'ecosystem',
    'purl',
    'source',
    'source_url',
    'ingested_at',
    'stub',
  ];

  static const _hidden = {
    'id',
    'name',
    'description',
    'text_for_embedding',
    'embedding',
    'cvss_score',
    'cvss_severity',
    'kev_status',
    'epss_score',
  };

  String _formatValue(dynamic value) {
    if (value == null) return '—';
    if (value is bool) return value ? 'true' : 'false';
    if (value is Iterable) {
      return value
          .map((item) => item is Map
              ? item.entries.map((entry) => '${entry.key}: ${entry.value}').join(', ')
              : item.toString())
          .join('\n');
    }
    if (value is Map) {
      return value.entries.map((entry) => '${entry.key}: ${entry.value}').join('\n');
    }
    return value.toString();
  }

  String _label(String key) {
    return key
        .replaceAll('_', ' ')
        .replaceFirstMapped(RegExp(r'^\w'), (match) => match.group(0)!.toUpperCase());
  }

  double? _number(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final entries = <MapEntry<String, dynamic>>[];
    for (final key in _preferred) {
      if (_hidden.contains(key)) continue;
      final value = details.properties[key];
      if (value == null) continue;
      if (value is String && value.trim().isEmpty) continue;
      entries.add(MapEntry(key, value));
    }
    for (final entry in details.properties.entries) {
      if (_hidden.contains(entry.key)) continue;
      if (_preferred.contains(entry.key)) continue;
      if (entry.value == null) continue;
      if (entry.value is String && (entry.value as String).trim().isEmpty) continue;
      entries.add(entry);
    }

    final groups = <String, List<EntityRelationship>>{};
    for (final relationship in details.relationships) {
      groups.putIfAbsent(relationship.type, () => []).add(relationship);
    }
    final isCve = details.type.toUpperCase() == 'CVE';
    final cvss = _number(details.properties['cvss_score']);
    final severity = details.properties['cvss_severity']?.toString();
    final epss = _number(details.properties['epss_score']);
    final epssPercentile = _number(details.properties['epss_percentile']);
    final kev = details.properties['kev_status'] == true;
    final hasKevField = details.properties.containsKey('kev_status');
    final firstSource = details.sources.isEmpty ? null : details.sources.first;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 30),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _EntityHeader(
                  details: details,
                  onCopyId: () async {
                    await Clipboard.setData(ClipboardData(text: details.id));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Entity ID copied')),
                    );
                  },
                  onExplore: () => context.push(
                    '/explorer?id=${Uri.encodeComponent(details.id)}',
                  ),
                  onSource: firstSource == null
                      ? null
                      : () => openExternalUrl(context, firstSource.url),
                ),
                if (details.truncated) ...[
                  const SizedBox(height: 10),
                  InlineNotice(
                    icon: Icons.content_cut_rounded,
                    color: const Color(0xFFB45309),
                    title: 'Relationships were truncated',
                    message: 'The backend returns at most 100 relationships for one entity. '
                        'Open the graph explorer to inspect neighbours incrementally.',
                  ),
                ],
                if (isCve) ...[
                  const SizedBox(height: 18),
                  SectionHeader(
                    title: 'Vulnerability posture',
                    subtitle: 'CVSS, CISA KEV and FIRST EPSS values as loaded',
                    icon: Icons.security_outlined,
                  ),
                  const SizedBox(height: 8),
                  _PosturePanel(
                    cvss: cvss,
                    severity: severity,
                    vector: details.properties['cvss_vector']?.toString(),
                    epss: epss,
                    epssPercentile: epssPercentile,
                    epssDate: details.properties['epss_date']?.toString(),
                    kev: kev,
                    hasKevField: hasKevField,
                    kevDate: details.properties['kev_date_added']?.toString(),
                    ransomwareStatus:
                        details.properties['kev_ransomware_status']?.toString(),
                    published: details.properties['published_date']?.toString(),
                    modified: details.properties['modified_date']?.toString(),
                  ),
                ],
                if (entries.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  SectionHeader(
                    title: 'Properties',
                    subtitle: '${entries.length} fields returned by the entity endpoint',
                    icon: Icons.list_alt_outlined,
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      children: [
                        for (var index = 0; index < entries.length; index++) ...[
                          _PropertyRow(
                            label: _label(entries[index].key),
                            value: _formatValue(entries[index].value),
                            monospace: entries[index].key == 'source_url' ||
                                entries[index].key == 'purl' ||
                                entries[index].key == 'cvss_vector',
                          ),
                          if (index < entries.length - 1) const Divider(height: 1),
                        ],
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                SectionHeader(
                  title: 'Relationships (${details.relationships.length})',
                  subtitle: groups.isEmpty
                      ? 'No relationships are loaded for this entity'
                      : 'Grouped by edge type · direction, source and confidence shown',
                  icon: Icons.account_tree_outlined,
                  actionLabel: details.relationships.isEmpty ? null : 'Explore',
                  onAction: details.relationships.isEmpty
                      ? null
                      : () => context.push(
                            '/explorer?id=${Uri.encodeComponent(details.id)}',
                          ),
                ),
                const SizedBox(height: 8),
                if (groups.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.link_off, size: 19, color: scheme.onSurfaceVariant),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              'No relationship is present in the loaded graph. '
                              'This is a reported data gap, not a statement that no '
                              'relationship exists in the underlying standards.',
                              style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  Card(
                    child: Column(
                      children: [
                        for (final group in groups.entries) ...[
                          ExpansionTile(
                            initiallyExpanded: groups.length <= 4,
                            tilePadding:
                                const EdgeInsets.symmetric(horizontal: 13, vertical: 1),
                            childrenPadding:
                                const EdgeInsets.fromLTRB(8, 0, 8, 8),
                            leading: Icon(
                              Icons.share_outlined,
                              size: 17,
                              color: scheme.primary,
                            ),
                            title: Text(
                              group.key.replaceAll('_', ' '),
                              style: theme.textTheme.labelLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: Text(
                              '${group.value.length} relationship'
                              '${group.value.length == 1 ? '' : 's'} · '
                              '${group.value.where((item) => item.outgoing).length} outgoing · '
                              '${group.value.where((item) => !item.outgoing).length} incoming',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            children: [
                              for (final relationship in group.value)
                                _RelationshipTile(
                                  relationship: relationship,
                                  onTap: () => context.push(
                                    '/entity?id=${Uri.encodeComponent(relationship.target.id)}',
                                  ),
                                ),
                            ],
                          ),
                          if (group.key != groups.keys.last) const Divider(height: 1),
                        ],
                      ],
                    ),
                  ),
                if (details.sources.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  SectionHeader(
                    title: 'Official sources',
                    subtitle: 'Open the primary references for this entity',
                    icon: Icons.public,
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      children: [
                        for (var index = 0; index < details.sources.length; index++) ...[
                          ListTile(
                            leading: Icon(
                              Icons.open_in_new,
                              size: 18,
                              color: scheme.primary,
                            ),
                            title: Text(details.sources[index].name),
                            subtitle: Text(
                              details.sources[index].url,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => openExternalUrl(
                              context,
                              details.sources[index].url,
                            ),
                          ),
                          if (index < details.sources.length - 1)
                            const Divider(height: 1),
                        ],
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                _TechnicalFooter(details: details),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _EntityHeader extends StatelessWidget {
  const _EntityHeader({
    required this.details,
    required this.onCopyId,
    required this.onExplore,
    required this.onSource,
  });

  final EntityDetails details;
  final VoidCallback onCopyId;
  final VoidCallback onExplore;
  final VoidCallback? onSource;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = entityColor(details.type);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(17),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: color.withValues(alpha: 0.045),
        border: Border.all(color: color.withValues(alpha: 0.24)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: color.withValues(alpha: 0.25)),
                ),
                child: Icon(entityIcon(details.type), color: color, size: 23),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        EntityTypeBadge(type: details.type),
                        const SizedBox(width: 7),
                        Flexible(
                          child: SelectableText(
                            details.id,
                            maxLines: 1,
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontSize: 18,
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (details.name != null &&
                        details.name!.isNotEmpty &&
                        details.name != details.id) ...[
                      const SizedBox(height: 5),
                      Text(
                        details.name!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Copy entity ID',
                onPressed: onCopyId,
                icon: const Icon(Icons.copy_rounded, size: 18),
              ),
            ],
          ),
          if (details.description != null && details.description!.isNotEmpty) ...[
            const SizedBox(height: 12),
            SelectableText(
              details.description!,
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.55),
            ),
          ],
          const SizedBox(height: 13),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: onExplore,
                icon: const Icon(Icons.hub_outlined, size: 18),
                label: const Text('Explore in graph'),
              ),
              if (onSource != null)
                OutlinedButton.icon(
                  onPressed: onSource,
                  icon: const Icon(Icons.public, size: 18),
                  label: const Text('Official source'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PosturePanel extends StatelessWidget {
  const _PosturePanel({
    required this.cvss,
    required this.severity,
    required this.vector,
    required this.epss,
    required this.epssPercentile,
    required this.epssDate,
    required this.kev,
    required this.hasKevField,
    required this.kevDate,
    required this.ransomwareStatus,
    required this.published,
    required this.modified,
  });

  final double? cvss;
  final String? severity;
  final String? vector;
  final double? epss;
  final double? epssPercentile;
  final String? epssDate;
  final bool kev;
  final bool hasKevField;
  final String? kevDate;
  final String? ransomwareStatus;
  final String? published;
  final String? modified;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sevColor = severityColor(severity);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 700 ? 3 : 1;
                const gap = 8.0;
                final width =
                    (constraints.maxWidth - gap * (columns - 1)) / columns;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    SizedBox(
                      width: width,
                      child: _MetricTile(
                        label: 'CVSS',
                        value: cvss == null ? '—' : cvss!.toStringAsFixed(1),
                        detail: severity?.toUpperCase() ?? 'severity not loaded',
                        color: sevColor,
                        icon: Icons.speed_rounded,
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: _MetricTile(
                        label: 'CISA KEV',
                        value: kev
                            ? 'Known exploited'
                            : hasKevField
                                ? 'Not listed'
                                : 'No KEV record',
                        detail: kev
                            ? 'added ${formatDate(kevDate)}'
                            : 'as loaded by the ingestion snapshot',
                        color: kev ? const Color(0xFFD32F2F) : scheme.onSurfaceVariant,
                        icon: Icons.warning_amber_rounded,
                      ),
                    ),
                    SizedBox(
                      width: width,
                      child: _MetricTile(
                        label: 'EPSS',
                        value: formatPercent(epss),
                        detail: epssPercentile == null
                            ? 'percentile not loaded'
                            : '${formatPercent(epssPercentile)} percentile'
                                '${epssDate == null ? '' : ' · ${formatDate(epssDate)}'}',
                        color: const Color(0xFFB45309),
                        icon: Icons.trending_up_rounded,
                      ),
                    ),
                  ],
                );
              },
            ),
            if (vector != null && vector!.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SelectableText(
                  'CVSS vector · $vector',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontFamily: 'monospace',
                    fontSize: 9.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
            if (ransomwareStatus != null && ransomwareStatus!.isNotEmpty) ...[
              const SizedBox(height: 7),
              Text(
                'Known ransomware campaign use: $ransomwareStatus',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            if (published != null || modified != null) ...[
              const SizedBox(height: 7),
              Text(
                [
                  if (published != null) 'Published ${formatDate(published)}',
                  if (modified != null) 'Modified ${formatDate(modified)}',
                ].join(' · '),
                style: theme.textTheme.labelSmall?.copyWith(color: scheme.outline),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.label,
    required this.value,
    required this.detail,
    required this.color,
    required this.icon,
  });

  final String label;
  final String value;
  final String detail;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(11, 10, 11, 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.3,
                  color: color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            detail,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontSize: 9,
            ),
          ),
        ],
      ),
    );
  }
}

class _PropertyRow extends StatelessWidget {
  const _PropertyRow({
    required this.label,
    required this.value,
    this.monospace = false,
  });

  final String label;
  final String value;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stacked = constraints.maxWidth < 460;
          final labelWidget = Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          );
          final valueWidget = SelectableText(
            value,
            style: theme.textTheme.bodySmall?.copyWith(
              height: 1.45,
              fontFamily: monospace ? 'monospace' : null,
              fontSize: monospace ? 10.5 : null,
            ),
          );
          if (stacked) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                labelWidget,
                const SizedBox(height: 3),
                valueWidget,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 136, child: labelWidget),
              Expanded(child: valueWidget),
            ],
          );
        },
      ),
    );
  }
}

class _RelationshipTile extends StatelessWidget {
  const _RelationshipTile({required this.relationship, required this.onTap});

  final EntityRelationship relationship;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final target = relationship.target;
    return InkWell(
      borderRadius: BorderRadius.circular(9),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: entityColor(target.type).withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Icon(
                entityIcon(target.type),
                size: 13,
                color: entityColor(target.type),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          target.id,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            fontFamily: 'monospace',
                            fontSize: 11,
                            color: entityColor(target.type),
                          ),
                        ),
                      ),
                      const SizedBox(width: 5),
                      EntityTypeBadge(type: target.type, compact: true),
                      const Spacer(),
                      DirectionBadge(outgoing: relationship.outgoing, compact: true),
                    ],
                  ),
                  if (target.name != null && target.name!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      target.name!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 7,
                    runSpacing: 3,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        relationship.type.replaceAll('_', ' '),
                        style: TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.w700,
                          color: scheme.outline,
                          letterSpacing: 0.2,
                        ),
                      ),
                      if (relationship.source != null)
                        Text(
                          relationship.source!,
                          style: TextStyle(fontSize: 8.5, color: scheme.outline),
                        ),
                      ConfidenceBadge(
                        confidence: relationship.confidence,
                        compact: true,
                      ),
                    ],
                  ),
                  if (relationship.evidence != null &&
                      relationship.evidence!.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      relationship.evidence!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 8.5,
                        color: scheme.outline,
                        height: 1.35,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Icon(Icons.chevron_right, size: 16, color: scheme.outline),
            ),
          ],
        ),
      ),
    );
  }
}

class _TechnicalFooter extends StatelessWidget {
  const _TechnicalFooter({required this.details});

  final EntityDetails details;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Wrap(
      spacing: 12,
      runSpacing: 5,
      children: [
        if (details.properties['source'] != null)
          Text(
            'source: ${details.properties['source']}',
            style: theme.textTheme.labelSmall?.copyWith(color: scheme.outline),
          ),
        if (details.properties['ingested_at'] != null)
          Text(
            'ingested: ${formatTimestamp(details.properties['ingested_at'].toString())}',
            style: theme.textTheme.labelSmall?.copyWith(color: scheme.outline),
          ),
        if (details.properties['stub'] == true)
          Text(
            'stub node: loaded from a relationship reference, not a full source record',
            style: theme.textTheme.labelSmall?.copyWith(color: const Color(0xFFB45309)),
          ),
        Text(
          'type: ${details.type} · ${details.relationships.length} relationships',
          style: theme.textTheme.labelSmall?.copyWith(color: scheme.outline),
        ),
      ],
    );
  }
}

class _EntitySkeleton extends StatelessWidget {
  const _EntitySkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 30),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: const Column(
              children: [
                SkeletonBox(height: 190, radius: 18),
                SizedBox(height: 14),
                SkeletonBox(height: 150, radius: 16),
                SizedBox(height: 14),
                SkeletonBox(height: 260, radius: 16),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
