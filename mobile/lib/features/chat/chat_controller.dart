import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/providers.dart';
import '../../data/models/chat.dart';
import '../../data/models/conversation.dart';

export '../../data/models/chat.dart' show ChatMessage, ChatRole;

class ChatState {
  const ChatState({
    this.messages = const [],
    this.sending = false,
    this.slow = false,
    this.conversationId,
    this.error,
    this.failedQuestion,
    this.savedLocally = false,
  });

  final List<ChatMessage> messages;
  final bool sending;
  final bool slow;
  final String? conversationId;
  final String? error;
  final String? failedQuestion;
  final bool savedLocally;

  bool get isEmpty => messages.isEmpty;

  ChatMessage? get lastAssistant {
    for (var index = messages.length - 1; index >= 0; index--) {
      if (!messages[index].isUser) return messages[index];
    }
    return null;
  }

  ChatState copyWith({
    List<ChatMessage>? messages,
    bool? sending,
    bool? slow,
    String? conversationId,
    String? error,
    String? failedQuestion,
    bool? savedLocally,
    bool clearError = false,
    bool clearConversation = false,
  }) {
    return ChatState(
      messages: messages ?? this.messages,
      sending: sending ?? this.sending,
      slow: slow ?? this.slow,
      conversationId: clearConversation ? null : (conversationId ?? this.conversationId),
      error: clearError ? null : (error ?? this.error),
      failedQuestion: clearError ? null : (failedQuestion ?? this.failedQuestion),
      savedLocally: savedLocally ?? this.savedLocally,
    );
  }
}

class ChatNotifier extends Notifier<ChatState> {
  Timer? _slowTimer;
  CancelToken? _cancelToken;

  @override
  ChatState build() {
    ref.onDispose(() {
      _slowTimer?.cancel();
      _cancelToken?.cancel();
    });
    return const ChatState();
  }

  void reset() {
    _slowTimer?.cancel();
    _cancelToken?.cancel();
    _cancelToken = null;
    state = const ChatState();
  }

  void dismissError() {
    state = state.copyWith(clearError: true);
  }

  /// Cancels an in-flight generation. The Dio request is genuinely aborted; it
  /// is not merely hidden behind a spinner.
  void cancel() {
    _cancelToken?.cancel('Cancelled by the user');
  }

  void loadConversation(Conversation conversation) {
    _slowTimer?.cancel();
    _cancelToken?.cancel();
    _cancelToken = null;
    state = ChatState(
      messages: conversation.messages,
      conversationId: conversation.id,
      savedLocally: true,
    );
  }

  Future<void> ask(String question, {bool addUserMessage = true}) async {
    final trimmed = question.trim();
    if (trimmed.isEmpty || state.sending) return;

    final history = addUserMessage
        ? [...state.messages, ChatMessage.user(trimmed)]
        : state.messages;
    _cancelToken = CancelToken();

    state = ChatState(
      messages: history,
      sending: true,
      conversationId: state.conversationId,
      savedLocally: state.savedLocally,
    );

    _slowTimer?.cancel();
    _slowTimer = Timer(const Duration(seconds: 12), () {
      if (state.sending && !state.slow) state = state.copyWith(slow: true);
    });

    try {
      final response = await ref.read(chatRepositoryProvider).ask(
            message: trimmed,
            conversationId: state.conversationId,
            cancelToken: _cancelToken,
          );
      _slowTimer?.cancel();
      if (response.answerMarkdown.trim().isEmpty) {
        state = state.copyWith(
          sending: false,
          slow: false,
          error: 'The backend returned an empty answer.',
          failedQuestion: trimmed,
        );
        return;
      }
      final conversationId = response.conversationId.isNotEmpty
          ? response.conversationId
          : state.conversationId ?? _fallbackConversationId();
      final updatedMessages = [
        ...state.messages,
        ChatMessage.fromResponse(response),
      ];
      state = ChatState(
        messages: updatedMessages,
        sending: false,
        conversationId: conversationId,
        savedLocally: false,
      );

      try {
        await ref.read(conversationsProvider.notifier).saveConversation(
              id: conversationId,
              messages: updatedMessages,
            );
        if (state.conversationId == conversationId) {
          state = state.copyWith(savedLocally: true);
        }
      } catch (_) {
        // A local storage failure must not hide a successfully generated,
        // grounded answer. The conversation remains in memory.
      }
    } on RequestCancelledException {
      _slowTimer?.cancel();
      state = state.copyWith(
        sending: false,
        slow: false,
        error: 'Generation was stopped before an answer was returned. '
            'The question is kept so you can retry it.',
        failedQuestion: trimmed,
      );
    } on AppException catch (error) {
      _slowTimer?.cancel();
      state = state.copyWith(
        sending: false,
        slow: false,
        error: '${error.title}: ${error.message}',
        failedQuestion: trimmed,
      );
    } catch (_) {
      _slowTimer?.cancel();
      state = state.copyWith(
        sending: false,
        slow: false,
        error: 'An unexpected error occurred. Please retry.',
        failedQuestion: trimmed,
      );
    } finally {
      _cancelToken = null;
    }
  }

  Future<void> retry() async {
    final question = state.failedQuestion;
    if (question == null) return;
    state = state.copyWith(clearError: true);
    await ask(question, addUserMessage: false);
  }

  /// Re-runs the last user turn within the same backend conversation ID,
  /// replacing the previous assistant answer.
  Future<void> regenerateLast() async {
    if (state.sending) return;
    final userIndex = state.messages.lastIndexWhere((message) => message.isUser);
    if (userIndex < 0) return;
    final question = state.messages[userIndex].text;
    state = state.copyWith(
      messages: state.messages.sublist(0, userIndex + 1),
      clearError: true,
      savedLocally: false,
    );
    await ask(question, addUserMessage: false);
  }

  String _fallbackConversationId() {
    return 'local-${DateTime.now().microsecondsSinceEpoch}';
  }
}

final chatProvider = NotifierProvider<ChatNotifier, ChatState>(ChatNotifier.new);
