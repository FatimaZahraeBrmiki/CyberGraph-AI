/// Splits the model's Markdown into factual content and a dedicated
/// "Inferred conclusions" section.
///
/// The backend system prompt requires inferences to be placed in that section.
/// Rendering it separately keeps inferred relationships visually distinct from
/// cited graph facts.
class ChatMarkdownSections {
  const ChatMarkdownSections({required this.factual, this.inferred});

  final String factual;
  final String? inferred;

  bool get hasInferred => inferred != null && inferred!.trim().isNotEmpty;
}

final _headingPattern = RegExp(r'^\s{0,3}(#{1,6})\s*(.+?)\s*#*\s*$');
final _boldHeadingPattern = RegExp(
  r'^\s*\*\*(.+?)\*\*\s*:?\s*$',
);
final _inferredTitlePattern = RegExp(r'^inferred\b', caseSensitive: false);

ChatMarkdownSections splitInferredConclusions(String markdown) {
  final lines = markdown.split('\n');
  final factual = <String>[];
  final inferred = <String>[];
  var inInferred = false;
  var inferredLevel = 6;

  for (final line in lines) {
    final heading = _headingPattern.firstMatch(line);
    final bold = _boldHeadingPattern.firstMatch(line);

    String? title;
    var level = 6;
    if (heading != null) {
      title = heading.group(2)?.replaceAll(RegExp(r'^#+\s*|\s*#+$'), '').trim();
      level = heading.group(1)!.length;
    } else if (bold != null) {
      title = bold.group(1)?.trim();
      level = 2;
    }

    final isInferredHeading =
        title != null && _inferredTitlePattern.hasMatch(title.toLowerCase());

    if (isInferredHeading) {
      inInferred = true;
      inferredLevel = level;
      continue;
    }

    if (inInferred && heading != null && level <= inferredLevel) {
      inInferred = false;
    }

    if (inInferred) {
      inferred.add(line);
    } else {
      factual.add(line);
    }
  }

  final inferredText = inferred.join('\n').trim();
  return ChatMarkdownSections(
    factual: factual.join('\n').trim(),
    inferred: inferredText.isEmpty ? null : inferredText,
  );
}
