import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart'
    show
        AudioInterruptionEvent,
        AudioInterruptionType,
        AudioSession,
        AudioSessionConfiguration;
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../core/constants.dart';
import '../core/pip_controller.dart';
import '../data/models/stream_models.dart';
import '../data/models/video_item.dart';
import '../data/prefs_repository.dart';
import '../data/sponsorblock_service.dart';
import '../data/youtube_service.dart';

enum PlaybackRepeatMode { off, all, one }

/// Active sleep-timer status broadcast to the UI.
class SleepTimerStatus {
  const SleepTimerStatus({this.remaining, this.endOfTrack = false});

  final Duration? remaining;
  final bool endOfTrack;

  bool get isActive => endOfTrack || (remaining != null && remaining! > Duration.zero);

  static const SleepTimerStatus off = SleepTimerStatus();
}

/// Single owner of the media_kit [Player].
///
/// Optimized for minimal startup & track-switch latency:
/// * Fast-start libmpv probing & buffering configured once on boot
/// * Auto-retries once with fresh stream URLs if a track fails to load/play
/// * Pure YouTube Autoplay from Official-MV related candidates when the user
///   has no manual queue or active Playlist
/// * Explicit-only Queue created when the user taps `+ Queue` / `Play next`
/// * Native iOS HLS/MP4 Picture-in-Picture handoff via AVPictureInPictureController
class TubeAudioHandler extends BaseAudioHandler with WidgetsBindingObserver {
  TubeAudioHandler({
    required this.youtube,
    required this.prefs,
    required this.sponsorBlock,
    required this.pip,
  }) {
    player = Player(configuration: const PlayerConfiguration(title: AppConstants.appName));
    videoController = VideoController(player);
    _listenToPlayer();
    pip.onIosPipClosed = _onIosPipClosed;
    WidgetsBinding.instance.addObserver(this);
    unawaited(_configureFastMpv());
    unawaited(_configureAudioSession());
  }

  final YoutubeService youtube;
  final PrefsRepository prefs;
  final SponsorBlockService sponsorBlock;
  final PipController pip;

  late final Player player;
  late final VideoController videoController;

  final List<StreamSubscription<dynamic>> _subscriptions = <StreamSubscription<dynamic>>[];
  final StreamController<QualityInfo> _qualityController =
      StreamController<QualityInfo>.broadcast();
  final StreamController<bool> _audioOnlyController = StreamController<bool>.broadcast();
  final StreamController<PlaybackRepeatMode> _repeatController =
      StreamController<PlaybackRepeatMode>.broadcast();
  final StreamController<List<VideoItem>> _historyController =
      StreamController<List<VideoItem>>.broadcast();
  final StreamController<String?> _playlistNameController =
      StreamController<String?>.broadcast();
  final StreamController<bool> _hasUserQueueController =
      StreamController<bool>.broadcast();
  final StreamController<SleepTimerStatus> _sleepTimerController =
      StreamController<SleepTimerStatus>.broadcast();
  final StreamController<String> _noticeController =
      StreamController<String>.broadcast();
  final Random _random = Random();

  AudioSession? _session;
  ResolvedStreams? _resolved;
  String? _currentLocalFilePath;
  QualityInfo _quality = QualityInfo.empty;
  PlaybackRepeatMode _repeatMode = PlaybackRepeatMode.off;
  SleepTimerStatus _sleepTimerStatus = SleepTimerStatus.off;
  Timer? _sleepTickTimer;

  List<SponsorSegment> _segments = const <SponsorSegment>[];
  final Set<int> _skippedSegmentIndexes = <int>{};

  // Autoplay discovery pool (used when no manual queue & no strict playlist)
  List<VideoItem> _autoplayCandidates = const <VideoItem>[];
  final Set<String> _sessionPlayedIds = <String>{};

  String? _activePlaylistName;
  bool _hasUserQueue = false;
  int _index = -1;
  int _loadToken = 0;
  bool _loading = false;
  bool _wantPlay = false;
  bool _ended = false;
  bool _stopped = true;
  bool _retriedCurrentTrack = false;
  bool _ignoringErrors = false;
  String? _error;
  bool _inBackground = false;
  bool _audioOnly = false;
  bool _openedAudioOnly = false;
  bool _iosPipActive = false;
  bool _resumeAfterInterruption = false;
  DateTime _lastBroadcast = DateTime.fromMillisecondsSinceEpoch(0);

  // ------------------------------------------------------------ public API --

  QualityInfo get quality => _quality;
  Stream<QualityInfo> get qualityStream => _qualityController.stream;

  bool get audioOnly => _audioOnly;
  Stream<bool> get audioOnlyStream => _audioOnlyController.stream;

  PlaybackRepeatMode get repeatMode => _repeatMode;
  Stream<PlaybackRepeatMode> get repeatModeStream => _repeatController.stream;

  String? get activePlaylistName => _activePlaylistName;
  Stream<String?> get activePlaylistStream => _playlistNameController.stream;

  bool get hasUserQueue => _hasUserQueue;
  Stream<bool> get hasUserQueueStream => _hasUserQueueController.stream;

  SleepTimerStatus get sleepTimer => _sleepTimerStatus;
  Stream<SleepTimerStatus> get sleepTimerStream => _sleepTimerController.stream;

  Stream<String> get noticeStream => _noticeController.stream;
  Stream<List<VideoItem>> get historyStream => _historyController.stream;

  bool get hasError => _error != null;

  double get volume => player.state.volume;

  Future<void> setVolume(double volume) => player.setVolume(volume.clamp(0.0, 100.0));

  /// Registers recommended/related candidates for YouTube-style Autoplay when
  /// the user has no explicit queue and is not inside a strict Playlist.
  void setAutoplayCandidates(String forVideoId, List<VideoItem> related) {
    if (mediaItem.value?.id != forVideoId) return;
    _autoplayCandidates = related;
    if (_activePlaylistName == null &&
        _index >= 0 &&
        _index + 1 >= queue.value.length &&
        related.isNotEmpty) {
      final nextAuto = _pickNextAutoplay();
      if (nextAuto != null) {
        youtube.prefetchStreams(<String>[nextAuto.id]);
      }
    }
  }

  /// Plays a single standalone video/song with NO auto-populated queue.
  /// When it finishes (or Next is tapped), playback seamlessly continues via
  /// YouTube-style Autoplay from Recommended videos/songs.
  Future<void> playSingle(VideoItem video, {bool? audioOnly}) async {
    if (audioOnly != null && _audioOnly != audioOnly) {
      _audioOnly = audioOnly;
      if (!_audioOnlyController.isClosed) _audioOnlyController.add(audioOnly);
    }
    _setActivePlaylistName(null);
    _setHasUserQueue(false);
    queue.add(<MediaItem>[_toMediaItem(video)]);
    await _playIndex(0);
  }

  /// Replaces the queue with [videos] and starts playing [index].
  /// When [playlistName] is set, the player enters strict playlist mode and
  /// plays ONLY the items inside that playlist.
  Future<void> playVideos(
    List<VideoItem> videos,
    int index, {
    bool shuffle = false,
    bool? audioOnly,
    String? playlistName,
  }) async {
    if (videos.isEmpty || index < 0 || index >= videos.length) return;
    if (audioOnly != null && _audioOnly != audioOnly) {
      _audioOnly = audioOnly;
      if (!_audioOnlyController.isClosed) _audioOnlyController.add(audioOnly);
    }
    _setActivePlaylistName(playlistName);
    _setHasUserQueue(playlistName == null && videos.length > 1);
    final ordered = List<VideoItem>.of(videos);
    var startIndex = index;
    if (shuffle && ordered.length > 1) {
      ordered.shuffle(_random);
      startIndex = 0;
    }
    queue.add(<MediaItem>[for (final v in ordered) _toMediaItem(v)]);
    await _playIndex(startIndex);
  }

  /// Clears any manual upcoming queue items while keeping the active track playing.
  void clearUserQueue() {
    final current = queue.value;
    if (current.isEmpty || _index < 0 || _index >= current.length) return;
    final active = current[_index];
    _index = 0;
    queue.add(<MediaItem>[active]);
    _setHasUserQueue(false);
    _broadcast();
  }

  /// Toggles between Video (Watch) mode and Audio (Music) mode.
  Future<void> setAudioOnly(bool value) async {
    if (_audioOnly == value) return;
    _audioOnly = value;
    if (!_audioOnlyController.isClosed) _audioOnlyController.add(value);
    _updateAutoPip();

    if (!value && _openedAudioOnly && _resolved != null && !_stopped) {
      final resolved = _resolved!;
      final option = resolved.pick(prefs.preferredQuality);
      if (option != null) {
        final resumeAt = player.state.position;
        final shouldPlay = _wantPlay;
        final token = ++_loadToken;
        _loading = true;
        _broadcast();
        try {
          await _stopPreviousSafely();
          if (token != _loadToken) return;
          await _openVideoOption(option, resolved, token, resumeAt: resumeAt);
          if (token != _loadToken) return;
          _openedAudioOnly = false;
          _publishQuality(QualityInfo(heights: resolved.heights, selected: option.height));
          _loading = false;
          if (shouldPlay) await player.play();
        } catch (e) {
          if (token != _loadToken) return;
          _error = _describe(e);
        }
        if (token == _loadToken) {
          _loading = false;
          _broadcast();
        }
        return;
      }
    }
    await _syncVideoTrack();
  }

  /// Enters native Picture-in-Picture mode on Android or iOS.
  Future<bool> enterPip() async {
    if (_stopped || _audioOnly || !pip.isSupported) return false;
    if (Platform.isAndroid) {
      return pip.enterPip();
    }

    final currentItem = mediaItem.value;
    if (currentItem == null) return false;

    String? url;
    String? userAgent;
    var isLocal = false;
    final local = _currentLocalFilePath;
    if (local != null && File(local).existsSync()) {
      url = local;
      isLocal = true;
    } else {
      // Fetch Apple-native HLS (.m3u8) or iOS muxed MP4 specifically for AVPlayer PiP
      final iosStream = await youtube.resolveIosPipStream(
        currentItem.id,
        existing: _resolved,
      );
      url = iosStream?.url.toString();
      userAgent = iosStream?.userAgent;
    }

    if (url == null || url.isEmpty) {
      _emitNotice('PiP unavailable for this video');
      return false;
    }

    final posMs = player.state.position.inMilliseconds;
    _iosPipActive = true;
    await player.pause();
    final ok = await pip.enterPip(
      url: url,
      userAgent: userAgent,
      positionMs: posMs,
      isLocalFile: isLocal,
    );
    if (!ok) {
      _iosPipActive = false;
      await _syncVideoTrack();
      if (_wantPlay) {
        await _activateSession();
        await player.play();
      }
      _emitNotice(pip.lastError ?? 'Could not start Picture-in-Picture');
    }
    return ok;
  }

  void _onIosPipClosed(Duration position, bool wasPlaying) {
    if (!_iosPipActive) return;
    _iosPipActive = false;
    if (_stopped) return;
    unawaited(
      Future<void>(() async {
        if (position > Duration.zero) {
          await player.seek(position);
        }
        await _syncVideoTrack();
        if (wasPlaying || _wantPlay) {
          _wantPlay = true;
          await _activateSession();
          await player.play();
        }
        _broadcast();
      }),
    );
  }

  /// Cycles repeat mode: off -> all -> one -> off.
  void cyclePlaybackRepeatMode() {
    _repeatMode = switch (_repeatMode) {
      PlaybackRepeatMode.off => PlaybackRepeatMode.all,
      PlaybackRepeatMode.all => PlaybackRepeatMode.one,
      PlaybackRepeatMode.one => PlaybackRepeatMode.off,
    };
    if (!_repeatController.isClosed) _repeatController.add(_repeatMode);
    _broadcast();
  }

  /// Shuffles the remaining items in the queue while keeping the active item
  /// playing cleanly at index 0.
  void shuffleUpcoming() {
    final current = List<MediaItem>.of(queue.value);
    if (current.length <= 2 || _index < 0 || _index >= current.length) return;
    final active = current.removeAt(_index);
    current.shuffle(_random);
    current.insert(0, active);
    _index = 0;
    queue.add(current);
    _broadcast();
    _prefetchUpcoming();
  }

  /// Configures or cancels the sleep timer.
  void setSleepTimer(Duration? duration, {bool endOfTrack = false}) {
    _sleepTickTimer?.cancel();
    _sleepTickTimer = null;

    if (endOfTrack) {
      _publishSleepTimer(const SleepTimerStatus(endOfTrack: true));
      return;
    }
    if (duration == null || duration <= Duration.zero) {
      _publishSleepTimer(SleepTimerStatus.off);
      return;
    }

    var remaining = duration;
    _publishSleepTimer(SleepTimerStatus(remaining: remaining));
    _sleepTickTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      remaining -= const Duration(seconds: 1);
      if (remaining <= Duration.zero) {
        timer.cancel();
        _sleepTickTimer = null;
        _publishSleepTimer(SleepTimerStatus.off);
        unawaited(pause());
        _emitNotice('Sleep timer finished — playback paused');
      } else {
        _publishSleepTimer(SleepTimerStatus(remaining: remaining));
      }
    });
  }

  void cancelSleepTimer() => setSleepTimer(null);

  /// Inserts [video] right after the currently playing item, creating an explicit
  /// user queue (or plays it immediately if nothing is active).
  Future<void> playNext(VideoItem video) async {
    final item = _toMediaItem(video);
    final current = List<MediaItem>.of(queue.value);
    if (_stopped || current.isEmpty || _index < 0) {
      await playSingle(video);
      return;
    }
    final insertAt = (_index + 1).clamp(0, current.length);
    current.insert(insertAt, item);
    queue.add(current);
    if (_activePlaylistName == null) _setHasUserQueue(true);
    _broadcast();
    youtube.prefetchStreams(<String>[video.id]);
  }

  /// Appends [video] to the end of the explicit user queue (or plays it
  /// immediately if nothing is active).
  Future<void> enqueue(VideoItem video) async {
    final item = _toMediaItem(video);
    final current = List<MediaItem>.of(queue.value);
    if (_stopped || current.isEmpty || _index < 0) {
      await playSingle(video);
      return;
    }
    current.add(item);
    queue.add(current);
    if (_activePlaylistName == null) _setHasUserQueue(true);
    _broadcast();
    if (_index + 1 == current.length - 1) {
      youtube.prefetchStreams(<String>[video.id]);
    }
  }

  /// Moves a queue item from [oldIndex] to [newIndex] while keeping the current track active.
  void moveQueueItem(int oldIndex, int newIndex) {
    final current = List<MediaItem>.of(queue.value);
    if (oldIndex < 0 ||
        oldIndex >= current.length ||
        newIndex < 0 ||
        newIndex >= current.length ||
        oldIndex == newIndex) {
      return;
    }
    final moved = current.removeAt(oldIndex);
    current.insert(newIndex, moved);
    if (_index == oldIndex) {
      _index = newIndex;
    } else if (oldIndex < _index && newIndex >= _index) {
      _index--;
    } else if (oldIndex > _index && newIndex <= _index) {
      _index++;
    }
    queue.add(current);
    _broadcast();
    _prefetchUpcoming();
  }

  /// Seeks relative to current position (e.g., -10s / +10s double-tap seek).
  Future<void> seekBy(Duration delta) async {
    final duration = player.state.duration;
    final rawMs = player.state.position.inMilliseconds + delta.inMilliseconds;
    final maxMs = duration.inMilliseconds;
    final clamped = maxMs > 0 ? rawMs.clamp(0, maxMs) : max(0, rawMs);
    await seek(Duration(milliseconds: clamped));
  }

  /// Switches quality for the current video, keeping position, and remembers the choice.
  Future<void> setQuality(int height) async {
    final resolved = _resolved;
    if (resolved == null || _loading) return;
    final option = resolved.optionForHeight(height);
    if (option == null) return;

    await prefs.setPreferredQuality(height);
    if (_audioOnly) {
      _publishQuality(QualityInfo(heights: resolved.heights, selected: option.height));
      return;
    }

    final resumeAt = player.state.position;
    final shouldPlay = _wantPlay;
    final token = ++_loadToken;
    _loading = true;
    _broadcast();
    try {
      await _stopPreviousSafely();
      if (token != _loadToken) return;
      await _openVideoOption(option, resolved, token, resumeAt: resumeAt);
      if (token != _loadToken) return;
      _openedAudioOnly = false;
      _publishQuality(QualityInfo(heights: resolved.heights, selected: option.height));
      _loading = false;
      if (shouldPlay) await player.play();
    } catch (e) {
      if (token != _loadToken) return;
      _error = _describe(e);
    }
    if (token == _loadToken) {
      _loading = false;
      _broadcast();
    }
  }

  // ------------------------------------------------------- audio_service API --

  @override
  Future<void> play() async {
    if (queue.value.isEmpty) return;
    if (_error != null) {
      await _playIndex(_index < 0 ? 0 : _index, forceRefresh: true);
      return;
    }
    _wantPlay = true;
    if (_ended) {
      _ended = false;
      await player.seek(Duration.zero);
    }
    if (!await _activateSession()) {
      _wantPlay = false;
      _broadcast();
      return;
    }
    await player.play();
    _updateAutoPip();
    _broadcast();
  }

  @override
  Future<void> pause() async {
    _wantPlay = false;
    await player.pause();
    _updateAutoPip();
    _broadcast();
  }

  @override
  Future<void> seek(Duration position) async {
    await player.seek(position);
    _ended = false;
    _broadcast();
  }

  @override
  Future<void> skipToNext() async {
    final len = queue.value.length;
    if (len == 0) return;
    if (_index + 1 < len) {
      await _playIndex(_index + 1);
      return;
    }
    if (_repeatMode == PlaybackRepeatMode.all) {
      await _playIndex(0);
      return;
    }
    if (_activePlaylistName == null) {
      final nextAuto = _pickNextAutoplay();
      if (nextAuto != null) {
        await playSingle(nextAuto);
      }
    }
  }

  @override
  Future<void> skipToPrevious() async {
    if (player.state.position > const Duration(seconds: 3) || _index <= 0) {
      await seek(Duration.zero);
    } else {
      await _playIndex(_index - 1);
    }
  }

  @override
  Future<void> skipToQueueItem(int index) => _playIndex(index);

  @override
  Future<void> addQueueItem(MediaItem mediaItem) async {
    final current = List<MediaItem>.of(queue.value)..add(mediaItem);
    queue.add(current);
    if (_stopped || _index < 0) {
      await _playIndex(current.length - 1);
    } else {
      if (_activePlaylistName == null) _setHasUserQueue(true);
      _broadcast();
    }
  }

  @override
  Future<void> removeQueueItemAt(int index) async {
    final current = List<MediaItem>.of(queue.value);
    if (index < 0 || index >= current.length) return;
    current.removeAt(index);
    queue.add(current);

    if (current.isEmpty) {
      await stop();
      return;
    }
    if (current.length <= 1 && _activePlaylistName == null) {
      _setHasUserQueue(false);
    }
    if (index < _index) {
      _index--;
      _broadcast();
    } else if (index == _index) {
      final nextIndex = index < current.length ? index : current.length - 1;
      await _playIndex(nextIndex);
    } else {
      _broadcast();
    }
  }

  @override
  Future<void> setSpeed(double speed) async {
    await player.setRate(speed);
    _broadcast();
  }

  @override
  Future<void> onTaskRemoved() async {
    if (!player.state.playing) {
      await stop();
    }
  }

  @override
  Future<void> stop() async {
    _loadToken++;
    _index = -1;
    _wantPlay = false;
    _loading = false;
    _ended = false;
    _error = null;
    _stopped = true;
    _retriedCurrentTrack = false;
    _resolved = null;
    _currentLocalFilePath = null;
    _openedAudioOnly = false;
    _iosPipActive = false;
    _segments = const <SponsorSegment>[];
    _skippedSegmentIndexes.clear();
    _autoplayCandidates = const <VideoItem>[];
    cancelSleepTimer();
    _setActivePlaylistName(null);
    _setHasUserQueue(false);
    _publishQuality(QualityInfo.empty);
    _updateAutoPip();
    unawaited(pip.stopPip());
    mediaItem.add(null);
    queue.add(const <MediaItem>[]);
    await player.stop();
    try {
      await _session?.setActive(false);
    } catch (_) {
      // Deactivation failures are harmless.
    }
    playbackState.add(PlaybackState());
    await super.stop();
  }

  // --------------------------------------------------------------- playback --

  Future<void> _configureFastMpv() async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.setProperty('cache', 'yes');
      await platform.setProperty('cache-pause-initial', 'no');
      await platform.setProperty('demuxer-lavf-probesize', '262144');
      await platform.setProperty('demuxer-lavf-analyzeduration', '0.5');
      await platform.setProperty('demuxer-max-bytes', '33554432');
      await platform.setProperty('demuxer-readahead-secs', '12');
      await platform.setProperty('network-timeout', '12');
      await platform.setProperty('audio-display', 'no');
      await platform.setProperty('hwdec', 'auto-safe');
    } catch (_) {
      // Non-fatal: mpv falls back to defaults.
    }
  }

  VideoItem? _pickNextAutoplay() {
    if (_activePlaylistName != null || _autoplayCandidates.isEmpty) return null;
    final currentId = mediaItem.value?.id;
    for (final candidate in _autoplayCandidates) {
      if (candidate.id != currentId && !_sessionPlayedIds.contains(candidate.id)) {
        return candidate;
      }
    }
    for (final candidate in _autoplayCandidates) {
      if (candidate.id != currentId) return candidate;
    }
    return null;
  }

  Future<void> _playIndex(
    int index, {
    bool forceRefresh = false,
    bool isRetry = false,
  }) async {
    final items = queue.value;
    if (index < 0 || index >= items.length) return;

    if (_iosPipActive) {
      _iosPipActive = false;
      unawaited(pip.stopPip());
    }

    final token = ++_loadToken;
    final currentItem = items[index];
    _index = index;
    _loading = true;
    _wantPlay = true;
    _ended = false;
    _stopped = false;
    _error = null;
    _resolved = null;
    _currentLocalFilePath = null;
    _openedAudioOnly = false;
    if (!isRetry) {
      _retriedCurrentTrack = false;
    }
    _segments = const <SponsorSegment>[];
    _skippedSegmentIndexes.clear();
    _sessionPlayedIds.add(currentItem.id);
    if (_sessionPlayedIds.length > 60) {
      _sessionPlayedIds.remove(_sessionPlayedIds.first);
    }
    _publishQuality(QualityInfo.empty);
    mediaItem.add(currentItem);
    _broadcast();
    if (!isRetry) {
      unawaited(_recordHistory(currentItem));
      unawaited(_loadSponsorSegments(currentItem.id, token));
    }

    // Stop previous track & activate AudioSession IN PARALLEL with stream resolution!
    // Stopping first clears stale duration/width/tracks from the previous video so
    // switching tracks NEVER attaches the new audio track prematurely or hits stale errors.
    final stopFuture = _stopPreviousSafely();
    final sessionFuture = _activateSession();

    try {
      // Prefer local offline download when available on disk (instant!).
      final offline = prefs.findDownload(currentItem.id);
      if (offline != null && File(offline.filePath).existsSync()) {
        _currentLocalFilePath = offline.filePath;
        await stopFuture;
        final sessionOk = await sessionFuture;
        if (token != _loadToken) return;
        await player.open(Media(offline.filePath), play: sessionOk && _wantPlay);
        if (token != _loadToken) return;
        await _syncVideoTrack();
        _loading = false;
        if (!sessionOk) _wantPlay = false;
        _updateAutoPip();
        _broadcast();
        _prefetchUpcoming();
        return;
      }

      final resolved = await youtube.resolveStreams(
        currentItem.id,
        forceRefresh: forceRefresh,
      );
      if (token != _loadToken) return;
      _resolved = resolved;

      final option = resolved.pick(prefs.preferredQuality);
      await stopFuture;
      final sessionOk = await sessionFuture;
      if (token != _loadToken) return;

      // FAST PATH for Audio (Music) mode: stream lightweight audio-only directly
      // with play:true — zero video download, zero audio-add stall!
      if (_audioOnly && resolved.audioOnlyUrl != null) {
        final platform = player.platform;
        if (platform is NativePlayer) {
          await platform.setProperty('user-agent', resolved.userAgent);
        }
        await player.open(
          Media(
            resolved.audioOnlyUrl.toString(),
            httpHeaders: <String, String>{'User-Agent': resolved.userAgent},
          ),
          play: sessionOk && _wantPlay,
        );
        if (token != _loadToken) return;
        _openedAudioOnly = true;
        _publishQuality(QualityInfo(heights: resolved.heights, selected: option?.height));
        _loading = false;
        if (!sessionOk) _wantPlay = false;
        _updateAutoPip();
        _broadcast();
        _prefetchUpcoming();
        return;
      }

      await _openVideoOption(
        option,
        resolved,
        token,
        autoPlayIfMuxed: sessionOk && _wantPlay,
      );
      if (token != _loadToken) return;

      _openedAudioOnly = false;
      _publishQuality(QualityInfo(heights: resolved.heights, selected: option?.height));
      _loading = false;

      if (_error == null && _wantPlay && sessionOk) {
        if (!player.state.playing) {
          await player.play();
        }
      } else {
        _wantPlay = false;
      }
      _updateAutoPip();
      _prefetchUpcoming();
    } catch (e) {
      if (token != _loadToken) return;
      // Auto-retry once with a fresh stream manifest before showing an error!
      if (!isRetry) {
        _retriedCurrentTrack = true;
        youtube.invalidateStreamCache(currentItem.id);
        await _playIndex(index, forceRefresh: true, isRetry: true);
        return;
      }
      _error = _describe(e);
      _wantPlay = false;
    }
    if (token == _loadToken) {
      _loading = false;
      _broadcast();
    }
  }

  /// Prefetches stream URLs for the next 2 upcoming items in the queue so
  /// track switching is nearly instantaneous.
  void _prefetchUpcoming() {
    final items = queue.value;
    if (items.length <= 1 || _index < 0) return;
    final ids = <String>[];
    for (var offset = 1; offset <= 2; offset++) {
      final nextIdx = _index + offset;
      if (nextIdx < items.length) {
        ids.add(items[nextIdx].id);
      }
    }
    if (ids.isNotEmpty) {
      youtube.prefetchStreams(ids);
    }
  }

  Future<void> _loadSponsorSegments(String videoId, int token) async {
    if (!prefs.sponsorBlockEnabled) return;
    final segments = await sponsorBlock.fetchSegments(videoId);
    if (token != _loadToken || _stopped) return;
    _segments = segments;
  }

  Future<void> _recordHistory(MediaItem item) async {
    try {
      final updated = await prefs.recordHistory(VideoItem.fromMediaItem(item));
      if (!_historyController.isClosed) _historyController.add(updated);
    } catch (_) {
      // Non-fatal.
    }
  }

  Future<void> _stopPreviousSafely() async {
    _ignoringErrors = true;
    try {
      await player.stop();
    } catch (_) {
      // Harmless if already idle.
    } finally {
      _ignoringErrors = false;
    }
  }

  /// Opens [option] (or audio-only fallback). Listens for the new stream's ready
  /// signal BEFORE calling `open()` so we never read stale state from the previous
  /// video and never miss a fast header load.
  Future<void> _openVideoOption(
    QualityOption? option,
    ResolvedStreams resolved,
    int token, {
    Duration? resumeAt,
    bool autoPlayIfMuxed = false,
  }) async {
    final platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('user-agent', resolved.userAgent);
    }

    final primary = option?.videoUrl ?? resolved.audioOnlyUrl;
    if (primary == null) throw StateError('No playable stream found.');

    final separateAudio = option?.audioUrl;
    final needsReadyWait =
        separateAudio != null || (resumeAt != null && resumeAt > Duration.zero);
    final shouldAutoPlay = autoPlayIfMuxed && !needsReadyWait;

    Completer<void>? readyCompleter;
    StreamSubscription<Duration>? durSub;
    StreamSubscription<int?>? widthSub;
    StreamSubscription<Tracks>? trackSub;

    if (needsReadyWait) {
      readyCompleter = Completer<void>();
      void finishReady() {
        if (!readyCompleter!.isCompleted) readyCompleter.complete();
      }

      durSub = player.stream.duration.listen((d) {
        if (d > Duration.zero) finishReady();
      });
      widthSub = player.stream.width.listen((w) {
        if (w != null && w > 0) finishReady();
      });
      trackSub = player.stream.tracks.listen((t) {
        if (t.video.length > 2) finishReady();
      });
    }

    try {
      await player.open(
        Media(
          primary.toString(),
          httpHeaders: <String, String>{'User-Agent': resolved.userAgent},
        ),
        play: shouldAutoPlay,
      );
      if (token != _loadToken) return;

      await _syncVideoTrack();
      if (token != _loadToken) return;

      if (readyCompleter != null) {
        try {
          await readyCompleter.future.timeout(const Duration(seconds: 5));
        } on TimeoutException {
          // Continue anyway; mpv may already be ready.
        }
        if (token != _loadToken) return;
      }

      if (separateAudio != null) {
        await player.setAudioTrack(AudioTrack.uri(separateAudio.toString()));
        if (token != _loadToken) return;
      }

      if (resumeAt != null && resumeAt > Duration.zero) {
        await player.seek(resumeAt);
      }
    } finally {
      await durSub?.cancel();
      await widthSub?.cancel();
      await trackSub?.cancel();
    }
  }

  void _updateAutoPip() {
    final allowAuto = !_stopped && !_audioOnly && (_wantPlay || player.state.playing);
    unawaited(pip.setAutoPip(allowAuto));
  }

  // ------------------------------------------------------- player listeners --

  void _listenToPlayer() {
    _subscriptions
      ..add(player.stream.playing.listen((_) {
        _updateAutoPip();
        _broadcast();
      }))
      ..add(player.stream.buffering.listen((_) => _broadcast()))
      ..add(player.stream.rate.listen((_) => _broadcast()))
      ..add(player.stream.completed.listen(_onCompleted))
      ..add(player.stream.duration.listen(_onDuration))
      ..add(player.stream.position.listen(_onPosition))
      ..add(player.stream.error.listen(_onPlayerError));
  }

  void _onCompleted(bool completed) {
    if (!completed || _loading || _stopped || _iosPipActive) return;
    if (_sleepTimerStatus.endOfTrack) {
      _publishSleepTimer(SleepTimerStatus.off);
      _ended = true;
      _wantPlay = false;
      _broadcast();
      _emitNotice('Sleep timer finished — paused after track');
      return;
    }
    if (_repeatMode == PlaybackRepeatMode.one) {
      _skippedSegmentIndexes.clear();
      unawaited(
        seek(Duration.zero).then((_) {
          if (!_stopped) return player.play();
          return null;
        }),
      );
      return;
    }
    if (_index + 1 < queue.value.length) {
      unawaited(skipToNext());
    } else if (_repeatMode == PlaybackRepeatMode.all && queue.value.isNotEmpty) {
      unawaited(_playIndex(0));
    } else if (_activePlaylistName == null && _pickNextAutoplay() != null) {
      unawaited(skipToNext());
    } else {
      _ended = true;
      _wantPlay = false;
      _updateAutoPip();
      _broadcast();
    }
  }

  void _onDuration(Duration duration) {
    final item = mediaItem.value;
    if (item != null && duration > Duration.zero) {
      final known = item.duration;
      if (known == null || (known - duration).abs() > const Duration(seconds: 2)) {
        mediaItem.add(item.copyWith(duration: duration));
      }
    }
    _broadcast();
  }

  void _onPosition(Duration position) {
    if (!_loading &&
        !_stopped &&
        !_iosPipActive &&
        prefs.sponsorBlockEnabled &&
        _segments.isNotEmpty) {
      for (var i = 0; i < _segments.length; i++) {
        if (_skippedSegmentIndexes.contains(i)) continue;
        final seg = _segments[i];
        if (position >= seg.start && position < seg.end - const Duration(milliseconds: 500)) {
          _skippedSegmentIndexes.add(i);
          unawaited(player.seek(seg.end));
          _emitNotice('Blocked ${seg.label}');
          break;
        }
      }
    }

    if (DateTime.now().difference(_lastBroadcast) > const Duration(seconds: 5)) {
      _broadcast();
    }
  }

  void _onPlayerError(String message) {
    if (_stopped || _ignoringErrors || message.isEmpty) return;
    // Ignore transient mpv teardown errors emitted while switching to a new track.
    if (_loading && _resolved == null) return;
    // Automatically recover once from transient 403 / expired URL errors
    if (!_retriedCurrentTrack &&
        _currentLocalFilePath == null &&
        _index >= 0 &&
        _index < queue.value.length) {
      _retriedCurrentTrack = true;
      final currentId = queue.value[_index].id;
      youtube.invalidateStreamCache(currentId);
      unawaited(_playIndex(_index, forceRefresh: true, isRetry: true));
      return;
    }
    _error = message;
    _wantPlay = false;
    _updateAutoPip();
    _broadcast();
  }

  // ---------------------------------------------------------- playback state --

  void _broadcast() {
    _lastBroadcast = DateTime.now();
    if (_stopped) return;

    final state = player.state;
    final playing = _loading ? _wantPlay : state.playing;
    playbackState.add(
      PlaybackState(
        controls: <MediaControl>[
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const <MediaAction>{MediaAction.seek},
        androidCompactActionIndices: const <int>[0, 1, 2],
        processingState: _processingState(state),
        playing: playing,
        updatePosition: state.position,
        bufferedPosition: state.buffer,
        speed: state.rate,
        queueIndex: _index < 0 ? null : _index,
        repeatMode: switch (_repeatMode) {
          PlaybackRepeatMode.off => AudioServiceRepeatMode.none,
          PlaybackRepeatMode.all => AudioServiceRepeatMode.all,
          PlaybackRepeatMode.one => AudioServiceRepeatMode.one,
        },
        errorCode: _error == null ? null : 1,
        errorMessage: _error,
      ),
    );
  }

  AudioProcessingState _processingState(PlayerState state) {
    if (_error != null) return AudioProcessingState.error;
    if (_loading) return AudioProcessingState.loading;
    if (_ended) return AudioProcessingState.completed;
    if (_index < 0) return AudioProcessingState.idle;
    if (state.buffering) return AudioProcessingState.buffering;
    return AudioProcessingState.ready;
  }

  void _publishQuality(QualityInfo info) {
    _quality = info;
    if (!_qualityController.isClosed) _qualityController.add(info);
  }

  void _setActivePlaylistName(String? name) {
    _activePlaylistName = name;
    if (!_playlistNameController.isClosed) _playlistNameController.add(name);
  }

  void _setHasUserQueue(bool value) {
    if (_hasUserQueue == value) return;
    _hasUserQueue = value;
    if (!_hasUserQueueController.isClosed) _hasUserQueueController.add(value);
  }

  void _publishSleepTimer(SleepTimerStatus status) {
    _sleepTimerStatus = status;
    if (!_sleepTimerController.isClosed) _sleepTimerController.add(status);
  }

  void _emitNotice(String message) {
    if (!_noticeController.isClosed) _noticeController.add(message);
  }

  MediaItem _toMediaItem(VideoItem v) {
    return MediaItem(
      id: v.id,
      title: v.title,
      artist: v.channel,
      duration: v.duration,
      artUri: Uri.parse(v.artworkUrl),
    );
  }

  String _describe(Object error) {
    final text = error.toString();
    return text.length > 180 ? '${text.substring(0, 180)}…' : text;
  }

  // -------------------------------------------------- audio session / focus --

  Future<void> _configureAudioSession() async {
    try {
      final session = await AudioSession.instance;
      _session = session;
      await session.configure(const AudioSessionConfiguration.music());
      _subscriptions
        ..add(session.interruptionEventStream.listen(_onInterruption))
        ..add(session.becomingNoisyEventStream.listen((_) => unawaited(pause())));
    } catch (_) {
      // Playback still works without focus handling.
    }
  }

  Future<bool> _activateSession() async {
    try {
      final session = _session ?? await AudioSession.instance;
      _session = session;
      return await session.setActive(true);
    } catch (_) {
      return true;
    }
  }

  void _onInterruption(AudioInterruptionEvent event) {
    if (_iosPipActive) return;
    if (event.begin) {
      switch (event.type) {
        case AudioInterruptionType.duck:
          unawaited(player.setVolume(30));
        case AudioInterruptionType.pause:
        case AudioInterruptionType.unknown:
          if (player.state.playing || _wantPlay) {
            _resumeAfterInterruption = event.type == AudioInterruptionType.pause;
            _wantPlay = false;
            unawaited(player.pause());
            _broadcast();
          }
      }
    } else {
      switch (event.type) {
        case AudioInterruptionType.duck:
          unawaited(player.setVolume(100));
        case AudioInterruptionType.pause:
          if (_resumeAfterInterruption) {
            _wantPlay = true;
            unawaited(player.play());
            _broadcast();
          }
          _resumeAfterInterruption = false;
        case AudioInterruptionType.unknown:
          _resumeAfterInterruption = false;
      }
    }
  }

  // -------------------------------------------------------------- lifecycle --

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        _inBackground = true;
        if (!pip.inPip && !_iosPipActive) {
          unawaited(_syncVideoTrack());
        }
      case AppLifecycleState.resumed:
        _inBackground = false;
        if (!_iosPipActive) {
          unawaited(_syncVideoTrack());
        }
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  Future<void> _syncVideoTrack() async {
    final enableVideo = (!_inBackground || pip.inPip) && !_audioOnly && !_iosPipActive;
    try {
      await player.setVideoTrack(enableVideo ? VideoTrack.auto() : VideoTrack.no());
    } catch (_) {
      // Ignore: no media loaded yet.
    }
  }
}
