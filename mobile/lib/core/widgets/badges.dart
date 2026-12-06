import 'package:flutter/material.dart';

import '../theme.dart';

class EntityTypeBadge extends StatelessWidget {
  const EntityTypeBadge({super.key, required this.type, this.compact = false});

  final String type;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final color = entityColor(type);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 8,
        vertical: compact ? 2 : 3,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(entityIcon(type), size: compact ? 10 : 12, color: color),
          const SizedBox(width: 4),
          Text(
            type.toUpperCase(),
            style: TextStyle(
              color: color,
              fontSize: compact ? 8.5 : 9.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.45,
            ),
          ),
        ],
      ),
    );
  }
}

class ConfidenceBadge extends StatelessWidget {
  const ConfidenceBadge({super.key, required this.confidence, this.compact = false});

  final String? confidence;
  final bool compact;

  bool get _isInferred {
    final value = (confidence ?? '').toLowerCase();
    return value.contains('derived') || value.contains('inferred');
  }

  @override
  Widget build(BuildContext context) {
    final color = confidenceColor(confidence);
    final text = (confidence == null || confidence!.isEmpty)
        ? 'UNKNOWN'
        : confidence!.toUpperCase();
    return Tooltip(
      message: _isInferred
          ? 'Inferred relationship — not a first-party graph fact'
          : 'Relationship provenance from the backend',
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 5 : 7,
          vertical: compact ? 1 : 2,
        ),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: color.withValues(alpha: 0.30)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_isInferred) ...[
              Icon(Icons.auto_awesome, size: compact ? 8 : 10, color: color),
              const SizedBox(width: 3),
            ],
            Text(
              text,
              style: TextStyle(
                color: color,
                fontSize: compact ? 8 : 9,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.35,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class DirectionBadge extends StatelessWidget {
  const DirectionBadge({super.key, required this.outgoing, this.compact = false});

  final bool outgoing;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          outgoing ? Icons.call_made : Icons.call_received,
          size: compact ? 11 : 13,
          color: outgoing ? scheme.primary : scheme.tertiary,
        ),
        const SizedBox(width: 3),
        Text(
          outgoing ? 'outgoing' : 'incoming',
          style: TextStyle(
            fontSize: compact ? 9 : 10,
            fontWeight: FontWeight.w600,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
