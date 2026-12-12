import 'package:flutter/material.dart';

import '../../../core/links.dart';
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
    final sourceUrl = citation.url?.trim() ?? '';
    final hasSource = isExternalWebUrl(sourceUrl);
    return Semantics(
      label: 'Evidence ${citation.marker}, ${citation.entityType} ${citation.entityId}, '
          'from ${citation.source}'
          '${hasSource ? ', source link $sourceUrl' : ', no source link'}',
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

/// The official source behind one evidence marker.
///
/// The chip above opens the entity inside the app; this row is the auditable
/// half of a citation: the marker, the source name, and the URL the backend
/// attached to it. When the backend sends no usable URL the row says so
/// instead of showing a link that would go nowhere.
class CitationSourceRow extends StatelessWidget {
  const CitationSourceRow({super.key, required this.citation});

  final Citation citation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sourceUrl = citation.url?.trim() ?? '';
    final hasSource = isExternalWebUrl(sourceUrl);
    final labelStyle = theme.textTheme.labelSmall?.copyWith(
      color: scheme.onSurfaceVariant,
      fontWeight: FontWeight.w700,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 34,
            child: Text(
              citation.marker,
              style: labelStyle?.copyWith(color: scheme.primary),
            ),
          ),
          SizedBox(
            width: 116,
            child: Text(
              citation.source,
              style: labelStyle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Expanded(
            child: hasSource
                ? Semantics(
                    link: true,
                    label: 'Open source for ${citation.marker}: $sourceUrl',
                    child: InkWell(
                      onTap: () => openExternalUrl(context, sourceUrl),
                      borderRadius: BorderRadius.circular(4),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 1),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Flexible(
                              child: Text(
                                sourceUrl,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: scheme.primary,
                                  decoration: TextDecoration.underline,
                                  decorationColor: scheme.primary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 3),
                            Icon(
                              Icons.open_in_new_rounded,
                              size: 10,
                              color: scheme.primary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                : Text(
                    'No source link provided by the backend',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.outline,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
