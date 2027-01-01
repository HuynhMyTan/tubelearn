import 'package:audio_service/audio_service.dart';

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

  /// 4:3 thumbnail that always exists; used for notification / lock-screen artwork
  /// and high-res Music mode cover art.
  String get artworkUrl => 'https://i.ytimg.com/vi/$id/hqdefault.jpg';

  /// Higher-res 16:9 thumbnail for full-width YouTube feed cards.
  String get feedThumbnailUrl =>
      thumbnailUrl.isNotEmpty ? thumbnailUrl : 'https://i.ytimg.com/vi/$id/hqdefault.jpg';

  Map<String, dynamic> toMap() => <String, dynamic>{
        'id': id,
        'title': title,
        'channel': channel,
        'thumbnailUrl': thumbnailUrl,
        'durationMs': duration?.inMilliseconds,
        'viewCount': viewCount,
        'publishedText': publishedText,
      };

  static VideoItem? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString();
    final title = raw['title']?.toString();
    if (id == null || id.isEmpty || title == null) return null;
    final durationMs = raw['durationMs'];
    final views = raw['viewCount'];
    return VideoItem(
      id: id,
      title: title,
      channel: raw['channel']?.toString() ?? '',
      thumbnailUrl: raw['thumbnailUrl']?.toString() ??
          'https://i.ytimg.com/vi/$id/hqdefault.jpg',
      duration: durationMs is int ? Duration(milliseconds: durationMs) : null,
      viewCount: views is int ? views : 0,
      publishedText: raw['publishedText']?.toString(),
    );
  }

  static VideoItem fromMediaItem(MediaItem item) => VideoItem(
        id: item.id,
        title: item.title,
        channel: item.artist ?? '',
        thumbnailUrl: item.artUri?.toString() ??
            'https://i.ytimg.com/vi/${item.id}/hqdefault.jpg',
        duration: item.duration,
      );
}
