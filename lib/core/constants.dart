class FeedCategory {
  const FeedCategory({required this.label, required this.queries});

  final String label;
  final List<String> queries;
}

abstract final class AppConstants {
  static const String appName = 'HmtYT';

  /// Quality used on first launch: best available up to this height.
  static const int defaultMaxHeight = 720;

  /// Highest quality we expose in the selector.
  static const int maxQualityHeight = 1080;

  /// Supported playback speeds.
  static const List<double> playbackSpeeds = <double>[
    0.5,
    0.75,
    1.0,
    1.25,
    1.5,
    1.75,
    2.0,
  ];

  /// `youtube_explode_dart` has no "trending" endpoint, so feeds are built
  /// from ordered fallback queries until one returns results.
  static const List<String> feedQueries = <String>[
    'trending videos today',
    'popular music this week',
    'most viewed videos',
    'popular videos',
  ];

  static const List<FeedCategory> homeCategories = <FeedCategory>[
    FeedCategory(label: 'For You', queries: feedQueries),
    FeedCategory(
      label: 'Music',
      queries: <String>['official music video 2026', 'top music hits', 'popular songs'],
    ),
    FeedCategory(
      label: 'V-Pop',
      queries: <String>['nhac tre viet nam hot', 'vpop official mv', 'nhac viet chill'],
    ),
    FeedCategory(
      label: 'Lo-fi & Chill',
      queries: <String>['lofi hip hop chill mix', 'chill beats study music'],
    ),
    FeedCategory(
      label: 'Gaming',
      queries: <String>['trending gaming videos', 'best gameplay highlights'],
    ),
    FeedCategory(
      label: 'Podcasts',
      queries: <String>['popular podcast full episode', 'podcast vietnam'],
    ),
    FeedCategory(
      label: 'Tech',
      queries: <String>['tech review smartphone 2026', 'latest tech news'],
    ),
  ];

  static const List<FeedCategory> musicCategories = <FeedCategory>[
    FeedCategory(
      label: 'Top Hits',
      queries: <String>['top hits music playlist 2026', 'popular music videos', 'official music video'],
    ),
    FeedCategory(
      label: 'V-Pop Chill',
      queries: <String>['nhac viet chill nhe nhang', 'nhac tre remix hot', 'vpop ballad hay'],
    ),
    FeedCategory(
      label: 'Lo-fi Beats',
      queries: <String>['lofi beats to relax study', 'chillhop lofi mix'],
    ),
    FeedCategory(
      label: 'Acoustic',
      queries: <String>['acoustic guitar covers', 'acoustic chill playlist'],
    ),
    FeedCategory(
      label: 'US-UK',
      queries: <String>['us uk top hits official video', 'pop hits playlist'],
    ),
    FeedCategory(
      label: 'K-Pop',
      queries: <String>['kpop official mv 2026', 'kpop hits playlist'],
    ),
    FeedCategory(
      label: 'EDM & Focus',
      queries: <String>['deep focus electronic music', 'melodic edm mix'],
    ),
  ];

  /// Used when a client payload does not expose its own user agent.
  static const String fallbackUserAgent =
      'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip';

  static const String notificationChannelId = 'dev.learn.tubelearn.playback';
  static const String notificationChannelName = 'HmtYT Playback';

  static const int maxRecentSearches = 15;
  static const int maxHistoryItems = 50;
}
