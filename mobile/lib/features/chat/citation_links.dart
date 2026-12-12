/// Shared citation-marker handling used by the chat Markdown view.
///
/// The backend guarantees the `[E1] [E2]` format, but a local model can still
/// emit a merged (`[E1E2]`, `E1E2`, `E1 E2`) or an unclosed (`[E4`) marker.
/// Those are repaired for display only: a marker is split or closed only when
/// it resolves to an evidence citation of this message, so the UI can never
/// show a citation that has no evidence behind it.
final RegExp citationMarkerPattern = RegExp(r'\[E(\d+)\](?!\()');
final RegExp _mergedCitationPattern = RegExp(
  r'\[\s*E?\d+(?:E\d+|[,;/]\s*E?\d+|\s+E\d+)+\s*\]',
);
final RegExp _unbracketedCitationPattern = RegExp(
  r'(?<![\w\[/.-])(?:E\d+[\s,]?)+',
);
// Matches an evidence marker that was cut off before its closing bracket,
// e.g. "[E4" at the end of a sentence. The lookahead only accepts punctuation
// or end-of-text, so a complete "[E4]" never matches. Keep this pattern free
// of escaped brackets inside character classes: Dart compiles it with the
// browser's JavaScript RegExp engine on Flutter Web, and a malformed class
// throws during build and turns the whole answer into Flutter's grey
// release-mode ErrorWidget.
final RegExp _unclosedCitationPattern = RegExp(
  r'\[E(\d+)(?=\s*(?:[.,;:!?)]|$))',
);
final RegExp _markerPattern = RegExp(r'\[E(\d+)\]');

List<String> _knownMarkers(Iterable<String>? known) =>
    (known ?? const <String>[]).map((marker) => marker.toUpperCase()).toList();

/// Normalises citation markers to `[E1] [E2]` without inventing evidence.
String normalizeCitationMarkers(
  String markdown, {
  Iterable<String>? knownMarkers,
}) {
  final known = _knownMarkers(knownMarkers).toSet();
  if (known.isEmpty) {
    // Without citations there is nothing to resolve against: leave the text
    // untouched rather than guessing which numbers are evidence.
    return markdown;
  }
  // A fused token is only split when every part exists in the bundle: dropping
  // an unknown part would hide a fabricated citation instead of showing it.
  String? splitMarkers(String token, {String strip = ""}) {
    final ids = RegExp(r'\d+')
        .allMatches(token.replaceAll(strip, " "))
        .map((m) => 'E${m.group(0)}')
        .toList();
    if (ids.isEmpty || !ids.every(known.contains)) return null;
    return ids.map((marker) => '[$marker]').join(' ');
  }

  var text = markdown.replaceAllMapped(
    _mergedCitationPattern,
    (match) => splitMarkers(match.group(0)!, strip: 'E') ?? match.group(0)!,
  );
  text = text.replaceAllMapped(_unbracketedCitationPattern, (match) {
    final raw = match.group(0)!;
    final replacement = splitMarkers(raw);
    if (replacement == null) return raw;
    // "E1E2 here" must not become "[E1] [E2]here".
    final next = match.end < text.length ? text[match.end] : "";
    return next.isNotEmpty && RegExp(r'[A-Za-z]').hasMatch(next)
        ? '$replacement '
        : replacement;
  });
  text = text.replaceAllMapped(_unclosedCitationPattern, (match) {
    final marker = 'E${match.group(1)}';
    // Only repair a truncated marker that resolves to this answer's
    // evidence; an unknown one is left untouched.
    return known.contains(marker) ? '[$marker]' : match.group(0)!;
  });
  return text;
}

String linkifyCitations(String markdown, {Iterable<String>? knownMarkers}) {
  final normalized = normalizeCitationMarkers(
    markdown,
    knownMarkers: knownMarkers,
  );
  return normalized.replaceAllMapped(
    citationMarkerPattern,
    (match) => '[E${match.group(1)}](cg://cite/E${match.group(1)})',
  );
}

String? citationMarkerFromHref(String? href) {
  if (href == null || !href.startsWith('cg://cite/')) return null;
  final marker = href.split('/').last.trim();
  return marker.isEmpty ? null : marker;
}

/// Markers cited in [markdown] that have no matching evidence citation.
Set<String> unresolvedCitationMarkers(
  String markdown,
  Iterable<String> knownMarkers,
) {
  final known = _knownMarkers(knownMarkers).toSet();
  final normalized = normalizeCitationMarkers(markdown, knownMarkers: known);
  final cited = <String>{
    for (final match in _markerPattern.allMatches(normalized))
      'E${match.group(1)}',
  };
  // A fused marker that could not be split ("[E1E99]" when E99 is unknown) is
  // left untouched on purpose; its ids must still be reported as unresolved so
  // a fabricated citation is surfaced instead of silently accepted.
  for (final match in _mergedCitationPattern.allMatches(normalized)) {
    for (final id in RegExp(r'\d+').allMatches(match.group(0)!)) {
      cited.add('E${id.group(0)}');
    }
  }
  return cited.where((marker) => !known.contains(marker)).toSet();
}
