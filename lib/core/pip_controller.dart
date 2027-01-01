import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';

typedef IosPipClosedCallback = void Function(Duration position, bool wasPlaying);

/// Cross-platform Picture-in-Picture bridge:
/// * **Android:** OS-level Activity PiP (`enterPictureInPictureMode`) + auto-PiP on Home.
/// * **iOS:** Native `AVPictureInPictureController` + `AVPlayerLayer` handoff.
class PipController {
  PipController() {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  static const MethodChannel _channel = MethodChannel('hmtyt/pip');

  final StreamController<bool> _inPipController = StreamController<bool>.broadcast();
  bool _inPip = false;
  String? _lastError;
  IosPipClosedCallback? onIosPipClosed;

  bool get inPip => _inPip;
  Stream<bool> get inPipStream => _inPipController.stream;
  String? get lastError => _lastError;

  bool get isSupported => Platform.isAndroid || Platform.isIOS;

  Future<void> setAutoPip(bool enabled) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('setAutoPip', <String, Object>{
        'enabled': enabled,
      });
    } catch (_) {
      // Ignore on unsupported devices.
    }
  }

  /// Enters Picture-in-Picture mode.
  /// On iOS, [url] must be a single-file stream (HLS `.m3u8`, muxed `.mp4`, or local path).
  Future<bool> enterPip({
    String? url,
    String? userAgent,
    int positionMs = 0,
    bool isLocalFile = false,
  }) async {
    if (!isSupported) return false;
    _lastError = null;
    try {
      final ok = await _channel.invokeMethod<bool>('enterPip', <String, Object?>{
        'url': url,
        'userAgent': userAgent,
        'positionMs': positionMs,
        'isLocalFile': isLocalFile,
      });
      return ok == true;
    } catch (e) {
      _lastError = e.toString();
      return false;
    }
  }

  Future<void> stopPip() async {
    if (!Platform.isIOS) return;
    try {
      await _channel.invokeMethod<void>('stopPip');
    } catch (_) {
      // Non-fatal.
    }
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'onPipModeChanged':
        final active = call.arguments == true;
        _inPip = active;
        if (!_inPipController.isClosed) _inPipController.add(active);
      case 'onPipError':
        if (call.arguments is String && (call.arguments as String).isNotEmpty) {
          _lastError = call.arguments as String;
        }
      case 'onIosPipClosed':
        _inPip = false;
        if (!_inPipController.isClosed) _inPipController.add(false);
        final args = call.arguments;
        if (args is Map) {
          final ms = args['positionMs'];
          final playing = args['playing'] == true;
          final pos = Duration(milliseconds: ms is num ? ms.round() : 0);
          onIosPipClosed?.call(pos, playing);
        }
    }
  }
}
