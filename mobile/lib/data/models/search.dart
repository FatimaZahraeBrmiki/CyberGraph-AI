import 'json_utils.dart';

class SearchResult {
  const SearchResult({
    required this.id,
    required this.type,
    this.name,
    this.snippet,
    this.score = 0,
  });

  final String id;
  final String type;
  final String? name;
  final String? snippet;
  final double score;

  factory SearchResult.fromJson(Map<String, dynamic> json) {
    return SearchResult(
      id: asString(json['id']) ?? '',
      type: asString(json['type']) ?? 'Entity',
      name: asString(json['name']),
      snippet: asString(json['snippet']),
      score: asDouble(json['score']) ?? 0,
    );
  }
}
