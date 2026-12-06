import 'package:cybergraph_app/data/models/chat.dart';
import 'package:cybergraph_app/features/chat/widgets/message_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ChatMessage _assistantMessage() {
  return ChatMessage(
    role: ChatRole.assistant,
    text: '## Answer\n'
        'CVE-2021-44228 is a critical vulnerability [E1].\n\n'
        '## Evidence chain\n'
        'It maps to CWE-502 [E2].\n\n'
        '## Limits\n'
        'No ATT&CK technique is present in this slice.',
    citations: const [
      Citation(
        marker: 'E1',
        entityId: 'CVE-2021-44228',
        entityType: 'CVE',
        source: 'NVD',
        url: 'https://nvd.nist.gov/vuln/detail/CVE-2021-44228',
      ),
      Citation(
        marker: 'E2',
        entityId: 'CWE-502',
        entityType: 'CWE',
        source: 'MITRE CWE',
        url: 'https://cwe.mitre.org/data/definitions/502.html',
      ),
    ],
    graphPaths: [
      GraphPathModel(
        nodes: const [
          GraphNodeRef(id: 'CVE-2021-44228', type: 'CVE'),
          GraphNodeRef(id: 'CWE-502', type: 'CWE'),
        ],
        edges: const [
          GraphEdgeRef(type: 'HAS_WEAKNESS', source: 'NVD', confidence: 'official'),
        ],
      ),
    ],
    gaps: const ['No CAPEC attack pattern is mapped in this slice.'],
    warnings: const ['1 sentence has no evidence marker'],
    timings: const ChatTimings(retrieval: 12, expansion: 20, generation: 800),
  );
}

void main() {
  testWidgets('assistant bubble renders markdown, citations and gap cards', (tester) async {
    var tappedMarker = '';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: MessageBubble(
              message: _assistantMessage(),
              onCitationTap: (citation) => tappedMarker = citation.marker,
            ),
          ),
        ),
      ),
    );

    expect(find.textContaining('critical vulnerability'), findsOneWidget);
    expect(find.text('Evidence'), findsOneWidget);
    expect(find.text('Validation warnings'), findsOneWidget);
    expect(find.text('Gaps in the loaded data'), findsOneWidget);
    expect(find.text('Graph path (1)'), findsOneWidget);

    await tester.tap(find.text('E1').first);
    await tester.pump();
    expect(tappedMarker, 'E1');
  });

  testWidgets('assistant bubble fits a narrow phone width', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: MessageBubble(
              message: _assistantMessage(),
              onCitationTap: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.textContaining('critical vulnerability'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('user bubble is right aligned and selectable', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: MessageBubble(message: ChatMessage.user('What is CWE-79?')),
          ),
        ),
      ),
    );
    expect(find.text('What is CWE-79?'), findsOneWidget);
    expect(find.byType(SelectableText), findsOneWidget);
  });
}
