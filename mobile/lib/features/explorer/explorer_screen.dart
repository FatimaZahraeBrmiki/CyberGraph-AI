import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:graphview/GraphView.dart';

import '../../core/theme.dart';
import '../../core/widgets/badges.dart';
import '../../core/widgets/feedback.dart';
import '../layout/app_shell.dart';
import 'explorer_controller.dart';

class ExplorerScreen extends ConsumerStatefulWidget {
  const ExplorerScreen({super.key, this.initialId});

  final String? initialId;

  @override
  ConsumerState<ExplorerScreen> createState() => _ExplorerScreenState();
}

class _ExplorerScreenState extends ConsumerState<ExplorerScreen> {
  final _search = TextEditingController();
  final _transform = TransformationController();
  late FruchtermanReingoldAlgorithm _algorithm;

  @override
  void initState() {
    super.initState();
    _algorithm = FruchtermanReingoldAlgorithm(
      FruchtermanReingoldConfiguration()..iterations = 400,
    );
    _maybeLoadInitial();
  }

  @override
  void didUpdateWidget(covariant ExplorerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialId != oldWidget.initialId) _maybeLoadInitial();
  }

  void _maybeLoadInitial() {
    final id = widget.initialId?.trim();
    if (id == null || id.isEmpty) return;
    _search.text = id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(explorerProvider.notifier).loadCenter(id);
    });
  }

  @override
  void dispose() {
    _search.dispose();
    _transform.dispose();
    super.dispose();
  }

  bool _looksLikeEntityId(String query) {
    return RegExp(
      r'^(CVE-\d|CWE-\d|CAPEC-\d|T\d|M\d|G\d)',
      caseSensitive: false,
    ).hasMatch(query.trim());
  }

  void _submitSearch() {
    final query = _search.text.trim();
    if (query.isEmpty) return;
    if (_looksLikeEntityId(query)) {
      final id = query.toUpperCase();
      _search.text = id;
      ref.read(explorerProvider.notifier).loadCenter(id);
    }
    ref.read(explorerProvider.notifier).search(query);
  }

  void _reset() {
    ref.read(explorerProvider.notifier).reset();
    _search.clear();
    _transform.value = Matrix4.identity();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(explorerProvider);
    final notifier = ref.read(explorerProvider.notifier);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return AppScaffold(
      title: 'Knowledge graph',
      subtitle: 'Explore entity neighbourhoods, one hop at a time',
      selectedPath: '/explorer',
      actions: [
        IconButton(
          tooltip: 'Reset graph',
          onPressed: state.isEmpty && _search.text.isEmpty ? null : _reset,
          icon: const Icon(Icons.restart_alt_rounded, size: 20),
        ),
      ],
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 980),
                child: Column(
                  children: [
                    TextField(
                      controller: _search,
                      onSubmitted: (_) => _submitSearch(),
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: 'Search an ID or keyword — CVE-2021-44228, deserialization…',
                        prefixIcon: const Icon(Icons.search_rounded, size: 20),
                        suffixIcon: state.searching
                            ? const Padding(
                                padding: EdgeInsets.all(14),
                                child: SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                ),
                              )
                            : IconButton(
                                tooltip: 'Search the graph',
                                onPressed: _submitSearch,
                                icon: const Icon(Icons.arrow_forward_rounded, size: 19),
                              ),
                      ),
                    ),
                    if (state.searchResults.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 82,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: state.searchResults.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 7),
                          itemBuilder: (context, index) {
                            final result = state.searchResults[index];
                            return SizedBox(
                              width: 218,
                              child: Card(
                                margin: EdgeInsets.zero,
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(16),
                                  onTap: () {
                                    _search.text = result.id;
                                    notifier.loadCenter(result.id);
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(9, 7, 9, 7),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Icon(
                                              entityIcon(result.type),
                                              size: 13,
                                              color: entityColor(result.type),
                                            ),
                                            const SizedBox(width: 4),
                                            Expanded(
                                              child: Text(
                                                result.id,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: entityColor(result.type),
                                                ),
                                              ),
                                            ),
                                            Icon(
                                              Icons.open_in_new,
                                              size: 10,
                                              color: scheme.outline,
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          result.name ?? result.snippet ?? 'No description',
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.labelSmall?.copyWith(
                                            height: 1.3,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                    if (state.searchError != null) ...[
                      const SizedBox(height: 8),
                      InlineNotice(
                        icon: Icons.search_off_rounded,
                        color: scheme.error,
                        title: 'Search failed',
                        message: state.searchError!,
                        action: IconButton(
                          tooltip: 'Dismiss',
                          visualDensity: VisualDensity.compact,
                          onPressed: notifier.clearSearch,
                          icon: const Icon(Icons.close, size: 16),
                        ),
                      ),
                    ],
                    if (state.error != null) ...[
                      const SizedBox(height: 8),
                      InlineNotice(
                        icon: Icons.cloud_off_outlined,
                        color: scheme.error,
                        title: 'Could not load the graph',
                        message: state.error!,
                        action: Wrap(
                          spacing: 2,
                          children: [
                            if (state.centerId != null)
                              TextButton(
                                onPressed: () => notifier.loadCenter(state.centerId!),
                                child: const Text('Retry'),
                              ),
                            IconButton(
                              tooltip: 'Dismiss',
                              visualDensity: VisualDensity.compact,
                              onPressed: notifier.dismissError,
                              icon: const Icon(Icons.close, size: 16),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (state.nodes.isNotEmpty)
            _LegendStrip(nodes: state.nodes.length, edges: state.edges.length),
          Expanded(
            child: state.loading && state.isEmpty
                ? const _ExplorerSkeleton()
                : state.isEmpty
                    ? _EmptyExplorer(
                        onExample: (id) {
                          _search.text = id;
                          notifier.loadCenter(id);
                        },
                      )
                    : Stack(
                        children: [
                          Positioned.fill(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: theme.brightness == Brightness.dark
                                    ? const Color(0xFF060C16)
                                    : const Color(0xFFF8FBFF),
                              ),
                              child: CustomPaint(
                                painter: _GridPainter(
                                  color: scheme.outlineVariant.withValues(alpha: 0.45),
                                ),
                                child: InteractiveViewer(
                                  transformationController: _transform,
                                  constrained: false,
                                  boundaryMargin: const EdgeInsets.all(320),
                                  minScale: 0.15,
                                  maxScale: 3.2,
                                  child: Padding(
                                    padding: const EdgeInsets.all(100),
                                    child: _GraphCanvas(
                                      state: state,
                                      algorithm: _algorithm,
                                      onNodeTap: (node) => _showNode(context, node),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            left: 12,
                            bottom: 12,
                            child: _CanvasHint(
                              nodes: state.nodes.length,
                              edges: state.edges.length,
                            ),
                          ),
                          if (state.truncated)
                            Positioned(
                              top: 10,
                              left: 12,
                              child: Container(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFB45309).withValues(alpha: 0.10),
                                  borderRadius: BorderRadius.circular(7),
                                  border: Border.all(
                                    color: const Color(0xFFB45309).withValues(alpha: 0.35),
                                  ),
                                ),
                                child: Text(
                                  'Node cap reached (${ExplorerNotifier.maxNodes}). '
                                  'Reset or open another entity.',
                                  style: const TextStyle(
                                    fontSize: 9,
                                    color: Color(0xFFB45309),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          if (state.loading)
                            const Positioned(
                              top: 12,
                              right: 12,
                              child: SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                            ),
                        ],
                      ),
          ),
        ],
      ),
    );
  }

  void _showNode(BuildContext context, ExplorerNode node) {
    final state = ref.read(explorerProvider);
    final expanded = state.expandedIds.contains(node.id);
    final connections =
        state.edges.where((edge) => edge.from == node.id || edge.to == node.id).length;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final scheme = theme.colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: entityColor(node.type).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        entityIcon(node.type),
                        color: entityColor(node.type),
                        size: 19,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            node.id,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontFamily: 'monospace',
                            ),
                          ),
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              EntityTypeBadge(type: node.type),
                              const SizedBox(width: 6),
                              Text(
                                '$connections loaded connection'
                                '${connections == 1 ? '' : 's'}',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (node.name != null && node.name!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(node.name!, style: theme.textTheme.bodyMedium),
                ],
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        context.push('/entity?id=${Uri.encodeComponent(node.id)}');
                      },
                      icon: const Icon(Icons.description_outlined, size: 18),
                      label: const Text('Entity details'),
                    ),
                    if (!expanded)
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(sheetContext);
                          ref.read(explorerProvider.notifier).expand(node.id);
                        },
                        icon: const Icon(Icons.add_circle_outline, size: 18),
                        label: const Text('Expand neighbours'),
                      )
                    else
                      const Chip(label: Text('Neighbours expanded')),
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        _search.text = node.id;
                        ref.read(explorerProvider.notifier).loadCenter(node.id);
                      },
                      icon: const Icon(Icons.center_focus_strong_outlined, size: 18),
                      label: const Text('Recentre'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _GraphCanvas extends StatelessWidget {
  const _GraphCanvas({
    required this.state,
    required this.algorithm,
    required this.onNodeTap,
  });

  final ExplorerState state;
  final Algorithm algorithm;
  final ValueChanged<ExplorerNode> onNodeTap;

  @override
  Widget build(BuildContext context) {
    final graph = Graph();
    final nodeMap = <String, Node>{
      for (final node in state.nodes.values) node.id: Node.Id(node.id),
    };
    for (final edge in state.edges) {
      final from = nodeMap[edge.from];
      final to = nodeMap[edge.to];
      if (from == null || to == null) continue;
      final color = confidenceColor(edge.confidence);
      graph.addEdge(
        from,
        to,
        paint: Paint()
          ..color = color.withValues(alpha: 0.62)
          ..strokeWidth = 1.1,
      );
    }

    // Plain [GraphView] has no viewer of its own; the explorer wraps it in a
    // single InteractiveViewer. Using GraphView.builder here would nest its
    // internal InteractiveViewer inside ours, which cannot be laid out with
    // the unbounded constraints that `constrained: false` provides.
    return GraphView(
      graph: graph,
      algorithm: algorithm,
      builder: (node) {
        final id = node.key!.value as String;
        final data = state.nodes[id];
        if (data == null) return const SizedBox.shrink();
        return _GraphNode(
          node: data,
          isCenter: id == state.centerId,
          onTap: () => onNodeTap(data),
        );
      },
    );
  }
}

class _GraphNode extends StatelessWidget {
  const _GraphNode({
    required this.node,
    required this.isCenter,
    required this.onTap,
  });

  final ExplorerNode node;
  final bool isCenter;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = entityColor(node.type);
    final scheme = Theme.of(context).colorScheme;
    final isPackage = node.type.toUpperCase() == 'PACKAGE';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          width: isPackage ? 96 : 118,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          decoration: BoxDecoration(
            color: color.withValues(alpha: isCenter ? 0.18 : 0.10),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isCenter ? color : color.withValues(alpha: 0.72),
              width: isCenter ? 1.8 : 1.1,
            ),
            boxShadow: [
              BoxShadow(
                color: scheme.shadow.withValues(alpha: 0.07),
                blurRadius: 5,
                offset: const Offset(0, 2),
              ),
              if (isCenter)
                BoxShadow(
                  color: color.withValues(alpha: 0.18),
                  blurRadius: 12,
                  spreadRadius: 1,
                ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(entityIcon(node.type), size: 16, color: color),
              const SizedBox(height: 3),
              Text(
                node.id,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  color: color,
                  fontFamily: 'monospace',
                ),
              ),
              if (node.name != null && node.name!.isNotEmpty)
                Text(
                  node.name!,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 7.5, color: scheme.onSurfaceVariant),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LegendStrip extends StatelessWidget {
  const _LegendStrip({required this.nodes, required this.edges});

  final int nodes;
  final int edges;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const types = ['CVE', 'CWE', 'CAPEC', 'Technique', 'Mitigation', 'Group', 'Package'];
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 7),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: scheme.surface,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Text(
                '$nodes / ${ExplorerNotifier.maxNodes} nodes · $edges edges',
                style: theme.textTheme.labelSmall?.copyWith(fontSize: 9.5),
              ),
            ),
            const SizedBox(width: 10),
            for (final type in types) ...[
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: entityColor(type),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                type,
                style: TextStyle(fontSize: 9, color: scheme.onSurfaceVariant),
              ),
              const SizedBox(width: 10),
            ],
            Text(
              'Tap a node for actions · pinch or scroll to zoom',
              style: TextStyle(fontSize: 8.5, color: scheme.outline),
            ),
          ],
        ),
      ),
    );
  }
}

class _CanvasHint extends StatelessWidget {
  const _CanvasHint({required this.nodes, required this.edges});

  final int nodes;
  final int edges;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Text(
        '$nodes nodes · $edges relationships',
        style: TextStyle(fontSize: 9, color: scheme.onSurfaceVariant),
      ),
    );
  }
}

class _EmptyExplorer extends StatelessWidget {
  const _EmptyExplorer({required this.onExample});

  final ValueChanged<String> onExample;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 30),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            children: [
              Container(
                width: 62,
                height: 62,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.08),
                  shape: BoxShape.circle,
                  border: Border.all(color: scheme.primary.withValues(alpha: 0.18)),
                ),
                child: Icon(Icons.hub_outlined, size: 30, color: scheme.primary),
              ),
              const SizedBox(height: 14),
              Text(
                'Start from an entity',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              Text(
                'Search for a CVE, CWE, CAPEC pattern, ATT&CK technique, mitigation, '
                'group or package. The graph loads the selected entity and its immediate '
                'neighbours; expand further one hop at a time. Up to '
                '${ExplorerNotifier.maxNodes} nodes are kept in view.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.55,
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final id in const [
                    'CWE-79',
                    'CWE-502',
                    'T1190',
                    'M1051',
                    'CAPEC-586',
                  ])
                    ActionChip(
                      avatar: Icon(
                        entityIcon(_typeForId(id)),
                        size: 14,
                        color: entityColor(_typeForId(id)),
                      ),
                      label: Text(id),
                      onPressed: () => onExample(id),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              Text(
                'If the graph is empty, Statistics will report zero nodes. '
                'The explorer never adds mock entities to fill the canvas. '
                'Use the search field above to load an entity.',
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.outline,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _typeForId(String id) {
    if (id.startsWith('CVE')) return 'CVE';
    if (id.startsWith('CWE')) return 'CWE';
    if (id.startsWith('CAPEC')) return 'CAPEC';
    if (id.startsWith('T')) return 'Technique';
    if (id.startsWith('M')) return 'Mitigation';
    if (id.startsWith('G')) return 'Group';
    return 'Entity';
  }
}

class _ExplorerSkeleton extends StatelessWidget {
  const _ExplorerSkeleton();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          const SkeletonBox(width: 300, height: 24),
          const SizedBox(height: 10),
          const SkeletonBox(width: 230, height: 13),
          const SizedBox(height: 20),
          Expanded(
            child: Center(
              child: Wrap(
                spacing: 26,
                runSpacing: 30,
                alignment: WrapAlignment.center,
                children: [
                  for (var index = 0; index < 5; index++)
                    const SkeletonBox(width: 118, height: 58, radius: 10),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  _GridPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 0.6;
    const step = 28.0;
    for (var x = 0.0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var y = 0.0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _GridPainter oldDelegate) => oldDelegate.color != color;
}
