import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config.dart';
import '../../core/links.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/brand.dart';
import '../../core/widgets/badges.dart';
import '../../core/widgets/feedback.dart';
import '../../data/models/chat.dart';
import '../../data/models/conversation.dart';
import '../layout/app_shell.dart';
import 'chat_controller.dart';
import 'widgets/message_bubble.dart';
import 'widgets/typing_indicator.dart';

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({
    super.key,
    this.initialQuestion,
    this.initialConversationId,
  });

  final String? initialQuestion;
  final String? initialConversationId;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();
  int _lastMessageCount = 0;
  bool _showScrollDown = false;

  @override
  void initState() {
    super.initState();
    _lastMessageCount = ref.read(chatProvider).messages.length;
    _scroll.addListener(_onScroll);
    _loadRouteIntent(firstBuild: true);
  }

  @override
  void didUpdateWidget(covariant ChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialConversationId != oldWidget.initialConversationId ||
        widget.initialQuestion != oldWidget.initialQuestion) {
      _loadRouteIntent(firstBuild: false);
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _input.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final remaining =
        _scroll.position.maxScrollExtent - _scroll.position.pixels;
    final show = remaining > 180;
    if (show != _showScrollDown) setState(() => _showScrollDown = show);
  }

  void _loadRouteIntent({required bool firstBuild}) {
    final question = widget.initialQuestion?.trim();
    final conversationId = widget.initialConversationId?.trim();
    if (conversationId != null && conversationId.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final match = _findConversation(conversationId);
        if (match == null) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            const SnackBar(
              content: Text(
                'That conversation is no longer stored on this device.',
              ),
            ),
          );
          return;
        }
        ref.read(chatProvider.notifier).loadConversation(match);
        _lastMessageCount = match.messages.length;
        _scrollToBottom(jump: true);
      });
      return;
    }
    if (question != null && question.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(chatProvider.notifier).reset();
        _lastMessageCount = 0;
        ref.read(chatProvider.notifier).ask(question);
      });
    } else if (firstBuild) {
      // Returning to /chat keeps the in-memory transcript, which is what the
      // sidebar "Chat" entry is expected to do.
    }
  }

  Conversation? _findConversation(String id) {
    for (final conversation in ref.read(conversationsProvider)) {
      if (conversation.id == id) return conversation;
    }
    return null;
  }

  void _scrollToBottom({bool jump = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final target = _scroll.position.maxScrollExtent;
      if (jump) {
        _scroll.jumpTo(target);
      } else {
        _scroll.animateTo(
          target,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    _focus.requestFocus();
    await ref.read(chatProvider.notifier).ask(text);
  }

  void _newChat() {
    ref.read(chatProvider.notifier).reset();
    _input.clear();
    _lastMessageCount = 0;
    if (GoRouterState.of(context).uri.toString() != '/chat') {
      context.go('/chat');
    }
    _focus.requestFocus();
  }

  void _showCitation(Citation citation) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: entityColor(citation.entityType)
                            .withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        entityIcon(citation.entityType),
                        color: entityColor(citation.entityType),
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            citation.entityId,
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 3),
                          EntityTypeBadge(
                            type: citation.entityType,
                            compact: true,
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Text(
                        citation.marker,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: theme.colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                _SheetRow(label: 'Source', value: citation.source),
                if (citation.relationship != null)
                  _SheetRow(
                    label: 'Relationship',
                    value: citation.relationship!,
                  ),
                if (citation.url != null) ...[
                  const SizedBox(height: 4),
                  SelectableText(
                    citation.url!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        context.push(
                          '/entity?id=${Uri.encodeComponent(citation.entityId)}',
                        );
                      },
                      icon: const Icon(Icons.description_outlined, size: 18),
                      label: const Text('Entity details'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        context.push(
                          '/explorer?id=${Uri.encodeComponent(citation.entityId)}',
                        );
                      },
                      icon: const Icon(Icons.hub_outlined, size: 18),
                      label: const Text('Explore'),
                    ),
                    if (citation.url != null)
                      OutlinedButton.icon(
                        onPressed: () =>
                            openExternalUrl(sheetContext, citation.url),
                        icon: const Icon(Icons.public, size: 18),
                        label: const Text('Official source'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(chatProvider);
    final conversations = ref.watch(conversationsProvider);
    final notifier = ref.read(chatProvider.notifier);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    Conversation? activeConversation;
    for (final conversation in conversations) {
      if (conversation.id == state.conversationId) {
        activeConversation = conversation;
        break;
      }
    }

    ref.listen<ChatState>(chatProvider, (previous, next) {
      final grew = next.messages.length != _lastMessageCount;
      if (grew) _lastMessageCount = next.messages.length;

      // The assistant bubble replaces the typing indicator at the same list
      // index. Keeping the current offset therefore reveals the top of the
      // answer. Scrolling to the end of the list would jump past a long answer
      // to its evidence and data-gap cards, leaving only metadata on screen.
      final newAnswer =
          grew && next.messages.isNotEmpty && !next.messages.last.isUser;
      if (newAnswer) return;

      if (grew || next.sending != previous?.sending) {
        _scrollToBottom();
      }
    });

    final heading = activeConversation?.title ?? 'New chat';

    return AppScaffold(
      title: heading,
      subtitle: 'Grounded in the cybersecurity knowledge graph',
      selectedPath: '/chat',
      activeConversationId: state.conversationId,
      actions: [
        IconButton(
          tooltip: 'New chat',
          onPressed: _newChat,
          icon: const Icon(Icons.add_comment_outlined, size: 20),
        ),
        IconButton(
          tooltip: 'Chat history',
          onPressed: () => context.push('/conversations'),
          icon: const Icon(Icons.history_rounded, size: 20),
        ),
      ],
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                if (state.isEmpty && !state.sending)
                  _EmptyChat(
                    onSuggestion: (question) => notifier.ask(question),
                    onOpenHistory: () => context.push('/conversations'),
                  )
                else
                  ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(12, 16, 12, 24),
                    itemCount: state.messages.length + (state.sending ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index >= state.messages.length) {
                        return Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 880),
                            child: TypingIndicator(slow: state.slow),
                          ),
                        );
                      }
                      final message = state.messages[index];
                      final isLastAssistant =
                          !message.isUser && index == state.messages.length - 1;
                      return Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 880),
                          child: MessageBubble(
                            message: message,
                            onCitationTap: _showCitation,
                            onOpenEntity: (id) => context.push(
                              '/entity?id=${Uri.encodeComponent(id)}',
                            ),
                            onExplore: (id) => context.push(
                              '/explorer?id=${Uri.encodeComponent(id)}',
                            ),
                            onRegenerate: isLastAssistant && !state.sending
                                ? notifier.regenerateLast
                                : null,
                          ),
                        ),
                      );
                    },
                  ),
                if (_showScrollDown)
                  Positioned(
                    right: 18,
                    bottom: 14,
                    child: Tooltip(
                      message: 'Scroll to latest',
                      child: FloatingActionButton.small(
                        heroTag: 'chat-scroll-bottom',
                        onPressed: () => _scrollToBottom(),
                        child: const Icon(Icons.keyboard_arrow_down_rounded),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (state.error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: InlineNotice(
                icon: Icons.cloud_off_outlined,
                color: scheme.error,
                title: 'Could not generate an answer',
                message: state.error!,
                action: Wrap(
                  spacing: 2,
                  children: [
                    TextButton(
                      onPressed: state.sending ? null : notifier.retry,
                      child: const Text('Retry'),
                    ),
                    IconButton(
                      tooltip: 'Dismiss',
                      visualDensity: VisualDensity.compact,
                      onPressed: notifier.dismissError,
                      icon: const Icon(Icons.close, size: 17),
                    ),
                  ],
                ),
              ),
            ),
          if (state.storageError != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: InlineNotice(
                icon: Icons.save_outlined,
                color: scheme.tertiary,
                title: 'Answer not saved on this device',
                message: state.storageError!,
              ),
            ),
          _Composer(
            controller: _input,
            focusNode: _focus,
            sending: state.sending,
            onSend: _send,
            onStop: notifier.cancel,
          ),
        ],
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.focusNode,
    required this.sending,
    required this.onSend,
    required this.onStop,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool sending;
  final VoidCallback onSend;
  final VoidCallback onStop;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey != LogicalKeyboardKey.enter &&
        event.logicalKey != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    final shift = HardwareKeyboard.instance.isShiftPressed;
    if (shift) return KeyEventResult.ignored; // Let the field insert a newline.
    if (controller.value.composing.isValid) return KeyEventResult.ignored;
    if (!sending && controller.text.trim().isNotEmpty) onSend();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SafeArea(
      top: false,
      child: Container(
        decoration: BoxDecoration(
          color: theme.scaffoldBackgroundColor,
          border: Border(top: BorderSide(color: scheme.outlineVariant)),
        ),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 880),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Focus(
                  onKeyEvent: _onKey,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: controller,
                          focusNode: focusNode,
                          minLines: 1,
                          maxLines: 6,
                          maxLength: 1000,
                          keyboardType: TextInputType.multiline,
                          textInputAction: TextInputAction.newline,
                          enabled: !sending,
                          decoration: InputDecoration(
                            hintText: 'Ask about a CVE, CWE, CAPEC, technique or mitigation…',
                            counterText: '',
                            prefixIcon: Icon(
                              Icons.psychology_alt_outlined,
                              color: scheme.onSurfaceVariant,
                              size: 20,
                            ),
                            filled: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ValueListenableBuilder<TextEditingValue>(
                        valueListenable: controller,
                        builder: (context, value, child) {
                          if (sending) {
                            return Tooltip(
                              message: 'Stop generating',
                              child: SizedBox(
                                width: 48,
                                height: 48,
                                child: FilledButton.tonal(
                                  onPressed: onStop,
                                  style: FilledButton.styleFrom(
                                    padding: EdgeInsets.zero,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(13),
                                    ),
                                  ),
                                  child: const Icon(
                                    Icons.stop_rounded,
                                    size: 21,
                                  ),
                                ),
                              ),
                            );
                          }
                          final enabled = value.text.trim().isNotEmpty;
                          return SizedBox(
                            width: 48,
                            height: 48,
                            child: FilledButton(
                              onPressed: enabled ? onSend : null,
                              style: FilledButton.styleFrom(
                                padding: EdgeInsets.zero,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(13),
                                ),
                              ),
                              child: const Icon(
                                Icons.arrow_upward_rounded,
                                size: 21,
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Icon(Icons.lock_outline, size: 11, color: scheme.outline),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        'History stays on this device · answers are generated from the loaded graph',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.outline,
                          fontSize: 9.5,
                        ),
                      ),
                    ),
                    Text(
                      'Shift+Enter for a new line',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.outline,
                        fontSize: 9.5,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SheetRow extends StatelessWidget {
  const _SheetRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 104,
            child: Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(value, style: theme.textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}

class _EmptyChat extends StatelessWidget {
  const _EmptyChat({required this.onSuggestion, required this.onOpenHistory});

  final ValueChanged<String> onSuggestion;
  final VoidCallback onOpenHistory;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final suggestions = AppConfig.suggestedQuestions.take(6).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 32, 20, 28),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const CyberGraphMark(size: 58),
                const SizedBox(height: 18),
                Text(
                  'Ask the knowledge graph',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineMedium?.copyWith(fontSize: 24),
                ),
                const SizedBox(height: 8),
                Text(
                  'Every factual claim is grounded in NVD, MITRE CWE/CAPEC/ATT&CK, '
                  'CISA KEV, FIRST EPSS and OSV data. Evidence markers link to the '
                  'entities and relationship chains behind each answer.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.55,
                  ),
                ),
                const SizedBox(height: 24),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Try a grounded question',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final question in suggestions)
                      ActionChip(
                        avatar: Icon(
                          Icons.bolt_outlined,
                          size: 15,
                          color: scheme.primary,
                        ),
                        label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 300),
                          child: Text(
                            question,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        onPressed: () => onSuggestion(question),
                      ),
                  ],
                ),
                const SizedBox(height: 22),
                Card(
                  color: scheme.surfaceContainerLow,
                  child: Padding(
                    padding: const EdgeInsets.all(13),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.info_outline,
                          size: 18,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            '${AppConfig.localHistoryDisclosure} Inferred conclusions are '
                            'labelled separately from official graph facts.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              height: 1.5,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: onOpenHistory,
                          child: const Text('History'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
