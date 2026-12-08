import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;

import '../../domain/domain.dart';

class NativeAudioStreamPlayerAdapter implements IAudioQueuePlayer {
  final StreamController<PlayerEvent> _eventsController =
      StreamController<PlayerEvent>.broadcast();

  final AudioPlayer? _customPlayer;
  AudioPlayer? _player;
  ConcatenatingAudioSource? _playlist;
  final List<double> _playlistItemDurations = [];
  final List<File> _tempFiles = [];
  int _chunkCounter = 0;
  bool _playerInitialized = false;

  double _bufferedSeconds = 0.0;
  double _playedSeconds = 0.0;
  bool _isPlaying = false;
  double _speed = 1.0;
  double _volume = 1.0;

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

  NativeAudioStreamPlayerAdapter({AudioPlayer? audioPlayer})
      : _customPlayer = audioPlayer;

  @override
  Stream<PlayerEvent> get events => _eventsController.stream;

  @override
  double get bufferedSeconds => _bufferedSeconds;

  @override
  double get playedSeconds => _playedSeconds;

  @override
  double get runwaySeconds =>
      (_bufferedSeconds - _playedSeconds).clamp(0.0, double.infinity);

  Directory? _tempDirInstance;
  Future<Directory> _getTempDir() async {
    if (_tempDirInstance != null && await _tempDirInstance!.exists()) {
      return _tempDirInstance!;
    }
    final base = Directory.systemTemp;
    final dir = Directory(p.join(base.path, 'epub_to_audio_stream_$pid'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _tempDirInstance = dir;
    return dir;
  }

  Future<void> _cleanupTempFiles() async {
    for (final f in _tempFiles) {
      try {
        if (await f.exists()) {
          await f.delete();
        }
      } catch (_) {}
    }
    _tempFiles.clear();
  }

  bool _isWidgetsBindingInitialized() {
    try {
      WidgetsBinding.instance;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _initPlayer() async {
    if (_playerInitialized) return;
    _playerInitialized = true;

    if (!_isWidgetsBindingInitialized() && _customPlayer == null) {
      _player = null;
      return;
    }

    try {
      final player = _customPlayer ?? AudioPlayer();
      await player.setSpeed(_speed);
      await player.setVolume(_volume);

      player.playerStateStream.listen((state) {
        if (state.processingState == ProcessingState.completed) {
          final currentIdx = player.currentIndex ?? 0;
          if (_playlist == null || currentIdx >= _playlist!.length - 1) {
            _isPlaying = false;
            _playedSeconds = _bufferedSeconds;
            _eventsController.add(const PlaybackFinished());
          }
        }
      });

      player.positionStream.listen((_) => _updatePlayedPosition());
      player.currentIndexStream.listen((_) => _updatePlayedPosition());

      _player = player;
    } catch (e) {
      debugPrint('[NativeAudioStreamPlayer] Init fallback: $e');
      _player = null;
    }
  }

  void _updatePlayedPosition() {
    if (_player == null) return;
    final currentIdx = _player!.currentIndex ?? 0;
    double completedSeconds = 0.0;
    for (int i = 0; i < currentIdx && i < _playlistItemDurations.length; i++) {
      completedSeconds += _playlistItemDurations[i];
    }
    final inItem = _player!.position.inMilliseconds / 1000.0;
    _playedSeconds = (completedSeconds + inItem).clamp(0.0, _bufferedSeconds);

    _eventsController.add(PositionUpdate(
      playedSeconds: _playedSeconds,
      bufferedSeconds: _bufferedSeconds,
    ));

    final runway = runwaySeconds;
    if (runway < 2.0 && runway > 0) {
      _eventsController.add(BufferLow(runwaySeconds: runway));
    }
  }

  @override
  Future<void> appendPcm(Uint8List pcm, {required int sampleRate}) async {
    if (pcm.isEmpty) return;

    final pcmDuration = pcm.length / (sampleRate * 2.0);
    _bufferedSeconds += pcmDuration;
    _playlistItemDurations.add(pcmDuration);

    final wavBytes = pcmToWav(pcm, sampleRate: sampleRate, channels: 1);
    final tempDir = await _getTempDir();
    final tempFile = File(
      p.join(tempDir.path, 'chunk_${_chunkCounter++}.wav'),
    );
    await tempFile.writeAsBytes(wavBytes, flush: true);
    _tempFiles.add(tempFile);

    await _initPlayer();

    if (_player != null) {
      try {
        final audioSource = AudioSource.file(tempFile.path);
        if (_playlist == null) {
          _playlist = ConcatenatingAudioSource(children: [audioSource]);
          await _player!.setAudioSource(_playlist!);
          if (_isPlaying) {
            await _player!.play();
          }
        } else {
          await _playlist!.add(audioSource);
          if (_isPlaying && !_player!.playing) {
            await _player!.play();
          }
        }
      } catch (e) {
        debugPrint('[NativeAudioStreamPlayer] Error appending to playlist: $e');
        _eventsController.add(PlaybackError(message: e.toString()));
      }
    }

    _eventsController.add(PositionUpdate(
      playedSeconds: _playedSeconds,
      bufferedSeconds: _bufferedSeconds,
    ));
  }

  @override
  Future<void> clearAndReset() async {
    _bufferedSeconds = 0.0;
    _playedSeconds = 0.0;
    _playlistItemDurations.clear();
    _playlist = null;

    if (_player != null) {
      try {
        await _player!.stop();
      } catch (e) {
        debugPrint('[NativeAudioStreamPlayer] Error clearing player: $e');
      }
    }
    await _cleanupTempFiles();
  }

  @override
  Future<void> play() async {
    _isPlaying = true;
    await _initPlayer();
    if (_player != null && _playlist != null) {
      try {
        await _player!.play();
      } catch (e) {
        debugPrint('[NativeAudioStreamPlayer] Error playing: $e');
        _eventsController.add(PlaybackError(message: e.toString()));
      }
    }
  }

  @override
  Future<void> pause() async {
    _isPlaying = false;
    if (_player != null) {
      try {
        await _player!.pause();
      } catch (e) {
        debugPrint('[NativeAudioStreamPlayer] Error pausing: $e');
      }
    }
  }

  @override
  Future<void> stop() async {
    _isPlaying = false;
    await clearAndReset();
  }

  @override
  Future<void> seek(double seconds) async {
    _playedSeconds = seconds;
  }

  @override
  Future<void> setSpeed(double speed) async {
    if (speed <= 0) return;
    _speed = speed;
    if (_player != null) {
      try {
        await _player!.setSpeed(speed);
      } catch (e) {
        debugPrint('[NativeAudioStreamPlayer] Error setting speed: $e');
      }
    }
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0);
    if (_player != null) {
      try {
        await _player!.setVolume(_volume);
      } catch (e) {
        debugPrint('[NativeAudioStreamPlayer] Error setting volume: $e');
      }
    }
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
    final target = (_playedSeconds + deltaSeconds).clamp(0.0, _bufferedSeconds);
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
    if (_player != null) {
      try {
        await _player!.dispose();
      } catch (_) {}
    }
    await _cleanupTempFiles();
    await _eventsController.close();
  }
}

IAudioQueuePlayer createPlatformAudioPlayer() =>
    NativeAudioStreamPlayerAdapter();
