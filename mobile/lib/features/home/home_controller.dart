import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Keeps the Home search box text across rebuilds and navigation.
class HomeSearchQuery extends Notifier<String> {
  @override
  String build() => '';

  void update(String value) => state = value;

  void clear() => state = '';
}

final homeSearchQueryProvider =
    NotifierProvider<HomeSearchQuery, String>(HomeSearchQuery.new);
