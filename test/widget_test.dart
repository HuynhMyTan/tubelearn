import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tubelearn/core/constants.dart';
import 'package:tubelearn/core/format.dart';
import 'package:tubelearn/data/models/download_item.dart';
import 'package:tubelearn/data/models/playlist_model.dart';
import 'package:tubelearn/data/models/stream_models.dart';
import 'package:tubelearn/data/models/video_item.dart';
import 'package:tubelearn/data/sponsorblock_service.dart';
import 'package:tubelearn/data/youtube_service.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

QualityOption _option(int height) => QualityOption(
      height: height,
      videoUrl: Uri.parse('https://example.com/$height'),
      muxed: false,
    );

ResolvedStreams _streams(List<int> heights, {Uri? audioOnlyUrl}) => ResolvedStreams(
      videoId: 'abc',
      options: [for (final h in heights) _option(h)],
      audioOnlyUrl: audioOnlyUrl,
      userAgent: 'test',
    );

void main() {
  group('ResolvedStreams', () {
    test('first launch: best available up to 720p', () {
      final streams = _streams([1080, 720, 480, 360]);
      expect(streams.pick(null)?.height, 720);
    });

    test('first launch: falls back to lower quality when 720p is missing', () {
      expect(_streams([1080, 480, 360]).pick(null)?.height, 480);
    });

    test('remembered quality is honoured', () {
      final streams = _streams([1080, 720, 480, 360]);
      expect(streams.pick(1080)?.height, 1080);
      expect(streams.pick(360)?.height, 360);
    });

    test('remembered quality above what is available picks the best', () {
      expect(_streams([720, 360]).pick(1080)?.height, 720);
    });

    test('everything above the cap picks the lowest', () {
      expect(_streams([1080]).pick(360)?.height, 1080);
    });

    test('empty options returns null and respects audioOnlyUrl playability', () {
      expect(_streams([]).pick(720), isNull);
      expect(_streams([]).isPlayable, isFalse);
      expect(
        _streams([], audioOnlyUrl: Uri.parse('https://example.com/audio')).isPlayable,
        isTrue,
      );
    });

    test('optionForHeight returns exact match or null', () {
      final streams = _streams([720, 360]);
      expect(streams.optionForHeight(720)?.label, '720p');
      expect(streams.optionForHeight(480), isNull);
    });
  });

  group('YoutubeService.userAgentFor', () {
    test('extracts explicit user agent from client payload', () {
      final agent = YoutubeService.userAgentFor(yt.YoutubeApiClient.androidSdkless);
      expect(agent, contains('com.google.android.youtube'));
    });

    test('falls back when client payload omits user agent', () {
      final agent = YoutubeService.userAgentFor(yt.YoutubeApiClient.androidVr);
      expect(agent, AppConstants.fallbackUserAgent);
    });
  });

  group('YoutubeService.parseInnerTubePlayerJson', () {
    test('extracts widescreen Official MV options (<=1080p), audio, and HLS PiP URL', () {
      final payload = <String, dynamic>{
        'streamingData': <String, dynamic>{
          'hlsManifestUrl': 'https://manifest.googlevideo.com/api/manifest/hls_variant/test.m3u8',
          'adaptiveFormats': <Map<String, dynamic>>[
            <String, dynamic>{
              'itag': 313,
              'url': 'https://rr1.googlevideo.com/2160p',
              'mimeType': 'video/webm; codecs="vp9"',
              'width': 3840,
              'height': 2026,
              'qualityLabel': '2160p',
              'bitrate': 12000000,
            },
            <String, dynamic>{
              'itag': 137,
              'url': 'https://rr1.googlevideo.com/1080p_avc',
              'mimeType': 'video/mp4; codecs="avc1.640028"',
              'width': 1920,
              'height': 1012,
              'qualityLabel': '1080p',
              'bitrate': 3500000,
            },
            <String, dynamic>{
              'itag': 136,
              'url': 'https://rr1.googlevideo.com/720p_avc',
              'mimeType': 'video/mp4; codecs="avc1.4D401F"',
              'width': 1280,
              'height': 676,
              'qualityLabel': '720p',
              'bitrate': 1800000,
            },
            <String, dynamic>{
              'itag': 140,
              'url': 'https://rr1.googlevideo.com/audio_140',
              'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
              'bitrate': 130000,
            },
          ],
        },
      };

      final resolved = YoutubeService.parseInnerTubePlayerJson(
        videoId: '_YzngEllRgM',
        payload: payload,
        userAgent: 'ios-ua',
      );
      expect(resolved, isNotNull);
      expect(resolved!.isPlayable, isTrue);
      expect(resolved.heights, <int>[1080, 720]);
      expect(resolved.pick(null)?.height, 720);
      expect(resolved.pick(null)?.videoUrl.toString(), 'https://rr1.googlevideo.com/720p_avc');
      expect(resolved.pick(null)?.audioUrl.toString(), 'https://rr1.googlevideo.com/audio_140');
      expect(resolved.pipUrl.toString(), contains('.m3u8'));
    });

    test('falls back directly to HLS playlist when adaptive formats are absent', () {
      final payload = <String, dynamic>{
        'streamingData': <String, dynamic>{
          'hlsManifestUrl': 'https://manifest.googlevideo.com/only.m3u8',
        },
      };
      final resolved = YoutubeService.parseInnerTubePlayerJson(
        videoId: 'hlsOnly',
        payload: payload,
        userAgent: 'ios-ua',
      );
      expect(resolved, isNotNull);
      expect(resolved!.isPlayable, isTrue);
      expect(resolved.options.first.muxed, isTrue);
      expect(resolved.options.first.videoUrl.toString(), 'https://manifest.googlevideo.com/only.m3u8');
    });
  });

  group('Models & Serialization', () {
    const sample = VideoItem(
      id: 'dQw4w9WgXcQ',
      title: 'Test Song',
      channel: 'Channel',
      thumbnailUrl: 'https://i.ytimg.com/vi/dQw4w9WgXcQ/mqdefault.jpg',
      duration: Duration(minutes: 3, seconds: 32),
      viewCount: 1500000,
      publishedText: '2w ago',
    );

    test('VideoItem round-trips toMap/fromMap and fromMediaItem', () {
      expect(sample.artworkUrl, 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg');
      final restored = VideoItem.fromMap(sample.toMap());
      expect(restored?.id, sample.id);
      expect(restored?.duration, sample.duration);

      final media = MediaItem(
        id: 'abc123',
        title: 'Track',
        artist: 'Artist',
        duration: const Duration(seconds: 90),
        artUri: Uri.parse('https://i.ytimg.com/vi/abc123/hqdefault.jpg'),
      );
      final video = VideoItem.fromMediaItem(media);
      expect(video.id, 'abc123');
      expect(video.channel, 'Artist');
    });

    test('UserPlaylist round-trips toMap/fromMap', () {
      const playlist = UserPlaylist(
        id: 'pl_1',
        name: 'Nhac chill',
        items: <VideoItem>[sample],
        createdAtMs: 12345,
      );
      expect(playlist.containsVideo(sample.id), isTrue);
      expect(playlist.coverUrl, sample.artworkUrl);

      final restored = UserPlaylist.fromMap(playlist.toMap());
      expect(restored, isNotNull);
      expect(restored!.name, 'Nhac chill');
      expect(restored.items.length, 1);
      expect(restored.items.first.id, sample.id);
    });

    test('DownloadItem formats sizes and round-trips toMap/fromMap', () {
      const dl = DownloadItem(
        video: sample,
        filePath: '/docs/dQw4w9WgXcQ_audio.m4a',
        isAudioOnly: true,
        sizeBytes: 4 * 1024 * 1024,
        downloadedAtMs: 999,
      );
      expect(dl.formattedSize, '4.0 MB');
      final restored = DownloadItem.fromMap(dl.toMap());
      expect(restored?.filePath, dl.filePath);
      expect(restored?.isAudioOnly, isTrue);
    });
  });

  group('SponsorBlockService', () {
    test('parses and sorts valid skip segments', () {
      const json =
          '[{"category":"outro","segment":[120.5,140.0]},{"category":"sponsor","segment":[10.0,25.5]}]';
      final segments = SponsorBlockService.parseResponse(json);
      expect(segments.length, 2);
      expect(segments.first.category, 'sponsor');
      expect(segments.first.start, const Duration(seconds: 10));
      expect(segments.first.end, const Duration(milliseconds: 25500));
      expect(segments.first.label, 'sponsor ad');
    });
  });

  group('Discovery & deduplication', () {
    VideoItem v(String id, String title, String channel, {Duration? duration}) => VideoItem(
          id: id,
          title: title,
          channel: channel,
          thumbnailUrl: 'https://i.ytimg.com/vi/$id/mqdefault.jpg',
          duration: duration,
        );

    test('normalizeSongTitle strips MV/Lyrics/Remix noise', () {
      expect(
        YoutubeService.normalizeSongTitle('Chúng Ta Của Hiện Tại (Official MV) [4K]'),
        YoutubeService.normalizeSongTitle('Chúng Ta Của Hiện Tại - Lyrics Audio'),
      );
    });

    test('extractArtistsFromTitle extracts featured and lead artists', () {
      final artists = YoutubeService.extractArtistsFromTitle(
        'Hngle - Tìm em ft. Bảo Anh | Official Music Video',
      );
      expect(artists, contains('Bảo Anh'));
      expect(artists, contains('Hngle'));
    });

    test('detectMusicGenre classifies V-Pop, V-Indie, V-Rap, K-Pop, and US-UK', () {
      expect(
        YoutubeService.detectMusicGenre(
          'Hngle - Tìm em ft. Bảo Anh | Official Music Video',
          'HNGLE / hưng lê',
          const <String>[],
        ),
        'vindie',
      );
      expect(
        YoutubeService.detectMusicGenre(
          '[Official MV] Ngày Ta Có Nhau - LyLy x Anh Tú',
          'LyLy Official',
          const <String>[],
        ),
        'vpop',
      );
      expect(
        YoutubeService.detectMusicGenre(
          'HIEUTHUHAI - Ngủ Một Mình | Official MV',
          'HIEUTHUHAI',
          const <String>[],
        ),
        'vrap',
      );
      expect(
        YoutubeService.detectMusicGenre(
          'BLACKPINK - Shut Down M/V',
          'BLACKPINK',
          const <String>[],
        ),
        'kpop',
      );
    });

    test('buildDiscoveryQueries advances cursor to fetch genuinely fresh Official MVs per track', () {
      final batch1 = YoutubeService.buildDiscoveryQueries(
        title: '[Official MV] Ngày Ta Có Nhau - LyLy x Anh Tú',
        channel: 'LyLy Official',
        isMusic: true,
        userTaste: const <String>[],
        cursor: 0,
      );
      final batch2 = YoutubeService.buildDiscoveryQueries(
        title: 'Sơn Tùng M-TP - Chúng Ta Của Tương Lai | Official MV',
        channel: 'Sơn Tùng M-TP Official',
        isMusic: true,
        userTaste: const <String>[],
        cursor: 3,
      );
      expect(batch1.length, 4);
      expect(batch2.length, 4);
      // Consecutive tracks pull DIFFERENT queries (not just a shuffled copy!)
      expect(batch1.take(3).toSet().intersection(batch2.take(3).toSet()), isEmpty);
      expect(
        batch1.every((q) => q.toLowerCase().contains('official')),
        isTrue,
      );
      expect(
        batch1.any((q) => q.toLowerCase().contains('tuyển chọn')),
        isFalse,
      );
    });

    test('interleaveDiverse filters remixes & long mixes and prioritizes Official MVs', () {
      final bucket = <VideoItem>[
        v('1', 'Tìm em (Remix Nonstop)', 'DJ Channel', duration: const Duration(minutes: 4)),
        v('2', 'Tuyển Chọn Nhạc Ballad Buồn Hay Nhất', 'Music Mix', duration: const Duration(minutes: 45)),
        v('3', 'Bài Hát Bình Thường', 'Artist X', duration: const Duration(minutes: 3)),
        v('4', 'Lệ Lưu Ly - Official Music Video', 'Artist Y', duration: const Duration(minutes: 4)),
      ];
      final result = YoutubeService.interleaveDiverse(
        <List<VideoItem>>[bucket],
        filterOutRemixesAndMixes: true,
        preferOfficialMvs: true,
      );
      final ids = <String>[for (final item in result) item.id];
      expect(ids, isNot(contains('1')));
      expect(ids, isNot(contains('2')));
      expect(ids.first, '4');
      expect(ids, contains('3'));
    });

    test('interleaveDiverse filters duplicate song uploads and caps channel spam', () {
      final bucket1 = <VideoItem>[
        v('1', 'Song A (Official MV)', 'Artist 1'),
        v('2', 'Song A (Lyrics Video)', 'Lyrics Channel'),
        v('3', 'Song B (Official MV)', 'Artist 1'),
        v('4', 'Song C (Official MV)', 'Artist 1'),
        v('5', 'Song D (Official MV)', 'Artist 1'),
      ];
      final bucket2 = <VideoItem>[
        v('6', 'Song E Official', 'Artist 2'),
        v('7', 'Song F Official', 'Artist 3'),
      ];

      final diverse = YoutubeService.interleaveDiverse(
        <List<VideoItem>>[bucket1, bucket2],
        excludeTitleSignature: YoutubeService.normalizeSongTitle('Song A'),
        maxPerChannel: 2,
      );

      // Song A variants excluded, Artist 1 capped at 2 items, Artist 2 & 3 interleaved
      final ids = <String>[for (final item in diverse) item.id];
      expect(ids, isNot(contains('1')));
      expect(ids, isNot(contains('2')));
      expect(ids, containsAll(<String>['3', '4', '6', '7']));
      expect(ids, isNot(contains('5')));
    });
  });

  group('AppConstants & formatters', () {
    test('branding and categories are configured', () {
      expect(AppConstants.appName, 'HmtYT');
      expect(AppConstants.homeCategories, isNotEmpty);
      expect(AppConstants.musicCategories, isNotEmpty);
    });

    test('formatDuration', () {
      expect(formatDuration(const Duration(seconds: 75)), '1:15');
      expect(formatDuration(const Duration(seconds: 3725)), '1:02:05');
      expect(formatDuration(const Duration(seconds: -5)), '0:00');
      expect(formatDuration(null), '');
    });

    test('formatViews', () {
      expect(formatViews(999), '999 views');
      expect(formatViews(1234), '1.2K views');
      expect(formatViews(2500000), '2.5M views');
      expect(formatViews(1500000000), '1.5B views');
      expect(formatViews(1000), '1K views');
    });
  });
}
