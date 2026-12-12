import 'json_utils.dart';

class Citation {
  const Citation({
    required this.marker,
    required this.entityId,
    required this.entityType,
    required this.source,
    this.url,
    this.relationship,
  });

  final String marker;
  final String entityId;
  final String entityType;
  final String source;
  final String? url;
  final String? relationship;

  factory Citation.fromJson(Map<String, dynamic> json) {
    return Citation(
      marker: asString(json['marker']) ?? '',
      entityId: asString(json['entity_id']) ?? '',
      entityType: asString(json['entity_type']) ?? 'Entity',
      source: asString(json['source']) ?? 'unknown',
      url: asString(json['url']),
      relationship: asString(json['relationship']),
    );
  }

  Map<String, dynamic> toJson() => {
        'marker': marker,
        'entity_id': entityId,
        'entity_type': entityType,
        'source': source,
        if (url != null) 'url': url,
        if (relationship != null) 'relationship': relationship,
      };
}

class GraphNodeRef {
  const GraphNodeRef({required this.id, required this.type});

  final String id;
  final String type;

  factory GraphNodeRef.fromJson(Map<String, dynamic> json) {
    return GraphNodeRef(
      id: asString(json['id']) ?? '',
      type: asString(json['type']) ?? 'Entity',
    );
  }

  Map<String, dynamic> toJson() => {'id': id, 'type': type};
}

class GraphEdgeRef {
  const GraphEdgeRef({required this.type, this.source, this.confidence});

  final String type;
  final String? source;
  final String? confidence;

  String get provenance {
    final parts = <String>[
      if (source != null && source!.isNotEmpty) source!,
      if (confidence != null && confidence!.isNotEmpty) confidence!,
    ];
    return parts.isEmpty ? 'unknown provenance' : parts.join(' · ');
  }

  bool get inferred {
    final value = (confidence ?? '').toLowerCase();
    return value.contains('derived') || value.contains('inferred');
  }

  factory GraphEdgeRef.fromJson(Map<String, dynamic> json) {
    return GraphEdgeRef(
      type: asString(json['type']) ?? 'RELATED_TO',
      source: asString(json['source']),
      confidence: asString(json['confidence']),
    );
  }

  Map<String, dynamic> toJson() => {
        'type': type,
        if (source != null) 'source': source,
        if (confidence != null) 'confidence': confidence,
      };
}

class GraphPathModel {
  const GraphPathModel({required this.nodes, required this.edges});

  final List<GraphNodeRef> nodes;
  final List<GraphEdgeRef> edges;

  factory GraphPathModel.fromJson(Map<String, dynamic> json) {
    return GraphPathModel(
      nodes: asMapList(json['nodes']).map(GraphNodeRef.fromJson).toList(),
      edges: asMapList(json['edges']).map(GraphEdgeRef.fromJson).toList(),
    );
  }

  Map<String, dynamic> toJson() => {
        'nodes': nodes.map((node) => node.toJson()).toList(),
        'edges': edges.map((edge) => edge.toJson()).toList(),
      };

  bool get hasInferredEdges => edges.any((edge) => edge.inferred);

  /// Example: CVE-2021-44228 ─HAS_WEAKNESS→ CWE-502 ─EXPLOITED_BY→ CAPEC-…
  String get chain {
    if (nodes.isEmpty) return '';
    final buffer = StringBuffer(nodes.first.id);
    for (var index = 0; index < edges.length && index + 1 < nodes.length; index++) {
      buffer.write(' ─${edges[index].type}→ ${nodes[index + 1].id}');
    }
    return buffer.toString();
  }
}

class ChatTimings {
  const ChatTimings({this.retrieval = 0, this.expansion = 0, this.generation = 0});

  final int retrieval;
  final int expansion;
  final int generation;

  int get total => retrieval + expansion + generation;

  factory ChatTimings.fromJson(Map<String, dynamic> json) {
    return ChatTimings(
      retrieval: asInt(json['retrieval']),
      expansion: asInt(json['expansion']),
      generation: asInt(json['generation']),
    );
  }

  Map<String, dynamic> toJson() => {
        'retrieval': retrieval,
        'expansion': expansion,
        'generation': generation,
      };
}

/// Keeps the first occurrence of every entry, preserving the original order.
List<String> _dedupe(List<String> values) {
  final seen = <String>{};
  final result = <String>[];
  for (final value in values) {
    final key = value.trim();
    if (key.isNotEmpty && seen.add(key)) result.add(value);
  }
  return result;
}

class ChatResponse {
  const ChatResponse({
    required this.conversationId,
    required this.answerMarkdown,
    required this.citations,
    required this.graphPaths,
    required this.gaps,
    required this.warnings,
    required this.timings,
    this.queryType,
  });

  final String conversationId;
  final String answerMarkdown;
  final List<Citation> citations;
  final List<GraphPathModel> graphPaths;
  final List<String> gaps;
  final List<String> warnings;
  final ChatTimings timings;
  final String? queryType;

  Citation? citationForMarker(String marker) {
    for (final citation in citations) {
      if (citation.marker == marker) return citation;
    }
    return null;
  }

  /// Reads the answer body from `answer_markdown`, the only field the backend
  /// contract defines. Legacy aliases are accepted so an older backend cannot
  /// produce an empty card, but the response records which key was used.
  static String _readAnswerMarkdown(Map<String, dynamic> json) {
    final primary = asString(json['answer_markdown']);
    if (primary != null) return primary;
    for (final alias in const ['answer', 'response', 'text']) {
      final value = asString(json[alias]);
      if (value != null) return value;
    }
    return '';
  }

  factory ChatResponse.fromJson(Map<String, dynamic> json) {
    return ChatResponse(
      conversationId: asString(json['conversation_id']) ?? '',
      answerMarkdown: _readAnswerMarkdown(json),
      citations: asMapList(json['citations']).map(Citation.fromJson).toList(),
      graphPaths: asMapList(json['graph_paths']).map(GraphPathModel.fromJson).toList(),
      // Retrieval warnings are merged into the gap list by the backend, so the
      // same sentence can arrive twice; the reader only needs it once.
      gaps: _dedupe(asStringList(json['gaps'])),
      warnings: _dedupe(asStringList(json['warnings'])),
      timings: ChatTimings.fromJson(asMap(json['timings_ms'])),
      queryType: asString(json['query_type']),
    );
  }
}

enum ChatRole { user, assistant }

/// A rendered chat turn. Stored locally alongside the full grounding envelope
/// so reopening a conversation shows the same citations and evidence paths.
class ChatMessage {
  const ChatMessage({
    required this.role,
    required this.text,
    this.citations = const [],
    this.graphPaths = const [],
    this.gaps = const [],
    this.warnings = const [],
    this.timings = const ChatTimings(),
    this.queryType,
    this.createdAt,
  });

  final ChatRole role;
  final String text;
  final List<Citation> citations;
  final List<GraphPathModel> graphPaths;
  final List<String> gaps;
  final List<String> warnings;
  final ChatTimings timings;
  final String? queryType;
  final DateTime? createdAt;

  bool get isUser => role == ChatRole.user;

  DateTime get timestamp => createdAt ?? DateTime.now();

  factory ChatMessage.user(String text) =>
      ChatMessage(role: ChatRole.user, text: text, createdAt: DateTime.now());

  factory ChatMessage.fromResponse(ChatResponse response) {
    return ChatMessage(
      role: ChatRole.assistant,
      text: response.answerMarkdown,
      citations: response.citations,
      graphPaths: response.graphPaths,
      gaps: response.gaps,
      warnings: response.warnings,
      timings: response.timings,
      queryType: response.queryType,
      createdAt: DateTime.now(),
    );
  }

  /// Plain text preview for history lists. Removes Markdown furniture and
  /// evidence markers without inventing any content.
  String get plainPreview {
    final withoutCode = text.replaceAll(RegExp(r'```.*?```', dotAll: true), ' ');
    final withoutHeadings = withoutCode.replaceAll(RegExp(r'^#{1,6}\s*', multiLine: true), '');
    final withoutMarkers = withoutHeadings.replaceAll(RegExp(r'\[E\d+\]'), '');
    final normalised = withoutMarkers
        .replaceAll(RegExp(r'[*_>`]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return normalised;
  }

  Map<String, dynamic> toJson() => {
        'role': role.name,
        'text': text,
        if (createdAt != null) 'created_at': createdAt!.toIso8601String(),
        'citations': citations.map((citation) => citation.toJson()).toList(),
        'graph_paths': graphPaths.map((path) => path.toJson()).toList(),
        'gaps': gaps,
        'warnings': warnings,
        'timings_ms': timings.toJson(),
        if (queryType != null) 'query_type': queryType,
      };

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    final roleName = asString(json['role']) ?? 'assistant';
    return ChatMessage(
      role: roleName == 'user' ? ChatRole.user : ChatRole.assistant,
      text: asString(json['text']) ?? '',
      createdAt: DateTime.tryParse(asString(json['created_at']) ?? ''),
      citations: asMapList(json['citations']).map(Citation.fromJson).toList(),
      graphPaths: asMapList(json['graph_paths']).map(GraphPathModel.fromJson).toList(),
      // Retrieval warnings are merged into the gap list by the backend, so the
      // same sentence can arrive twice; the reader only needs it once.
      gaps: _dedupe(asStringList(json['gaps'])),
      warnings: _dedupe(asStringList(json['warnings'])),
      timings: ChatTimings.fromJson(asMap(json['timings_ms'])),
      queryType: asString(json['query_type']),
    );
  }
}
