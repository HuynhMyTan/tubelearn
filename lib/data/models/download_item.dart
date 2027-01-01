import 'video_item.dart';

/// Metadata for a media file downloaded for offline playback.
class DownloadItem {
  const DownloadItem({
    required this.video,
    required this.filePath,
    required this.isAudioOnly,
    required this.sizeBytes,
    required this.downloadedAtMs,
  });

  final VideoItem video;
  final String filePath;
  final bool isAudioOnly;
  final int sizeBytes;
  final int downloadedAtMs;

  String get formattedSize {
    if (sizeBytes >= 1024 * 1024) {
      return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (sizeBytes >= 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(0)} KB';
    }
    return '$sizeBytes B';
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
        'video': video.toMap(),
        'filePath': filePath,
        'isAudioOnly': isAudioOnly,
        'sizeBytes': sizeBytes,
        'downloadedAtMs': downloadedAtMs,
      };

  static DownloadItem? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final video = VideoItem.fromMap(raw['video']);
    final filePath = raw['filePath']?.toString();
    if (video == null || filePath == null || filePath.isEmpty) return null;
    final size = raw['sizeBytes'];
    final ts = raw['downloadedAtMs'];
    return DownloadItem(
      video: video,
      filePath: filePath,
      isAudioOnly: raw['isAudioOnly'] == true,
      sizeBytes: size is int ? size : 0,
      downloadedAtMs: ts is int ? ts : 0,
    );
  }
}
