import 'package:cybergraph_app/core/api_client.dart';
import 'package:cybergraph_app/core/errors.dart';
import 'package:cybergraph_app/core/providers.dart';
import 'package:cybergraph_app/data/models/chat.dart';
import 'package:cybergraph_app/data/repositories/chat_repository.dart';
import 'package:cybergraph_app/features/chat/chat_controller.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Repository double whose failure mode is chosen per test.
class ScriptedChatRepository implements ChatRepository {
  ScriptedChatRepository(this._behaviour);

  final Future<ChatResponse> Function() _behaviour;
  int calls = 0;

  @override
  Future<ChatResponse> ask({
    required String message,
    String? conversationId,
    int maxDepth = 4,
    bool includeDerived = false,
    CancelToken? cancelToken,
  }) {
    calls += 1;
    return _behaviour();
  }
}

ChatResponse _answer(String markdown) => ChatResponse(
      conversationId: 'conv-test',
      answerMarkdown: markdown,
      citations: const [],
      graphPaths: const [],
      gaps: const [],
      warnings: const [],
      timings: const ChatTimings(),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ProviderContainer> containerWith(
    Future<ChatResponse> Function() behaviour,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    return ProviderContainer.test(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        chatRepositoryProvider.overrideWithValue(ScriptedChatRepository(behaviour)),
      ],
    );
  }

  test('5. an HTTP error is reported with its status, not swallowed', () async {
    final container = await containerWith(() async {
      throw mapDioException(
        DioException(
          requestOptions: RequestOptions(path: '/api/chat'),
          response: Response<dynamic>(
            requestOptions: RequestOptions(path: '/api/chat'),
            statusCode: 503,
            data: {
              'error': {'code': 'neo4j_unavailable', 'message': 'The graph is offline.'},
            },
          ),
          type: DioExceptionType.badResponse,
        ),
      );
    });
    await container.read(chatProvider.notifier).ask('What is CWE-79?');
    final state = container.read(chatProvider);
    expect(state.error, contains('Service unavailable'));
    expect(state.error, contains('The graph is offline.'));
    expect(state.failedQuestion, 'What is CWE-79?');
    expect(state.messages.length, 1, reason: 'only the question is kept');
  });

  test('a network failure is reported as such', () async {
    final container = await containerWith(() async {
      throw mapDioException(
        DioException(
          requestOptions: RequestOptions(path: '/api/chat'),
          type: DioExceptionType.connectionError,
        ),
      );
    });
    await container.read(chatProvider.notifier).ask('question');
    expect(container.read(chatProvider).error, contains('Network error'));
  });

  test('a receive timeout is reported as a timeout', () async {
    final container = await containerWith(() async {
      throw mapDioException(
        DioException(
          requestOptions: RequestOptions(path: '/api/chat'),
          type: DioExceptionType.receiveTimeout,
        ),
      );
    });
    await container.read(chatProvider.notifier).ask('question');
    expect(container.read(chatProvider).error, contains('Request timed out'));
  });

  test('an unreadable JSON body is reported, never swallowed', () async {
    final container = await containerWith(() async {
      // The repository wraps decoding in guardApi, which maps FormatException.
      return guardApi<ChatResponse>(() async {
        throw const FormatException('Unexpected end of input');
      });
    });
    await container.read(chatProvider.notifier).ask('question');
    expect(
      container.read(chatProvider).error,
      contains('The backend response could not be read.'),
    );
  });

  test('an unexpected exception keeps its message instead of a generic one', () async {
    final container = await containerWith(() async {
      throw StateError('renderer exploded');
    });
    await container.read(chatProvider.notifier).ask('question');
    final error = container.read(chatProvider).error;
    expect(error, contains('renderer exploded'));
    expect(error, contains('Unexpected error'));
  });

  test('4. an empty answer_markdown is reported as an error, not rendered', () async {
    final container = await containerWith(() async => _answer('   '));
    await container.read(chatProvider.notifier).ask('question');
    final state = container.read(chatProvider);
    expect(state.error, contains('empty answer'));
    expect(state.messages.length, 1);
    expect(state.sending, isFalse);
  });

  test('a valid answer still lands in the transcript', () async {
    final container = await containerWith(() async => _answer('CWE-79 is a weakness.'));
    await container.read(chatProvider.notifier).ask('question');
    final state = container.read(chatProvider);
    expect(state.error, isNull);
    expect(state.messages.last.text, 'CWE-79 is a weakness.');
  });
}