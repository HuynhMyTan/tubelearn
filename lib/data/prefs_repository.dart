import 'package:hive_ce_flutter/hive_ce_flutter.dart';

import '../core/constants.dart';

/// Small key/value store for user preferences (Hive CE).
class PrefsRepository {
  PrefsRepository._(this._box);

  static const String _boxName = 'prefs';
  static const String _qualityKey = 'preferred_quality';
  static const String _recentKey = 'recent_searches';

  final Box<dynamic> _box;

  static Future<PrefsRepository> open() async {
    await Hive.initFlutter();
    final box = await Hive.openBox<dynamic>(_boxName);
    return PrefsRepository._(box);
  }

  /// Last quality (height in pixels) the user picked, or null on first launch.
  int? get preferredQuality {
    final value = _box.get(_qualityKey);
    return value is int ? value : null;
  }

  Future<void> setPreferredQuality(int height) => _box.put(_qualityKey, height);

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
}
