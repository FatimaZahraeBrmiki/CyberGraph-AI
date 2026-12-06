import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/providers.dart';
import '../../data/models/entity.dart';
import '../../data/models/search.dart';

class ExplorerNode {
  const ExplorerNode({required this.id, required this.type, this.name});

  final String id;
  final String type;
  final String? name;

  factory ExplorerNode.fromRef(EntityRef ref) =>
      ExplorerNode(id: ref.id, type: ref.type, name: ref.name);

  @override
  bool operator ==(Object other) => other is ExplorerNode && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

class ExplorerEdge {
  const ExplorerEdge({
    required this.from,
    required this.to,
    required this.type,
    this.source,
    this.confidence,
  });

  final String from;
  final String to;
  final String type;
  final String? source;
  final String? confidence;

  String get key => '$from|$type|$to';

  factory ExplorerEdge.fromRelationship(String centerId, EntityRelationship relationship) {
    return ExplorerEdge(
      from: relationship.outgoing ? centerId : relationship.target.id,
      to: relationship.outgoing ? relationship.target.id : centerId,
      type: relationship.type,
      source: relationship.source,
      confidence: relationship.confidence,
    );
  }
}

class ExplorerState {
  const ExplorerState({
    this.nodes = const {},
    this.edges = const [],
    this.centerId,
    this.expandedIds = const {},
    this.loading = false,
    this.searching = false,
    this.error,
    this.searchError,
    this.searchResults = const [],
    this.truncated = false,
  });

  final Map<String, ExplorerNode> nodes;
  final List<ExplorerEdge> edges;
  final String? centerId;
  final Set<String> expandedIds;
  final bool loading;
  final bool searching;
  final String? error;
  final String? searchError;
  final List<SearchResult> searchResults;
  final bool truncated;

  bool get isEmpty => nodes.isEmpty;

  ExplorerState copyWith({
    Map<String, ExplorerNode>? nodes,
    List<ExplorerEdge>? edges,
    String? centerId,
    Set<String>? expandedIds,
    bool? loading,
    bool? searching,
    String? error,
    String? searchError,
    List<SearchResult>? searchResults,
    bool? truncated,
    bool clearError = false,
    bool clearSearch = false,
  }) {
    return ExplorerState(
      nodes: nodes ?? this.nodes,
      edges: edges ?? this.edges,
      centerId: centerId ?? this.centerId,
      expandedIds: expandedIds ?? this.expandedIds,
      loading: loading ?? this.loading,
      searching: searching ?? this.searching,
      error: clearError ? null : (error ?? this.error),
      searchError: clearSearch ? null : (searchError ?? this.searchError),
      searchResults: clearSearch ? const [] : (searchResults ?? this.searchResults),
      truncated: truncated ?? this.truncated,
    );
  }
}

class ExplorerNotifier extends Notifier<ExplorerState> {
  static const maxNodes = 60;

  @override
  ExplorerState build() => const ExplorerState();

  void reset() => state = const ExplorerState();

  void dismissError() => state = state.copyWith(clearError: true);

  void clearSearch() {
    state = state.copyWith(searchResults: const [], clearSearch: true);
  }

  Future<void> search(String query) async {
    final trimmed = query.trim();
    if (trimmed.length < 2) return;
    state = state.copyWith(searching: true, clearSearch: true);
    try {
      final results = await ref.read(graphRepositoryProvider).search(trimmed);
      state = state.copyWith(searching: false, searchResults: results);
    } on AppException catch (error) {
      state = state.copyWith(searching: false, searchError: '${error.title}: ${error.message}');
    }
  }

  Future<void> loadCenter(String id) async {
    final clean = id.trim();
    if (clean.isEmpty) return;
    state = ExplorerState(loading: true, centerId: clean);
    try {
      final entity = await ref.read(graphRepositoryProvider).entity(clean);
      if (entity == null) {
        state = state.copyWith(loading: false, error: 'Entity $clean was not found in the loaded graph.');
        return;
      }
      final nodes = <String, ExplorerNode>{
        entity.id: ExplorerNode(id: entity.id, type: entity.type, name: entity.name),
      };
      final edges = <String, ExplorerEdge>{};
      final expanded = <String>{entity.id};
      _mergeRelationships(entity, nodes, edges);
      state = ExplorerState(
        nodes: nodes,
        edges: edges.values.toList(),
        centerId: entity.id,
        expandedIds: expanded,
        searchResults: state.searchResults,
        truncated: nodes.length >= maxNodes,
      );
    } on AppException catch (error) {
      state = state.copyWith(loading: false, error: '${error.title}: ${error.message}');
    } catch (error) {
      state = state.copyWith(loading: false, error: 'Unexpected error: $error');
    }
  }

  Future<void> expand(String id) async {
    if (state.expandedIds.contains(id)) return;
    if (state.nodes.length >= maxNodes) {
      state = state.copyWith(truncated: true);
      return;
    }
    state = state.copyWith(loading: true, clearError: true);
    try {
      final entity = await ref.read(graphRepositoryProvider).entity(id);
      if (entity == null) {
        state = state.copyWith(loading: false, error: 'Entity $id was not found.');
        return;
      }
      final nodes = Map<String, ExplorerNode>.from(state.nodes);
      final edges = {for (final edge in state.edges) edge.key: edge};
      nodes.putIfAbsent(
        entity.id,
        () => ExplorerNode(id: entity.id, type: entity.type, name: entity.name),
      );
      _mergeRelationships(entity, nodes, edges);
      final truncated = state.truncated || nodes.length >= maxNodes;
      state = state.copyWith(
        nodes: nodes,
        edges: edges.values.toList(),
        expandedIds: {...state.expandedIds, id},
        loading: false,
        truncated: truncated,
      );
    } on AppException catch (error) {
      state = state.copyWith(loading: false, error: '${error.title}: ${error.message}');
    }
  }

  void _mergeRelationships(
    EntityDetails entity,
    Map<String, ExplorerNode> nodes,
    Map<String, ExplorerEdge> edges,
  ) {
    for (final relationship in entity.relationships) {
      if (nodes.length >= maxNodes) break;
      final target = relationship.target;
      nodes.putIfAbsent(
        target.id,
        () => ExplorerNode(id: target.id, type: target.type, name: target.name),
      );
      final edge = ExplorerEdge.fromRelationship(entity.id, relationship);
      edges.putIfAbsent(edge.key, () => edge);
    }
  }
}

final explorerProvider =
    NotifierProvider<ExplorerNotifier, ExplorerState>(ExplorerNotifier.new);
