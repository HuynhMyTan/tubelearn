import 'package:hive_ce_flutter/hive_ce_flutter.dart';

import '../core/constants.dart';
import 'models/video_item.dart';

/// Small key/value store for user preferences, favorites & history (Hive CE).
class PrefsRepository {
  PrefsRepository._(this._box);

  static const String _boxName = 'prefs';
  static const String _qualityKey = 'preferred_quality';
  static const String _recentKey = 'recent_searches';
  static const String _darkModeKey = 'dark_mode';
  static const String _likedKey = 'liked_videos';
  static const String _historyKey = 'watch_history';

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
