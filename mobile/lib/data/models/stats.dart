import 'json_utils.dart';

class DataSourceInfo {
  const DataSourceInfo({required this.name, this.versionOrDate, this.sha256});

  final String name;
  final String? versionOrDate;
  final String? sha256;

  factory DataSourceInfo.fromJson(Map<String, dynamic> json) {
    return DataSourceInfo(
      name: asString(json['name']) ?? 'source',
      versionOrDate: asString(json['version_or_date']),
      sha256: asString(json['sha256']),
    );
  }
}

class GraphStatistics {
  const GraphStatistics({
    required this.nodes,
    required this.relationships,
    required this.sources,
    required this.models,
    this.lastIngestion,
  });

  final Map<String, int> nodes;
  final Map<String, int> relationships;
  final List<DataSourceInfo> sources;
  final Map<String, String> models;
  final String? lastIngestion;

  int get nodeTotal => nodes.values.fold(0, (sum, value) => sum + value);

  int get relationshipTotal => relationships.values.fold(0, (sum, value) => sum + value);

  factory GraphStatistics.fromJson(Map<String, dynamic> json) {
    return GraphStatistics(
      nodes: asIntMap(json['nodes']),
      relationships: asIntMap(json['relationships']),
      sources: asMapList(json['sources']).map(DataSourceInfo.fromJson).toList(),
      models: asStringMap(json['models']),
      lastIngestion: asString(json['last_ingestion']),
    );
  }
}

class HealthStatus {
  const HealthStatus({
    required this.status,
    required this.neo4j,
    required this.ollama,
    required this.vectorIndexes,
    required this.embeddingModel,
    required this.llmModel,
    required this.version,
  });

  final String status;
  final bool neo4j;
  final bool ollama;
  final List<String> vectorIndexes;
  final String embeddingModel;
  final String llmModel;
  final String version;

  bool get healthy => status == 'ok' && neo4j && ollama;

  factory HealthStatus.fromJson(Map<String, dynamic> json) {
    return HealthStatus(
      status: asString(json['status']) ?? 'degraded',
      neo4j: json['neo4j'] == true,
      ollama: json['ollama'] == true,
      vectorIndexes: asStringList(json['vector_indexes']),
      embeddingModel: asString(json['embedding_model']) ?? 'unknown',
      llmModel: asString(json['llm_model']) ?? 'unknown',
      version: asString(json['version']) ?? 'unknown',
    );
  }
}
