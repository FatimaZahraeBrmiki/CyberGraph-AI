String formatTimestamp(String? iso) {
  if (iso == null || iso.isEmpty) return 'never';
  final parsed = DateTime.tryParse(iso);
  if (parsed == null) return iso;
  final local = parsed.toLocal();
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '${local.year}-$month-$day $hour:$minute';
}

String formatDate(String? iso) {
  if (iso == null || iso.isEmpty) return '—';
  final parsed = DateTime.tryParse(iso);
  if (parsed == null) return iso;
  final local = parsed.toLocal();
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  return '${local.year}-$month-$day';
}

String formatClock(DateTime time) {
  final local = time.toLocal();
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '$hour:$minute';
}

String formatDateTime(DateTime time) => formatTimestamp(time.toIso8601String());

String formatRelative(DateTime time) {
  final delta = DateTime.now().difference(time);
  if (delta.isNegative) return 'just now';
  if (delta.inMinutes < 1) return 'just now';
  if (delta.inHours < 1) return '${delta.inMinutes} min ago';
  if (delta.inDays < 1) return '${delta.inHours} h ago';
  if (delta.inDays < 7) return '${delta.inDays} d ago';
  return formatTimestamp(time.toIso8601String());
}

String compactNumber(num? value) {
  if (value == null) return '0';
  final number = value.toDouble();
  if (number.abs() >= 1000000) {
    return '${(number / 1000000).toStringAsFixed(number.abs() >= 10000000 ? 0 : 1)}M';
  }
  if (number.abs() >= 10000) {
    return '${(number / 1000).toStringAsFixed(number.abs() >= 100000 ? 0 : 1)}k';
  }
  if (number == number.roundToDouble()) return number.toInt().toString();
  return number.toStringAsFixed(1);
}

String formatPercent(num? value, {int digits = 1}) {
  if (value == null) return '—';
  return '${(value.toDouble() * 100).toStringAsFixed(digits)}%';
}

String shortHash(String? hash) {
  final value = hash?.trim() ?? '';
  if (value.length <= 12) return value.isEmpty ? '—' : value;
  return '${value.substring(0, 12)}…';
}
