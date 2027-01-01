import '../../core/constants.dart';

/// One selectable quality: either a muxed stream, or a video-only stream paired
/// with a separate audio stream (played together through mpv's `audio-add`).
class QualityOption {
  const QualityOption({
    required this.height,
    required this.videoUrl,
    required this.muxed,
    this.audioUrl,
  });

  final int height;
  final Uri videoUrl;
  final Uri? audioUrl;
  final bool muxed;

  String get label => '${height}p';
}

/// Result of resolving a video id into playable URLs.
class ResolvedStreams {
  const ResolvedStreams({
    required this.videoId,
    required this.options,
    required this.userAgent,
    this.audioOnlyUrl,
    this.pipUrl,
  });

  final String videoId;

  /// Sorted by height, highest first.
  final List<QualityOption> options;
  final Uri? audioOnlyUrl;

  /// Single-URL stream (HLS m3u8 or muxed MP4) playable natively by iOS AVPlayer
  /// for Picture-in-Picture mode.
  final Uri? pipUrl;

  /// Stream URLs are tied to the client that requested them; mpv / AVPlayer must
  /// send the same user agent or googlevideo may answer 403.
  final String userAgent;

  bool get isPlayable => options.isNotEmpty || audioOnlyUrl != null;

  List<int> get heights => <int>[for (final o in options) o.height];

  QualityOption? optionForHeight(int height) {
    for (final option in options) {
      if (option.height == height) return option;
    }
    return null;
  }

  /// Picks the best option not exceeding [preferredHeight]. With no remembered
  /// preference the cap is [AppConstants.defaultMaxHeight]. If every option is
  /// above the cap, the lowest one is used.
  QualityOption? pick(int? preferredHeight) {
    if (options.isEmpty) return null;
    final cap = preferredHeight ?? AppConstants.defaultMaxHeight;
    for (final option in options) {
      if (option.height <= cap) return option;
    }
    return options.last;
  }
}

/// What the UI needs to render the quality selector.
class QualityInfo {
  const QualityInfo({this.heights = const <int>[], this.selected});

  final List<int> heights;
  final int? selected;

  static const QualityInfo empty = QualityInfo();
}
