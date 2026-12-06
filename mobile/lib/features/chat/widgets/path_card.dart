import 'package:flutter/material.dart';

import '../../../core/theme.dart';
import '../../../core/widgets/badges.dart';
import '../../../data/models/chat.dart';

/// Expandable evidence-path card rendered under a grounded answer.
///
/// It visualises exactly what the backend returned: node IDs/types and edge
/// types with their source and confidence. It never invents missing nodes.
class PathCard extends StatelessWidget {
  const PathCard({
    super.key,
    required this.paths,
    this.onExplore,
    this.onOpenEntity,
  });

  final List<GraphPathModel> paths;
  final ValueChanged<String>? onExplore;
  final ValueChanged<String>? onOpenEntity;

  @override
  Widget build(BuildContext context) {
    if (paths.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final inferredCount = paths.where((path) => path.hasInferredEdges).length;
    final title = paths.length == 1 ? 'Graph path (1)' : 'Graph paths (${paths.length})';
    final subtitle = paths.length == 1
        ? paths.first.chain
        : '${paths.length} evidence chains'
            '${inferredCount > 0 ? ' · $inferredCount with inferred edges' : ' · all official'}.';

    return Card(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 1),
          childrenPadding: const EdgeInsets.fromLTRB(11, 0, 11, 12),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          leading: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.09),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(Icons.account_tree_outlined, size: 16, color: scheme.primary),
          ),
          title: Text(
            title,
            style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(color: scheme.outline, fontSize: 9.5),
          ),
          children: [
            for (var index = 0; index < paths.length; index++)
              Padding(
                padding: EdgeInsets.only(top: index == 0 ? 2 : 14),
                child: _PathView(
                  path: paths[index],
                  index: index,
                  onExplore: onExplore,
                  onOpenEntity: onOpenEntity,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PathView extends StatelessWidget {
  const _PathView({
    required this.path,
    required this.index,
    this.onExplore,
    this.onOpenEntity,
  });

  final GraphPathModel path;
  final int index;
  final ValueChanged<String>? onExplore;
  final ValueChanged<String>? onOpenEntity;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (path.nodes.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              'Path ${index + 1}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                '${path.nodes.length} nodes · ${path.edges.length} edges',
                style: TextStyle(fontSize: 8.5, color: scheme.onSurfaceVariant),
              ),
            ),
            const Spacer(),
            if (onExplore != null)
              TextButton.icon(
                onPressed: () => onExplore!(path.nodes.first.id),
                icon: const Icon(Icons.hub_outlined, size: 14),
                label: const Text('Explore'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  textStyle: theme.textTheme.labelSmall,
                ),
              ),
          ],
        ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(9),
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var nodeIndex = 0; nodeIndex < path.nodes.length; nodeIndex++) ...[
                _NodeLine(
                  node: path.nodes[nodeIndex],
                  isFirst: nodeIndex == 0,
                  onTap: onOpenEntity == null
                      ? null
                      : () => onOpenEntity!(path.nodes[nodeIndex].id),
                ),
                if (nodeIndex < path.edges.length && nodeIndex + 1 < path.nodes.length)
                  _EdgeLine(edge: path.edges[nodeIndex]),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _NodeLine extends StatelessWidget {
  const _NodeLine({required this.node, this.isFirst = false, this.onTap});

  final GraphNodeRef node;
  final bool isFirst;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = entityColor(node.type);
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
      child: Row(
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(entityIcon(node.type), size: 12, color: color),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              node.id,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: schemeTextColor(context, color),
                fontFamily: 'monospace',
                fontSize: 11,
              ),
            ),
          ),
          if (isFirst)
            Container(
              margin: const EdgeInsets.only(right: 5),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(
                'seed',
                style: TextStyle(
                  fontSize: 8,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          EntityTypeBadge(type: node.type, compact: true),
          if (onTap != null) ...[
            const SizedBox(width: 2),
            Icon(
              Icons.open_in_new,
              size: 11,
              color: Theme.of(context).colorScheme.outline,
            ),
          ],
        ],
      ),
    );
    if (onTap == null) return content;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: onTap,
        child: content,
      ),
    );
  }
}

/// Keeps node IDs readable on light backgrounds while preserving the entity
/// hue. The plain entity colour is reused for dark mode.
Color schemeTextColor(BuildContext context, Color color) {
  final scheme = Theme.of(context).colorScheme;
  if (scheme.brightness == Brightness.dark) return color;
  return Color.alphaBlend(Colors.black.withValues(alpha: 0.32), color);
}

class _EdgeLine extends StatelessWidget {
  const _EdgeLine({required this.edge});

  final GraphEdgeRef edge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = confidenceColor(edge.confidence);
    return Padding(
      padding: const EdgeInsets.only(left: 15, top: 1, bottom: 1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 2,
            height: 24,
            margin: const EdgeInsets.only(top: 2),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(1),
            ),
          ),
          const SizedBox(width: 10),
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Icon(Icons.arrow_downward_rounded, size: 12, color: color),
          ),
          const SizedBox(width: 5),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 5,
                runSpacing: 3,
                children: [
                  Text(
                    edge.type,
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.3,
                      color: color,
                    ),
                  ),
                  Text(
                    edge.provenance,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontSize: 9,
                    ),
                  ),
                  ConfidenceBadge(confidence: edge.confidence, compact: true),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
