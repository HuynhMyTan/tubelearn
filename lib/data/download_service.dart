import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'models/download_item.dart';
import 'models/video_item.dart';
import 'prefs_repository.dart';
import 'youtube_service.dart';

/// Streams audio or video files to the app's Documents directory for offline
/// playback (and exposed in iOS Files app via `UIFileSharingEnabled`).
class DownloadService {
  DownloadService({required this.youtube, required this.prefs});

  final YoutubeService youtube;
  final PrefsRepository prefs;

  final Map<String, double> _progress = <String, double>{};
  final StreamController<Map<String, double>> _progressController =
      StreamController<Map<String, double>>.broadcast();
  final StreamController<List<DownloadItem>> _downloadsController =
      StreamController<List<DownloadItem>>.broadcast();

  Map<String, double> get progress => Map<String, double>.unmodifiable(_progress);
  Stream<Map<String, double>> get progressStream => _progressController.stream;
  Stream<List<DownloadItem>> get downloadsStream => _downloadsController.stream;

  bool isDownloading(String videoId) => _progress.containsKey(videoId);

  Future<DownloadItem> download(
    VideoItem video, {
    required bool audioOnly,
  }) async {
    if (_progress.containsKey(video.id)) {
      throw StateError('Already downloading this item.');
    }
    _setProgress(video.id, 0.01);
    final client = http.Client();
    File? tempFile;

    try {
      final resolved = await youtube.resolveStreams(video.id);
      Uri? targetUrl;
      String ext;
      if (audioOnly) {
        targetUrl = resolved.audioOnlyUrl ??
            resolved.options.where((o) => o.muxed).firstOrNull?.videoUrl;
        ext = 'm4a';
      } else {
        // Pick the highest muxed stream (video + audio in one standalone file).
        final muxed = resolved.options.where((o) => o.muxed).toList();
        if (muxed.isNotEmpty) {
          targetUrl = muxed.first.videoUrl;
          ext = 'mp4';
        } else {
          targetUrl = resolved.audioOnlyUrl;
          ext = 'm4a';
        }
      }

      if (targetUrl == null) {
        throw StateError('No downloadable stream available for this video.');
      }

      final docsDir = await getApplicationDocumentsDirectory();
      final saveDir = Directory('${docsDir.path}${Platform.pathSeparator}HmtYT_Downloads');
      if (!saveDir.existsSync()) {
        await saveDir.create(recursive: true);
      }
      final safeName = video.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final finalPath =
          '${saveDir.path}${Platform.pathSeparator}${safeName}_${audioOnly ? 'audio' : 'video'}.$ext';
      tempFile = File('$finalPath.part');

      final request = http.Request('GET', targetUrl)
        ..headers['User-Agent'] = resolved.userAgent;
      final response = await client.send(request);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('Download failed (HTTP ${response.statusCode})');
      }

      final totalBytes = response.contentLength ?? 0;
      var receivedBytes = 0;
      final sink = tempFile.openWrite();
      try {
        await for (final chunk in response.stream) {
          sink.add(chunk);
          receivedBytes += chunk.length;
          if (totalBytes > 0) {
            _setProgress(video.id, (receivedBytes / totalBytes).clamp(0.01, 0.99));
          }
        }
      } finally {
        await sink.flush();
        await sink.close();
      }

      final targetFile = File(finalPath);
      if (targetFile.existsSync()) {
        await targetFile.delete();
      }
      await tempFile.rename(finalPath);
      tempFile = null;

      // Remove any older download file for the same video ID with a different path.
      final existing = prefs.findDownload(video.id);
      if (existing != null && existing.filePath != finalPath) {
        final oldFile = File(existing.filePath);
        if (oldFile.existsSync()) {
          try {
            await oldFile.delete();
          } catch (_) {
            // Non-fatal.
          }
        }
      }

      final item = DownloadItem(
        video: video,
        filePath: finalPath,
        isAudioOnly: audioOnly || ext == 'm4a',
        sizeBytes: receivedBytes,
        downloadedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      final updated = await prefs.saveDownload(item);
      if (!_downloadsController.isClosed) _downloadsController.add(updated);
      return item;
    } finally {
      client.close();
      if (tempFile != null && tempFile.existsSync()) {
        try {
          await tempFile.delete();
        } catch (_) {
          // Ignore cleanup errors.
        }
      }
      _progress.remove(video.id);
      if (!_progressController.isClosed) _progressController.add(progress);
    }
  }

  Future<void> deleteDownload(String videoId) async {
    final existing = prefs.findDownload(videoId);
    if (existing != null) {
      final file = File(existing.filePath);
      if (file.existsSync()) {
        try {
          await file.delete();
        } catch (_) {
          // Non-fatal.
        }
      }
    }
    final updated = await prefs.removeDownload(videoId);
    if (!_downloadsController.isClosed) _downloadsController.add(updated);
  }

  void _setProgress(String videoId, double value) {
    _progress[videoId] = value;
    if (!_progressController.isClosed) _progressController.add(progress);
  }
}
