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
    this.storageError,
  });

  final List<ChatMessage> messages;
  final bool sending;
  final bool slow;
  final String? conversationId;
  final String? error;
  final String? failedQuestion;
  final bool savedLocally;

  /// Set when the answer was generated but could not be stored on this
  /// device. It is reported, never used to hide the answer itself.
  final String? storageError;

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
    String? storageError,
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
      storageError: storageError ?? this.storageError,
    );
  }
}

class ChatNotifier extends Notifier<ChatState> {
  /// Upper bound for one generation, enforced by the UI as well as by the
  /// transport so a stalled connection can never leave the chat spinning.
  static const answerTimeout = Duration(minutes: 10);

  Timer? _slowTimer;
  Timer? _watchdog;
  CancelToken? _cancelToken;

  @override
  ChatState build() {
    ref.onDispose(() {
      _slowTimer?.cancel();
      _watchdog?.cancel();
      _cancelToken?.cancel();
    });
    return const ChatState();
  }

  void reset() {
    _slowTimer?.cancel();
    _watchdog?.cancel();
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
    _watchdog?.cancel();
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

    // Hard ceiling on a single generation. The transport timeout is ten
    // minutes; this watchdog guarantees the spinner can never run forever,
    // even if a proxy keeps the socket open without sending a body.
    _watchdog?.cancel();
    _watchdog = Timer(answerTimeout, () {
      if (!state.sending) return;
      _cancelToken?.cancel('Answer timeout');
      _slowTimer?.cancel();
      state = state.copyWith(
        sending: false,
        slow: false,
        error: 'Request timed out: no answer after '
            '${answerTimeout.inMinutes} minutes. The question is kept so you can retry.',
        failedQuestion: trimmed,
      );
    });

    try {
      final response = await ref.read(chatRepositoryProvider).ask(
            message: trimmed,
            conversationId: state.conversationId,
            cancelToken: _cancelToken,
          );
      _slowTimer?.cancel();
      _watchdog?.cancel();
      if (response.answerMarkdown.trim().isEmpty) {
        state = state.copyWith(
          sending: false,
          slow: false,
          error: 'The backend returned an empty answer: answer_markdown was blank. '
              'The question is kept so you can retry.',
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
      } catch (error) {
        // A local storage failure must not hide a successfully generated,
        // grounded answer. The conversation remains in memory, and the
        // failure is reported on the state instead of being discarded.
        if (state.conversationId == conversationId) {
          state = state.copyWith(
            storageError: 'The answer could not be saved on this device: '
                '${_describe(error)}',
          );
        }
      }
    } on RequestCancelledException {
      _slowTimer?.cancel();
      // A watchdog cancellation already wrote its own, more precise error.
      if (state.error == null) {
        state = state.copyWith(
          sending: false,
          slow: false,
          error: 'Generation was stopped before an answer was returned. '
              'The question is kept so you can retry it.',
          failedQuestion: trimmed,
        );
      }
    } on AppException catch (error) {
      _slowTimer?.cancel();
      if (state.error == null) {
        state = state.copyWith(
          sending: false,
          slow: false,
          error: '${error.title}: ${error.message}',
          failedQuestion: trimmed,
        );
      }
    } catch (error) {
      _slowTimer?.cancel();
      // Never swallowed: the raw failure is kept on the state so the UI can
      // show what actually went wrong instead of a generic sentence.
      state = state.copyWith(
        sending: false,
        slow: false,
        error: 'Unexpected error: ${_describe(error)}',
        failedQuestion: trimmed,
      );
    } finally {
      _watchdog?.cancel();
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

  /// One readable line for an unexpected failure. The stack trace stays out of
  /// the UI; the message itself is kept so the cause is visible.
  static String _describe(Object error) {
    final raw = error.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (raw.isEmpty) return 'unknown failure';
    return raw.length > 240 ? '${raw.substring(0, 240)}…' : raw;
  }
}

final chatProvider = NotifierProvider<ChatNotifier, ChatState>(ChatNotifier.new);
