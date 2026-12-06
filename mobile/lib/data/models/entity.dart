import 'json_utils.dart';

class EntityRef {
  const EntityRef({required this.id, required this.type, this.name});

  final String id;
  final String type;
  final String? name;

  factory EntityRef.fromJson(Map<String, dynamic> json) {
    return EntityRef(
      id: asString(json['id']) ?? '',
      type: asString(json['type']) ?? 'Entity',
      name: asString(json['name']),
    );
  }
}

class EntityRelationship {
  const EntityRelationship({
    required this.type,
    required this.direction,
    required this.target,
    this.source,
    this.confidence,
    this.evidence,
  });

  final String type;
  final String direction; // "out" or "in"
  final EntityRef target;
  final String? source;
  final String? confidence;
  final String? evidence;

  bool get outgoing => direction == 'out';

  factory EntityRelationship.fromJson(Map<String, dynamic> json) {
    return EntityRelationship(
      type: asString(json['type']) ?? 'RELATED_TO',
      direction: asString(json['direction']) ?? 'out',
      target: EntityRef.fromJson(asMap(json['target'])),
      source: asString(json['source']),
      confidence: asString(json['confidence']),
      evidence: asString(json['evidence']),
    );
  }
}

class EntitySource {
  const EntitySource({required this.name, required this.url});

  final String name;
  final String url;

  factory EntitySource.fromJson(Map<String, dynamic> json) {
    return EntitySource(
      name: asString(json['name']) ?? 'Source',
      url: asString(json['url']) ?? '',
    );
  }
}

class EntityDetails {
  const EntityDetails({
    required this.id,
    required this.type,
    this.name,
    this.description,
    required this.properties,
    required this.relationships,
    required this.sources,
    this.truncated = false,
  });

  final String id;
  final String type;
  final String? name;
  final String? description;
  final Map<String, dynamic> properties;
  final List<EntityRelationship> relationships;
  final List<EntitySource> sources;
  final bool truncated;

  String get displayName => name?.isNotEmpty == true ? name! : id;

  factory EntityDetails.fromJson(Map<String, dynamic> json) {
    return EntityDetails(
      id: asString(json['id']) ?? '',
      type: asString(json['type']) ?? 'Entity',
      name: asString(json['name']),
      description: asString(json['description']),
      properties: asMap(json['properties']),
      relationships: asMapList(json['relationships']).map(EntityRelationship.fromJson).toList(),
      sources: asMapList(json['sources']).map(EntitySource.fromJson).toList(),
      truncated: json['truncated'] == true,
    );
  }
}
