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

/// Fast, resilient YouTube service:
/// * Parallel client racing for fastest-possible stream startup & auto-failover
/// * In-memory stream cache (25m) + in-flight deduplication + background prefetch
/// * Native iOS HLS/MP4 stream resolution for reliable iPhone PiP
/// * Rich, diverse Official-MV-first related discovery (filtering out remixes
///   and long compilation mixes unless the user explicitly asked for them)
class YoutubeService {
  YoutubeService({yt.YoutubeExplode? client}) : _yt = client ?? yt.YoutubeExplode();

  final yt.YoutubeExplode _yt;

  final Map<String, _CachedStreams> _streamCache = <String, _CachedStreams>{};
  final Map<String, Future<ResolvedStreams>> _inFlightStreams =
      <String, Future<ResolvedStreams>>{};
  final Map<String, VideoDetails> _detailsCache = <String, VideoDetails>{};
  final Map<String, int> _genreCursors = <String, int>{};
  final List<String> _recentlyShownRelatedIds = <String>[];

  static const Duration _cacheTtl = Duration(minutes: 25);

  /// Keywords indicating a remix / compilation / cover / karaoke upload that
  /// should NOT pollute single-track Official MV recommendations unless the
  /// user's own query or currently playing track explicitly includes them.
  static const List<String> _compilationOrRemixKeywords = <String>[
    'remix',
    'nonstop',
    'tuyển chọn',
    'tuyen chon',
    'tổng hợp',
    'tong hop',
    'liên khúc',
    'lien khuc',
    'mashup',
    'karaoke',
    'instrumental',
    'slowed',
    'reverb',
    'sped up',
    'nightcore',
    '1 hour',
    '1 giờ',
    '1 gio',
    'full album',
    'top 10',
    'top 20',
    'top 30',
    'top 50',
    'playlist',
    'nhạc tuyển',
    'nhac tuyen',
    'ballad buồn',
    'nhạc ballad tổng hợp',
  ];

  // ---------------------------------------------------------------- search --

  Future<List<String>> suggestions(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const <String>[];
    try {
      return await _yt.search
          .getQuerySuggestions(trimmed)
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      return const <String>[];
    }
  }

  Future<VideoPage> search(String query) async {
    final list = await _yt.search.search(query);
    return VideoPage._(mapVideos(list), list);
  }

  /// YouTube-style expanded search: puts exact matches at the top and seamlessly
  /// expands with rich related official videos & discovery results below.
  Future<VideoPage> searchExpanded(
    String query, {
    List<String> userTaste = const <String>[],
  }) async {
    final primaryFuture = _yt.search.search(query);
    final suggestionsFuture = suggestions(query);

    final primaryList = await primaryFuture;
    final primaryItems = mapVideos(primaryList);

    final allowRemixOrMix = _explicitlyRequestsRemixOrMix(query);
    final suggs = await suggestionsFuture;
    final lowerQuery = query.toLowerCase().trim();
    final expansionQueries = <String>[];
    for (final s in suggs) {
      final ls = s.toLowerCase().trim();
      if (ls == lowerQuery) continue;
      if (!allowRemixOrMix && _isRemixOrCompilationTitle(ls)) continue;
      if (ls.length > lowerQuery.length + 2) {
        expansionQueries.add(s);
        if (expansionQueries.length >= 2) break;
      }
    }
    if (expansionQueries.isEmpty) {
      expansionQueries.add('$query official music video');
    }

    // Also pull from top matched artist/channel to mirror YouTube's broad search feed
    final topArtist = primaryItems.isNotEmpty
        ? _cleanArtistName(primaryItems.first.channel)
        : '';
    if (topArtist.isNotEmpty &&
        !lowerQuery.contains(topArtist.toLowerCase())) {
      expansionQueries.add('$topArtist official');
    }

    final extraBuckets = await Future.wait<List<VideoItem>>(
      <Future<List<VideoItem>>>[
        for (final q in expansionQueries.take(3)) _safeSearchItems(q),
        if (userTaste.isNotEmpty) _safeSearchItems('${userTaste.first} official'),
      ],
    );

    final merged = <VideoItem>[];
    final seenIds = <String>{};
    for (final item in primaryItems.take(12)) {
      if (seenIds.add(item.id)) merged.add(item);
    }

    final diverseExtras = interleaveDiverse(
      <List<VideoItem>>[primaryItems.skip(12).toList(), ...extraBuckets],
      excludeIds: seenIds,
      maxPerChannel: 1,
      maxTotal: 35,
      filterOutRemixesAndMixes: !allowRemixOrMix,
      preferOfficialMvs: !allowRemixOrMix,
    );
    merged.addAll(diverseExtras);

    return VideoPage._(merged, primaryList);
  }

  /// Personalized YouTube-style Home feed ("For You") blending the user's recent
  /// searches, watch history, liked videos, and broad fresh discovery.
  Future<VideoPage> loadHomeFeed({
    List<String> tasteQueries = const <String>[],
    Set<String> recentlyWatchedIds = const <String>{},
  }) async {
    if (tasteQueries.isNotEmpty) {
      final queries = <String>[
        for (final t in tasteQueries.take(3)) t,
        if (tasteQueries.isNotEmpty) '${tasteQueries.first} official music video',
      ];
      final buckets = await Future.wait<List<VideoItem>>(
        <Future<List<VideoItem>>>[
          for (final q in queries.take(4)) _safeSearchItems(q),
        ],
      );
      final personalized = interleaveDiverse(
        buckets,
        excludeIds: recentlyWatchedIds,
        maxPerChannel: 2,
        maxTotal: 30,
        filterOutRemixesAndMixes: false,
      );
      if (personalized.length >= 6) {
        return VideoPage._(personalized, null);
      }
    }
    return loadCategoryFeed(
      AppConstants.feedQueries,
      tasteQueries: tasteQueries,
      recentlyWatchedIds: recentlyWatchedIds,
    );
  }

  /// Loads any category feed (Home tabs or Music mood tabs), blending the
  /// category's topic with the user's personal searches and listening history.
  Future<VideoPage> loadCategoryFeed(
    List<String> queries, {
    String? categoryHint,
    List<String> tasteQueries = const <String>[],
    Set<String> recentlyWatchedIds = const <String>{},
  }) async {
    Object? lastError;
    final blendedQueries = <String>[];
    if (queries.isNotEmpty) blendedQueries.add(queries[0]);
    if (tasteQueries.isNotEmpty) {
      final hint = (categoryHint ?? '').trim();
      final topTaste = tasteQueries.first.trim();
      if (hint.isNotEmpty &&
          hint.toLowerCase() != 'for you' &&
          !topTaste.toLowerCase().contains(hint.toLowerCase())) {
        blendedQueries.add('$topTaste $hint');
      } else {
        blendedQueries.add(topTaste);
      }
    }
    if (queries.length >= 2) blendedQueries.add(queries[1]);
    if (tasteQueries.length >= 2) {
      blendedQueries.add(tasteQueries[1]);
    }

    if (blendedQueries.length >= 2) {
      try {
        final results = await Future.wait<List<VideoItem>>(<Future<List<VideoItem>>>[
          for (final q in blendedQueries.take(3)) _safeSearchItems(q),
        ]);
        final combined = interleaveDiverse(
          results,
          excludeIds: recentlyWatchedIds,
          maxPerChannel: 2,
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

  Future<List<VideoItem>> _safeSearchItems(
    String query, {
    bool fetchSecondPage = false,
  }) async {
    try {
      final list = await _yt.search
          .search(query)
          .timeout(const Duration(seconds: 7));
      if (fetchSecondPage) {
        try {
          final page2 = await list.nextPage().timeout(const Duration(seconds: 5));
          if (page2 != null && page2.isNotEmpty) {
            return mapVideos(page2);
          }
        } catch (_) {
          // Fall back to page 1.
        }
      }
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

  void invalidateVideoDetails(String videoId) {
    _detailsCache.remove(videoId);
  }

  /// Resiliently fetches video metadata, comments, and **20–30 rich related
  /// videos/songs**. Results are cached in memory so minimizing the player to
  /// Home and returning NEVER reloads the recommended list below the video.
  Future<VideoDetails> loadVideoDetails(
    String videoId, {
    String fallbackTitle = '',
    String fallbackChannel = '',
    Duration? fallbackDuration,
    List<String> userTaste = const <String>[],
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh) {
      final cached = _detailsCache[videoId];
      if (cached != null && cached.related.isNotEmpty) {
        return cached;
      }
    } else {
      _detailsCache.remove(videoId);
    }
    // 1. Try fetching watch page metadata (non-fatal if YouTube changes HTML!)
    yt.Video? ytVideo;
    try {
      ytVideo = await _yt.videos
          .get(videoId)
          .timeout(const Duration(seconds: 6));
    } catch (_) {
      ytVideo = null;
    }

    final title =
        (ytVideo != null && ytVideo.title.isNotEmpty) ? ytVideo.title : fallbackTitle;
    final channel = (ytVideo != null && ytVideo.author.isNotEmpty)
        ? ytVideo.author
        : fallbackChannel;
    final duration = ytVideo?.duration ?? fallbackDuration;

    final item = VideoItem(
      id: videoId,
      title: title,
      channel: channel,
      thumbnailUrl: ytVideo?.thumbnails.mediumResUrl ??
          'https://i.ytimg.com/vi/$videoId/mqdefault.jpg',
      duration: duration,
      viewCount: ytVideo?.engagement.viewCount ?? 0,
      publishedText: ytVideo?.uploadDateRaw,
    );

    final isMusic = _looksLikeMusicText(title, channel, duration);
    final allowRemixOrMix = _explicitlyRequestsRemixOrMix(title);
    final genre = isMusic ? detectMusicGenre(title, channel, userTaste) : 'video';
    final cursor = _genreCursors[genre] ?? 0;
    final poolLen = (_genreQueryPools[genre]?.length ?? 8).clamp(1, 100);
    final useSecondPage = isMusic && ((cursor ~/ poolLen) % 2 == 1);
    _genreCursors[genre] = cursor + 3;

    final discoveryQueries = buildDiscoveryQueries(
      title: title,
      channel: channel,
      isMusic: isMusic,
      userTaste: userTaste,
      cursor: cursor,
    );

    // 2. Run native related, fresh genre Official MV discovery, and comments IN PARALLEL
    final nativeRelatedFuture = ytVideo == null
        ? Future<List<VideoItem>>.value(const <VideoItem>[])
        : _safeRelatedVideos(ytVideo);
    final searchBucketsFuture = Future.wait<List<VideoItem>>(
      <Future<List<VideoItem>>>[
        for (var i = 0; i < discoveryQueries.length; i++)
          _safeSearchItems(
            discoveryQueries[i],
            fetchSecondPage: useSecondPage && i < 2,
          ),
      ],
    );
    final commentsFuture = ytVideo == null
        ? Future<({List<VideoComment> comments, int total})>.value(
            (comments: const <VideoComment>[], total: 0),
          )
        : _safeComments(ytVideo);

    final nativeRelated = await nativeRelatedFuture;
    final searchBuckets = await searchBucketsFuture;
    final commentsResult = await commentsFuture;

    final currentSig = normalizeSongTitle(title);

    // Pass 1: genuinely FRESH multi-artist Official MVs (skipping videos that
    // were just shown under previous tracks + max 1 song per channel!)
    final buckets = isMusic
        ? <List<VideoItem>>[...searchBuckets, nativeRelated]
        : <List<VideoItem>>[nativeRelated, ...searchBuckets];

    final freshExcludeIds = <String>{videoId, ..._recentlyShownRelatedIds};
    var diverseRelated = interleaveDiverse(
      buckets,
      excludeIds: freshExcludeIds,
      excludeTitleSignature: currentSig,
      maxPerChannel: isMusic ? 1 : 2,
      maxTotal: 30,
      filterOutRemixesAndMixes: isMusic && !allowRemixOrMix,
      preferOfficialMvs: isMusic && !allowRemixOrMix,
    );

    // Pass 2: if fresh exclusion left fewer than 16 items, top up from unseen-in-list items
    if (diverseRelated.length < 16) {
      final topUp = interleaveDiverse(
        buckets,
        excludeIds: <String>{videoId, for (final v in diverseRelated) v.id},
        excludeTitleSignature: currentSig,
        maxPerChannel: isMusic ? 1 : 2,
        maxTotal: 26 - diverseRelated.length,
        filterOutRemixesAndMixes: isMusic && !allowRemixOrMix,
        preferOfficialMvs: isMusic && !allowRemixOrMix,
      );
      diverseRelated = <VideoItem>[...diverseRelated, ...topUp];
    }

    // Pass 3: safety fallback if strict 1-per-channel filter returned very few items
    if (diverseRelated.length < 10) {
      final relaxed = interleaveDiverse(
        buckets,
        excludeIds: <String>{videoId, for (final v in diverseRelated) v.id},
        excludeTitleSignature: currentSig,
        maxPerChannel: 2,
        maxTotal: 25 - diverseRelated.length,
        filterOutRemixesAndMixes: false,
      );
      diverseRelated = <VideoItem>[...diverseRelated, ...relaxed];
    }

    // Remember shown IDs so the NEXT song gets a genuinely new set of Official MVs!
    for (final v in diverseRelated.take(20)) {
      _recentlyShownRelatedIds.remove(v.id);
      _recentlyShownRelatedIds.add(v.id);
    }
    if (_recentlyShownRelatedIds.length > 90) {
      _recentlyShownRelatedIds.removeRange(0, _recentlyShownRelatedIds.length - 90);
    }

    final details = VideoDetails(
      video: item,
      description: ytVideo?.description ?? '',
      likeCount: ytVideo?.engagement.likeCount,
      related: diverseRelated,
      comments: commentsResult.comments,
      totalComments: commentsResult.total,
    );
    if (diverseRelated.isNotEmpty) {
      if (_detailsCache.length >= 20) {
        _detailsCache.remove(_detailsCache.keys.first);
      }
      _detailsCache[videoId] = details;
    }
    return details;
  }

  Future<List<VideoItem>> _safeRelatedVideos(yt.Video video) async {
    try {
      final rel = await _yt.videos
          .getRelatedVideos(video)
          .timeout(const Duration(seconds: 6));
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
      final list = await _yt.videos.comments
          .getComments(video)
          .timeout(const Duration(seconds: 5));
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

  static bool _looksLikeMusicText(String title, String channel, Duration? duration) {
    final combined = '$title $channel'.toLowerCase();
    const hints = <String>[
      'official mv',
      'official music video',
      'music video',
      'official audio',
      'm/v',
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
      'cover',
      'ost',
      'feat.',
      'ft.',
      'prod.',
    ];
    if (hints.any(combined.contains)) return true;
    return duration != null &&
        duration >= const Duration(minutes: 2) &&
        duration <= const Duration(minutes: 6);
  }

  static bool _explicitlyRequestsRemixOrMix(String text) {
    final lower = text.toLowerCase();
    return const <String>[
      'remix',
      'nonstop',
      'tuyển chọn',
      'tuyen chon',
      'tổng hợp',
      'tong hop',
      'liên khúc',
      'lien khuc',
      'mashup',
      'ballad',
      'karaoke',
      'lofi',
      'lo-fi',
      'playlist',
      'mix',
      '1 hour',
      '1 giờ',
    ].any(lower.contains);
  }

  static bool _isRemixOrCompilationTitle(String lowerTitle) {
    return _compilationOrRemixKeywords.any(lowerTitle.contains);
  }

  static bool _isOfficialMvTitle(String lowerTitle) {
    return lowerTitle.contains('official') ||
        lowerTitle.contains('music video') ||
        lowerTitle.contains(' mv') ||
        lowerTitle.contains('m/v');
  }

  static String _cleanArtistName(String raw) {
    var name = raw
        .replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s*Official$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s*VEVO$', caseSensitive: false), '')
        .trim();
    // If channel is formatted like "HNGLE / hưng lê", take the primary part
    if (name.contains('/')) {
      name = name.split('/').first.trim();
    }
    return name;
  }

  /// Extracts featured artists from titles like "Hngle - Tìm em ft. Bảo Anh | Official MV".
  static List<String> extractArtistsFromTitle(String title) {
    final artists = <String>[];
    final featRegex = RegExp(
      r'(?:\bft\.?|\bfeat\.?|\bx\b)\s*([^\|\(\[\-–—]+)',
      caseSensitive: false,
    );
    for (final match in featRegex.allMatches(title)) {
      final candidate = match.group(1)?.trim() ?? '';
      if (candidate.length >= 2 && candidate.length <= 35) {
        artists.add(candidate);
      }
    }
    // Also check prefix before " - " (e.g. "Hngle - Tìm em")
    final dashIdx = title.indexOf(' - ');
    if (dashIdx > 1 && dashIdx < 32) {
      final lead = title.substring(0, dashIdx).trim();
      if (lead.isNotEmpty) artists.add(lead);
    }
    return artists;
  }

  /// Large, distinct Official MV query banks per genre so switching tracks
  /// fetches genuinely NEW songs across many artists instead of recycling the
  /// same list in a shuffled order.
  static const Map<String, List<String>> _genreQueryPools = <String, List<String>>{
    'vpop': <String>[
      'vpop official music video 2026',
      'nhac tre official mv 2025',
      'official music video viet nam 2024',
      'top hit vpop official music video',
      'nhac tre moi ra mat official mv',
      'ballad viet official music video',
      'vpop trending official mv',
      'nhac tinh yeu viet nam official mv',
      'ca khuc vpop hot official music video',
      'vpop bxh official music video',
      'mv ca nhac viet nam moi nhat',
      'nhac pop viet nam official mv',
      'nhac viet buon official music video',
      'vpop hit official mv 2023',
      'nhac tre hay nhat official music video',
      'vpop official video moi',
    ],
    'vindie': <String>[
      'nhac indie viet official mv',
      'r&b viet nam official music video',
      'nhac chill viet official mv',
      'vpop indie 2025 official music video',
      'indie viet nam hay official mv',
      'nhac tre chill official music video',
      'acoustic viet nam official mv',
      'vpop r&b moi nhat official mv',
      'nhac viet nhe nhang official music video',
      'indie pop viet nam official mv',
      'nhac underground viet official mv',
      'vpop lo-fi chill official music video',
    ],
    'vrap': <String>[
      'rap viet official music video',
      'hip hop viet nam official mv',
      'vrap 2025 official music video',
      'rap love viet nam official mv',
      'rap viet moi nhat official mv',
      'melodic rap viet official music video',
      'vrap hit official mv',
      'hip hop viet 2024 official mv',
      'rap chill viet official music video',
      'underground rap viet official mv',
    ],
    'kpop': <String>[
      'kpop official mv 2026',
      'kpop official music video 2025',
      'kpop hit songs official mv',
      'korean pop official music video 2024',
      'new kpop official mv',
      'kpop girl group official music video',
      'kpop boy group official mv',
      'korean r&b official music video',
      'kpop trending official mv',
      'kpop solo official music video',
    ],
    'usrap': <String>[
      'hip hop official music video 2025',
      'r&b official music video 2026',
      'rap official music video popular',
      'melodic rap official music video',
      'us uk r&b official mv',
      'trap official music video 2024',
      'top hip hop official music video',
      'soul r&b official music video',
      'new rap official music video',
      'alternative r&b official video',
    ],
    'edm': <String>[
      'edm official music video 2025',
      'electronic pop official music video',
      'melodic house official music video',
      'dance pop official music video 2026',
      'future bass official music video',
      'progressive house official video',
      'electronic dance official mv',
      'top edm hits official music video',
    ],
    'uspop': <String>[
      'official music video 2026 popular',
      'top pop hits official music video 2025',
      'new official music video 2024',
      'us uk pop official music video',
      'billboard hits official music video',
      'indie pop official music video',
      'synth pop official music video',
      'alternative pop official mv',
      'trending pop official music video',
      'acoustic pop official music video',
      'best pop songs official music video',
      'vevo official music video hits',
    ],
  };

  /// Detects the music genre/vibe of the current track + user's listening taste.
  static String detectMusicGenre(
    String title,
    String channel,
    List<String> userTaste,
  ) {
    final text = '$title $channel'.toLowerCase();
    if (RegExp(r'[\uAC00-\uD7AF]').hasMatch(text) ||
        const <String>[
          'kpop',
          'k-pop',
          'blackpink',
          'bts',
          'aespa',
          'newjeans',
          'ive',
          'twice',
          'stray kids',
          'seventeen',
          'jungkook',
          'bigbang',
          'g-dragon',
          'babymonster',
          'le sserafim',
          'enhypen',
          'illit',
        ].any(text.contains)) {
      return 'kpop';
    }

    final isVietnamese = _looksVietnamese('$title $channel');
    if (isVietnamese) {
      if (const <String>[
        'rap',
        'hiphop',
        'hip-hop',
        'drill',
        'cypher',
        'rhyder',
        'hieuthuhai',
        'mck',
        'wxrdie',
        'tlinh',
        'obito',
        'low g',
        'đen',
        'binz',
        'karik',
        'bray',
        'andree',
        'justatee',
        'suboi',
        '16 typh',
        'rapper',
      ].any(text.contains)) {
        return 'vrap';
      }
      if (const <String>[
        'indie',
        'chill',
        'r&b',
        'lofi',
        'lo-fi',
        'ngọt',
        'cá hồi hoang',
        'thịnh suy',
        'madihu',
        'marzuz',
        'wren evans',
        'grey d',
        'hngle',
        'táo',
        'hoàng dũng',
        'chillies',
        'vũ.',
        'datkaa',
        'o.lew',
        'bùi trường linh',
      ].any(text.contains)) {
        return 'vindie';
      }
      return 'vpop';
    }

    if (const <String>[
      'edm',
      'house',
      'techno',
      'trance',
      'dubstep',
      'alan walker',
      'martin garrix',
      'avicii',
      'calvin harris',
      'david guetta',
      'kygo',
      'illenium',
      'marshmello',
      'chainsmokers',
      'zedd',
    ].any(text.contains)) {
      return 'edm';
    }

    if (const <String>[
      'rap',
      'hip hop',
      'hip-hop',
      'r&b',
      'drake',
      'kendrick',
      'travis scott',
      'weeknd',
      'sza',
      'frank ocean',
      'post malone',
      'eminem',
      'future',
      'metro boomin',
      'playboi',
      'central cee',
      'kanye',
      'chris brown',
    ].any(text.contains)) {
      return 'usrap';
    }

    // If title/channel had no language markers, check if user mostly listens to Vietnamese
    if (userTaste.any(_looksVietnamese)) {
      return 'vpop';
    }
    return 'uspop';
  }

  /// Builds genuinely fresh, genre-matched Official MV discovery queries using
  /// a rotating [cursor] across a large query bank so every new track pulls a
  /// brand-new diverse batch of artists instead of repeating the same list.
  static List<String> buildDiscoveryQueries({
    required String title,
    required String channel,
    required bool isMusic,
    required List<String> userTaste,
    int cursor = 0,
  }) {
    final queries = <String>[];
    final mainArtist = _cleanArtistName(channel);

    if (isMusic) {
      final genre = detectMusicGenre(title, channel, userTaste);
      final pool = _genreQueryPools[genre] ?? _genreQueryPools['uspop']!;
      final start = cursor % pool.length;
      for (var i = 0; i < 3 && i < pool.length; i++) {
        queries.add(pool[(start + i) % pool.length]);
      }
      // 4th slot: blend user's own genre/search taste or another distinct genre slot
      if (userTaste.isNotEmpty) {
        final tasteItem = userTaste[cursor % userTaste.length];
        if (!tasteItem.toLowerCase().contains('official')) {
          queries.add('$tasteItem official music video');
        } else {
          queries.add(tasteItem);
        }
      } else if (pool.length > 3) {
        queries.add(pool[(start + 3) % pool.length]);
      }
    } else {
      final topic = _extractTopicKeywords(title);
      if (topic.isNotEmpty) {
        queries.add(topic);
      }
      if (mainArtist.isNotEmpty) {
        queries.add(mainArtist);
      }
      if (userTaste.isNotEmpty) {
        queries.add(userTaste[cursor % userTaste.length]);
      }
    }
    return queries.take(4).toList();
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
    s = s.replaceAll(RegExp(r'[\(\[\{【][^)\]}】]*[\)\]\}】]'), ' ');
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
  /// filtering out near-duplicate uploads of the same song, optionally
  /// excluding remixes/long compilations, and capping items per channel.
  static List<VideoItem> interleaveDiverse(
    List<List<VideoItem>> buckets, {
    Set<String> excludeIds = const <String>{},
    String? excludeTitleSignature,
    int maxPerChannel = 2,
    int maxTotal = 25,
    bool filterOutRemixesAndMixes = false,
    bool preferOfficialMvs = false,
  }) {
    final officialPool = <VideoItem>[];
    final normalPool = <VideoItem>[];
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

    for (var row = 0; row < maxLen && (officialPool.length + normalPool.length) < maxTotal; row++) {
      for (final bucket in buckets) {
        if ((officialPool.length + normalPool.length) >= maxTotal) break;
        if (row >= bucket.length) continue;
        final v = bucket[row];
        if (!seenIds.add(v.id)) continue;

        final lowerTitle = v.title.toLowerCase();
        if (filterOutRemixesAndMixes) {
          if (_isRemixOrCompilationTitle(lowerTitle)) continue;
          // Exclude long compilation mixes (> 10 min) when looking for single songs
          if (v.duration != null && v.duration! > const Duration(minutes: 10)) {
            continue;
          }
        }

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

        if (preferOfficialMvs && _isOfficialMvTitle(lowerTitle)) {
          officialPool.add(v);
        } else {
          normalPool.add(v);
        }
      }
    }

    return <VideoItem>[...officialPool, ...normalPool];
  }

  // --------------------------------------------------------------- streams --

  void invalidateStreamCache(String videoId) {
    _streamCache.remove(videoId);
  }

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

  Future<ResolvedStreams> resolveStreams(
    String videoId, {
    bool forceRefresh = false,
  }) {
    if (forceRefresh) {
      _streamCache.remove(videoId);
    } else {
      final cached = _streamCache[videoId];
      if (cached != null && cached.isFresh) {
        return Future<ResolvedStreams>.value(cached.streams);
      }
    }
    final existing = _inFlightStreams[videoId];
    if (existing != null) return existing;

    final future = _raceClientsForStreams(videoId).then((resolved) {
      _rememberStream(videoId, resolved);
      return resolved;
    }).whenComplete(() {
      _inFlightStreams.remove(videoId);
    });
    _inFlightStreams[videoId] = future;
    return future;
  }

  /// Resolves an Apple-native HLS (`.m3u8`) or iOS-client muxed MP4 stream
  /// specifically for iOS `AVPictureInPictureController` (`AVPlayer`).
  Future<({Uri url, String userAgent})?> resolveIosPipStream(
    String videoId, {
    ResolvedStreams? existing,
  }) async {
    Future<({Uri url, String userAgent})> tryAppleClient(
      yt.YoutubeApiClient client,
    ) async {
      final manifest = await _yt.videos.streams
          .getManifest(
            videoId,
            ytClients: <yt.YoutubeApiClient>[client],
            requireWatchPage: false,
          )
          .timeout(const Duration(seconds: 7));
      final ua = userAgentFor(client);
      if (manifest.hls.isNotEmpty) {
        return (url: manifest.hls.first.url, userAgent: ua);
      }
      if (manifest.muxed.isNotEmpty) {
        final sorted = manifest.muxed.toList()
          ..sort((a, b) => _heightOf(b).compareTo(_heightOf(a)));
        return (url: sorted.first.url, userAgent: ua);
      }
      throw StateError('No PiP stream on $client');
    }

    final apple = await _firstSuccess(<Future<({Uri url, String userAgent})>>[
      tryAppleClient(yt.YoutubeApiClient.safari),
      tryAppleClient(yt.YoutubeApiClient.ios),
    ]);
    if (apple != null) return apple;

    if (existing != null) {
      final fallback = existing.pipUrl ??
          existing.options.where((o) => o.muxed).firstOrNull?.videoUrl;
      if (fallback != null) {
        return (url: fallback, userAgent: existing.userAgent);
      }
    }
    return null;
  }

  /// Races InnerTube clients across 3 fast parallel waves (including Safari HLS,
  /// TV, iOS, and Mobile Web) so copyrighted Official MVs load reliably even
  /// when YouTube blocks specific Android clients.
  Future<ResolvedStreams> _raceClientsForStreams(String videoId) async {
    // Wave 1 (FAST parallel race, no HTML watch page): androidSdkless, androidVr, safari HLS
    final wave1 = await _firstSuccess(<Future<ResolvedStreams>>[
      _tryClient(videoId, null, requireWatchPage: false, timeoutSeconds: 8),
      _tryClient(
        videoId,
        yt.YoutubeApiClient.androidVr,
        requireWatchPage: false,
        timeoutSeconds: 8,
      ),
      _tryClient(
        videoId,
        yt.YoutubeApiClient.safari,
        requireWatchPage: false,
        timeoutSeconds: 8,
      ),
    ]);
    if (wave1 != null) return wave1;

    // Wave 2 (Fallback mobile/TV clients, no watch page): tv, ios, mweb
    final wave2 = await _firstSuccess(<Future<ResolvedStreams>>[
      _tryClient(
        videoId,
        yt.YoutubeApiClient.tv,
        requireWatchPage: false,
        timeoutSeconds: 10,
      ),
      _tryClient(
        videoId,
        yt.YoutubeApiClient.ios,
        requireWatchPage: false,
        timeoutSeconds: 10,
      ),
      _tryClient(
        videoId,
        yt.YoutubeApiClient.mweb,
        requireWatchPage: false,
        timeoutSeconds: 10,
      ),
    ]);
    if (wave2 != null) return wave2;

    // Wave 3 (Watch-page signature deciphering fallback): tv, safari, androidVr, default
    final wave3 = await _firstSuccess(<Future<ResolvedStreams>>[
      _tryClient(
        videoId,
        yt.YoutubeApiClient.tv,
        requireWatchPage: true,
        timeoutSeconds: 14,
      ),
      _tryClient(
        videoId,
        yt.YoutubeApiClient.safari,
        requireWatchPage: true,
        timeoutSeconds: 14,
      ),
      _tryClient(
        videoId,
        yt.YoutubeApiClient.androidVr,
        requireWatchPage: true,
        timeoutSeconds: 14,
      ),
      _tryClient(videoId, null, requireWatchPage: true, timeoutSeconds: 14),
    ]);
    if (wave3 != null) return wave3;

    throw StateError('Could not load playable streams for $videoId.');
  }

  Future<ResolvedStreams> _tryClient(
    String videoId,
    yt.YoutubeApiClient? client, {
    required bool requireWatchPage,
    int timeoutSeconds = 9,
  }) async {
    final manifest = await _yt.videos.streams
        .getManifest(
          videoId,
          ytClients: client == null ? null : <yt.YoutubeApiClient>[client],
          requireWatchPage: requireWatchPage,
        )
        .timeout(Duration(seconds: timeoutSeconds));
    final resolved = buildResolvedStreams(
      videoId: videoId,
      manifest: manifest,
      userAgent: userAgentFor(client ?? yt.YoutubeApiClient.androidSdkless),
    );
    if (!resolved.isPlayable) {
      throw StateError('No playable streams for $videoId');
    }
    return resolved;
  }

  /// Returns the first Future in [futures] that completes with a value,
  /// ignoring failures unless all futures fail (then returns `null`).
  Future<T?> _firstSuccess<T>(List<Future<T>> futures) {
    final completer = Completer<T?>();
    var remaining = futures.length;
    if (remaining == 0) return Future<T?>.value();

    for (final f in futures) {
      f.then((value) {
        if (!completer.isCompleted) completer.complete(value);
      }, onError: (Object _) {
        remaining--;
        if (remaining == 0 && !completer.isCompleted) {
          completer.complete(null);
        }
      });
    }
    return completer.future;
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

  /// Turns a stream manifest into quality options (<= 1080p) plus a PiP URL,
  /// supporting progressive muxed, adaptive DASH, AND native HLS (`.m3u8`).
  static ResolvedStreams buildResolvedStreams({
    required String videoId,
    required yt.StreamManifest manifest,
    required String userAgent,
  }) {
    final audio = _bestAudio(manifest.audioOnly);
    Uri? audioUrl = audio?.url;

    final muxedByHeight = <int, yt.VideoStreamInfo>{};
    for (final s in manifest.muxed) {
      _keepBest(muxedByHeight, s);
    }
    final videoOnlyByHeight = <int, yt.VideoStreamInfo>{};
    for (final s in manifest.videoOnly) {
      _keepBest(videoOnlyByHeight, s);
    }

    // Include HLS streams (critical for Safari & iOS clients on restricted MVs!)
    for (final s in manifest.hls) {
      if (s is yt.HlsMuxedStreamInfo) {
        _keepBest(muxedByHeight, s);
      } else if (s is yt.HlsVideoStreamInfo) {
        _keepBest(videoOnlyByHeight, s);
      } else if (audioUrl == null && s is yt.HlsAudioStreamInfo) {
        audioUrl = s.url;
      }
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
      if (videoOnly != null && audioUrl != null) {
        options.add(
          QualityOption(
            height: height,
            videoUrl: videoOnly.url,
            audioUrl: audioUrl,
            muxed: false,
          ),
        );
      }
    }

    // Safety net: if YouTube returned HLS streams with unknown height metadata,
    // expose the primary HLS manifest directly (mpv plays .m3u8 natively!).
    if (options.isEmpty && manifest.hls.isNotEmpty) {
      options.add(
        QualityOption(
          height: AppConstants.defaultMaxHeight,
          videoUrl: manifest.hls.first.url,
          muxed: true,
        ),
      );
      audioUrl ??= manifest.hls.first.url;
    }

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
      audioOnlyUrl: audioUrl,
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
