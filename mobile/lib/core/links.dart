import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens an official source URL after validating the scheme. External links are
/// only ever http(s); anything else is ignored rather than executed.
Future<void> openExternalUrl(BuildContext context, String? rawUrl) async {
  final url = rawUrl?.trim() ?? '';
  if (url.isEmpty) {
    _notify(context, 'No official source link is available for this item.');
    return;
  }
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.isScheme('http') && !uri.isScheme('https')) {
    _notify(context, 'This source link is not a valid web address.');
    return;
  }
  try {
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!context.mounted) return;
    if (!launched) _notify(context, 'Could not open the source link.');
  } catch (_) {
    if (context.mounted) _notify(context, 'Could not open the source link.');
  }
}

/// True only for absolute http(s) URLs. Used to decide whether an evidence
/// citation can be opened as a source link.
bool isExternalWebUrl(String? rawUrl) {
  final url = rawUrl?.trim() ?? '';
  if (url.isEmpty) return false;
  final uri = Uri.tryParse(url);
  return uri != null && (uri.isScheme('http') || uri.isScheme('https'));
}

void _notify(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));
}
