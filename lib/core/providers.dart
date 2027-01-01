import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../data/download_service.dart';
import '../data/models/download_item.dart';
import '../data/models/playlist_model.dart';
import '../data/models/stream_models.dart';
import '../data/models/video_details.dart';
import '../data/models/video_item.dart';
import '../data/prefs_repository.dart';
import '../data/sponsorblock_service.dart';
import '../data/youtube_service.dart';
import '../player/tube_audio_handler.dart';
import 'constants.dart';
import 'pip_controller.dart';

// --- Singletons created in main() and injected through ProviderScope.overrides --

final prefsProvider = Provider<PrefsRepository>(
  (ref) => throw UnimplementedError('prefsProvider must be overridden in main()'),
);

final youtubeServiceProvider = Provider<YoutubeService>(
  (ref) => throw UnimplementedError('youtubeServiceProvider must be overridden in main()'),
);

final sponsorBlockProvider = Provider<SponsorBlockService>(
  (ref) => throw UnimplementedError('sponsorBlockProvider must be overridden in main()'),
);

final downloadServiceProvider = Provider<DownloadService>(
  (ref) => throw UnimplementedError('downloadServiceProvider must be overridden in main()'),
);

final pipControllerProvider = Provider<PipController>(
  (ref) => throw UnimplementedError('pipControllerProvider must be overridden in main()'),
);

final audioHandlerProvider = Provider<TubeAudioHandler>(
  (ref) => throw UnimplementedError('audioHandlerProvider must be overridden in main()'),
);

// --- Theme & Preferences ----------------------------------------------------

class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() =>
      ref.read(prefsProvider).isDarkMode ? ThemeMode.dark : ThemeMode.light;

  Future<void> toggle() async {
    final nextDark = state != ThemeMode.dark;
    await ref.read(prefsProvider).setDarkMode(nextDark);
    state = nextDark ? ThemeMode.dark : ThemeMode.light;
  }
}

final themeModeProvider =
    NotifierProvider<ThemeModeNotifier, ThemeMode>(ThemeModeNotifier.new);

class SponsorBlockToggleNotifier extends Notifier<bool> {
  @override
  bool build() => ref.read(prefsProvider).sponsorBlockEnabled;

  Future<void> setEnabled(bool enabled) async {
    await ref.read(prefsProvider).setSponsorBlockEnabled(enabled);
    state = enabled;
  }
}

final sponsorBlockEnabledProvider =
    NotifierProvider<SponsorBlockToggleNotifier, bool>(SponsorBlockToggleNotifier.new);

class PreferredQualityNotifier extends Notifier<int?> {
  @override
  int? build() => ref.read(prefsProvider).preferredQuality;

  Future<void> setQuality(int height) async {
    await ref.read(prefsProvider).setPreferredQuality(height);
    state = height;
  }
}

final preferredQualityProvider =
    NotifierProvider<PreferredQualityNotifier, int?>(PreferredQualityNotifier.new);

// --- Playlists, Favorites, History & Downloads ------------------------------

class PlaylistsNotifier extends Notifier<List<UserPlaylist>> {
  @override
  List<UserPlaylist> build() => ref.read(prefsProvider).playlists;

  Future<void> create(String name, {VideoItem? initialVideo}) async {
    state = await ref
        .read(prefsProvider)
        .createPlaylist(name, initialVideo: initialVideo);
  }

  Future<void> rename(String id, String newName) async {
    state = await ref.read(prefsProvider).renamePlaylist(id, newName);
  }

  Future<void> delete(String id) async {
    state = await ref.read(prefsProvider).deletePlaylist(id);
  }

  Future<bool> toggleVideo(String playlistId, VideoItem video) async {
    final updated =
        await ref.read(prefsProvider).toggleVideoInPlaylist(playlistId, video);
    state = updated;
    final target = updated.where((p) => p.id == playlistId).firstOrNull;
    return target?.containsVideo(video.id) ?? false;
  }

  Future<void> removeVideo(String playlistId, String videoId) async {
    state = await ref
        .read(prefsProvider)
        .removeVideoFromPlaylist(playlistId, videoId);
  }

  Future<void> reorder(String playlistId, int oldIndex, int newIndex) async {
    state = await ref
        .read(prefsProvider)
        .reorderPlaylist(playlistId, oldIndex, newIndex);
  }
}

final playlistsProvider =
    NotifierProvider<PlaylistsNotifier, List<UserPlaylist>>(PlaylistsNotifier.new);

class LikedVideosNotifier extends Notifier<List<VideoItem>> {
  @override
  List<VideoItem> build() => ref.read(prefsProvider).likedVideos;

  Future<bool> toggle(VideoItem video) async {
    final updated = await ref.read(prefsProvider).toggleLiked(video);
    state = updated;
    return updated.any((v) => v.id == video.id);
  }
}

final likedVideosProvider =
    NotifierProvider<LikedVideosNotifier, List<VideoItem>>(LikedVideosNotifier.new);

final historyProvider = StreamProvider<List<VideoItem>>((ref) async* {
  final prefs = ref.watch(prefsProvider);
  final handler = ref.watch(audioHandlerProvider);
  yield prefs.watchHistory;
  yield* handler.historyStream;
});

final downloadsProvider = StreamProvider<List<DownloadItem>>((ref) async* {
  final prefs = ref.watch(prefsProvider);
  final service = ref.watch(downloadServiceProvider);
  yield prefs.downloads;
  yield* service.downloadsStream;
});

final downloadProgressProvider = StreamProvider<Map<String, double>>((ref) async* {
  final service = ref.watch(downloadServiceProvider);
  yield service.progress;
  yield* service.progressStream;
});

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

final audioOnlyProvider = StreamProvider<bool>((ref) async* {
  final handler = ref.watch(audioHandlerProvider);
  yield handler.audioOnly;
  yield* handler.audioOnlyStream;
});

final repeatModeProvider = StreamProvider<PlaybackRepeatMode>((ref) async* {
  final handler = ref.watch(audioHandlerProvider);
  yield handler.repeatMode;
  yield* handler.repeatModeStream;
});

final activePlaylistProvider = StreamProvider<String?>((ref) async* {
  final handler = ref.watch(audioHandlerProvider);
  yield handler.activePlaylistName;
  yield* handler.activePlaylistStream;
});

final hasUserQueueProvider = StreamProvider<bool>((ref) async* {
  final handler = ref.watch(audioHandlerProvider);
  yield handler.hasUserQueue;
  yield* handler.hasUserQueueStream;
});

final sleepTimerProvider = StreamProvider<SleepTimerStatus>((ref) async* {
  final handler = ref.watch(audioHandlerProvider);
  yield handler.sleepTimer;
  yield* handler.sleepTimerStream;
});

final speedProvider = StreamProvider.autoDispose<double>((ref) async* {
  final player = ref.watch(audioHandlerProvider).player;
  yield player.state.rate;
  yield* player.stream.rate;
});

final volumeProvider = StreamProvider.autoDispose<double>((ref) async* {
  final player = ref.watch(audioHandlerProvider).player;
  yield player.state.volume;
  yield* player.stream.volume;
});

final inPipProvider = StreamProvider<bool>((ref) async* {
  final pip = ref.watch(pipControllerProvider);
  yield pip.inPip;
  yield* pip.inPipStream;
});

// --- Watch details (description, comments, related videos) ------------------

final List<VoidCallback> _recentVideoDetailsClosers = <VoidCallback>[];

final videoDetailsProvider =
    FutureProvider.autoDispose.family<VideoDetails, String>((ref, videoId) async {
  // Keep up to 12 recently viewed videos cached in memory so swiping down to
  // Home and reopening the player NEVER reloads the videos below!
  final link = ref.keepAlive();
  void closeLink() => link.close();
  _recentVideoDetailsClosers.add(closeLink);
  ref.onDispose(() => _recentVideoDetailsClosers.remove(closeLink));
  if (_recentVideoDetailsClosers.length > 12) {
    _recentVideoDetailsClosers.removeAt(0)();
  }

  final youtube = ref.watch(youtubeServiceProvider);
  final handler = ref.read(audioHandlerProvider);
  final active = handler.mediaItem.value;
  final fallbackTitle = active?.id == videoId ? active!.title : '';
  final fallbackChannel = active?.id == videoId ? (active!.artist ?? '') : '';
  final fallbackDuration = active?.id == videoId ? active!.duration : null;
  final taste = ref.read(prefsProvider).buildPersonalizedQueries(maxQueries: 4);
  final details = await youtube.loadVideoDetails(
    videoId,
    fallbackTitle: fallbackTitle,
    fallbackChannel: fallbackChannel,
    fallbackDuration: fallbackDuration,
    userTaste: taste,
  );
  handler.setAutoplayCandidates(videoId, details.related);
  // Warm up stream URLs for top 3 related videos so tapping or autoplaying them is fast!
  youtube.prefetchStreams(<String>[
    for (final v in details.related.take(3)) v.id,
  ]);
  return details;
});

// --- Personalization fingerprint (updates feeds when taste changes) ---------

final tasteFingerprintProvider = Provider<String>((ref) {
  final searches = ref.watch(recentSearchesProvider);
  final liked = ref.watch(likedVideosProvider);
  final history = ref.watch(historyProvider).value ?? const <VideoItem>[];
  return <String>[
    searches.take(4).join('|'),
    <String>[for (final v in history.take(4)) v.id].join('|'),
    '${liked.length}:${liked.isEmpty ? '' : liked.first.id}',
  ].join('::');
});

// --- Home & Music feeds -----------------------------------------------------

class SelectedIndexNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void select(int index) => state = index;
}

final homeCategoryIndexProvider =
    NotifierProvider<SelectedIndexNotifier, int>(SelectedIndexNotifier.new);

final musicCategoryIndexProvider =
    NotifierProvider<SelectedIndexNotifier, int>(SelectedIndexNotifier.new);

final feedProvider = FutureProvider<List<VideoItem>>((ref) async {
  final page = await ref.watch(youtubeServiceProvider).loadHomeFeed();
  return page.items;
});

final homeCategoryFeedProvider =
    FutureProvider.family<List<VideoItem>, int>((ref, categoryIndex) async {
  // Watch user's taste fingerprint so For You & all categories auto-update
  // whenever the user searches, listens to new songs, or likes videos!
  ref.watch(tasteFingerprintProvider);
  final youtube = ref.watch(youtubeServiceProvider);
  final prefs = ref.read(prefsProvider);
  final taste = prefs.buildPersonalizedQueries(maxQueries: 5);
  final recentIds = <String>{
    for (final v in prefs.watchHistory.take(8)) v.id,
  };
  final VideoPage page;
  if (categoryIndex == 0) {
    page = await youtube.loadHomeFeed(
      tasteQueries: taste,
      recentlyWatchedIds: recentIds,
    );
  } else {
    final category = AppConstants.homeCategories[
        categoryIndex.clamp(0, AppConstants.homeCategories.length - 1)];
    page = await youtube.loadCategoryFeed(
      category.queries,
      categoryHint: category.label,
      tasteQueries: taste,
      recentlyWatchedIds: recentIds,
    );
  }
  youtube.prefetchStreams(<String>[for (final v in page.items.take(2)) v.id]);
  return page.items;
});

final musicCategoryFeedProvider =
    FutureProvider.family<List<VideoItem>, int>((ref, categoryIndex) async {
  ref.watch(tasteFingerprintProvider);
  final youtube = ref.watch(youtubeServiceProvider);
  final prefs = ref.read(prefsProvider);
  final taste = prefs.buildPersonalizedQueries(maxQueries: 5);
  final recentIds = <String>{
    for (final v in prefs.watchHistory.take(8)) v.id,
  };
  final category = AppConstants.musicCategories[
      categoryIndex.clamp(0, AppConstants.musicCategories.length - 1)];
  final page = await youtube.loadCategoryFeed(
    category.queries,
    categoryHint: category.label,
    tasteQueries: taste,
    recentlyWatchedIds: recentIds,
  );
  youtube.prefetchStreams(<String>[for (final v in page.items.take(2)) v.id]);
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
      final taste = ref.read(prefsProvider).buildPersonalizedQueries(maxQueries: 2);
      final youtube = ref.read(youtubeServiceProvider);
      final page = await youtube.searchExpanded(q, userTaste: taste);
      if (generation != _generation) return;
      _page = page;
      youtube.prefetchStreams(<String>[for (final v in page.items.take(2)) v.id]);
      state = SearchState(query: q, items: page.items, hasMore: page.canLoadMore);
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
