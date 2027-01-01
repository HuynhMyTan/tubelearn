import 'dart:convert';

import 'package:http/http.dart' as http;

class SponsorSegment {
  const SponsorSegment({
    required this.start,
    required this.end,
    required this.category,
  });

  final Duration start;
  final Duration end;
  final String category;

  String get label => switch (category) {
        'sponsor' => 'sponsor ad',
        'selfpromo' => 'self-promo',
        'interaction' => 'subscribe reminder',
        'intro' => 'intro',
        'outro' => 'outro',
        _ => 'ad segment',
      };
}

/// Queries the community SponsorBlock API to skip in-video sponsor ads,
/// self-promotions, and subscribe reminders automatically.
/// Fails silently so playback is never delayed or blocked.
class SponsorBlockService {
  SponsorBlockService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  final Map<String, List<SponsorSegment>> _cache = <String, List<SponsorSegment>>{};

  static const List<String> _categories = <String>[
    'sponsor',
    'selfpromo',
    'interaction',
    'intro',
    'outro',
  ];

  Future<List<SponsorSegment>> fetchSegments(String videoId) async {
    final cached = _cache[videoId];
    if (cached != null) return cached;

    try {
      final uri = Uri.https(
        'sponsor.ajay.app',
        '/api/skipSegments',
        <String, String>{
          'videoID': videoId,
          'categories': jsonEncode(_categories),
        },
      );
      final response = await _client.get(uri).timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) {
        _remember(videoId, const <SponsorSegment>[]);
        return const <SponsorSegment>[];
      }
      final parsed = parseResponse(response.body);
      _remember(videoId, parsed);
      return parsed;
    } catch (_) {
      return const <SponsorSegment>[];
    }
  }

  static List<SponsorSegment> parseResponse(String body) {
    final decoded = jsonDecode(body);
    if (decoded is! List) return const <SponsorSegment>[];
    final segments = <SponsorSegment>[];
    for (final entry in decoded) {
      if (entry is! Map) continue;
      final times = entry['segment'];
      if (times is! List || times.length < 2) continue;
      final startSec = times[0];
      final endSec = times[1];
      if (startSec is! num || endSec is! num || endSec <= startSec) continue;
      segments.add(
        SponsorSegment(
          start: Duration(milliseconds: (startSec * 1000).round()),
          end: Duration(milliseconds: (endSec * 1000).round()),
          category: entry['category']?.toString() ?? 'sponsor',
        ),
      );
    }
    segments.sort((a, b) => a.start.compareTo(b.start));
    return segments;
  }

  void _remember(String videoId, List<SponsorSegment> list) {
    if (_cache.length >= 100) {
      _cache.remove(_cache.keys.first);
    }
    _cache[videoId] = list;
  }

  void dispose() => _client.close();
}
