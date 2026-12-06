/// Shared citation-marker linkification used by the chat Markdown view.
final RegExp citationMarkerPattern = RegExp(r'\[E(\d+)\](?!\()');

String linkifyCitations(String markdown) {
  return markdown.replaceAllMapped(
    citationMarkerPattern,
    (match) => '[E${match.group(1)}](cg://cite/E${match.group(1)})',
  );
}

String? citationMarkerFromHref(String? href) {
  if (href == null || !href.startsWith('cg://cite/')) return null;
  final marker = href.split('/').last.trim();
  return marker.isEmpty ? null : marker;
}
