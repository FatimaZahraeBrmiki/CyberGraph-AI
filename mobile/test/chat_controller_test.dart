import 'package:cybergraph_app/core/errors.dart';
import 'package:cybergraph_app/core/providers.dart';
import 'package:cybergraph_app/data/models/chat.dart';
import 'package:cybergraph_app/data/repositories/chat_repository.dart';
import 'package:cybergraph_app/features/chat/chat_controller.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeChatRepository implements ChatRepository {
  FakeChatRepository();

  int calls = 0;
  bool failNext = false;
  String? lastMessage;

  @override
  Future<ChatResponse> ask({
    required String message,
    String? conversationId,
    int maxDepth = 4,
    bool includeDerived = false,
    CancelToken? cancelToken,
  }) async {
    calls += 1;
    lastMessage = message;
    if (failNext) {
      failNext = false;
      throw const AuthorizationException('A valid X-API-Key header is required');
    }
    return ChatResponse(
      conversationId: conversationId ?? 'conv-test',
      answerMarkdown: 'CVE-2021-44228 is known exploited [E1].',
      citations: const [
        Citation(
          marker: 'E1',
          entityId: 'CVE-2021-44228',
          entityType: 'CVE',
          source: 'CISA KEV',
          url: 'https://www.cisa.gov/known-exploited-vulnerabilities-catalog',
        ),
      ],
      graphPaths: const [],
      gaps: const [],
      warnings: const [],
      timings: const ChatTimings(retrieval: 5, expansion: 10, generation: 900),
      queryType: 'lookup',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeChatRepository fake;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    fake = FakeChatRepository();
    container = ProviderContainer.test(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        chatRepositoryProvider.overrideWithValue(fake),
      ],
    );
  });

  test('successful ask appends user and assistant messages', () async {
    final notifier = container.read(chatProvider.notifier);
    await notifier.ask('Is CVE-2021-44228 known to be exploited?');

    final state = container.read(chatProvider);
    expect(state.messages.length, 2);
    expect(state.messages.first.isUser, isTrue);
    expect(state.messages.last.citations.single.marker, 'E1');
    expect(state.conversationId, 'conv-test');
    expect(state.sending, isFalse);
    expect(state.error, isNull);
    expect(fake.lastMessage, contains('CVE-2021-44228'));
  });

  test('error keeps the user message and retry does not duplicate it', () async {
    fake.failNext = true;
    final notifier = container.read(chatProvider.notifier);
    await notifier.ask('Is CVE-2021-44228 exploited?');

    var state = container.read(chatProvider);
    expect(state.messages.length, 1);
    expect(state.error, contains('API key required'));
    expect(state.failedQuestion, contains('CVE-2021-44228'));

    await notifier.retry();
    state = container.read(chatProvider);
    expect(state.messages.length, 2);
    expect(state.messages.first.isUser, isTrue);
    expect(state.error, isNull);
    expect(fake.calls, 2);
  });

  test('retry after a backend error resumes the same conversation id', () async {
    final notifier = container.read(chatProvider.notifier);
    await notifier.ask('first question');
    final conversationId = container.read(chatProvider).conversationId;

    fake.failNext = true;
    await notifier.ask('second question');
    await notifier.retry();

    final state = container.read(chatProvider);
    expect(state.messages.length, 4);
    expect(state.conversationId, conversationId);
  });

  test('reset clears messages and conversation id', () async {
    final notifier = container.read(chatProvider.notifier);
    await notifier.ask('question');
    notifier.reset();
    expect(container.read(chatProvider).messages, isEmpty);
    expect(container.read(chatProvider).conversationId, isNull);
  });
}
