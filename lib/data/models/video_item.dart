/// Lightweight, UI-facing description of a video (independent of any extractor package).
class VideoItem {
  const VideoItem({
    required this.id,
    required this.title,
    required this.channel,
    required this.thumbnailUrl,
    this.duration,
    this.viewCount = 0,
    this.publishedText,
  });

  final String id;
  final String title;
  final String channel;
  final String thumbnailUrl;
  final Duration? duration;
  final int viewCount;

  /// Relative date as reported by search, e.g. "3 days ago". May be null.
  final String? publishedText;

  /// 4:3 thumbnail that always exists; used for notification / lock-screen artwork.
  String get artworkUrl => 'https://i.ytimg.com/vi/$id/hqdefault.jpg';
}
