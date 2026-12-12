import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../../../core/format.dart';
import '../../../core/links.dart';
import '../../../data/models/chat.dart';
import '../citation_links.dart';
import '../inferred_sections.dart';
import 'citation_chip.dart';
import 'path_card.dart';

class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
    this.onCitationTap,
    this.onOpenEntity,
    this.onExplore,
    this.onRegenerate,
  });

  final ChatMessage message;
  final ValueChanged<Citation>? onCitationTap;
  final ValueChanged<String>? onOpenEntity;
  final ValueChanged<String>? onExplore;
  final VoidCallback? onRegenerate;

  @override
  Widget build(BuildContext context) {
    return message.isUser
        ? _UserBubble(message: message)
        : _AssistantBubble(
            message: message,
            onCitationTap: onCitationTap,
            onOpenEntity: onOpenEntity,
            onExplore: onExplore,
            onRegenerate: onRegenerate,
          );
  }
}

class _UserBubble extends StatelessWidget {
  const _UserBubble({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Align(
      alignment: Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.only(left: 40, bottom: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Container(
              constraints: const BoxConstraints(maxWidth: 560),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: scheme.primary,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(18),
                  topRight: Radius.circular(18),
                  bottomLeft: Radius.circular(18),
                  bottomRight: Radius.circular(4),
                ),
                boxShadow: [
                  BoxShadow(
                    color: scheme.primary.withValues(alpha: 0.12),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: SelectableText(
                message.text,
                style: TextStyle(
                  color: scheme.onPrimary,
                  fontSize: 14.5,
                  height: 1.45,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              formatClock(message.timestamp),
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.outline,
                fontSize: 9.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AssistantBubble extends StatelessWidget {
  const _AssistantBubble({
    required this.message,
    this.onCitationTap,
    this.onOpenEntity,
    this.onExplore,
    this.onRegenerate,
  });

  final ChatMessage message;
  final ValueChanged<Citation>? onCitationTap;
  final ValueChanged<String>? onOpenEntity;
  final ValueChanged<String>? onExplore;
  final VoidCallback? onRegenerate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sections = splitInferredConclusions(message.text);
    final factual = sections.factual;
    final inferred = sections.inferred;
    final hasInferredEdges = message.graphPaths.any(
      (path) => path.hasInferredEdges,
    );
    final hasWarnings = message.warnings.isNotEmpty;
    final hasGaps = message.gaps.isNotEmpty;

    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(right: 20, bottom: 16),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 780),
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(4),
              topRight: Radius.circular(18),
              bottomLeft: Radius.circular(18),
              bottomRight: Radius.circular(18),
            ),
            border: Border.all(color: scheme.outlineVariant),
            boxShadow: [
              BoxShadow(
                color: scheme.shadow.withValues(alpha: 0.035),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(15, 13, 15, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 25,
                      height: 25,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF0EA5E9), Color(0xFF22D3EE)],
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.hub_outlined,
                        size: 14,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'CyberGraph AI',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.1,
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (inferred != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFB45309)
                              .withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.auto_awesome,
                              size: 9,
                              color: Color(0xFFB45309),
                            ),
                            SizedBox(width: 3),
                            Text(
                              'includes inference',
                              style: TextStyle(
                                fontSize: 8.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFFB45309),
                              ),
                            ),
                          ],
                        ),
                      ),
                    const Spacer(),
                    Text(
                      formatClock(message.timestamp),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.outline,
                        fontSize: 9.5,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (factual.isEmpty && inferred == null)
                  Text(
                    'The backend returned no answer text.',
                    style: theme.textTheme.bodyMedium,
                  )
                else if (factual.isNotEmpty)
                  _MarkdownBlock(
                    markdown: factual,
                    citations: message.citations,
                    onCitationTap: onCitationTap,
                  ),
                if (inferred != null) ...[
                  const SizedBox(height: 12),
                  _InferredCard(
                    markdown: inferred,
                    citations: message.citations,
                    onCitationTap: onCitationTap,
                  ),
                ],
                if (hasWarnings) ...[
                  const SizedBox(height: 10),
                  _NoticeCard(
                    icon: Icons.warning_amber_rounded,
                    color: const Color(0xFFE65100),
                    title: 'Validation warnings',
                    lines: message.warnings,
                  ),
                ],
                if (hasGaps) ...[
                  const SizedBox(height: 8),
                  _NoticeCard(
                    icon: Icons.link_off,
                    color: const Color(0xFFB7791F),
                    title: 'Gaps in the loaded data',
                    lines: message.gaps,
                  ),
                ],
                if (message.citations.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Text(
                        'Evidence',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.3,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '${message.citations.length}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.outline,
                          fontSize: 9.5,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final citation in message.citations)
                        CitationChip(
                          citation: citation,
                          onTap: onCitationTap == null
                              ? null
                              : () => onCitationTap!(citation),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _CitationSources(citations: message.citations),
                ],
                if (message.graphPaths.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  PathCard(
                    paths: message.graphPaths,
                    onOpenEntity: onOpenEntity,
                    onExplore: onExplore,
                  ),
                ],
                const SizedBox(height: 9),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 5,
                  children: [
                    if (message.queryType != null)
                      _MetaPill(
                        icon: Icons.tune,
                        label: 'type: ${message.queryType}',
                      ),
                    if (message.timings.total > 0)
                      _MetaPill(
                        icon: Icons.timer_outlined,
                        label:
                            '${message.timings.total} ms'
                            ' · retrieval ${message.timings.retrieval}'
                            ' · generation ${message.timings.generation}',
                      ),
                    if (hasInferredEdges)
                      const _MetaPill(
                        icon: Icons.auto_awesome,
                        label: 'inferred edge present',
                        color: Color(0xFFB45309),
                      )
                    else if (message.graphPaths.isNotEmpty)
                      const _MetaPill(
                        icon: Icons.verified_outlined,
                        label: 'official graph edges',
                        color: Color(0xFF2E7D32),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (onRegenerate != null)
                      Tooltip(
                        message: 'Regenerate this answer',
                        child: TextButton.icon(
                          onPressed: onRegenerate,
                          icon: const Icon(Icons.refresh_rounded, size: 15),
                          label: const Text('Regenerate'),
                          style: TextButton.styleFrom(
                            foregroundColor: scheme.onSurfaceVariant,
                            textStyle: theme.textTheme.labelSmall,
                          ),
                        ),
                      ),
                    IconButton(
                      tooltip: 'Copy answer',
                      visualDensity: VisualDensity.compact,
                      onPressed: () async {
                        await Clipboard.setData(
                          ClipboardData(text: message.text),
                        );
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Answer copied')),
                        );
                      },
                      icon: const Icon(Icons.copy_all_outlined, size: 17),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Evidence markers with the official source each one points at.
class _CitationSources extends StatelessWidget {
  const _CitationSources({required this.citations});

  final List<Citation> citations;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(9, 7, 9, 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Official sources',
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 4),
          for (final citation in citations)
            CitationSourceRow(citation: citation),
        ],
      ),
    );
  }
}

/// Renders the answer Markdown with tappable evidence markers.
///
/// Rendering is deliberately kept simple: Markdown parsing happens inside
/// `MarkdownBody`, and every input that reaches it is normalised by
/// `linkifyCitations`. The citation regular expressions are covered by tests
/// because an invalid expression fails at build time on Flutter Web and would
/// replace the answer with the framework's grey release-mode error box.
class _MarkdownBlock extends StatelessWidget {
  const _MarkdownBlock({
    required this.markdown,
    required this.citations,
    this.onCitationTap,
  });

  final String markdown;
  final List<Citation> citations;
  final ValueChanged<Citation>? onCitationTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return MarkdownBody(
      data: linkifyCitations(
        markdown,
        knownMarkers: citations.map((citation) => citation.marker),
      ),
      selectable: true,
      onTapLink: (text, href, title) {
        if (href == null) return;
        final marker = citationMarkerFromHref(href);
        if (marker != null) {
          for (final citation in citations) {
            if (citation.marker == marker) {
              onCitationTap?.call(citation);
              return;
            }
          }
          return;
        }
        openExternalUrl(context, href);
      },
      styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
        p: theme.textTheme.bodyMedium?.copyWith(height: 1.5, fontSize: 13.6),
        h1: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
        h2: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
        h3: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
        h4: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700),
        a: TextStyle(
          color: scheme.primary,
          fontWeight: FontWeight.w700,
          decoration: TextDecoration.none,
        ),
        blockquote: theme.textTheme.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
          height: 1.5,
        ),
        blockquoteDecoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          border: Border(left: BorderSide(color: scheme.primary, width: 3)),
          borderRadius: const BorderRadius.only(
            topRight: Radius.circular(8),
            bottomRight: Radius.circular(8),
          ),
        ),
        blockquotePadding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
        code: TextStyle(
          backgroundColor: scheme.surfaceContainerHighest,
          color: scheme.onSurface,
          fontFamily: 'monospace',
          fontSize: 12,
        ),
        codeblockPadding: const EdgeInsets.all(10),
        codeblockDecoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: scheme.outlineVariant),
        ),
        listBullet: theme.textTheme.bodyMedium,
        listIndent: 20,
        blockSpacing: 8,
        horizontalRuleDecoration: BoxDecoration(
          border: Border(top: BorderSide(color: scheme.outlineVariant)),
        ),
        tableHead: theme.textTheme.labelSmall?.copyWith(
          fontWeight: FontWeight.w700,
        ),
        tableBorder: TableBorder.all(color: scheme.outlineVariant),
        tableCellsPadding: const EdgeInsets.all(6),
      ),
    );
  }
}

class _InferredCard extends StatelessWidget {
  const _InferredCard({
    required this.markdown,
    required this.citations,
    this.onCitationTap,
  });

  final String markdown;
  final List<Citation> citations;
  final ValueChanged<Citation>? onCitationTap;

  @override
  Widget build(BuildContext context) {
    const amber = Color(0xFFB45309);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(11, 9, 11, 10),
      decoration: BoxDecoration(
        color: amber.withValues(alpha: 0.055),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: amber.withValues(alpha: 0.30)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.auto_awesome, size: 14, color: amber),
              SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Inferred conclusions — not official graph facts',
                  style: TextStyle(
                    color: amber,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.1,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          _MarkdownBlock(
            markdown: markdown,
            citations: citations,
            onCitationTap: onCitationTap,
          ),
        ],
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({required this.icon, required this.label, this.color});

  final IconData icon;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tint = color ?? scheme.outline;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 11, color: tint),
        ),
        const SizedBox(width: 3),
        Flexible(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 9.5,
              color: tint,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.lines,
  });

  final IconData icon;
  final Color color;
  final String title;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(icon, size: 15, color: color),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 5, right: 5),
                    child: Container(
                      width: 3,
                      height: 3,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      line,
                      style: theme.textTheme.bodySmall?.copyWith(
                        height: 1.4,
                        fontSize: 11.5,
                      ),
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
