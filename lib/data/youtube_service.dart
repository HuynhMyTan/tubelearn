import 'dart:async';

import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

import '../core/constants.dart';
import 'models/stream_models.dart';
import 'models/video_details.dart';
import 'models/video_item.dart';

class _CachedStreams {
  const _CachedStreams(this.streams, this.expiresAt);

  final ResolvedStreams streams;
  final DateTime expiresAt;

  bool get isFresh => DateTime.now().isBefore(expiresAt);
}

/// One page of results plus the means to fetch the next one.
class VideoPage {
  VideoPage._(this.items, this._source);

  final List<VideoItem> items;
  final yt.VideoSearchList? _source;

  bool get canLoadMore => _source != null;

  /// Returns null when there are no more results.
  Future<VideoPage?> nextPage() async {
    final src = _source;
    if (src == null) return null;
    final next = await src.nextPage();
    if (next == null) return null;
    final mapped = YoutubeService.mapVideos(next);
    if (mapped.isEmpty) return null;
    return VideoPage._(mapped, next);
  }
}

/// Wrapper around `youtube_explode_dart`: fast cached/prefetched stream
/// resolution, expanded YouTube-style search, personalized feeds, and diverse
/// related video / music discovery.
class YoutubeService {
  YoutubeService({yt.YoutubeExplode? client}) : _yt = client ?? yt.YoutubeExplode();

  final yt.YoutubeExplode _yt;

  /// In-memory resolved stream URL cache (TTL 25 min) + in-flight deduplication
  /// so prefetched or revisited videos open with ~0ms resolution latency.
  final Map<String, _CachedStreams> _streamCache = <String, _CachedStreams>{};
  final Map<String, Future<ResolvedStreams>> _inFlightStreams =
      <String, Future<ResolvedStreams>>{};

  static const Duration _cacheTtl = Duration(minutes: 25);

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
      return const <String>[];
    }
  }

  Future<VideoPage> search(String query) async {
    final list = await _yt.search.search(query);
    return VideoPage._(mapVideos(list), list);
  }

  /// YouTube-style expanded search: combines exact search matches with broader
  /// related suggestions / discovery videos so users get a rich, diverse list
  /// instead of only literal keyword matches.
  Future<VideoPage> searchExpanded(
    String query, {
    List<String> userTaste = const <String>[],
  }) async {
    final primaryFuture = _yt.search.search(query);
    final suggestionsFuture = suggestions(query);

    final primaryList = await primaryFuture;
    final primaryItems = mapVideos(primaryList);

    // Pick 1–2 distinct related suggestion queries to broaden discovery.
    final suggs = await suggestionsFuture;
    final lowerQuery = query.toLowerCase().trim();
    final expansionQueries = <String>[];
    for (final s in suggs) {
      final ls = s.toLowerCase().trim();
      if (ls != lowerQuery && ls.length > lowerQuery.length + 2) {
        expansionQueries.add(s);
        if (expansionQueries.length >= 2) break;
      }
    }
    if (expansionQueries.isEmpty) {
      expansionQueries.add('$query mix');
    }

    final extraBuckets = await Future.wait<List<VideoItem>>(
      <Future<List<VideoItem>>>[
        for (final q in expansionQueries) _safeSearchItems(q),
        if (userTaste.isNotEmpty) _safeSearchItems('$query ${userTaste.first}'),
      ],
    );

    final merged = <VideoItem>[];
    final seenIds = <String>{};
    // Keep top primary results first so exact intent stays at the top.
    for (final item in primaryItems.take(10)) {
      if (seenIds.add(item.id)) merged.add(item);
    }

    // Interleave remaining primary items with diverse expanded discovery items.
    final tailBuckets = <List<VideoItem>>[
      primaryItems.skip(10).toList(),
      ...extraBuckets,
    ];
    final diverseExtras = interleaveDiverse(
      tailBuckets,
      excludeIds: seenIds,
      maxPerChannel: 3,
      maxTotal: 35,
    );
    merged.addAll(diverseExtras);

    return VideoPage._(merged, primaryList);
  }

  /// Home feed: if [tasteQueries] are available from the user's watch history,
  /// likes, playlists, and searches, builds a personalized YouTube-style feed
  /// blending their favorite channels/topics with fresh discovery!
  Future<VideoPage> loadHomeFeed({
    List<String> tasteQueries = const <String>[],
    Set<String> recentlyWatchedIds = const <String>{},
  }) async {
    if (tasteQueries.isNotEmpty) {
      final queries = <String>[
        for (final t in tasteQueries.take(3)) t,
        '${tasteQueries.first} mix',
      ];
      final buckets = await Future.wait<List<VideoItem>>(
        <Future<List<VideoItem>>>[for (final q in queries) _safeSearchItems(q)],
      );
      final personalized = interleaveDiverse(
        buckets,
        excludeIds: recentlyWatchedIds,
        maxPerChannel: 3,
        maxTotal: 30,
      );
      if (personalized.length >= 6) {
        return VideoPage._(personalized, null);
      }
    }
    return loadCategoryFeed(AppConstants.feedQueries);
  }

  /// Loads a category or music feed by trying [queries] in order until one
  /// returns non-empty results (and blends a second query for richer variety).
  Future<VideoPage> loadCategoryFeed(List<String> queries) async {
    Object? lastError;
    if (queries.length >= 2) {
      try {
        final results = await Future.wait<List<VideoItem>>(<Future<List<VideoItem>>>[
          _safeSearchItems(queries[0]),
          _safeSearchItems(queries[1]),
        ]);
        final combined = interleaveDiverse(
          results,
          maxPerChannel: 3,
          maxTotal: 30,
        );
        if (combined.isNotEmpty) {
          return VideoPage._(combined, null);
        }
      } catch (e) {
        lastError = e;
      }
    }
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

  Future<List<VideoItem>> _safeSearchItems(String query) async {
    try {
      final list = await _yt.search.search(query);
      return mapVideos(list);
    } catch (_) {
      return const <VideoItem>[];
    }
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

  // --------------------------------------------------- details & discovery --

  /// Fetches full video metadata, **rich diverse related videos/music** (20–30
  /// distinct items, avoiding duplicate copies of the same song), and comments.
  Future<VideoDetails> loadVideoDetails(
    String videoId, {
    List<String> userTaste = const <String>[],
  }) async {
    final video = await _yt.videos.get(videoId);
    final item = VideoItem(
      id: video.id.value,
      title: video.title,
      channel: video.author,
      thumbnailUrl: video.thumbnails.mediumResUrl,
      duration: video.duration,
      viewCount: video.engagement.viewCount,
      publishedText: video.uploadDateRaw,
    );

    final isMusic = _looksLikeMusic(video);
    final discoveryQueries = _buildDiscoveryQueries(
      video: video,
      isMusic: isMusic,
      userTaste: userTaste,
    );

    // Run native related, diverse discovery searches, and comments IN PARALLEL!
    final nativeRelatedFuture = _safeRelatedVideos(video);
    final searchBucketsFuture = Future.wait<List<VideoItem>>(
      <Future<List<VideoItem>>>[
        for (final q in discoveryQueries) _safeSearchItems(q),
      ],
    );
    final commentsFuture = _safeComments(video);

    final nativeRelated = await nativeRelatedFuture;
    final searchBuckets = await searchBucketsFuture;
    final commentsResult = await commentsFuture;

    // Filter out duplicates of the SAME song/video and cap per-channel spam.
    final currentSig = normalizeSongTitle(video.title);
    final diverseRelated = interleaveDiverse(
      <List<VideoItem>>[nativeRelated, ...searchBuckets],
      excludeIds: <String>{videoId},
      excludeTitleSignature: currentSig,
      maxPerChannel: isMusic ? 3 : 2,
      maxTotal: 30,
    );

    return VideoDetails(
      video: item,
      description: video.description,
      likeCount: video.engagement.likeCount,
      related: diverseRelated,
      comments: commentsResult.comments,
      totalComments: commentsResult.total,
    );
  }

  Future<List<VideoItem>> _safeRelatedVideos(yt.Video video) async {
    try {
      final rel = await _yt.videos.getRelatedVideos(video);
      if (rel != null && rel.isNotEmpty) {
        return mapVideos(rel);
      }
    } catch (_) {
      // Fall through to discovery searches.
    }
    return const <VideoItem>[];
  }

  Future<({List<VideoComment> comments, int total})> _safeComments(
    yt.Video video,
  ) async {
    try {
      // ignore: deprecated_member_use
      final list = await _yt.videos.comments.getComments(video);
      if (list != null) {
        final comments = <VideoComment>[
          for (final c in list.take(30))
            VideoComment(
              author: c.author,
              text: c.text,
              publishedTime: c.publishedTime,
              likeCount: c.likeCount,
              isHearted: c.isHearted,
            ),
        ];
        final total = list.totalLength > 0 ? list.totalLength : comments.length;
        return (comments: comments, total: total);
      }
    } catch (_) {
      // Comments disabled or unavailable.
    }
    return (comments: const <VideoComment>[], total: 0);
  }

  static bool _looksLikeMusic(yt.Video video) {
    final combined = '${video.title} ${video.author}'.toLowerCase();
    const hints = <String>[
      'official mv',
      'music video',
      'official audio',
      'lyrics',
      'lyric',
      'remix',
      'acoustic',
      'ballad',
      'lofi',
      'lo-fi',
      'vpop',
      'kpop',
      'nhac',
      'nhạc',
      'vevo',
      'records',
      'music',
      'topic',
      'playlist',
      'mashup',
      'cover',
      'ost',
      'feat.',
      'ft.',
    ];
    if (hints.any(combined.contains)) return true;
    final dur = video.duration;
    return dur != null &&
        dur >= const Duration(minutes: 2) &&
        dur <= const Duration(minutes: 7) &&
        video.musicData.isNotEmpty;
  }

  static List<String> _buildDiscoveryQueries({
    required yt.Video video,
    required bool isMusic,
    required List<String> userTaste,
  }) {
    final queries = <String>[];
    final author = video.author
        .replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '')
        .trim();

    if (isMusic) {
      if (author.isNotEmpty) {
        queries.add('$author top songs official');
      }
      final isVietnamese = _looksVietnamese('${video.title} $author');
      queries.add(
        isVietnamese
            ? 'nhạc việt hay tuyển chọn chill 2026'
            : 'popular music mix hits 2026',
      );
      if (userTaste.isNotEmpty) {
        queries.add('${userTaste.first} music');
      }
    } else {
      if (author.isNotEmpty) {
        queries.add('$author latest videos');
      }
      final topic = _extractTopicKeywords(video.title);
      if (topic.isNotEmpty) {
        queries.add(topic);
      }
      if (userTaste.isNotEmpty) {
        queries.add(userTaste.first);
      }
    }
    return queries.take(3).toList();
  }

  static bool _looksVietnamese(String text) {
    return RegExp(
      r'[ăâđêôơưàáảãạằắẳẵặầấẩẫậèéẻẽẹềếểễệìíỉĩịòóỏõọồốổỗộờớởỡợùúủũụừứửữựỳýỷỹỵ]',
      caseSensitive: false,
    ).hasMatch(text);
  }

  static String _extractTopicKeywords(String title) {
    final cleaned = normalizeSongTitle(title);
    final words = cleaned.split(' ').where((w) => w.length >= 3).take(4).toList();
    return words.join(' ');
  }

  /// Normalizes a song/video title by removing MV/Lyrics/Remix/HD tags so
  /// near-identical uploads of the same track can be detected and deduplicated.
  static String normalizeSongTitle(String title) {
    var s = title.toLowerCase();
    // Strip bracketed tags like (Official MV), [Lyrics], 【Vietsub】
    s = s.replaceAll(RegExp(r'[\(\[\{【][^)\]}】]*[\)\]\}】]'), ' ');
    // Strip common noise words
    s = s.replaceAll(
      RegExp(
        r'\b(official|music|video|mv|audio|lyrics|lyric|vietsub|karaoke|remix|cover|live|slowed|reverb|sped|up|hd|4k|full|version|ver|prod|ft|feat)\b',
      ),
      ' ',
    );
    s = s.replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return s;
  }

  /// Interleaves multiple result lists while deduplicating by video ID,
  /// filtering out near-duplicate titles of the current track, and capping
  /// items per channel so results stay genuinely diverse like YouTube.
  static List<VideoItem> interleaveDiverse(
    List<List<VideoItem>> buckets, {
    Set<String> excludeIds = const <String>{},
    String? excludeTitleSignature,
    int maxPerChannel = 2,
    int maxTotal = 25,
  }) {
    final result = <VideoItem>[];
    final seenIds = <String>{...excludeIds};
    final seenSignatures = <String>{
      if (excludeTitleSignature != null && excludeTitleSignature.length >= 6)
        excludeTitleSignature,
    };
    final channelCounts = <String, int>{};

    var maxLen = 0;
    for (final b in buckets) {
      if (b.length > maxLen) maxLen = b.length;
    }

    for (var row = 0; row < maxLen && result.length < maxTotal; row++) {
      for (final bucket in buckets) {
        if (result.length >= maxTotal) break;
        if (row >= bucket.length) continue;
        final v = bucket[row];
        if (!seenIds.add(v.id)) continue;

        final sig = normalizeSongTitle(v.title);
        if (sig.length >= 6) {
          final isDuplicateSong = seenSignatures.any(
            (existing) =>
                existing == sig ||
                (existing.length >= 10 &&
                    sig.length >= 10 &&
                    (existing.contains(sig) || sig.contains(existing))),
          );
          if (isDuplicateSong) continue;
          seenSignatures.add(sig);
        }

        final chKey = v.channel.toLowerCase().trim();
        final chCount = channelCounts[chKey] ?? 0;
        if (chKey.isNotEmpty && chCount >= maxPerChannel) continue;
        channelCounts[chKey] = chCount + 1;

        result.add(v);
      }
    }

    return result;
  }

  // --------------------------------------------------------------- streams --

  /// Silently resolves and caches stream URLs for upcoming videos in the
  /// background so switching tracks feels instantaneous.
  void prefetchStreams(Iterable<String> videoIds) {
    var count = 0;
    for (final id in videoIds) {
      if (count >= 3) break;
      final cached = _streamCache[id];
      if (cached != null && cached.isFresh) continue;
      if (_inFlightStreams.containsKey(id)) continue;
      count++;
      unawaited(
        resolveStreams(id).then<void>((_) {}, onError: (Object _) {}),
      );
    }
  }

  Future<ResolvedStreams> resolveStreams(String videoId) {
    final cached = _streamCache[videoId];
    if (cached != null && cached.isFresh) {
      return Future<ResolvedStreams>.value(cached.streams);
    }
    final existing = _inFlightStreams[videoId];
    if (existing != null) return existing;

    final future = _fetchStreamsFast(videoId).then((resolved) {
      _rememberStream(videoId, resolved);
      return resolved;
    }).whenComplete(() {
      _inFlightStreams.remove(videoId);
    });
    _inFlightStreams[videoId] = future;
    return future;
  }

  /// Fast stream resolution: skips the ~800KB HTML watch page first
  /// (`requireWatchPage: false`), cutting startup time by 2–4 seconds, and
  /// falls back to `requireWatchPage: true` only if needed.
  Future<ResolvedStreams> _fetchStreamsFast(String videoId) async {
    Object? lastError;

    // Pass 1 (FAST): skip HTML watch page for mobile InnerTube clients
    for (final client in _clientAttempts) {
      try {
        final manifest = await _yt.videos.streams.getManifest(
          videoId,
          ytClients: client == null ? null : <yt.YoutubeApiClient>[client],
          requireWatchPage: false,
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

    // Pass 2 (FALLBACK): allow watch page if fast path failed
    for (final client in _clientAttempts) {
      try {
        final manifest = await _yt.videos.streams.getManifest(
          videoId,
          ytClients: client == null ? null : <yt.YoutubeApiClient>[client],
          requireWatchPage: true,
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

  void _rememberStream(String videoId, ResolvedStreams resolved) {
    if (_streamCache.length >= 40) {
      _streamCache.remove(_streamCache.keys.first);
    }
    _streamCache[videoId] = _CachedStreams(
      resolved,
      DateTime.now().add(_cacheTtl),
    );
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

  /// Turns a stream manifest into quality options (<= 1080p) plus a PiP URL.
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

    // Best single-URL video+audio stream for native iOS AVPlayer PiP:
    // prefer HLS m3u8 (adaptive HD) -> highest muxed MP4.
    Uri? pipUrl;
    if (manifest.hls.isNotEmpty) {
      pipUrl = manifest.hls.first.url;
    } else if (muxedByHeight.isNotEmpty) {
      final bestMuxedHeight = muxedByHeight.keys.reduce((a, b) => a > b ? a : b);
      pipUrl = muxedByHeight[bestMuxedHeight]?.url;
    }

    return ResolvedStreams(
      videoId: videoId,
      options: options,
      audioOnlyUrl: audio?.url,
      pipUrl: pipUrl,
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
      if (track != null && !track.audioIsDefault) continue;
      if (score > bestDefaultScore) {
        bestDefault = s;
        bestDefaultScore = score;
      }
    }
    return bestDefault ?? bestAny;
  }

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
