import 'package:shared_preferences/shared_preferences.dart';

import '../data/models/chat.dart';
import '../data/models/conversation.dart';
import 'config.dart';

class AppSettings {
  const AppSettings({required this.baseUrl, required this.apiKey, this.themeMode = 'system'});

  final String baseUrl;
  final String apiKey;
  final String themeMode; // system | light | dark

  AppSettings copyWith({String? baseUrl, String? apiKey, String? themeMode}) {
    return AppSettings(
      baseUrl: baseUrl ?? this.baseUrl,
      apiKey: apiKey ?? this.apiKey,
      themeMode: themeMode ?? this.themeMode,
    );
  }
}

class SettingsRepository {
  SettingsRepository(this._prefs);

  final SharedPreferences _prefs;

  static const _baseUrlKey = 'backend_base_url';
  static const _apiKeyKey = 'backend_api_key';
  static const _themeKey = 'theme_mode';

  AppSettings load() {
    return AppSettings(
      baseUrl: _prefs.getString(_baseUrlKey) ?? AppConfig.defaultBaseUrl,
      apiKey: _prefs.getString(_apiKeyKey) ?? AppConfig.defaultApiKey,
      themeMode: _prefs.getString(_themeKey) ?? 'system',
    );
  }

  Future<void> save(AppSettings settings) async {
    await _prefs.setString(_baseUrlKey, settings.baseUrl);
    await _prefs.setString(_apiKeyKey, settings.apiKey);
    await _prefs.setString(_themeKey, settings.themeMode);
  }
}

/// Local-only conversation persistence.
///
/// There is deliberately no conversation endpoint: the backend contract only
/// echoes a conversation ID. SharedPreferences is therefore the source of truth
/// for history and the UI labels it as on-device storage.
class ConversationStore {
  ConversationStore(this._prefs);

  final SharedPreferences _prefs;

  static const _key = 'conversation_history_v1';
  static const _legacyRecentKey = 'recent_conversations';
  static const _maxConversations = 100;

  List<Conversation> loadAll() {
    final loaded = Conversation.decodeList(_prefs.getString(_key));
    if (loaded.isNotEmpty) return loaded;
    return _migrateLegacyRecent();
  }

  Future<void> saveAll(List<Conversation> conversations) async {
    final ordered = [...conversations]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final capped = ordered.take(_maxConversations).toList();
    await _prefs.setString(_key, Conversation.encodeList(capped));
  }

  Future<List<Conversation>> upsert({
    required String id,
    required List<ChatMessage> messages,
    String? title,
  }) async {
    if (id.isEmpty || messages.isEmpty) return loadAll();
    final current = loadAll();
    final existingIndex = current.indexWhere((item) => item.id == id);
    final now = DateTime.now();
    final firstUser = messages.firstWhere(
      (message) => message.isUser,
      orElse: () => messages.first,
    );
    final fallbackTitle = firstUser.plainPreview;
    final resolvedTitle = _clip(
      title?.trim().isNotEmpty == true
          ? title!.trim()
          : existingIndex >= 0 && current[existingIndex].title.isNotEmpty
              ? current[existingIndex].title
              : fallbackTitle,
      80,
    );

    late final Conversation updated;
    if (existingIndex >= 0) {
      final existing = current[existingIndex];
      updated = existing.copyWith(
        title: resolvedTitle,
        updatedAt: now,
        messages: messages,
      );
      current.removeAt(existingIndex);
    } else {
      final firstTimestamp = messages.first.createdAt ?? now;
      updated = Conversation(
        id: id,
        title: resolvedTitle.isEmpty ? 'Untitled conversation' : resolvedTitle,
        createdAt: firstTimestamp,
        updatedAt: now,
        messages: messages,
      );
    }
    final next = [updated, ...current];
    await saveAll(next);
    return next;
  }

  Future<List<Conversation>> rename(String id, String title) async {
    final clipped = _clip(title.trim(), 80);
    if (clipped.isEmpty) return loadAll();
    final current = loadAll();
    final index = current.indexWhere((item) => item.id == id);
    if (index < 0) return current;
    current[index] = current[index].copyWith(title: clipped, updatedAt: DateTime.now());
    await saveAll(current);
    return [...current]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  Future<List<Conversation>> delete(String id) async {
    final current = loadAll().where((item) => item.id != id).toList();
    await saveAll(current);
    return current;
  }

  Future<void> clear() async {
    await _prefs.remove(_key);
    await _prefs.remove(_legacyRecentKey);
  }

  static String _clip(String value, int max) {
    if (value.length <= max) return value;
    return '${value.substring(0, max - 1).trimRight()}…';
  }

  /// Convert metadata written by the previous app version into real local
  /// conversations. Only the user's own message is known, so no assistant text
  /// is fabricated.
  List<Conversation> _migrateLegacyRecent() {
    final legacy = RecentConversation.decodeList(_prefs.getString(_legacyRecentKey));
    if (legacy.isEmpty) return const [];
    final migrated = legacy
        .map(
          (item) => Conversation(
            id: item.id,
            title: item.firstMessage,
            createdAt: item.updatedAt,
            updatedAt: item.updatedAt,
            messages: [
              ChatMessage(
                role: ChatRole.user,
                text: item.firstMessage,
                createdAt: item.updatedAt,
              ),
            ],
          ),
        )
        .toList();
    return migrated;
  }
}
