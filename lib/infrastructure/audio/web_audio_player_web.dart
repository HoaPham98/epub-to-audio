import 'dart:async';
import 'dart:js_interop';
import 'package:flutter/foundation.dart';
import '../../domain/domain.dart';

@JS('_webAudioEngine')
external JSObject? get _webAudioEngine;

@JS('_registerWebAudioEndedCallback')
external void _registerWebAudioEndedCallback(JSFunction fn);

extension WebAudioEngineMethods on JSObject {
  external void appendPCMChunk(JSUint8Array pcmBytes, int sampleRate);
  external void queuePCMChunk(JSUint8Array pcmBytes, int sampleRate);
  external void play();
  external void pause();
  external void stop();
  external void clearAndReset();
  external void setPlaybackRate(double speed);
  external void setVolume(double volume);
  external double getPlayedContentSeconds();
  external double getBufferedContentSeconds();
  external double getRunwayContentSeconds();
}

class WebAudioStreamPlayerAdapter implements IAudioQueuePlayer {
  final StreamController<PlayerEvent> _eventsController =
      StreamController<PlayerEvent>.broadcast();

  double _bufferedSeconds = 0.0;
  double _playedSeconds = 0.0;
  double _speed = 1.0;
  double _volume = 1.0;
  Timer? _ticker;

  String _title = '';
  String _author = '';
  String? _coverUrl;
  String _chapterTitle = '';

  double get speed => _speed;
  double get volume => _volume;
  String get title => _title;
  String get author => _author;
  String? get coverUrl => _coverUrl;
  String get chapterTitle => _chapterTitle;

  WebAudioStreamPlayerAdapter() {
    try {
      _registerWebAudioEndedCallback(() {
        debugPrint('[WebAudioStreamPlayer] JS audio ended callback fired');
        _ticker?.cancel();
        _eventsController.add(const PlaybackFinished());
      }.toJS);
    } catch (e) {
      debugPrint('[WebAudioStreamPlayer] error registering ended callback: $e');
    }
  }

  @override
  Stream<PlayerEvent> get events => _eventsController.stream;

  @override
  double get bufferedSeconds {
    final engine = _webAudioEngine;
    if (engine != null) {
      try {
        return engine.getBufferedContentSeconds();
      } catch (_) {}
    }
    return _bufferedSeconds;
  }

  @override
  double get playedSeconds {
    final engine = _webAudioEngine;
    if (engine != null) {
      try {
        return engine.getPlayedContentSeconds();
      } catch (_) {}
    }
    return _playedSeconds;
  }

  @override
  double get runwaySeconds {
    final engine = _webAudioEngine;
    if (engine != null) {
      try {
        return engine.getRunwayContentSeconds();
      } catch (_) {}
    }
    return (bufferedSeconds - playedSeconds).clamp(0.0, double.infinity);
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) {
      final played = playedSeconds;
      final buffered = bufferedSeconds;
      final runway = runwaySeconds;
      _eventsController.add(PositionUpdate(
        playedSeconds: played,
        bufferedSeconds: buffered,
      ));
      if (runway < 2.0 && runway > 0) {
        _eventsController.add(BufferLow(runwaySeconds: runway));
      }
    });
  }

  @override
  Future<void> appendPcm(Uint8List pcm, {required int sampleRate}) async {
    _bufferedSeconds += pcm.length / (sampleRate * 2.0);
    try {
      final engine = _webAudioEngine;
      if (engine != null) {
        engine.appendPCMChunk(pcm.toJS, sampleRate);
      }
    } catch (e) {
      debugPrint('[WebAudioStreamPlayer] error in appendPcm: $e');
      _eventsController.add(PlaybackError(message: e.toString()));
    }
  }

  @override
  Future<void> clearAndReset() async {
    _ticker?.cancel();
    _bufferedSeconds = 0.0;
    _playedSeconds = 0.0;
    try {
      _webAudioEngine?.clearAndReset();
    } catch (e) {
      debugPrint('[WebAudioStreamPlayer] error in clearAndReset: $e');
    }
  }

  @override
  Future<void> play() async {
    try {
      _webAudioEngine?.play();
      _startTicker();
    } catch (e) {
      debugPrint('[WebAudioStreamPlayer] error in play(): $e');
      _eventsController.add(PlaybackError(message: e.toString()));
    }
  }

  @override
  Future<void> pause() async {
    try {
      _ticker?.cancel();
      _webAudioEngine?.pause();
    } catch (e) {
      debugPrint('[WebAudioStreamPlayer] error in pause(): $e');
    }
  }

  @override
  Future<void> stop() async {
    try {
      _ticker?.cancel();
      _webAudioEngine?.stop();
      _bufferedSeconds = 0.0;
      _playedSeconds = 0.0;
    } catch (e) {
      debugPrint('[WebAudioStreamPlayer] error in stop(): $e');
    }
  }

  @override
  Future<void> seek(double seconds) async {
    _playedSeconds = seconds;
  }

  @override
  Future<void> setSpeed(double speed) async {
    if (speed <= 0) return;
    _speed = speed;
    try {
      _webAudioEngine?.setPlaybackRate(speed);
    } catch (e) {
      debugPrint('[WebAudioStreamPlayer] error in setSpeed: $e');
    }
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0);
    try {
      _webAudioEngine?.setVolume(_volume);
    } catch (_) {}
  }

  int _currentChapterIndex = 0;

  @override
  int get currentChapterIndex => _currentChapterIndex;

  @override
  Future<void> loadBookPlaylist(
    EpubBook book, {
    int initialChapterIndex = 0,
    int initialChunkIndex = 0,
  }) async {
    _currentChapterIndex = initialChapterIndex;
  }

  @override
  Future<void> skipToChapter(int chapterIndex) async {
    _currentChapterIndex = chapterIndex;
  }

  @override
  Future<void> seekRelative(double deltaSeconds) async {
    final target = (playedSeconds + deltaSeconds).clamp(0.0, bufferedSeconds);
    await seek(target);
  }

  @override
  Future<void> updateMetadata({
    required String title,
    required String author,
    String? coverUrl,
    required String chapterTitle,
  }) async {
    _title = title;
    _author = author;
    _coverUrl = coverUrl;
    _chapterTitle = chapterTitle;
  }

  @override
  Future<void> dispose() async {
    _ticker?.cancel();
    try {
      _webAudioEngine?.stop();
    } catch (_) {}
    await _eventsController.close();
  }
}

IAudioQueuePlayer createPlatformAudioPlayer() => WebAudioStreamPlayerAdapter();
