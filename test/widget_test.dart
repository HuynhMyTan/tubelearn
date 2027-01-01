import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tubelearn/core/constants.dart';
import 'package:tubelearn/core/format.dart';
import 'package:tubelearn/data/models/stream_models.dart';
import 'package:tubelearn/data/models/video_item.dart';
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

  group('VideoItem', () {
    test('builds predictable artworkUrl and round-trips toMap/fromMap', () {
      const item = VideoItem(
        id: 'dQw4w9WgXcQ',
        title: 'Test Song',
        channel: 'Channel',
        thumbnailUrl: 'https://i.ytimg.com/vi/dQw4w9WgXcQ/mqdefault.jpg',
        duration: Duration(minutes: 3, seconds: 32),
        viewCount: 1500000,
        publishedText: '2w ago',
      );
      expect(item.artworkUrl, 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg');

      final restored = VideoItem.fromMap(item.toMap());
      expect(restored, isNotNull);
      expect(restored!.id, item.id);
      expect(restored.title, item.title);
      expect(restored.channel, item.channel);
      expect(restored.duration, item.duration);
      expect(restored.viewCount, item.viewCount);
      expect(restored.publishedText, item.publishedText);
    });

    test('converts from MediaItem', () {
      final media = MediaItem(
        id: 'abc123',
        title: 'Track',
        artist: 'Artist',
        duration: const Duration(seconds: 90),
        artUri: Uri.parse('https://i.ytimg.com/vi/abc123/hqdefault.jpg'),
      );
      final video = VideoItem.fromMediaItem(media);
      expect(video.id, 'abc123');
      expect(video.title, 'Track');
      expect(video.channel, 'Artist');
      expect(video.duration, const Duration(seconds: 90));
    });
  });

  group('AppConstants', () {
    test('branding and categories are configured', () {
      expect(AppConstants.appName, 'HmtYT');
      expect(AppConstants.homeCategories, isNotEmpty);
      expect(AppConstants.musicCategories, isNotEmpty);
    });
  });

  group('formatters', () {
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
