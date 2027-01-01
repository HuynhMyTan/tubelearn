import 'video_item.dart';

/// User-created playlist stored locally in Hive CE.
class UserPlaylist {
  const UserPlaylist({
    required this.id,
    required this.name,
    required this.items,
    required this.createdAtMs,
  });

  final String id;
  final String name;
  final List<VideoItem> items;
  final int createdAtMs;

  String? get coverUrl => items.isEmpty ? null : items.first.artworkUrl;

  bool containsVideo(String videoId) => items.any((v) => v.id == videoId);

  UserPlaylist copyWith({String? name, List<VideoItem>? items}) {
    return UserPlaylist(
      id: id,
      name: name ?? this.name,
      items: items ?? this.items,
      createdAtMs: createdAtMs,
    );
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
        'id': id,
        'name': name,
        'createdAtMs': createdAtMs,
        'items': <Map<String, dynamic>>[for (final v in items) v.toMap()],
      };

  static UserPlaylist? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString();
    final name = raw['name']?.toString();
    if (id == null || id.isEmpty || name == null || name.isEmpty) return null;
    final rawItems = raw['items'];
    final parsedItems = <VideoItem>[];
    if (rawItems is List) {
      for (final entry in rawItems) {
        final v = VideoItem.fromMap(entry);
        if (v != null) parsedItems.add(v);
      }
    }
    final created = raw['createdAtMs'];
    return UserPlaylist(
      id: id,
      name: name,
      items: parsedItems,
      createdAtMs: created is int ? created : 0,
    );
  }
}
