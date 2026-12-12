import 'package:cybergraph_app/data/models/chat.dart';
import 'package:cybergraph_app/features/chat/widgets/message_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds an assistant message exactly the way the app does: from the JSON the
/// backend returns, so the tests exercise the real `answer_markdown` mapping.
ChatMessage _fromBackend({
  required String answerMarkdown,
  List<Map<String, dynamic>> citations = const [],
}) {
  return ChatMessage.fromResponse(
    ChatResponse.fromJson(<String, dynamic>{
      'conversation_id': 'conv-test',
      'answer_markdown': answerMarkdown,
      'citations': citations,
      'graph_paths': const [],
      'gaps': const [],
      'warnings': const [],
      'timings_ms': const {'retrieval': 10, 'expansion': 5, 'generation': 900},
      'query_type': 'definition',
    }),
  );
}

Map<String, dynamic> _citation(
  String marker,
  String id,
  String type,
  String url,
) {
  return {
    'marker': marker,
    'entity_id': id,
    'entity_type': type,
    'source': 'MITRE',
    'url': url,
  };
}

Future<void> _pump(
  WidgetTester tester,
  ChatMessage message, {
  Size? size,
}) async {
  if (size != null) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.light(),
      home: Scaffold(
        body: SingleChildScrollView(child: MessageBubble(message: message)),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  group('answer rendering', () {
    testWidgets('1. simple Markdown paragraph is rendered as text', (
      tester,
    ) async {
      await _pump(
        tester,
        _fromBackend(
          answerMarkdown: 'CWE-79 is Improper Neutralization of Input During Web Page Generation.',
        ),
      );
      expect(
        find.textContaining('Improper Neutralization of Input'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('2. headings and lists keep their structure', (tester) async {
      await _pump(
        tester,
        _fromBackend(
          answerMarkdown:
              '## Answer\n'
              'CWE-79 is a weakness.\n\n'
              '## Evidence chain\n'
              '- CWE-79 -[EXPLOITED_BY]-> CAPEC-209\n'
              '- CWE-79 -[EXPLOITED_BY]-> CAPEC-588\n\n'
              '## Limits\n'
              'No mitigation is mapped in the loaded graph.',
        ),
      );
      expect(find.text('Answer'), findsOneWidget);
      expect(find.text('Evidence chain'), findsOneWidget);
      expect(find.text('Limits'), findsOneWidget);
      expect(find.textContaining('CAPEC-209'), findsOneWidget);
      expect(find.textContaining('CAPEC-588'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      '3. multiple citations render as chips with their source links',
      (tester) async {
        await _pump(
          tester,
          _fromBackend(
            answerMarkdown:
                'CWE-79 is exploited by CAPEC-209 [E1] and CAPEC-588 [E2].',
            citations: [
              _citation(
                'E1',
                'CAPEC-209',
                'CAPEC',
                'https://capec.mitre.org/data/definitions/209.html',
              ),
              _citation(
                'E2',
                'CAPEC-588',
                'CAPEC',
                'https://capec.mitre.org/data/definitions/588.html',
              ),
            ],
          ),
        );
        expect(find.text('E1'), findsWidgets);
        expect(find.text('E2'), findsWidgets);
        expect(find.text('CAPEC-209'), findsOneWidget);
        expect(find.text('CAPEC-588'), findsOneWidget);
        expect(find.text('Official sources'), findsOneWidget);
        expect(
          find.text('https://capec.mitre.org/data/definitions/209.html'),
          findsOneWidget,
        );
        expect(
          find.text('https://capec.mitre.org/data/definitions/588.html'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '4. an empty answer_markdown shows an explicit notice, not a blank card',
      (tester) async {
        await _pump(tester, _fromBackend(answerMarkdown: ''));
        expect(
          find.text('The backend returned no answer text.'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('5. the actual backend answer_markdown and citation render', (
      tester,
    ) async {
      // Payload captured from POST /api/chat (the values are unchanged).
      final response = ChatResponse.fromJson(<String, dynamic>{
        'conversation_id': '81c917c7-a6c4-4a17-9f49-fbc0b65de807',
        'answer_markdown':
            '## Answer\n'
            'The EPSS score for CVE-2021-44228 is 0.99999, as reported by '
            'FIRST EPSS [E1].\n\n'
            '## Limits\n'
            'The loaded graph contains no further information regarding the '
            'EPSS score for this vulnerability beyond the value provided by '
            'FIRST EPSS [E1].',
        'citations': [
          {
            'marker': 'E1',
            'entity_id': 'CVE-2021-44228',
            'entity_type': 'CVE',
            'source': 'NVD',
            'url': 'https://nvd.nist.gov/vuln/detail/CVE-2021-44228',
            'relationship': 'seed (explicit ID+fulltext, score 1.0)',
          },
        ],
        'graph_paths': const [],
        'gaps': const [],
        'warnings': const [],
        'timings_ms': const {
          'retrieval': 407,
          'expansion': 534,
          'generation': 1301,
        },
        'query_type': 'definition',
      });

      expect(response.answerMarkdown, contains('0.99999'));
      await _pump(tester, ChatMessage.fromResponse(response));

      expect(find.text('Answer'), findsOneWidget);
      expect(find.textContaining('0.99999'), findsOneWidget);
      expect(find.text('Limits'), findsOneWidget);
      expect(find.text('E1'), findsWidgets);
      expect(find.text('NVD'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('6. long answers render every Markdown block without overflow', (
      tester,
    ) async {
      await _pump(
        tester,
        _fromBackend(
          answerMarkdown:
              '## Answer\n'
              'CVE-2021-44228 is a critical remote-code-execution vulnerability [E1]. '
              'It affects Log4j and is tracked as CWE-502 [E2].\n\n'
              '### Evidence\n'
              '- NVD record: CVE-2021-44228 [E1]\n'
              '- Weakness: CWE-502 [E2]\n'
              '- Attack pattern: CAPEC-586\n\n'
              '### Why it matters\n'
              '> Deserialization of untrusted data can lead to remote code execution.\n\n'
              '### Example mitigation\n'
              '```text\n'
              'Update log4j-core to a fixed release and remove JNDI lookups.\n'
              '```\n\n'
              '---\n\n'
              '## Limits\n'
              'The loaded graph does not contain the vendor bulletin for every package.',
          citations: [
            _citation(
              'E1',
              'CVE-2021-44228',
              'CVE',
              'https://nvd.nist.gov/vuln/detail/CVE-2021-44228',
            ),
            _citation(
              'E2',
              'CWE-502',
              'CWE',
              'https://cwe.mitre.org/data/definitions/502.html',
            ),
          ],
        ),
        size: const Size(1280, 900),
      );

      expect(find.text('Answer'), findsOneWidget);
      // "Evidence" is both a Markdown heading and the evidence-chip label.
      expect(find.text('Evidence'), findsWidgets);
      expect(find.text('Why it matters'), findsOneWidget);
      expect(find.text('Example mitigation'), findsOneWidget);
      expect(find.textContaining('remote-code-execution'), findsOneWidget);
      expect(find.textContaining('JNDI lookups'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('7. a missing answer_markdown key shows an explicit notice', (
      tester,
    ) async {
      final response = ChatResponse.fromJson(<String, dynamic>{
        'conversation_id': 'conv-without-answer',
        'citations': const [],
        'graph_paths': const [],
        'gaps': const [],
        'warnings': const [],
        'timings_ms': const {},
      });
      expect(response.answerMarkdown, isEmpty);
      await _pump(tester, ChatMessage.fromResponse(response));
      expect(find.text('The backend returned no answer text.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('8. special characters survive rendering', (tester) async {
      const tricky =
          'CWE-79 <script>alert(1)</script> & "quotes" — '
          'accents éàü, emoji 🛡️, pipes | and *stars* and _underscores_.';
      await _pump(tester, _fromBackend(answerMarkdown: tricky));
      expect(find.textContaining('<script>alert(1)</script>'), findsOneWidget);
      expect(find.textContaining('accents éàü'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'a citation without a URL says so instead of showing a dead link',
      (tester) async {
        await _pump(
          tester,
          _fromBackend(
            answerMarkdown: 'CWE-79 is a weakness [E1].',
            citations: [
              {
                'marker': 'E1',
                'entity_id': 'CWE-79',
                'entity_type': 'CWE',
                'source': 'MITRE CWE',
              },
            ],
          ),
        );
        expect(
          find.text('No source link provided by the backend'),
          findsOneWidget,
        );
      },
    );

    testWidgets('renders at a narrow phone width without overflow', (
      tester,
    ) async {
      await _pump(
        tester,
        _fromBackend(
          answerMarkdown: '## Answer\nCWE-79 is a weakness [E1].',
          citations: [
            _citation(
              'E1',
              'CWE-79',
              'CWE',
              'https://cwe.mitre.org/data/definitions/79.html',
            ),
          ],
        ),
        size: const Size(320, 800),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
