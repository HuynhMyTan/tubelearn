import 'package:hive_ce_flutter/hive_ce_flutter.dart';

import '../core/constants.dart';
import 'models/download_item.dart';
import 'models/playlist_model.dart';
import 'models/video_item.dart';

/// Key/value store for user preferences, playlists, downloads, favorites & history (Hive CE).
class PrefsRepository {
  PrefsRepository._(this._box);

  static const String _boxName = 'prefs';
  static const String _qualityKey = 'preferred_quality';
  static const String _recentKey = 'recent_searches';
  static const String _darkModeKey = 'dark_mode';
  static const String _sponsorBlockKey = 'sponsor_block_enabled';
  static const String _likedKey = 'liked_videos';
  static const String _historyKey = 'watch_history';
  static const String _playlistsKey = 'user_playlists';
  static const String _downloadsKey = 'offline_downloads';

  final Box<dynamic> _box;

  static Future<PrefsRepository> open() async {
    await Hive.initFlutter();
    final box = await Hive.openBox<dynamic>(_boxName);
    return PrefsRepository._(box);
  }

  // --------------------------------------------------------------- theme --

  /// Defaults to YouTube Dark Mode (`true`).
  bool get isDarkMode {
    final value = _box.get(_darkModeKey);
    return value is bool ? value : true;
  }

  Future<void> setDarkMode(bool dark) => _box.put(_darkModeKey, dark);

  // ------------------------------------------------------- sponsor block --

  /// Defaults to enabled (`true`) so in-video sponsor ads are blocked automatically.
  bool get sponsorBlockEnabled {
    final value = _box.get(_sponsorBlockKey);
    return value is bool ? value : true;
  }

  Future<void> setSponsorBlockEnabled(bool enabled) =>
      _box.put(_sponsorBlockKey, enabled);

  // ------------------------------------------------------------- quality --

  /// Last quality (height in pixels) the user picked, or null on first launch.
  int? get preferredQuality {
    final value = _box.get(_qualityKey);
    return value is int ? value : null;
  }

  Future<void> setPreferredQuality(int height) => _box.put(_qualityKey, height);

  // ----------------------------------------------------- recent searches --

  List<String> get recentSearches {
    final value = _box.get(_recentKey);
    if (value is List) {
      return <String>[for (final item in value) item.toString()];
    }
    return <String>[];
  }

  Future<void> addRecentSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    final list = recentSearches
      ..removeWhere((e) => e.toLowerCase() == trimmed.toLowerCase())
      ..insert(0, trimmed);
    if (list.length > AppConstants.maxRecentSearches) {
      list.removeRange(AppConstants.maxRecentSearches, list.length);
    }
    await _box.put(_recentKey, list);
  }

  Future<void> clearRecentSearches() => _box.delete(_recentKey);

  // -------------------------------------------------------- liked videos --

  List<VideoItem> get likedVideos => _readVideoList(_likedKey);

  bool isLiked(String videoId) => likedVideos.any((v) => v.id == videoId);

  Future<List<VideoItem>> toggleLiked(VideoItem video) async {
    final list = likedVideos;
    final existing = list.indexWhere((v) => v.id == video.id);
    if (existing >= 0) {
      list.removeAt(existing);
    } else {
      list.insert(0, video);
    }
    await _writeVideoList(_likedKey, list);
    return list;
  }

  // ------------------------------------------------------- watch history --

  List<VideoItem> get watchHistory => _readVideoList(_historyKey);

  Future<List<VideoItem>> recordHistory(VideoItem video) async {
    final list = watchHistory
      ..removeWhere((v) => v.id == video.id)
      ..insert(0, video);
    if (list.length > AppConstants.maxHistoryItems) {
      list.removeRange(AppConstants.maxHistoryItems, list.length);
    }
    await _writeVideoList(_historyKey, list);
    return list;
  }

  Future<void> clearHistory() => _box.delete(_historyKey);

  // ----------------------------------------------------------- playlists --

  List<UserPlaylist> get playlists {
    final raw = _box.get(_playlistsKey);
    if (raw is! List) return <UserPlaylist>[];
    final result = <UserPlaylist>[];
    for (final entry in raw) {
      final p = UserPlaylist.fromMap(entry);
      if (p != null) result.add(p);
    }
    return result;
  }

  Future<List<UserPlaylist>> createPlaylist(
    String name, {
    VideoItem? initialVideo,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return playlists;
    final now = DateTime.now().millisecondsSinceEpoch;
    final created = UserPlaylist(
      id: 'pl_$now',
      name: trimmed,
      items: initialVideo == null ? const <VideoItem>[] : <VideoItem>[initialVideo],
      createdAtMs: now,
    );
    final updated = <UserPlaylist>[created, ...playlists];
    await _writePlaylists(updated);
    return updated;
  }

  Future<List<UserPlaylist>> renamePlaylist(String id, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return playlists;
    final updated = <UserPlaylist>[
      for (final p in playlists) p.id == id ? p.copyWith(name: trimmed) : p,
    ];
    await _writePlaylists(updated);
    return updated;
  }

  Future<List<UserPlaylist>> deletePlaylist(String id) async {
    final updated = <UserPlaylist>[
      for (final p in playlists)
        if (p.id != id) p,
    ];
    await _writePlaylists(updated);
    return updated;
  }

  Future<List<UserPlaylist>> toggleVideoInPlaylist(
    String playlistId,
    VideoItem video,
  ) async {
    final updated = <UserPlaylist>[
      for (final p in playlists)
        if (p.id == playlistId)
          p.copyWith(
            items: p.containsVideo(video.id)
                ? <VideoItem>[
                    for (final item in p.items)
                      if (item.id != video.id) item,
                  ]
                : <VideoItem>[...p.items, video],
          )
        else
          p,
    ];
    await _writePlaylists(updated);
    return updated;
  }

  Future<List<UserPlaylist>> removeVideoFromPlaylist(
    String playlistId,
    String videoId,
  ) async {
    final updated = <UserPlaylist>[
      for (final p in playlists)
        if (p.id == playlistId)
          p.copyWith(
            items: <VideoItem>[
              for (final item in p.items)
                if (item.id != videoId) item,
            ],
          )
        else
          p,
    ];
    await _writePlaylists(updated);
    return updated;
  }

  Future<List<UserPlaylist>> reorderPlaylist(
    String playlistId,
    int oldIndex,
    int newIndex,
  ) async {
    final updated = <UserPlaylist>[];
    for (final p in playlists) {
      if (p.id == playlistId &&
          oldIndex >= 0 &&
          oldIndex < p.items.length &&
          newIndex >= 0 &&
          newIndex < p.items.length &&
          oldIndex != newIndex) {
        final copy = List<VideoItem>.of(p.items);
        final moved = copy.removeAt(oldIndex);
        copy.insert(newIndex, moved);
        updated.add(p.copyWith(items: copy));
      } else {
        updated.add(p);
      }
    }
    await _writePlaylists(updated);
    return updated;
  }

  Future<void> _writePlaylists(List<UserPlaylist> list) =>
      _box.put(_playlistsKey, <Map<String, dynamic>>[for (final p in list) p.toMap()]);

  // ----------------------------------------------------------- downloads --

  List<DownloadItem> get downloads {
    final raw = _box.get(_downloadsKey);
    if (raw is! List) return <DownloadItem>[];
    final result = <DownloadItem>[];
    for (final entry in raw) {
      final d = DownloadItem.fromMap(entry);
      if (d != null) result.add(d);
    }
    return result;
  }

  DownloadItem? findDownload(String videoId) {
    for (final d in downloads) {
      if (d.video.id == videoId) return d;
    }
    return null;
  }

  Future<List<DownloadItem>> saveDownload(DownloadItem item) async {
    final updated = <DownloadItem>[
      item,
      for (final d in downloads)
        if (d.video.id != item.video.id) d,
    ];
    await _writeDownloads(updated);
    return updated;
  }

  Future<List<DownloadItem>> removeDownload(String videoId) async {
    final updated = <DownloadItem>[
      for (final d in downloads)
        if (d.video.id != videoId) d,
    ];
    await _writeDownloads(updated);
    return updated;
  }

  Future<void> _writeDownloads(List<DownloadItem> list) =>
      _box.put(_downloadsKey, <Map<String, dynamic>>[for (final d in list) d.toMap()]);

  // ------------------------------------------------ taste personalization --

  /// Builds personalized discovery queries ranked by what the user searches
  /// for, watches, likes, and saves to playlists most frequently.
  List<String> buildPersonalizedQueries({int maxQueries = 5}) {
    final scores = <String, int>{};

    void bump(String raw, int weight) {
      final clean = raw.trim();
      if (clean.length < 2) return;
      scores[clean] = (scores[clean] ?? 0) + weight;
    }

    // Recent searches: strongest explicit intent signal!
    final searches = recentSearches;
    for (var i = 0; i < searches.length && i < 8; i++) {
      bump(searches[i], 8 - (i ~/ 2));
    }

    // History: recent items get extra weight (both channel & short title topic)
    final history = watchHistory;
    for (var i = 0; i < history.length; i++) {
      final recencyBonus = i < 6 ? 4 : (i < 16 ? 2 : 1);
      bump(history[i].channel, recencyBonus * 2);
      if (i < 5) {
        final shortTopic = _compactTitleTopic(history[i].title);
        if (shortTopic.isNotEmpty) {
          bump(shortTopic, 5 - i);
        }
      }
    }

    // Liked videos: strong interest signal
    for (final v in likedVideos) {
      bump(v.channel, 6);
    }

    // Custom playlists: strong interest signal
    for (final pl in playlists) {
      for (final v in pl.items) {
        bump(v.channel, 4);
      }
    }

    if (scores.isEmpty) return const <String>[];

    final ranked = scores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final result = <String>[];
    final seenLower = <String>{};
    for (final entry in ranked) {
      final lower = entry.key.toLowerCase();
      if (seenLower.add(lower)) {
        result.add(entry.key);
        if (result.length >= maxQueries) break;
      }
    }
    return result;
  }

  static String _compactTitleTopic(String title) {
    final cleaned = title
        .replaceAll(RegExp(r'[\(\[\{【][^)\]}】]*[\)\]\}】]'), ' ')
        .replaceAll(RegExp(r'\|.*$'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.length < 3) return '';
    final words = cleaned.split(' ');
    return words.take(4).join(' ');
  }

  // ------------------------------------------------------------ helpers --

  List<VideoItem> _readVideoList(String key) {
    final raw = _box.get(key);
    if (raw is! List) return <VideoItem>[];
    final items = <VideoItem>[];
    for (final entry in raw) {
      final parsed = VideoItem.fromMap(entry);
      if (parsed != null) items.add(parsed);
    }
    return items;
  }

  Future<void> _writeVideoList(String key, List<VideoItem> list) =>
      _box.put(key, <Map<String, dynamic>>[for (final v in list) v.toMap()]);
}
