import 'package:cybergraph_app/core/providers.dart';
import 'package:cybergraph_app/core/theme.dart';
import 'package:cybergraph_app/data/models/chat.dart';
import 'package:cybergraph_app/data/models/entity.dart';
import 'package:cybergraph_app/data/models/search.dart';
import 'package:cybergraph_app/data/models/stats.dart';
import 'package:cybergraph_app/data/repositories/graph_repository.dart';
import 'package:cybergraph_app/router.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeGraphRepository implements GraphRepository {
  static const cveId = 'CVE-2021-44228';

  @override
  Future<GraphStatistics> statistics() async => const GraphStatistics(
        nodes: {'CVE': 1200, 'CWE': 940, 'Technique': 620},
        relationships: {'HAS_WEAKNESS': 1010, 'EXPLOITED_BY': 410},
        sources: [
          DataSourceInfo(
            name: 'nvd',
            versionOrDate: '2026-12-03T11:14:57Z',
            sha256: '4b6f3cf2e56021be24f4f05d490d1b411d2ab47cb263a2cd8a90756d7c1b71cd',
          ),
        ],
        models: {'llm': 'qwen3.5:4b', 'embedding': 'BAAI/bge-small-en-v1.5'},
        lastIngestion: '2026-12-03T11:15:01Z',
      );

  @override
  Future<HealthStatus> health() async => const HealthStatus(
        status: 'degraded',
        neo4j: false,
        ollama: false,
        vectorIndexes: [],
        embeddingModel: 'BAAI/bge-small-en-v1.5',
        llmModel: 'qwen3.5:4b',
        version: '1.0.0',
      );

  @override
  Future<List<SearchResult>> search(
    String query, {
    String? type,
    int limit = 15,
    CancelToken? cancelToken,
  }) async {
    return const [
      SearchResult(id: cveId, type: 'CVE', name: 'Apache Log4j2 RCE', score: 3.2),
    ];
  }

  @override
  Future<EntityDetails?> entity(String id) async {
    if (id != cveId) return null;
    return const EntityDetails(
      id: cveId,
      type: 'CVE',
      name: 'Apache Log4j2 Remote Code Execution',
      description:
          'A critical remote code execution vulnerability in Apache Log4j2.',
      properties: {
        'cvss_score': 10.0,
        'cvss_severity': 'CRITICAL',
        'cvss_vector': 'CVSS:3.1/AV:N/AC:L/PR:N/UI:N/S:C/C:H/I:H/A:H',
        'kev_status': true,
        'kev_date_added': '2021-12-10',
        'epss_score': 0.97,
        'epss_percentile': 0.999,
        'published_date': '2021-12-10',
        'modified_date': '2024-01-01',
        'source_url': 'https://nvd.nist.gov/vuln/detail/CVE-2021-44228',
      },
      relationships: [
        EntityRelationship(
          type: 'HAS_WEAKNESS',
          direction: 'out',
          target: EntityRef(id: 'CWE-502', type: 'CWE', name: 'Deserialization of Untrusted Data'),
          source: 'NVD',
          confidence: 'official',
          evidence: 'CWE mapping supplied by NVD.',
        ),
      ],
      sources: [
        EntitySource(
          name: 'NVD',
          url: 'https://nvd.nist.gov/vuln/detail/CVE-2021-44228',
        ),
      ],
    );
  }

  @override
  Future<List<GraphPathModel>> path(
    String from,
    String to, {
    int maxDepth = 4,
    CancelToken? cancelToken,
  }) async =>
      const [];
}

GraphStatistics _stats() => const GraphStatistics(
      nodes: {'CVE': 1200, 'CWE': 940, 'Technique': 620},
      relationships: {'HAS_WEAKNESS': 1010, 'EXPLOITED_BY': 410},
      sources: [
        DataSourceInfo(
          name: 'nvd',
          versionOrDate: '2026-12-03T11:14:57Z',
          sha256: '4b6f3cf2e56021be24f4f05d490d1b411d2ab47cb263a2cd8a90756d7c1b71cd',
        ),
      ],
      models: {'llm': 'qwen3.5:4b', 'embedding': 'BAAI/bge-small-en-v1.5'},
      lastIngestion: '2026-12-03T11:15:01Z',
    );

HealthStatus _health() => const HealthStatus(
      status: 'degraded',
      neo4j: false,
      ollama: false,
      vectorIndexes: [],
      embeddingModel: 'BAAI/bge-small-en-v1.5',
      llmModel: 'qwen3.5:4b',
      version: '1.0.0',
    );

Future<void> _pumpApp(
  WidgetTester tester, {
  required Size size,
  String initialLocation = '/',
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final fake = FakeGraphRepository();

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        graphRepositoryProvider.overrideWithValue(fake),
        healthProvider.overrideWithValue(AsyncData(_health())),
        statisticsProvider.overrideWithValue(AsyncData(_stats())),
      ],
      child: MaterialApp.router(
        debugShowCheckedModeBanner: false,
        theme: CyberGraphTheme.light(),
        darkTheme: CyberGraphTheme.dark(),
        routerConfig: createAppRouter(initialLocation: initialLocation),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('desktop home renders live data without exceptions', (tester) async {
    await _pumpApp(tester, size: const Size(1440, 1000));

    expect(find.text('Grounded cybersecurity answers'), findsOneWidget);
    expect(find.text('Backend degraded'), findsWidgets);
    expect(find.text('CVE'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact pushed route keeps navigation drawer reachable', (tester) async {
    await _pumpApp(
      tester,
      size: const Size(390, 844),
      initialLocation: '/chat',
    );

    expect(find.byTooltip('Open navigation'), findsOneWidget);
    await tester.tap(find.byTooltip('Open navigation'));
    await tester.pumpAndSettle();

    final explorerEntry = find.text('Knowledge graph');
    expect(explorerEntry, findsOneWidget);
    await tester.tap(explorerEntry);
    await tester.pumpAndSettle();

    expect(
      find.text('Explore entity neighbourhoods, one hop at a time'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('primary screens build at phone and desktop widths', (tester) async {
    const routes = <String, String>{
      '/': 'Grounded cybersecurity answers',
      '/chat': 'Ask the knowledge graph',
      '/conversations': 'No conversations yet',
      '/explorer': 'Start from an entity',
      '/statistics': 'Neo4j graph overview',
      '/settings': 'Backend connection',
      '/about': 'How CyberGraph AI grounds its answers',
    };

    for (final size in const [Size(390, 844), Size(1440, 1000)]) {
      for (final entry in routes.entries) {
        await _pumpApp(tester, size: size, initialLocation: entry.key);
        expect(
          find.text(entry.value),
          findsWidgets,
          reason: '${entry.key} at ${size.width}px',
        );
        expect(
          tester.takeException(),
          isNull,
          reason: '${entry.key} at ${size.width}px',
        );
      }
    }
  });

  testWidgets('about documents the known data limitations', (tester) async {
    await _pumpApp(
      tester,
      size: const Size(390, 844),
      initialLocation: '/about',
    );

    expect(find.text('Known limitations'), findsOneWidget);
    expect(find.textContaining('NVD coverage is partial'), findsOneWidget);
    expect(find.textContaining('ATT&CK coverage is Enterprise only'), findsOneWidget);
    expect(find.textContaining('no Group-to-CVE relationship'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('entity details use the typed repository payload', (tester) async {
    await _pumpApp(
      tester,
      size: const Size(1100, 1200),
      initialLocation: '/entity?id=CVE-2021-44228',
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Vulnerability posture'), findsOneWidget);
    expect(find.text('Known exploited'), findsOneWidget);
    expect(find.text('CWE-502'), findsWidgets);
    expect(find.text('HAS WEAKNESS'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('explorer loads a centre entity and its neighbours', (tester) async {
    await _pumpApp(
      tester,
      size: const Size(1200, 900),
      initialLocation: '/explorer?id=CVE-2021-44228',
    );
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('CVE-2021-44228'), findsWidgets);
    expect(find.text('CWE-502'), findsWidgets);
    expect(find.textContaining('2 nodes'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
