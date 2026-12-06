import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/config.dart';
import '../../core/links.dart';
import '../../core/widgets/brand.dart';
import '../../core/widgets/section_header.dart';
import '../layout/app_shell.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AppScaffold(
      title: 'About',
      subtitle: 'How CyberGraph AI grounds its answers',
      selectedPath: '/about',
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      gradient: LinearGradient(
                        colors: [
                          scheme.primaryContainer.withValues(alpha: 0.55),
                          scheme.surfaceContainerLow,
                        ],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      border: Border.all(color: scheme.outlineVariant),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const CyberGraphMark(size: 48),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                AppConfig.appName,
                                style: theme.textTheme.headlineSmall?.copyWith(
                                  fontSize: 23,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Version ${AppConfig.appVersion} · Graph RAG assistant',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 9),
                              Text(
                                'A defensive, educational cybersecurity assistant. '
                                'Answers are composed locally from a Neo4j knowledge graph '
                                'and the retrieved evidence, not from an open-ended web model. '
                                'Every factual claim should carry an evidence marker.',
                                style: theme.textTheme.bodyMedium?.copyWith(height: 1.55),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  SectionHeader(
                    title: 'What is in the graph',
                    subtitle: 'Official data only · no synthetic entities',
                    icon: Icons.dataset_outlined,
                  ),
                  const SizedBox(height: 8),
                  _CardList(
                    children: const [
                      _Bullet(
                        icon: Icons.bug_report_outlined,
                        color: Color(0xFFE53935),
                        title: 'CVE',
                        body: 'NVD vulnerability records with CVSS, severity, CWEs, '
                            'CISA KEV status and FIRST EPSS scores.',
                      ),
                      _Bullet(
                        icon: Icons.account_tree_outlined,
                        color: Color(0xFFF57C00),
                        title: 'CWE',
                        body: 'MITRE weakness definitions and their declared CAPEC '
                            'attack-pattern relationships.',
                      ),
                      _Bullet(
                        icon: Icons.gpp_maybe_outlined,
                        color: Color(0xFF8E24AA),
                        title: 'CAPEC',
                        body: 'MITRE attack patterns and their curated ATT&CK technique mappings.',
                      ),
                      _Bullet(
                        icon: Icons.terminal_outlined,
                        color: Color(0xFF1E88E5),
                        title: 'Technique and Mitigation',
                        body: 'ATT&CK enterprise techniques, mitigations, and the groups '
                            'reported to use a technique.',
                      ),
                      _Bullet(
                        icon: Icons.inventory_2_outlined,
                        color: Color(0xFF607D8B),
                        title: 'Package',
                        body: 'Affected open-source packages where the source data provides '
                            'a reliable mapping. Missing packages are reported as gaps.',
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  SectionHeader(
                    title: 'How grounding works',
                    subtitle: 'Retrieved evidence, cited in the answer',
                    icon: Icons.verified_user_outlined,
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(15),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const _Step(
                            number: '1',
                            title: 'Resolve and retrieve',
                            body: 'The question is matched to graph entities and a bounded '
                                'slice is retrieved.',
                          ),
                          const _Step(
                            number: '2',
                            title: 'Traverse evidence',
                            body: 'The backend expands real relationships up to a depth limit. '
                                'Only edges present in the graph are returned.',
                          ),
                          const _Step(
                            number: '3',
                            title: 'Answer with citations',
                            body: 'The local Ollama model writes Markdown using evidence markers. '
                                'Each marker maps to a graph entity and official source.',
                          ),
                          const _Step(
                            number: '4',
                            title: 'Report limits',
                            body: 'Missing relationships are returned as gaps, and warning '
                                'messages flag unsupported sentences. They are never filled in.',
                            last: true,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  SectionHeader(
                    title: 'Honesty rules',
                    subtitle: 'What the app will not do',
                    icon: Icons.policy_outlined,
                  ),
                  const SizedBox(height: 8),
                  Card(
                    color: scheme.surfaceContainerLow,
                    child: Padding(
                      padding: const EdgeInsets.all(15),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _Rule(
                            icon: Icons.block,
                            text: 'It will not invent a CVE→CWE→CAPEC→Technique path when the '
                                'graph has no such edges.',
                          ),
                          _Rule(
                            icon: Icons.auto_awesome,
                            text: 'Model-authored inferences are placed in a separate '
                                '"Inferred conclusions" block and labelled as not official.',
                          ),
                          _Rule(
                            icon: Icons.groups_outlined,
                            text: 'ATT&CK group links describe reported technique usage. '
                                'They do not prove that a group exploited a specific CVE.',
                          ),
                          _Rule(
                            icon: Icons.schedule,
                            text: 'Data freshness is visible in Statistics and depends on the '
                                'last backend ingestion run.',
                            last: true,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  SectionHeader(
                    title: 'Known limitations',
                    subtitle: 'Graph snapshot 2026-12-03 · partial data is reported, not hidden',
                    icon: Icons.warning_amber_rounded,
                  ),
                  const SizedBox(height: 8),
                  Card(
                    color: scheme.surfaceContainerLow,
                    child: Padding(
                      padding: const EdgeInsets.all(15),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _Rule(
                            icon: Icons.data_object,
                            text: 'NVD coverage is partial. 1,808 of 1,842 CVE nodes are '
                                'KEV-only stubs without descriptions or CWE mappings; questions '
                                'about them return explicit GAPs instead of invented detail.',
                          ),
                          _Rule(
                            icon: Icons.link_off,
                            text: 'CVE→CWE→CAPEC→ATT&CK mappings are incomplete upstream. '
                                'Many questions end at a partial path; every absent hop is listed '
                                'as a GAP.',
                          ),
                          _Rule(
                            icon: Icons.devices_other,
                            text: 'ATT&CK coverage is Enterprise only. ICS and Mobile techniques '
                                'are not loaded in this snapshot.',
                          ),
                          _Rule(
                            icon: Icons.groups_outlined,
                            text: 'There is no Group-to-CVE relationship. Shared techniques and '
                                'CAPEC patterns are a derived hypothesis, never proof of attribution.',
                          ),
                          _Rule(
                            icon: Icons.memory,
                            text: 'The local 4B model can mis-summarise or abbreviate identifiers. '
                                'Citation validation flags unsupported markers, but generated prose '
                                'is not a substitute for the cited sources.',
                          ),
                          _Rule(
                            icon: Icons.inventory_2_outlined,
                            text: 'OSV coverage is limited to the CVEs queried during ingestion. '
                                'Package lists are not a complete dependency inventory.',
                          ),
                          _Rule(
                            icon: Icons.schedule,
                            text: 'Data freshness depends on the last ingestion run. See Statistics '
                                'for the current snapshot and source hashes.',
                            last: true,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  SectionHeader(
                    title: 'Official sources',
                    subtitle: 'Open the primary references',
                    icon: Icons.public,
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      children: [
                        for (var index = 0;
                            index < AppConfig.officialSources.length;
                            index++) ...[
                          ListTile(
                            leading: Icon(
                              _sourceIcon(AppConfig.officialSources[index].name),
                              size: 20,
                              color: scheme.primary,
                            ),
                            title: Text(AppConfig.officialSources[index].name),
                            subtitle: Text(AppConfig.officialSources[index].note),
                            trailing: const Icon(Icons.open_in_new, size: 16),
                            onTap: () => openExternalUrl(
                              context,
                              AppConfig.officialSources[index].url,
                            ),
                          ),
                          if (index < AppConfig.officialSources.length - 1)
                            const Divider(height: 1),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  SectionHeader(
                    title: 'Storage and privacy',
                    subtitle: 'Local transcripts, minimal backend state',
                    icon: Icons.lock_outline,
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(15),
                      child: Text(
                        '${AppConfig.localHistoryDisclosure}\n\n'
                        'The API key is stored in local preferences and attached by a Dio '
                        'interceptor. It is never written to logs or displayed in the UI. '
                        'External links only open http(s) addresses.',
                        style: theme.textTheme.bodySmall?.copyWith(height: 1.55),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => context.push('/settings'),
                        icon: const Icon(Icons.settings_outlined, size: 17),
                        label: const Text('Settings'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => context.push('/statistics'),
                        icon: const Icon(Icons.query_stats_outlined, size: 17),
                        label: const Text('Live statistics'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Data licences: NVD (public domain), MITRE CWE/CAPEC/ATT&CK (terms of use), '
                    'CISA KEV (public), FIRST EPSS (CC BY-SA), OSV (per-record licences). '
                    'This app is not affiliated with MITRE, NIST, CISA or FIRST.',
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
    );
  }

  static IconData _sourceIcon(String name) {
    return switch (name.toLowerCase()) {
      'nvd (nist)' => Icons.security_outlined,
      'mitre cwe' => Icons.account_tree_outlined,
      'mitre capec' => Icons.gpp_maybe_outlined,
      'mitre attack' => Icons.terminal_outlined,
      'cisa kev' => Icons.warning_amber_rounded,
      'first epss' => Icons.trending_up_rounded,
      'osv' => Icons.inventory_2_outlined,
      _ => Icons.public,
    };
  }
}

class _CardList extends StatelessWidget {
  const _CardList({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Column(
        children: [
          for (var index = 0; index < children.length; index++) ...[
            children[index],
            if (index < children.length - 1) const Divider(height: 1),
          ],
        ],
      ),
    );
  }
}

class _Bullet extends StatelessWidget {
  const _Bullet({
    required this.icon,
    required this.color,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.11),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 15, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                )),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({
    required this.number,
    required this.title,
    required this.body,
    this.last = false,
  });

  final String number;
  final String title;
  final String body;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 23,
            height: 23,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Text(
              number,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: scheme.primary,
              ),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                )),
                const SizedBox(height: 1),
                Text(
                  body,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Rule extends StatelessWidget {
  const _Rule({required this.icon, required this.text, this.last = false});

  final IconData icon;
  final String text;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 15, color: scheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(height: 1.45),
            ),
          ),
        ],
      ),
    );
  }
}
