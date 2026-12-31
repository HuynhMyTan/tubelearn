import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/stream_models.dart';
import '../data/models/video_item.dart';
import '../data/prefs_repository.dart';
import '../data/youtube_service.dart';
import '../player/tube_audio_handler.dart';

// --- Singletons created in main() and injected through ProviderScope.overrides --

final prefsProvider = Provider<PrefsRepository>(
  (ref) => throw UnimplementedError('prefsProvider must be overridden in main()'),
);

final youtubeServiceProvider = Provider<YoutubeService>(
  (ref) => throw UnimplementedError('youtubeServiceProvider must be overridden in main()'),
);

final audioHandlerProvider = Provider<TubeAudioHandler>(
  (ref) => throw UnimplementedError('audioHandlerProvider must be overridden in main()'),
);

// --- Player streams ---------------------------------------------------------

final playbackStateProvider = StreamProvider<PlaybackState>(
  (ref) => ref.watch(audioHandlerProvider).playbackState.stream,
);

final mediaItemProvider = StreamProvider<MediaItem?>(
  (ref) => ref.watch(audioHandlerProvider).mediaItem.stream,
);

final queueProvider = StreamProvider<List<MediaItem>>(
  (ref) => ref.watch(audioHandlerProvider).queue.stream,
);

final positionProvider = StreamProvider.autoDispose<Duration>((ref) async* {
  final player = ref.watch(audioHandlerProvider).player;
  yield player.state.position;
  yield* player.stream.position;
});

final durationProvider = StreamProvider.autoDispose<Duration>((ref) async* {
  final player = ref.watch(audioHandlerProvider).player;
  yield player.state.duration;
  yield* player.stream.duration;
});

final qualityProvider = StreamProvider.autoDispose<QualityInfo>((ref) async* {
  final handler = ref.watch(audioHandlerProvider);
  yield handler.quality;
  yield* handler.qualityStream;
});

// --- Home feed --------------------------------------------------------------

final feedProvider = FutureProvider<List<VideoItem>>((ref) async {
  final page = await ref.watch(youtubeServiceProvider).loadHomeFeed();
  return page.items;
});

// --- Search -----------------------------------------------------------------

final suggestionsProvider =
    FutureProvider.autoDispose.family<List<String>, String>((ref, query) {
  return ref.watch(youtubeServiceProvider).suggestions(query);
});

class RecentSearchesNotifier extends Notifier<List<String>> {
  @override
  List<String> build() => ref.read(prefsProvider).recentSearches;

  Future<void> add(String query) async {
    final prefs = ref.read(prefsProvider);
    await prefs.addRecentSearch(query);
    state = prefs.recentSearches;
  }

  Future<void> clear() async {
    final prefs = ref.read(prefsProvider);
    await prefs.clearRecentSearches();
    state = prefs.recentSearches;
  }
}

final recentSearchesProvider =
    NotifierProvider<RecentSearchesNotifier, List<String>>(RecentSearchesNotifier.new);

class SearchState {
  const SearchState({
    this.query = '',
    this.items = const <VideoItem>[],
    this.loading = false,
    this.loadingMore = false,
    this.hasMore = false,
    this.error,
  });

  final String query;
  final List<VideoItem> items;
  final bool loading;
  final bool loadingMore;
  final bool hasMore;
  final Object? error;

  SearchState copyWith({List<VideoItem>? items, bool? loadingMore, bool? hasMore}) {
    return SearchState(
      query: query,
      items: items ?? this.items,
      loading: loading,
      loadingMore: loadingMore ?? this.loadingMore,
      hasMore: hasMore ?? this.hasMore,
      error: error,
    );
  }
}

class SearchNotifier extends Notifier<SearchState> {
  VideoPage? _page;
  int _generation = 0;

  @override
  SearchState build() => const SearchState();

  Future<void> search(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;
    final generation = ++_generation;
    _page = null;
    state = SearchState(query: q, loading: true);
    await ref.read(recentSearchesProvider.notifier).add(q);
    try {
      final page = await ref.read(youtubeServiceProvider).search(q);
      if (generation != _generation) return;
      _page = page;
      state = SearchState(query: q, items: page.items, hasMore: page.items.isNotEmpty);
    } catch (e) {
      if (generation != _generation) return;
      state = SearchState(query: q, error: e);
    }
  }

  Future<void> loadMore() async {
    final page = _page;
    if (page == null || state.loading || state.loadingMore || !state.hasMore) return;
    final generation = _generation;
    state = state.copyWith(loadingMore: true);
    try {
      final next = await page.nextPage();
      if (generation != _generation) return;
      if (next == null) {
        state = state.copyWith(loadingMore: false, hasMore: false);
        return;
      }
      _page = next;
      final seen = <String>{for (final v in state.items) v.id};
      final fresh = <VideoItem>[for (final v in next.items) if (seen.add(v.id)) v];
      state = state.copyWith(
        items: <VideoItem>[...state.items, ...fresh],
        loadingMore: false,
        hasMore: fresh.isNotEmpty,
      );
    } catch (_) {
      if (generation != _generation) return;
      state = state.copyWith(loadingMore: false, hasMore: false);
    }
  }
}

final searchProvider = NotifierProvider<SearchNotifier, SearchState>(SearchNotifier.new);
