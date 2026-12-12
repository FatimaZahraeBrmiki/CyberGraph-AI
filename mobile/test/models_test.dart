import 'package:cybergraph_app/data/models/chat.dart';
import 'package:cybergraph_app/data/models/conversation.dart';
import 'package:cybergraph_app/data/models/entity.dart';
import 'package:cybergraph_app/data/models/stats.dart';
import 'package:cybergraph_app/features/chat/citation_links.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ChatResponse parsing', () {
    final json = <String, dynamic>{
      'conversation_id': 'conv-1',
      'answer_markdown':
          'CVE-2021-44228 is critical [E1]. It maps to CWE-502 [E2].',
      'citations': [
        {
          'marker': 'E1',
          'entity_id': 'CVE-2021-44228',
          'entity_type': 'CVE',
          'source': 'NVD',
          'url': 'https://nvd.nist.gov/vuln/detail/CVE-2021-44228',
          'relationship': 'seed (explicit ID, score 1.0)',
        },
        {
          'marker': 'E2',
          'entity_id': 'CWE-502',
          'entity_type': 'CWE',
          'source': 'MITRE CWE',
          'url': 'https://cwe.mitre.org/data/definitions/502.html',
        },
      ],
      'graph_paths': [
        {
          'nodes': [
            {'id': 'CVE-2021-44228', 'type': 'CVE'},
            {'id': 'CWE-502', 'type': 'CWE'},
            {'id': 'CAPEC-586', 'type': 'CAPEC'},
          ],
          'edges': [
            {'type': 'HAS_WEAKNESS', 'source': 'NVD', 'confidence': 'official'},
            {
              'type': 'EXPLOITED_BY',
              'source': 'MITRE CWE+CAPEC',
              'confidence': 'official',
            },
          ],
        },
      ],
      'gaps': ['No ATT&CK technique is mapped from CAPEC-586.'],
      'warnings': ['1 sentence has no evidence marker'],
      'timings_ms': {'retrieval': 12, 'expansion': 30, 'generation': 1500},
      'query_type': 'lookup',
    };

    test('parses the full grounding envelope', () {
      final response = ChatResponse.fromJson(json);
      expect(response.conversationId, 'conv-1');
      expect(response.citations.length, 2);
      expect(response.citationForMarker('E2')?.entityId, 'CWE-502');
      expect(response.graphPaths.single.nodes.length, 3);
      expect(response.graphPaths.single.edges.first.confidence, 'official');
      expect(response.gaps, isNotEmpty);
      expect(response.timings.total, 1542);
      expect(response.queryType, 'lookup');
    });

    test('shows every gap and warning once', () {
      final repeated = Map<String, dynamic>.of(json)
        ..['gaps'] = [
          'No ATT&CK technique is mapped from CAPEC-586.',
          'No ATT&CK technique is mapped from CAPEC-586.',
        ]
        ..['warnings'] = [
          '1 sentence has no evidence marker',
          '  1 sentence has no evidence marker  ',
        ];
      final response = ChatResponse.fromJson(repeated);
      expect(response.gaps, hasLength(1));
      expect(response.warnings, hasLength(1));
    });

    test('formats a labelled relationship chain', () {
      final path = GraphPathModel.fromJson(
        (json['graph_paths'] as List).first as Map<String, dynamic>,
      );
      expect(
        path.chain,
        'CVE-2021-44228 ─HAS_WEAKNESS→ CWE-502 ─EXPLOITED_BY→ CAPEC-586',
      );
    });

    test('tolerates missing optional fields', () {
      final response = ChatResponse.fromJson({'conversation_id': 'x'});
      expect(response.answerMarkdown, '');
      expect(response.citations, isEmpty);
      expect(response.timings.total, 0);
    });
  });

  group('Entity and statistics parsing', () {
    test('parses entity relationships and sources', () {
      final entity = EntityDetails.fromJson({
        'id': 'CWE-502',
        'type': 'CWE',
        'name': 'Deserialization of Untrusted Data',
        'description': 'The product deserializes untrusted data.',
        'properties': {
          'abstraction': 'Base',
          'source': 'MITRE CWE',
          'embedding': [0.1, 0.2],
        },
        'relationships': [
          {
            'type': 'EXPLOITED_BY',
            'direction': 'out',
            'target': {
              'id': 'CAPEC-586',
              'type': 'CAPEC',
              'name': 'Object Injection',
            },
            'source': 'MITRE CAPEC',
            'confidence': 'official',
          },
        ],
        'sources': [
          {
            'name': 'MITRE CWE',
            'url': 'https://cwe.mitre.org/data/definitions/502.html',
          },
        ],
        'truncated': false,
      });
      expect(entity.displayName, 'Deserialization of Untrusted Data');
      expect(entity.relationships.single.outgoing, isTrue);
      expect(entity.relationships.single.target.type, 'CAPEC');
      expect(entity.sources.single.url, contains('502.html'));
    });

    test('parses statistics and totals', () {
      final stats = GraphStatistics.fromJson({
        'nodes': {'CVE': 1842, 'CWE': 984},
        'relationships': {'HAS_WEAKNESS': 43, 'EXPLOITED_BY': 1212},
        'last_ingestion': '2026-12-03T12:15:55Z',
        'sources': [
          {
            'name': 'nvd',
            'version_or_date': '2026-12-03T12:14:57Z',
            'sha256': 'abc',
          },
        ],
        'models': {'llm': 'qwen3.5:4b', 'embedding': 'BAAI/bge-small-en-v1.5'},
      });
      expect(stats.nodeTotal, 2826);
      expect(stats.relationshipTotal, 1255);
      expect(stats.models['llm'], 'qwen3.5:4b');
      expect(stats.sources.single.name, 'nvd');
    });
  });

  group('Recent conversations', () {
    test('round-trips through local storage JSON', () {
      final items = [
        RecentConversation(
          id: 'conv-1',
          firstMessage: 'What is CVE-2021-44228?',
          updatedAt: DateTime.parse('2026-12-03T12:00:00Z'),
          preview: 'It is a critical Log4j vulnerability.',
        ),
      ];
      final decoded = RecentConversation.decodeList(
        RecentConversation.encodeList(items),
      );
      expect(decoded.single.id, 'conv-1');
      expect(decoded.single.firstMessage, contains('CVE-2021-44228'));
    });

    test('ignores corrupt local data', () {
      expect(RecentConversation.decodeList('{not json'), isEmpty);
      expect(RecentConversation.decodeList(null), isEmpty);
    });
  });

  group('Citation links', () {
    test('converts evidence markers into tappable internal links', () {
      final text = linkifyCitations(
        'Critical [E1] and mapped [E12]. Not a link [E1](x).',
      );
      expect(text, contains('[E1](cg://cite/E1)'));
      expect(text, contains('[E12](cg://cite/E12)'));
      expect(citationMarkerFromHref('cg://cite/E4'), 'E4');
      expect(citationMarkerFromHref('https://example.org'), isNull);
      expect(citationMarkerFromHref(null), isNull);
    });

    test('splits merged markers that exist in the bundle', () {
      const answer = 'Critical [E1E2] and mapped [E2].';
      final text = linkifyCitations(answer, knownMarkers: ['E1', 'E2']);
      expect(text, contains('[E1](cg://cite/E1) [E2](cg://cite/E2)'));
      expect(text, isNot(contains('[E1E2]')));
    });

    test('closes a truncated marker at the end of a sentence', () {
      final text = linkifyCitations('Critical [E1', knownMarkers: ['E1']);
      expect(text, 'Critical [E1](cg://cite/E1)');
    });

    test('closes a truncated marker before punctuation', () {
      final text = linkifyCitations(
        'Critical [E1, according to NVD.',
        knownMarkers: ['E1'],
      );
      expect(text, 'Critical [E1](cg://cite/E1), according to NVD.');
    });

    test('leaves a truncated unknown marker untouched', () {
      final text = linkifyCitations(
        'Critical [E9, according to NVD.',
        knownMarkers: ['E1'],
      );
      expect(text, 'Critical [E9, according to NVD.');
    });

    test('never invents a link for an unknown marker', () {
      const answer = 'Critical [E1E99].';
      final text = linkifyCitations(answer, knownMarkers: ['E1', 'E2']);
      expect(text, answer);
      expect(unresolvedCitationMarkers(answer, ['E1', 'E2']), {'E99'});
    });

    test('keeps multiple citations separate', () {
      final text = linkifyCitations(
        'Weakness [E2] [E3].',
        knownMarkers: ['E2', 'E3'],
      );
      expect(text, 'Weakness [E2](cg://cite/E2) [E3](cg://cite/E3).');
      expect(unresolvedCitationMarkers(text, ['E2', 'E3']), isEmpty);
    });
  });
}
