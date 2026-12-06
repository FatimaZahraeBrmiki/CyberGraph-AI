import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api_client.dart';
import '../../core/config.dart';
import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/links.dart';
import '../../core/providers.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/section_header.dart';
import '../../core/widgets/status_pill.dart';
import '../../data/models/stats.dart';
import '../../data/repositories/graph_repository.dart';
import '../chat/chat_controller.dart';
import '../layout/app_shell.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late final TextEditingController _baseUrl;
  late final TextEditingController _apiKey;
  bool _obscureKey = true;
  bool _testing = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(settingsProvider);
    _baseUrl = TextEditingController(text: settings.baseUrl);
    _apiKey = TextEditingController(text: settings.apiKey);
  }

  @override
  void dispose() {
    _baseUrl.dispose();
    _apiKey.dispose();
    super.dispose();
  }

  String? _validatedUrl() {
    final url = normalizeBaseUrl(_baseUrl.text);
    final parsed = Uri.tryParse(url);
    if (parsed == null ||
        !parsed.hasScheme ||
        (parsed.scheme != 'http' && parsed.scheme != 'https') ||
        parsed.host.isEmpty) {
      return null;
    }
    return url;
  }

  Future<void> _save() async {
    final url = _validatedUrl();
    if (url == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Backend URL must be a full http:// or https:// address.'),
        ),
      );
      return;
    }
    setState(() => _saving = true);
    final current = ref.read(settingsProvider);
    await ref.read(settingsProvider.notifier).update(
          current.copyWith(baseUrl: url, apiKey: _apiKey.text.trim()),
        );
    if (!mounted) return;
    _baseUrl.text = url;
    setState(() => _saving = false);
    ref.invalidate(healthProvider);
    ref.invalidate(statisticsProvider);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Settings saved on this device')),
    );
  }

  Future<void> _testConnection() async {
    final url = _validatedUrl();
    if (url == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a valid http:// or https:// backend URL first.'),
        ),
      );
      return;
    }
    setState(() => _testing = true);
    final dio = buildDio(baseUrl: url, apiKey: _apiKey.text.trim());
    final repository = GraphRepository(dio);
    HealthStatus? health;
    GraphStatistics? statistics;
    AppException? healthError;
    AppException? statisticsError;
    try {
      health = await repository.health();
    } on AppException catch (error) {
      healthError = error;
    }
    try {
      statistics = await repository.statistics();
    } on AppException catch (error) {
      statisticsError = error;
    } finally {
      dio.close();
    }
    if (!mounted) return;
    setState(() => _testing = false);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => _ConnectionDialog(
        baseUrl: url,
        health: health,
        statistics: statistics,
        healthError: healthError,
        statisticsError: statisticsError,
      ),
    );
  }

  Future<void> _clearHistory() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Clear local chat history?'),
        content: const Text(
          'Deletes every transcript stored on this device. The backend does not '
          'persist conversations, so this cannot be undone.',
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
    if (confirmed != true) return;
    await ref.read(conversationsProvider.notifier).clear();
    ref.read(chatProvider.notifier).reset();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Local transcript history cleared')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final statistics = ref.watch(statisticsProvider);
    final health = ref.watch(healthProvider);
    final conversations = ref.watch(conversationsProvider);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return AppScaffold(
      title: 'Settings',
      subtitle: 'Backend, appearance, service health and local data',
      selectedPath: '/settings',
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SectionHeader(
                    title: 'Backend connection',
                    subtitle: 'The app talks only to the FastAPI endpoints documented '
                        'by this project.',
                    icon: Icons.dns_outlined,
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextField(
                            controller: _baseUrl,
                            keyboardType: TextInputType.url,
                            autocorrect: false,
                            decoration: const InputDecoration(
                              labelText: 'Backend URL',
                              hintText: 'http://10.0.2.2:8000',
                              prefixIcon: Icon(Icons.link_rounded),
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _apiKey,
                            obscureText: _obscureKey,
                            autocorrect: false,
                            enableSuggestions: false,
                            decoration: InputDecoration(
                              labelText: 'API key · X-API-Key',
                              prefixIcon: const Icon(Icons.key_outlined),
                              suffixIcon: IconButton(
                                tooltip: _obscureKey ? 'Show API key' : 'Hide API key',
                                onPressed: () =>
                                    setState(() => _obscureKey = !_obscureKey),
                                icon: Icon(
                                  _obscureKey
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              ActionChip(
                                avatar: const Icon(Icons.phone_android, size: 14),
                                label: const Text('Android emulator'),
                                onPressed: () => setState(
                                  () => _baseUrl.text = 'http://10.0.2.2:8000',
                                ),
                              ),
                              ActionChip(
                                avatar: const Icon(Icons.computer, size: 14),
                                label: const Text('This computer'),
                                onPressed: () => setState(
                                  () => _baseUrl.text = 'http://localhost:8000',
                                ),
                              ),
                              ActionChip(
                                avatar: const Icon(Icons.lan_outlined, size: 14),
                                label: const Text('iOS simulator'),
                                onPressed: () => setState(
                                  () => _baseUrl.text = 'http://localhost:8000',
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 9),
                          Text(
                            'Physical devices need the PC LAN IP (for example '
                            'http://192.168.1.20:8000) and the backend started with '
                            '--host 0.0.0.0. Cleartext HTTP is for local development only. '
                            'The key is kept in device preferences and sent as X-API-Key; '
                            'it is never logged.',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                              height: 1.5,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.icon(
                                onPressed: _saving ? null : _save,
                                icon: _saving
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(strokeWidth: 2),
                                      )
                                    : const Icon(Icons.save_outlined, size: 18),
                                label: Text(_saving ? 'Saving…' : 'Save settings'),
                              ),
                              OutlinedButton.icon(
                                onPressed: _testing ? null : _testConnection,
                                icon: _testing
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(strokeWidth: 2),
                                      )
                                    : const Icon(Icons.network_check_rounded, size: 18),
                                label: Text(_testing ? 'Testing…' : 'Test connection'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  SectionHeader(
                    title: 'Appearance',
                    subtitle: 'Theme preference is saved immediately',
                    icon: Icons.brightness_6_outlined,
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(13),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Theme mode', style: theme.textTheme.labelMedium),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 7,
                            runSpacing: 7,
                            children: [
                              for (final entry in const [
                                ('system', 'System', Icons.brightness_auto_outlined),
                                ('light', 'Light', Icons.light_mode_outlined),
                                ('dark', 'Dark', Icons.dark_mode_outlined),
                              ])
                                ChoiceChip(
                                  avatar: Icon(entry.$3, size: 15),
                                  label: Text(entry.$2),
                                  selected: settings.themeMode == entry.$1,
                                  onSelected: (_) => ref
                                      .read(settingsProvider.notifier)
                                      .setThemeMode(entry.$1),
                                ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'The active theme is applied instantly across the sidebar, '
                            'chat, graph explorer and entity views.',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.outline,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  SectionHeader(
                    title: 'Service health',
                    subtitle: 'Live status of the saved backend configuration',
                    icon: Icons.monitor_heart_outlined,
                    actionLabel: 'Refresh',
                    onAction: () {
                      ref.invalidate(healthProvider);
                      ref.invalidate(statisticsProvider);
                    },
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: health.when(
                        loading: () => const Row(
                          children: [
                            SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            SizedBox(width: 9),
                            Text('Checking the backend…'),
                          ],
                        ),
                        error: (error, _) => InlineNotice(
                          icon: Icons.cloud_off_outlined,
                          color: scheme.error,
                          title: 'Backend unreachable',
                          message: error is AppException
                              ? error.message
                              : 'Check the backend URL and API key, then retry.',
                          action: TextButton(
                            onPressed: () => ref.invalidate(healthProvider),
                            child: const Text('Retry'),
                          ),
                        ),
                        data: (status) => Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                StatusPill(
                                  label: status.healthy ? 'Backend online' : 'Backend degraded',
                                  health: status.healthy
                                      ? ServiceHealth.ok
                                      : ServiceHealth.warning,
                                  detail: 'v${status.version}',
                                ),
                                StatusPill(
                                  label: 'Neo4j',
                                  health: status.neo4j
                                      ? ServiceHealth.ok
                                      : ServiceHealth.offline,
                                ),
                                StatusPill(
                                  label: 'Ollama',
                                  health: status.ollama
                                      ? ServiceHealth.ok
                                      : ServiceHealth.offline,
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
                            const SizedBox(height: 12),
                            _InfoLine(
                              icon: Icons.psychology_alt_outlined,
                              label: 'LLM',
                              value: status.llmModel,
                            ),
                            const SizedBox(height: 6),
                            _InfoLine(
                              icon: Icons.scatter_plot_outlined,
                              label: 'Embedding',
                              value: status.embeddingModel,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: statistics.when(
                        loading: () => const Row(
                          children: [
                            SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            SizedBox(width: 9),
                            Text('Loading dataset information…'),
                          ],
                        ),
                        error: (error, _) => InlineNotice(
                          icon: Icons.dataset_outlined,
                          color: scheme.error,
                          title: 'Statistics unavailable',
                          message: error is AuthorizationException
                              ? 'The statistics endpoint rejected the API key. '
                                  'Save the correct key and test the connection.'
                              : error is AppException
                                  ? error.message
                                  : 'Could not load statistics.',
                          action: TextButton(
                            onPressed: () => ref.invalidate(statisticsProvider),
                            child: const Text('Retry'),
                          ),
                        ),
                        data: (stats) => Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(Icons.dataset_outlined,
                                    size: 18, color: scheme.primary),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    'Loaded dataset',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    '${stats.sources.length} source snapshots',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.end,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 7),
                            _InfoLine(
                              icon: Icons.hub_outlined,
                              label: 'Graph',
                              value: '${stats.nodeTotal} nodes · '
                                  '${stats.relationshipTotal} relationships',
                            ),
                            const SizedBox(height: 6),
                            _InfoLine(
                              icon: Icons.schedule_rounded,
                              label: 'Ingested',
                              value: formatTimestamp(stats.lastIngestion),
                            ),
                            if (stats.models.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              for (final entry in stats.models.entries)
                                Padding(
                                  padding: const EdgeInsets.only(top: 3),
                                  child: _InfoLine(
                                    icon: Icons.memory_rounded,
                                    label: entry.key,
                                    value: entry.value,
                                  ),
                                ),
                            ],
                            if (stats.sources.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              const Divider(height: 1),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final source in stats.sources)
                                    Tooltip(
                                      message:
                                          '${source.name} · ${formatTimestamp(source.versionOrDate)}'
                                          '${source.sha256 == null ? '' : '\nsha256 ${source.sha256}'}',
                                      child: Chip(
                                        avatar: const Icon(Icons.archive_outlined, size: 13),
                                        label: Text(
                                          '${source.name} · ${formatDate(source.versionOrDate)}',
                                          style: const TextStyle(fontSize: 9.5),
                                        ),
                                        visualDensity: VisualDensity.compact,
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  SectionHeader(
                    title: 'Local data',
                    subtitle: 'Conversation transcripts never leave this device',
                    icon: Icons.lock_outline,
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      children: [
                        ListTile(
                          leading: const Icon(Icons.forum_outlined),
                          title: Text(
                            '${conversations.length} saved conversation'
                            '${conversations.length == 1 ? '' : 's'}',
                          ),
                          subtitle: const Text(
                            'Stored in local preferences. The backend only sees the '
                            'conversation ID sent with each question.',
                          ),
                          trailing: conversations.isEmpty
                              ? null
                              : TextButton(
                                  onPressed: _clearHistory,
                                  child: const Text('Clear'),
                                ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  SectionHeader(
                    title: 'Data sources',
                    subtitle: 'Official public references loaded by ingestion',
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
                            leading: const Icon(Icons.open_in_new, size: 18),
                            title: Text(AppConfig.officialSources[index].name),
                            subtitle: Text(AppConfig.officialSources[index].note),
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
                  const SizedBox(height: 20),
                  SectionHeader(
                    title: 'App information',
                    subtitle: 'Build and compatibility',
                    icon: Icons.info_outline,
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      children: [
                        ListTile(
                          leading: const Icon(Icons.hub_outlined),
                          title: const Text(AppConfig.appName),
                          subtitle: Text('Version ${AppConfig.appVersion} · '
                              'backend target ${AppConfig.backendVersionTarget}'),
                        ),
                        const Divider(height: 1),
                        ListTile(
                          leading: const Icon(Icons.storage_outlined),
                          title: const Text('Storage'),
                          subtitle: const Text(
                            'SharedPreferences for settings and local transcripts. '
                            'No conversation endpoint exists on the backend.',
                          ),
                        ),
                        const Divider(height: 1),
                        ListTile(
                          leading: const Icon(Icons.policy_outlined),
                          title: const Text('Safety and limitations'),
                          subtitle: const Text(
                            'Defensive, educational use. Grounding reduces but does not '
                            'eliminate language-model error. Read gaps and warnings.',
                          ),
                          trailing: const Icon(Icons.chevron_right, size: 18),
                          onTap: () => context.push('/about'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Center(
                    child: Text(
                      'Current endpoint: ${settings.baseUrl}/api\n'
                      'API key is never written to logs.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.outline,
                        fontFamily: 'monospace',
                        fontSize: 9,
                        height: 1.5,
                      ),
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

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.icon, required this.label, required this.value});

  final IconData icon;
  final String label;
  final String value;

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
          width: 74,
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
            ),
          ),
        ),
      ],
    );
  }
}

class _ConnectionDialog extends StatelessWidget {
  const _ConnectionDialog({
    required this.baseUrl,
    required this.health,
    required this.statistics,
    required this.healthError,
    required this.statisticsError,
  });

  final String baseUrl;
  final HealthStatus? health;
  final GraphStatistics? statistics;
  final AppException? healthError;
  final AppException? statisticsError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final backendOk = health != null;
    final apiOk = statistics != null;
    final authProblem = statisticsError is AuthorizationException;

    return AlertDialog(
      title: const Text('Connection test'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              baseUrl,
              style: theme.textTheme.bodySmall?.copyWith(
                fontFamily: 'monospace',
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            _CheckLine(
              label: 'Backend reachable',
              ok: backendOk,
              detail: backendOk ? 'v${health!.version}' : healthError?.title,
            ),
            _CheckLine(
              label: 'Neo4j graph',
              ok: health?.neo4j == true,
              detail: health == null ? 'not checked' : null,
            ),
            _CheckLine(
              label: 'Ollama model',
              ok: health?.ollama == true,
              detail: health == null ? 'not checked' : health!.llmModel,
            ),
            _CheckLine(
              label: 'Vector indexes',
              ok: health != null && health!.vectorIndexes.isNotEmpty,
              detail: health == null
                  ? 'not checked'
                  : health!.vectorIndexes.isEmpty
                      ? 'not ready'
                      : '${health!.vectorIndexes.length} available',
            ),
            _CheckLine(
              label: 'API key accepted',
              ok: apiOk,
              detail: apiOk
                  ? 'statistics request succeeded'
                  : authProblem
                      ? 'rejected by backend'
                      : statisticsError?.title ?? 'request failed',
            ),
            if (statistics != null) ...[
              const Divider(height: 18),
              Text(
                '${statistics!.nodeTotal} nodes · ${statistics!.relationshipTotal} relationships · '
                '${statistics!.sources.length} source snapshots',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            if (health != null) ...[
              const SizedBox(height: 4),
              Text(
                'LLM ${health!.llmModel} · embedding ${health!.embeddingModel}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontFamily: 'monospace',
                  fontSize: 9.5,
                ),
              ),
            ],
            if (healthError != null || statisticsError != null) ...[
              const SizedBox(height: 10),
              Text(
                (statisticsError ?? healthError)!.message,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.error,
                  height: 1.45,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              'The health endpoint is public; the statistics request verifies that the '
              'API key is accepted for protected endpoints. The key is not shown here '
              'and is not logged.',
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.outline,
                height: 1.45,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _CheckLine extends StatelessWidget {
  const _CheckLine({required this.label, required this.ok, this.detail});

  final String label;
  final bool ok;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = ok ? const Color(0xFF2E7D32) : scheme.error;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            ok ? Icons.check_circle_outline : Icons.cancel_outlined,
            size: 16,
            color: color,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: theme.textTheme.bodySmall),
                if (detail != null && detail!.isNotEmpty)
                  Text(
                    detail!,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontSize: 9.5,
                    ),
                  ),
              ],
            ),
          ),
          Text(
            ok ? 'OK' : 'FAILED',
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
