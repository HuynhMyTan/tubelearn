abstract final class AppConstants {
  /// Quality used on first launch: best available up to this height.
  static const int defaultMaxHeight = 720;

  /// Highest quality we expose in the selector.
  static const int maxQualityHeight = 1080;

  /// `youtube_explode_dart` has no "trending" endpoint, so the home feed is built
  /// from these queries. They are tried in order until one returns results,
  /// which also gives us a graceful fallback if search parsing ever breaks for one.
  static const List<String> feedQueries = <String>[
    'trending videos today',
    'popular music this week',
    'most viewed videos',
    'popular videos',
  ];

  /// Used when a client payload does not expose its own user agent.
  static const String fallbackUserAgent =
      'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip';

  static const String notificationChannelId = 'dev.learn.tubelearn.playback';
  static const String notificationChannelName = 'Playback';

  static const int maxRecentSearches = 15;
}
