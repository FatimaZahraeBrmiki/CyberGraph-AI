import 'package:flutter/material.dart';

import '../../../core/theme.dart';
import '../../../core/widgets/badges.dart';
import '../../../data/models/chat.dart';

class CitationChip extends StatelessWidget {
  const CitationChip({super.key, required this.citation, this.onTap});

  final Citation citation;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = entityColor(citation.entityType);
    return Semantics(
      label:
          'Evidence ${citation.marker}, ${citation.entityType} ${citation.entityId}, from ${citation.source}',
      button: true,
      child: Tooltip(
        message: 'Open evidence ${citation.marker}',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 34),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.075),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: color.withValues(alpha: 0.30)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      citation.marker,
                      style: TextStyle(
                        color: scheme.surface,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 180),
                      child: Text(
                        citation.entityId,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  EntityTypeBadge(type: citation.entityType, compact: true),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
