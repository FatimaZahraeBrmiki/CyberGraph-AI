import 'dart:convert';

import 'chat.dart';

/// A locally persisted conversation.
///
/// The [id] is the backend conversation ID returned by POST /api/chat. The
/// backend does not store transcripts, so all messages remain on-device.
class Conversation {
  const Conversation({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    required this.messages,
  });

  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<ChatMessage> messages;

  int get messageCount => messages.length;

  ChatMessage? get firstUserMessage {
    for (final message in messages) {
      if (message.isUser) return message;
    }
    return null;
  }

  ChatMessage? get lastAssistantMessage {
    for (var index = messages.length - 1; index >= 0; index--) {
      if (!messages[index].isUser) return messages[index];
    }
    return null;
  }

  String get preview {
    final assistant = lastAssistantMessage;
    if (assistant != null && assistant.plainPreview.isNotEmpty) {
      return assistant.plainPreview;
    }
    final user = firstUserMessage;
    return user?.plainPreview ?? 'Empty conversation';
  }

  Conversation copyWith({
    String? id,
    String? title,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<ChatMessage>? messages,
  }) {
    return Conversation(
      id: id ?? this.id,
      title: title ?? this.title,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      messages: messages ?? this.messages,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
        'messages': messages.map((message) => message.toJson()).toList(),
      };

  factory Conversation.fromJson(Map<String, dynamic> json) {
    return Conversation(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      createdAt: DateTime.tryParse((json['created_at'] ?? '').toString()) ?? DateTime.now(),
      updatedAt: DateTime.tryParse((json['updated_at'] ?? '').toString()) ?? DateTime.now(),
      messages: (json['messages'] is List)
          ? (json['messages'] as List)
              .whereType<Map>()
              .map((item) => ChatMessage.fromJson(
                    item.map((key, value) => MapEntry(key.toString(), value)),
                  ))
              .where((message) => message.text.trim().isNotEmpty)
              .toList()
          : const [],
    );
  }

  static String encodeList(List<Conversation> items) {
    return jsonEncode(items.map((item) => item.toJson()).toList());
  }

  static List<Conversation> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final items = decoded
          .whereType<Map>()
          .map((item) => Conversation.fromJson(
                item.map((key, value) => MapEntry(key.toString(), value)),
              ))
          .where((item) => item.id.isNotEmpty && item.title.isNotEmpty)
          .toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return items;
    } catch (_) {
      return const [];
    }
  }
}

/// Retained for backwards-compatible local data and unit tests. New history is
/// written as full [Conversation] records.
class RecentConversation {
  const RecentConversation({
    required this.id,
    required this.firstMessage,
    required this.updatedAt,
    this.preview = '',
  });

  final String id;
  final String firstMessage;
  final DateTime updatedAt;
  final String preview;

  Map<String, dynamic> toJson() => {
        'id': id,
        'first_message': firstMessage,
        'updated_at': updatedAt.toIso8601String(),
        'preview': preview,
      };

  factory RecentConversation.fromJson(Map<String, dynamic> json) {
    return RecentConversation(
      id: (json['id'] ?? '').toString(),
      firstMessage: (json['first_message'] ?? '').toString(),
      updatedAt: DateTime.tryParse((json['updated_at'] ?? '').toString()) ?? DateTime.now(),
      preview: (json['preview'] ?? '').toString(),
    );
  }

  static String encodeList(List<RecentConversation> items) {
    return jsonEncode(items.map((item) => item.toJson()).toList());
  }

  static List<RecentConversation> decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((item) => RecentConversation.fromJson(
                item.map((key, value) => MapEntry(key.toString(), value)),
              ))
          .where((item) => item.id.isNotEmpty && item.firstMessage.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }
}
