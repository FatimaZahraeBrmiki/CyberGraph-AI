import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config.dart';
import '../../core/format.dart';
import '../../core/providers.dart';
import '../../core/widgets/feedback.dart';
import '../../core/widgets/section_header.dart';
import '../../data/models/conversation.dart';
import '../chat/chat_controller.dart';
import '../layout/app_shell.dart';

class ConversationsScreen extends ConsumerStatefulWidget {
  const ConversationsScreen({super.key, this.focusSearch = false});

  final bool focusSearch;

  @override
  ConsumerState<ConversationsScreen> createState() => _ConversationsScreenState();
}

class _ConversationsScreenState extends ConsumerState<ConversationsScreen> {
  final _search = TextEditingController();
  final _focus = FocusNode();
  String _query = '';

  @override
  void initState() {
    super.initState();
    if (widget.focusSearch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  List<Conversation> _filtered(List<Conversation> all) {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return all;
    return all.where((conversation) {
      if (conversation.title.toLowerCase().contains(query)) return true;
      if (conversation.id.toLowerCase().contains(query)) return true;
      return conversation.messages.any(
        (message) => message.text.toLowerCase().contains(query),
      );
    }).toList();
  }

  Future<void> _rename(Conversation conversation) async {
    final controller = TextEditingController(text: conversation.title);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Rename conversation'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 80,
          decoration: const InputDecoration(
            labelText: 'Title',
            hintText: 'A short, recognisable title',
          ),
          onSubmitted: (value) => Navigator.pop(dialogContext, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    final title = result?.trim();
    if (title == null || title.isEmpty) return;
    await ref.read(conversationsProvider.notifier).rename(conversation.id, title);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Conversation renamed')),
    );
  }

  Future<void> _delete(Conversation conversation) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete conversation?'),
        content: Text(
          '"${conversation.title}" is stored only on this device. '
          'The backend does not keep a transcript, so it cannot be recovered.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final wasActive = ref.read(chatProvider).conversationId == conversation.id;
    await ref.read(conversationsProvider.notifier).delete(conversation.id);
    if (wasActive) ref.read(chatProvider.notifier).reset();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Conversation deleted from this device')),
    );
  }

  Future<void> _clearAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Clear all local history?'),
        content: const Text(
          'Every conversation transcript on this device will be removed. '
          'The backend does not persist conversations, so this cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Clear all'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(conversationsProvider.notifier).clear();
    ref.read(chatProvider.notifier).reset();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Local conversation history cleared')),
    );
  }

  void _open(Conversation conversation) {
    context.push('/chat?c=${Uri.encodeComponent(conversation.id)}');
  }

  void _openChat() {
    ref.read(chatProvider.notifier).reset();
    context.push('/chat');
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(conversationsProvider);
    final filtered = _filtered(all);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final activeId = ref.watch(chatProvider).conversationId;

    return AppScaffold(
      title: 'Chat history',
      subtitle: all.isEmpty
          ? 'Stored on this device only'
          : '${all.length} conversation${all.length == 1 ? '' : 's'} stored on this device',
      selectedPath:
          widget.focusSearch ? '/conversations?focus=search' : '/conversations',
      actions: [
        IconButton(
          tooltip: 'New chat',
          onPressed: _openChat,
          icon: const Icon(Icons.add_comment_outlined, size: 20),
        ),
        if (all.isNotEmpty)
          IconButton(
            tooltip: 'Clear all local history',
            onPressed: _clearAll,
            icon: const Icon(Icons.delete_sweep_outlined, size: 20),
          ),
      ],
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 30),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const InlineNotice(
                    icon: Icons.lock_outline,
                    title: 'Local-only transcripts',
                    message: AppConfig.localHistoryDisclosure,
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _search,
                    focusNode: _focus,
                    onChanged: (value) => setState(() => _query = value),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: 'Search titles and message text…',
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear search',
                              onPressed: () {
                                _search.clear();
                                setState(() => _query = '');
                                _focus.requestFocus();
                              },
                              icon: const Icon(Icons.close, size: 18),
                            ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  if (all.isEmpty)
                    EmptyState(
                      icon: Icons.history_rounded,
                      title: 'No conversations yet',
                      message: 'Ask a question in chat and the transcript will appear here. '
                          'History is stored on this device because the backend does not '
                          'persist transcripts.',
                      actionLabel: 'Start a chat',
                      onAction: _openChat,
                    )
                  else if (filtered.isEmpty)
                    EmptyState(
                      icon: Icons.search_off_rounded,
                      title: 'No matches',
                      message: 'No saved conversation contains "$_query". '
                          'Try a CVE ID, a technique ID or a keyword from the answer.',
                      actionLabel: 'Clear search',
                      onAction: () {
                        _search.clear();
                        setState(() => _query = '');
                      },
                    )
                  else ...[
                    SectionHeader(
                      title: _query.isEmpty ? 'All conversations' : 'Search results',
                      subtitle: _query.isEmpty
                          ? 'Newest first · tap a conversation to continue it'
                          : '${filtered.length} of ${all.length} conversations',
                      icon: Icons.forum_outlined,
                    ),
                    const SizedBox(height: 9),
                    for (final conversation in filtered) ...[
                      _ConversationCard(
                        conversation: conversation,
                        active: conversation.id == activeId,
                        onOpen: () => _open(conversation),
                        onRename: () => _rename(conversation),
                        onDelete: () => _delete(conversation),
                      ),
                      const SizedBox(height: 8),
                    ],
                    const SizedBox(height: 8),
                    Text(
                      'Only the conversation ID is sent to the backend with each '
                      'question. Transcripts never leave this device.',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.outline,
                        height: 1.5,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConversationCard extends StatelessWidget {
  const _ConversationCard({
    required this.conversation,
    required this.active,
    required this.onOpen,
    required this.onRename,
    required this.onDelete,
  });

  final Conversation conversation;
  final bool active;
  final VoidCallback onOpen;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final firstUser = conversation.firstUserMessage?.text.trim();
    return Card(
      color: active ? scheme.primaryContainer.withValues(alpha: 0.25) : scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: active ? scheme.primary.withValues(alpha: 0.45) : scheme.outlineVariant,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(13, 11, 6, 11),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.chat_bubble_outline_rounded,
                  size: 18,
                  color: scheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            conversation.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (active)
                          Container(
                            margin: const EdgeInsets.only(right: 7),
                            padding:
                                const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              'open',
                              style: TextStyle(
                                fontSize: 8.5,
                                fontWeight: FontWeight.w800,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      conversation.preview,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 10,
                      runSpacing: 3,
                      children: [
                        _Meta(icon: Icons.schedule, label: formatRelative(conversation.updatedAt)),
                        _Meta(
                          icon: Icons.forum_outlined,
                          label: '${conversation.messageCount} messages',
                        ),
                        if (firstUser != null && firstUser.isNotEmpty)
                          _Meta(
                            icon: Icons.help_outline,
                            label: formatDateTime(conversation.createdAt),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Conversation actions',
                icon: Icon(Icons.more_vert, size: 19, color: scheme.onSurfaceVariant),
                onSelected: (value) {
                  if (value == 'rename') onRename();
                  if (value == 'delete') onDelete();
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(
                    value: 'rename',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.edit_outlined, size: 18),
                      title: Text('Rename'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.delete_outline, size: 18),
                      title: Text('Delete'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Meta extends StatelessWidget {
  const _Meta({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 10, color: scheme.outline),
        const SizedBox(width: 3),
        Text(
          label,
          style: TextStyle(fontSize: 9.5, color: scheme.outline),
        ),
      ],
    );
  }
}
