import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

import '../core/constants.dart';
import 'models/stream_models.dart';
import 'models/video_item.dart';

/// One page of results plus the means to fetch the next one.
class VideoPage {
  VideoPage._(this.items, this._source);

  final List<VideoItem> items;
  final yt.VideoSearchList _source;

  /// Returns null when there are no more results.
  Future<VideoPage?> nextPage() async {
    final next = await _source.nextPage();
    if (next == null) return null;
    final mapped = YoutubeService.mapVideos(next);
    if (mapped.isEmpty) return null;
    return VideoPage._(mapped, next);
  }
}

/// Thin wrapper around `youtube_explode_dart`: search, suggestions, home feed
/// and stream resolution. Everything UI-facing is converted to our own models.
class YoutubeService {
  YoutubeService({yt.YoutubeExplode? client}) : _yt = client ?? yt.YoutubeExplode();

  final yt.YoutubeExplode _yt;

  /// Client attempts in order: library default (android sdkless), then fallbacks.
  /// `null` means "let the library choose".
  static final List<yt.YoutubeApiClient?> _clientAttempts = <yt.YoutubeApiClient?>[
    null,
    yt.YoutubeApiClient.androidVr,
    yt.YoutubeApiClient.ios,
  ];

  // ---------------------------------------------------------------- search --

  Future<List<String>> suggestions(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const <String>[];
    try {
      return await _yt.search.getQuerySuggestions(trimmed);
    } catch (_) {
      // Suggestions are a nicety; never surface failures.
      return const <String>[];
    }
  }

  Future<VideoPage> search(String query) async {
    final list = await _yt.search.search(query);
    return VideoPage._(mapVideos(list), list);
  }

  /// Home feed. There is no trending endpoint in `youtube_explode_dart`, so we
  /// run popular queries and fall through to the next one on error / empty result.
  Future<VideoPage> loadHomeFeed() => loadCategoryFeed(AppConstants.feedQueries);

  /// Loads a category or music feed by trying [queries] in order until one
  /// returns non-empty results.
  Future<VideoPage> loadCategoryFeed(List<String> queries) async {
    Object? lastError;
    for (final query in queries) {
      try {
        final page = await search(query);
        if (page.items.isNotEmpty) return page;
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? StateError('The feed returned no videos.');
  }

  static List<VideoItem> mapVideos(Iterable<yt.Video> videos) {
    return <VideoItem>[
      for (final v in videos)
        if (!v.isLive)
          VideoItem(
            id: v.id.value,
            title: v.title,
            channel: v.author,
            thumbnailUrl: v.thumbnails.mediumResUrl,
            duration: v.duration,
            viewCount: v.engagement.viewCount,
            publishedText: v.uploadDateRaw,
          ),
    ];
  }

  // --------------------------------------------------------------- streams --

  Future<ResolvedStreams> resolveStreams(String videoId) async {
    Object? lastError;
    for (final client in _clientAttempts) {
      try {
        final manifest = await _yt.videos.streams.getManifest(
          videoId,
          ytClients: client == null ? null : <yt.YoutubeApiClient>[client],
        );
        final resolved = buildResolvedStreams(
          videoId: videoId,
          manifest: manifest,
          userAgent: userAgentFor(client ?? yt.YoutubeApiClient.androidSdkless),
        );
        if (resolved.isPlayable) return resolved;
        lastError = StateError('No playable streams for $videoId.');
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? StateError('Could not resolve streams for $videoId.');
  }

  static String userAgentFor(yt.YoutubeApiClient client) {
    try {
      final context = client.payload['context'] as Map;
      final clientInfo = context['client'] as Map;
      final agent = clientInfo['userAgent'];
      if (agent is String && agent.isNotEmpty) return agent;
    } catch (_) {
      // fall through
    }
    return AppConstants.fallbackUserAgent;
  }

  /// Turns a stream manifest into quality options (<= 1080p).
  ///
  /// * muxed streams (audio+video, <= 360p) are used as-is;
  /// * otherwise a video-only stream is paired with the best audio stream.
  /// H.264/AAC (mp4) is preferred: it hardware-decodes everywhere, VP9/AV1 often doesn't.
  static ResolvedStreams buildResolvedStreams({
    required String videoId,
    required yt.StreamManifest manifest,
    required String userAgent,
  }) {
    final audio = _bestAudio(manifest.audioOnly);

    final muxedByHeight = <int, yt.VideoStreamInfo>{};
    for (final s in manifest.muxed) {
      _keepBest(muxedByHeight, s);
    }
    final videoOnlyByHeight = <int, yt.VideoStreamInfo>{};
    for (final s in manifest.videoOnly) {
      _keepBest(videoOnlyByHeight, s);
    }

    final heights = <int>{...muxedByHeight.keys, ...videoOnlyByHeight.keys}.toList()
      ..sort((a, b) => b.compareTo(a));

    final options = <QualityOption>[];
    for (final height in heights) {
      final muxed = muxedByHeight[height];
      if (muxed != null) {
        options.add(QualityOption(height: height, videoUrl: muxed.url, muxed: true));
        continue;
      }
      final videoOnly = videoOnlyByHeight[height];
      if (videoOnly != null && audio != null) {
        options.add(
          QualityOption(
            height: height,
            videoUrl: videoOnly.url,
            audioUrl: audio.url,
            muxed: false,
          ),
        );
      }
    }

    return ResolvedStreams(
      videoId: videoId,
      options: options,
      audioOnlyUrl: audio?.url,
      userAgent: userAgent,
    );
  }

  static void _keepBest(Map<int, yt.VideoStreamInfo> target, yt.VideoStreamInfo stream) {
    final height = _heightOf(stream);
    if (height <= 0 || height > AppConstants.maxQualityHeight) return;
    final current = target[height];
    if (current == null || _videoScore(stream) > _videoScore(current)) {
      target[height] = stream;
    }
  }

  static int _videoScore(yt.VideoStreamInfo s) {
    final codec = s.videoCodec.toLowerCase();
    var score = 0;
    if (codec.contains('avc1')) {
      score = 2;
    } else if (codec.contains('vp09') || codec.contains('vp9')) {
      score = 1;
    }
    if (s.container.name == 'mp4') score += 1;
    return score * 1000000000000 + s.bitrate.bitsPerSecond;
  }

  static yt.AudioOnlyStreamInfo? _bestAudio(Iterable<yt.AudioOnlyStreamInfo> streams) {
    yt.AudioOnlyStreamInfo? bestDefault;
    var bestDefaultScore = -1;
    yt.AudioOnlyStreamInfo? bestAny;
    var bestAnyScore = -1;
    for (final s in streams) {
      final score =
          (s.audioCodec.toLowerCase().contains('mp4a') ? 1000000000000 : 0) +
              s.bitrate.bitsPerSecond;
      if (score > bestAnyScore) {
        bestAny = s;
        bestAnyScore = score;
      }
      final track = s.audioTrack;
      if (track != null && !track.audioIsDefault) continue; // prefer original/default track
      if (score > bestDefaultScore) {
        bestDefault = s;
        bestDefaultScore = score;
      }
    }
    return bestDefault ?? bestAny;
  }

  /// Height in "p" units (720 for 1280x720, also for portrait 720x1280).
  /// Anything above 1080p maps to a large number so it is filtered out.
  static int _heightOf(yt.VideoStreamInfo s) {
    final byEnum = switch (s.videoQuality) {
      yt.VideoQuality.unknown => 0,
      yt.VideoQuality.low144 => 144,
      yt.VideoQuality.low240 => 240,
      yt.VideoQuality.medium360 => 360,
      yt.VideoQuality.medium480 => 480,
      yt.VideoQuality.high720 => 720,
      yt.VideoQuality.high1080 => 1080,
      _ => 9999,
    };
    if (byEnum > 0) return byEnum;

    final res = s.videoResolution;
    final shortSide = res.width < res.height ? res.width : res.height;
    for (final h in const <int>[1080, 720, 480, 360, 240, 144]) {
      if (shortSide >= h * 0.95) return shortSide > 1100 ? 9999 : h;
    }
    return 0;
  }

  void dispose() => _yt.close();
}
