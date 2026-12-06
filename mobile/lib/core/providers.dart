import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api_client.dart';
import '../core/app_settings.dart';
import '../data/models/chat.dart';
import '../data/models/conversation.dart';
import '../data/models/stats.dart';
import '../data/repositories/chat_repository.dart';
import '../data/repositories/graph_repository.dart';

/// Overridden in main() after SharedPreferences is loaded.
final sharedPreferencesProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('sharedPreferencesProvider must be overridden'),
);

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => SettingsRepository(ref.watch(sharedPreferencesProvider)),
);

final conversationStoreProvider = Provider<ConversationStore>(
  (ref) => ConversationStore(ref.watch(sharedPreferencesProvider)),
);

class SettingsNotifier extends Notifier<AppSettings> {
  @override
  AppSettings build() => ref.watch(settingsRepositoryProvider).load();

  Future<void> update(AppSettings settings) async {
    state = settings;
    await ref.read(settingsRepositoryProvider).save(settings);
  }

  Future<void> setBaseUrl(String value) =>
      update(state.copyWith(baseUrl: value.trim()));

  Future<void> setApiKey(String value) =>
      update(state.copyWith(apiKey: value.trim()));

  Future<void> setThemeMode(String value) =>
      update(state.copyWith(themeMode: value));
}

final settingsProvider =
    NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);

final apiClientProvider = Provider<Dio>((ref) {
  // Only rebuild the client when the connection details change. Watching the
  // whole settings object would also rebuild on theme changes, closing Dio and
  // aborting any generation that happens to be in flight.
  final (baseUrl, apiKey) = ref.watch(
    settingsProvider.select((settings) => (settings.baseUrl, settings.apiKey)),
  );
  final dio = buildDio(baseUrl: baseUrl, apiKey: apiKey);
  ref.onDispose(dio.close);
  return dio;
});

final chatRepositoryProvider = Provider<ChatRepository>(
  (ref) => ChatRepository(ref.watch(apiClientProvider)),
);

final graphRepositoryProvider = Provider<GraphRepository>(
  (ref) => GraphRepository(ref.watch(apiClientProvider)),
);

final statisticsProvider = FutureProvider.autoDispose<GraphStatistics>(
  (ref) => ref.watch(graphRepositoryProvider).statistics(),
);

final healthProvider = FutureProvider.autoDispose<HealthStatus>(
  (ref) => ref.watch(graphRepositoryProvider).health(),
);

class ConversationsNotifier extends Notifier<List<Conversation>> {
  @override
  List<Conversation> build() => ref.watch(conversationStoreProvider).loadAll();

  Conversation? byId(String id) {
    for (final conversation in state) {
      if (conversation.id == id) return conversation;
    }
    return null;
  }

  void _apply(List<Conversation> items) {
    state = [...items]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  Future<void> saveConversation({
    required String id,
    required List<ChatMessage> messages,
  }) async {
    if (id.isEmpty || messages.isEmpty) return;
    final updated = await ref.read(conversationStoreProvider).upsert(
          id: id,
          messages: messages,
        );
    _apply(updated);
  }

  Future<void> rename(String id, String title) async {
    final updated = await ref.read(conversationStoreProvider).rename(id, title);
    _apply(updated);
  }

  Future<void> delete(String id) async {
    final updated = await ref.read(conversationStoreProvider).delete(id);
    _apply(updated);
  }

  Future<void> clear() async {
    await ref.read(conversationStoreProvider).clear();
    state = const [];
  }
}

final conversationsProvider =
    NotifierProvider<ConversationsNotifier, List<Conversation>>(ConversationsNotifier.new);

/// Recent conversations for the sidebar and Home screen.
final recentConversationsProvider = Provider<List<Conversation>>((ref) {
  final all = ref.watch(conversationsProvider);
  return all.take(6).toList();
});
