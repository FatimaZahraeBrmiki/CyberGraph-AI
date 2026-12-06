// Live FastAPI contract test for the same Dio repositories used by the app.
//
// Run it against a running backend:
//   flutter test test/live_api_test.dart \
//     --dart-define=LIVE_API_KEY=<APP_API_KEY> \
//     --dart-define=LIVE_BASE_URL=http://127.0.0.1:8000
//
// It is skipped automatically when LIVE_API_KEY is not provided, so the
// regular `flutter test` suite remains hermetic.
import 'package:cybergraph_app/core/api_client.dart';
import 'package:cybergraph_app/core/errors.dart';
import 'package:cybergraph_app/data/repositories/chat_repository.dart';
import 'package:cybergraph_app/data/repositories/graph_repository.dart';
import 'package:flutter_test/flutter_test.dart';

const _apiKey = String.fromEnvironment('LIVE_API_KEY');
const _baseUrl = String.fromEnvironment(
  'LIVE_BASE_URL',
  defaultValue: 'http://127.0.0.1:8000',
);

void main() {
  if (_apiKey.isEmpty) {
    test(
      'live API contract',
      () {},
      skip: 'Set --dart-define=LIVE_API_KEY to run the live FastAPI contract test.',
    );
    return;
  }

  late GraphRepository graph;
  late ChatRepository chat;

  setUp(() {
    final dio = buildDio(baseUrl: _baseUrl, apiKey: _apiKey);
    graph = GraphRepository(dio);
    chat = ChatRepository(dio);
  });

  test('health reports Neo4j, Ollama and all vector indexes', () async {
    final health = await graph.health();
    expect(health.healthy, isTrue);
    expect(health.neo4j, isTrue);
    expect(health.ollama, isTrue);
    expect(health.vectorIndexes.length, 6);
    expect(health.embeddingModel, contains('bge-small'));
  });

  test('statistics contains every required node type and provenance sources', () async {
    final stats = await graph.statistics();
    for (final label in [
      'CVE',
      'CWE',
      'CAPEC',
      'Technique',
      'Mitigation',
      'Group',
      'Package',
    ]) {
      expect(stats.nodes[label], greaterThan(0), reason: '$label must be loaded');
    }
    expect(stats.nodeTotal, greaterThan(4000));
    expect(stats.relationships['HAS_WEAKNESS'], greaterThan(0));
    expect(stats.sources, isNotEmpty);
    expect(stats.models['embedding'], contains('bge-small'));
  });

  test('search and entity return graph data with relationship evidence', () async {
    final results = await graph.search('log4j', limit: 5);
    expect(results, isNotEmpty);
    expect(results.any((result) => result.id.startsWith('CVE-')), isTrue);

    final entity = await graph.entity('CWE-79');
    expect(entity, isNotNull);
    expect(entity!.type, 'CWE');
    expect(entity.relationships, isNotEmpty);
    expect(entity.relationships.first.confidence, isNotNull);
  });

  test('path endpoint returns a real CVE -> CWE path', () async {
    final paths = await graph.path('CVE-2021-44228', 'CWE-502', maxDepth: 3);
    expect(paths, isNotEmpty);
    final ids = paths.first.nodes.map((node) => node.id).toList();
    expect(ids.first, 'CVE-2021-44228');
    expect(ids.last, 'CWE-502');
  });

  test('chat attribution trap is refused deterministically', () async {
    final response = await chat.ask(
      message: 'Does Group G0016 have anything to do with CVE-2021-44228?',
    );
    expect(response.answerMarkdown.toLowerCase(), contains('not establish'));
    expect(response.citations, isEmpty);
    expect(response.gaps, isNotEmpty);
  });

  test('missing API key is mapped to a typed authorization error', () async {
    final unauthorized = GraphRepository(buildDio(baseUrl: _baseUrl, apiKey: 'wrong-key'));
    await expectLater(
      unauthorized.statistics(),
      throwsA(isA<AuthorizationException>()),
    );
  });
}
