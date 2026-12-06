import 'package:flutter/material.dart';

/// The CyberGraph AI product mark: a small gradient tile with a connected-node
/// glyph. Kept as a widget so the sidebar, home hero and empty chat state stay
/// visually consistent.
class CyberGraphMark extends StatelessWidget {
  const CyberGraphMark({super.key, this.size = 38});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.28),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0EA5E9), Color(0xFF22D3EE)],
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0EA5E9).withValues(alpha: 0.28),
            blurRadius: size * 0.45,
            offset: Offset(0, size * 0.15),
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(Icons.hub_outlined, color: Colors.white, size: size * 0.56),
          Positioned(
            right: size * 0.16,
            top: size * 0.15,
            child: Container(
              width: size * 0.13,
              height: size * 0.13,
              decoration: const BoxDecoration(
                color: Color(0xFFCFFAFE),
                shape: BoxShape.circle,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class CyberGraphBrand extends StatelessWidget {
  const CyberGraphBrand({
    super.key,
    this.compact = false,
    this.onTap,
    this.light = false,
    this.showTagline = true,
  });

  final bool compact;
  final VoidCallback? onTap;
  final bool light;
  final bool showTagline;

  @override
  Widget build(BuildContext context) {
    final titleColor = light ? Colors.white : Theme.of(context).colorScheme.onSurface;
    final subtitleColor =
        light ? Colors.white.withValues(alpha: 0.52) : Theme.of(context).colorScheme.onSurfaceVariant;

    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const CyberGraphMark(),
        if (!compact) ...[
          const SizedBox(width: 11),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'CyberGraph AI',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: titleColor,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                  ),
                ),
                if (showTagline)
                  Text(
                    'Graph RAG Assistant',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: subtitleColor,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.5,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );

    if (onTap == null) return content;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: content,
      ),
    );
  }
}
