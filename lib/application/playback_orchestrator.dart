import 'dart:async';
import 'package:flutter/foundation.dart';
import '../domain/domain.dart';
import '../infrastructure/audio/audio_timeline_tracker.dart';

typedef TtsServiceResolver = ITTSStreamingService Function(TTSSettings settings);

class _SegmentBoundary {
  final int chapterIndex;
  final int chunkIndex;
  final double startSeconds;
  final double endSeconds;

  const _SegmentBoundary({
    required this.chapterIndex,
    required this.chunkIndex,
    required this.startSeconds,
    required this.endSeconds,
  });
}

class PlaybackOrchestrator {
  final IAudioQueuePlayer _player;
  final TtsServiceResolver _ttsResolver;
  final IAudioCacheRepository _cacheRepo;

  final StreamController<PlaybackState> _stateController =
      StreamController<PlaybackState>.broadcast();
  late PlaybackState _currentState;

  Stream<PlaybackState> get stateStream => _stateController.stream;
  PlaybackState get currentState => _currentState;

  int _operationEpoch = 0;
  bool _isDisposed = false;
  StreamSubscription<PlayerEvent>? _playerEventsSub;

  EpubBook? _currentBook;
  TTSSettings _currentSettings = const TTSSettings();
  double _speed = 1.0;
  bool _autoNext = true;

  // Segment boundaries in unscaled audio-content seconds (1.0x timebase)
  final List<_SegmentBoundary> _boundaries = [];
  double _chapterStartOffset = 0.0;
  double _currentTimelineEnd = 0.0;

  // Hybrid duration table for active chapter (chunkIndex -> unscaled seconds)
  final Map<int, double> _chapterDurations = {};
  final Map<int, ChunkStatus> _chunkStatuses = {};

  // Producer throttle control
  Completer<void>? _throttleCompleter;
  bool _isProducerActive = false;

  static const double baseRunwaySeconds = 15.0;

  double get _lowWater => baseRunwaySeconds * _speed;
  double get _highWater => baseRunwaySeconds * _speed * 2.0;

  PlaybackOrchestrator({
    required IAudioQueuePlayer player,
    required TtsServiceResolver ttsResolver,
    required IAudioCacheRepository cacheRepo,
  })  : _player = player,
        _ttsResolver = ttsResolver,
        _cacheRepo = cacheRepo {
    _currentState = PlaybackState.initial();
    _listenPlayerEvents();
  }

  void _listenPlayerEvents() {
    _playerEventsSub = _player.events.listen(
      _handlePlayerEvent,
      onError: (e) {
        debugPrint('[PlaybackOrchestrator] Player event error: $e');
        _transitionTo(PlaybackStatus.error, errorMessage: e.toString());
      },
    );
  }

  void _handlePlayerEvent(PlayerEvent event) {
    if (_isDisposed) return;

    switch (event) {
      case PositionUpdate(:final playedSeconds, :final bufferedSeconds):
        _onPlayerPositionUpdate(playedSeconds, bufferedSeconds);
      case BufferLow():
        _checkAndWakeProducer();
      case PlaybackFinished():
        _onPlaybackFinished();
      case PlaybackError(:final message):
        _transitionTo(PlaybackStatus.error, errorMessage: message);
    }
  }

  void _onPlayerPositionUpdate(double playedSeconds, double bufferedSeconds) {
    if (_boundaries.isEmpty) return;

    final runway = _player.runwaySeconds;
    if (runway < _lowWater) {
      _checkAndWakeProducer();
    }

    // Binary search to find active segment
    int low = 0;
    int high = _boundaries.length - 1;
    _SegmentBoundary activeBoundary = _boundaries.first;

    if (playedSeconds >= _boundaries.last.endSeconds) {
      activeBoundary = _boundaries.last;
    } else {
      while (low <= high) {
        final mid = (low + high) ~/ 2;
        final b = _boundaries[mid];
        if (playedSeconds < b.startSeconds) {
          high = mid - 1;
        } else if (playedSeconds >= b.endSeconds) {
          low = mid + 1;
        } else {
          activeBoundary = b;
          break;
        }
      }
    }

    final newChapter = activeBoundary.chapterIndex;
    final newChunk = activeBoundary.chunkIndex;

    // Handle cross-chapter rollover
    if (newChapter != _currentState.chapterIndex) {
      _chapterStartOffset = activeBoundary.startSeconds;
      _initChapterDurationTable(newChapter);
    }

    final chapterPlayed = (playedSeconds - _chapterStartOffset)
        .clamp(0.0, _calculateChapterTotalDuration());

    // Update chunk statuses
    if (newChunk != _currentState.chunkIndex ||
        newChapter != _currentState.chapterIndex) {
      if (_currentState.chapterIndex == newChapter) {
        _chunkStatuses[_currentState.chunkIndex] = ChunkStatus.ready;
      }
      _chunkStatuses[newChunk] = ChunkStatus.playing;
    }

    _currentState = _currentState.copyWith(
      chapterIndex: newChapter,
      chunkIndex: newChunk,
      playedSeconds: chapterPlayed,
      totalDuration: _calculateChapterTotalDuration(),
      runwaySeconds: runway,
      bufferedSeconds: bufferedSeconds,
      chunkStatuses: Map.unmodifiable(_chunkStatuses),
    );
    _emitState();
  }

  void _onPlaybackFinished() {
    if (_currentBook == null) return;
    final lastChapterIdx = _currentBook!.chapters.length - 1;
    final lastChunkIdx = _currentBook!.chapters.isNotEmpty &&
            _currentBook!.chapters[lastChapterIdx].chunks.isNotEmpty
        ? _currentBook!.chapters[lastChapterIdx].chunks.length - 1
        : 0;

    final isLastChapter = _currentState.chapterIndex >= lastChapterIdx;
    final isLastChunk = _currentState.chunkIndex >= lastChunkIdx;

    if (!_autoNext || (isLastChapter && isLastChunk)) {
      _transitionTo(PlaybackStatus.finished);
    }
  }

  void _checkAndWakeProducer() {
    if (_throttleCompleter != null && !_throttleCompleter!.isCompleted) {
      _throttleCompleter!.complete();
      _throttleCompleter = null;
    }
  }

  void _initChapterDurationTable(int chapterIndex) {
    _chapterDurations.clear();
    _chunkStatuses.clear();
    if (_currentBook == null ||
        chapterIndex < 0 ||
        chapterIndex >= _currentBook!.chapters.length) {
      return;
    }

    final chapter = _currentBook!.chapters[chapterIndex];
    for (int i = 0; i < chapter.chunks.length; i++) {
      // Seed with unscaled 1.0x character-count estimate (D14)
      _chapterDurations[i] = chapter.chunks[i].charCount / 15.0;
      _chunkStatuses[i] = ChunkStatus.idle;
    }
  }

  double _calculateChapterTotalDuration() {
    if (_chapterDurations.isEmpty) return 0.0;
    return _chapterDurations.values.fold<double>(0.0, (sum, d) => sum + d);
  }

  void _transitionTo(
    PlaybackStatus status, {
    String? errorMessage,
  }) {
    _currentState = _currentState.copyWith(
      status: status,
      errorMessage: () => errorMessage,
    );
    _emitState();
  }

  void _emitState() {
    if (!_stateController.isClosed) {
      _stateController.add(_currentState);
    }
  }

  // --- Public Playback Controls ---

  Future<void> play(
    EpubBook book,
    int chapterIndex,
    int chunkIndex,
    TTSSettings settings,
  ) async {
    _currentBook = book;
    _currentSettings = settings;
    _speed = settings.speed;

    _operationEpoch++;
    final epoch = _operationEpoch;
    _checkAndWakeProducer();

    await _player.clearAndReset();
    await _player.setSpeed(_speed);

    _boundaries.clear();
    _chapterStartOffset = 0.0;
    _currentTimelineEnd = 0.0;

    _initChapterDurationTable(chapterIndex);
    _chunkStatuses[chunkIndex] = ChunkStatus.loading;

    _currentState = PlaybackState(
      chapterIndex: chapterIndex,
      chunkIndex: chunkIndex,
      playedSeconds: 0.0,
      totalDuration: _calculateChapterTotalDuration(),
      runwaySeconds: 0.0,
      bufferedSeconds: 0.0,
      status: PlaybackStatus.buffering,
      chunkStatuses: Map.unmodifiable(_chunkStatuses),
      bufferingChunk: (chapterIndex: chapterIndex, chunkIndex: chunkIndex),
      autoNext: _autoNext,
    );
    _emitState();

    _startProducerLoop(epoch, chapterIndex, chunkIndex);
  }

  Future<void> pause() async {
    if (_currentState.status == PlaybackStatus.playing ||
        _currentState.status == PlaybackStatus.buffering) {
      await _player.pause();
      _transitionTo(PlaybackStatus.paused);
    }
  }

  Future<void> resume() async {
    if (_currentState.status == PlaybackStatus.paused) {
      await _player.play();
      _transitionTo(PlaybackStatus.playing);
      _checkAndWakeProducer();
    }
  }

  Future<void> stop() async {
    _operationEpoch++;
    _checkAndWakeProducer();
    await _player.stop();
    await _player.clearAndReset();

    _boundaries.clear();
    _chapterStartOffset = 0.0;
    _currentTimelineEnd = 0.0;
    _chunkStatuses.clear();

    _transitionTo(PlaybackStatus.idle);
  }

  Future<void> setSpeed(double speed) async {
    if (speed <= 0) return;
    _speed = speed;
    await _player.setSpeed(speed);
    if (_player.runwaySeconds < _lowWater) {
      _checkAndWakeProducer();
    }
  }

  void setAutoNext(bool enabled) {
    _autoNext = enabled;
    _currentState = _currentState.copyWith(autoNext: enabled);
    _emitState();
  }

  Future<void> seekToChunk(int chapterIndex, int chunkIndex) async {
    if (_currentBook == null) return;
    if (chapterIndex < 0 || chapterIndex >= _currentBook!.chapters.length) return;
    final chapter = _currentBook!.chapters[chapterIndex];
    if (chunkIndex < 0 || chunkIndex >= chapter.chunks.length) return;

    _operationEpoch++;
    final epoch = _operationEpoch;
    _checkAndWakeProducer();

    await _player.clearAndReset();

    _boundaries.clear();
    _chapterStartOffset = 0.0;
    _currentTimelineEnd = 0.0;

    _initChapterDurationTable(chapterIndex);
    _chunkStatuses[chunkIndex] = ChunkStatus.loading;

    _currentState = _currentState.copyWith(
      chapterIndex: chapterIndex,
      chunkIndex: chunkIndex,
      playedSeconds: 0.0,
      totalDuration: _calculateChapterTotalDuration(),
      runwaySeconds: 0.0,
      bufferedSeconds: 0.0,
      status: PlaybackStatus.buffering,
      chunkStatuses: Map.unmodifiable(_chunkStatuses),
      bufferingChunk: () => (chapterIndex: chapterIndex, chunkIndex: chunkIndex),
    );
    _emitState();

    _startProducerLoop(epoch, chapterIndex, chunkIndex);
  }

  Future<void> seekToTime(double chapterSeconds) async {
    if (_currentBook == null) return;
    final currentCh = _currentState.chapterIndex;
    if (currentCh < 0 || currentCh >= _currentBook!.chapters.length) return;

    final chapter = _currentBook!.chapters[currentCh];
    double accumulated = 0.0;
    int targetChunk = 0;

    for (int i = 0; i < chapter.chunks.length; i++) {
      final dur = _chapterDurations[i] ?? (chapter.chunks[i].charCount / 15.0);
      if (accumulated + dur > chapterSeconds) {
        targetChunk = i;
        break;
      }
      accumulated += dur;
      targetChunk = i;
    }

    await seekToChunk(currentCh, targetChunk);
  }

  Future<void> skipNext() async {
    if (_currentBook == null) return;
    final chapter = _currentBook!.chapters[_currentState.chapterIndex];
    if (_currentState.chunkIndex + 1 < chapter.chunks.length) {
      await seekToChunk(_currentState.chapterIndex, _currentState.chunkIndex + 1);
    } else if (_currentState.chapterIndex + 1 < _currentBook!.chapters.length) {
      await seekToChunk(_currentState.chapterIndex + 1, 0);
    }
  }

  Future<void> skipPrev() async {
    if (_currentBook == null) return;
    if (_currentState.chunkIndex > 0) {
      await seekToChunk(_currentState.chapterIndex, _currentState.chunkIndex - 1);
    } else if (_currentState.chapterIndex > 0) {
      final prevChapter = _currentBook!.chapters[_currentState.chapterIndex - 1];
      final lastChunk = prevChapter.chunks.isNotEmpty ? prevChapter.chunks.length - 1 : 0;
      await seekToChunk(_currentState.chapterIndex - 1, lastChunk);
    }
  }

  // --- Producer Loop Implementation ---

  void _startProducerLoop(int epoch, int startChapter, int startChunk) {
    if (_isProducerActive) return;
    _isProducerActive = true;
    _producerLoop(epoch, startChapter, startChunk).whenComplete(() {
      _isProducerActive = false;
    });
  }

  Future<void> _producerLoop(int epoch, int startChapter, int startChunk) async {
    int curChapter = startChapter;
    int curChunk = startChunk;

    while (!_isDisposed && epoch == _operationEpoch && _currentBook != null) {
      if (curChapter >= _currentBook!.chapters.length) break;
      final chapter = _currentBook!.chapters[curChapter];
      if (curChunk >= chapter.chunks.length) {
        if (_autoNext && curChapter + 1 < _currentBook!.chapters.length) {
          curChapter++;
          curChunk = 0;
          continue;
        } else {
          break;
        }
      }

      final chunk = chapter.chunks[curChunk];

      // Update buffering chunk record if not current active chunk
      if (curChunk != _currentState.chunkIndex || curChapter != _currentState.chapterIndex) {
        _currentState = _currentState.copyWith(
          bufferingChunk: () => (chapterIndex: curChapter, chunkIndex: curChunk),
        );
        _emitState();
      }

      // Check cache first
      final cacheKey = _cacheRepo.buildKey(
        bookId: _currentBook!.id,
        chapterIndex: curChapter,
        chunkIndex: curChunk,
        voice: _currentSettings.voice,
        model: _currentSettings.model,
        sampleRate: _currentSettings.sampleRate,
      );

      final cached = await _cacheRepo.getAudioChunk(cacheKey);
      if (epoch != _operationEpoch) return;

      if (cached != null) {
        await _enqueueCachedChunk(
          epoch: epoch,
          cached: cached,
          chapterIndex: curChapter,
          chunkIndex: curChunk,
          isParagraphEnd: chunk.isParagraphEnd,
        );
      } else {
        final success = await _streamAndEnqueueChunk(
          epoch: epoch,
          text: chunk.text,
          chapterIndex: curChapter,
          chunkIndex: curChunk,
          isParagraphEnd: chunk.isParagraphEnd,
          cacheKey: cacheKey,
        );
        if (!success) {
          return; // Awaits user intervention or aborted
        }
      }

      if (epoch != _operationEpoch) return;

      // Clear bufferingChunk when caught up
      if (_currentState.bufferingChunk?.chapterIndex == curChapter &&
          _currentState.bufferingChunk?.chunkIndex == curChunk) {
        _currentState = _currentState.copyWith(bufferingChunk: () => null);
        _emitState();
      }

      // Inter-chunk self-throttling
      while (!_isDisposed &&
          epoch == _operationEpoch &&
          _player.runwaySeconds >= _highWater) {
        _throttleCompleter = Completer<void>();
        await _throttleCompleter!.future;
      }

      if (epoch != _operationEpoch) return;

      // Advance chunk
      if (curChunk + 1 < chapter.chunks.length) {
        curChunk++;
      } else if (_autoNext && curChapter + 1 < _currentBook!.chapters.length) {
        curChapter++;
        curChunk = 0;
      } else {
        break;
      }
    }
  }

  Future<void> _enqueueCachedChunk({
    required int epoch,
    required AudioCacheItem cached,
    required int chapterIndex,
    required int chunkIndex,
    required bool isParagraphEnd,
  }) async {
    final rawPcm = isWavBytes(cached.bytes) ? wavToPcm(cached.bytes) : cached.bytes;
    int sampleRate = _currentSettings.sampleRate;
    if (isWavBytes(cached.bytes) && cached.bytes.length >= 28) {
      sampleRate = ByteData.sublistView(cached.bytes, 24, 28).getUint32(0, Endian.little);
    }

    final actualDuration = cached.duration ?? (rawPcm.length / (sampleRate * 2.0));

    if (epoch != _operationEpoch) return;

    if (chapterIndex == _currentState.chapterIndex) {
      _chapterDurations[chunkIndex] = actualDuration;
    }

    _addBoundary(chapterIndex, chunkIndex, actualDuration, isParagraphEnd);
    await _player.appendPcm(rawPcm, sampleRate: sampleRate);

    final silence = AudioTimelineTracker.createSilencePadding(
      isParagraphEnd: isParagraphEnd,
      sampleRate: sampleRate,
    );
    if (silence.isNotEmpty) {
      await _player.appendPcm(silence, sampleRate: sampleRate);
    }

    _chunkStatuses[chunkIndex] = ChunkStatus.ready;

    if (_currentState.status == PlaybackStatus.buffering &&
        chapterIndex == _currentState.chapterIndex &&
        chunkIndex == _currentState.chunkIndex) {
      _chunkStatuses[chunkIndex] = ChunkStatus.playing;
      _currentState = _currentState.copyWith(
        totalDuration: _calculateChapterTotalDuration(),
        chunkStatuses: Map.unmodifiable(_chunkStatuses),
      );
      await _player.play();
      _transitionTo(PlaybackStatus.playing);
    } else {
      _currentState = _currentState.copyWith(
        totalDuration: _calculateChapterTotalDuration(),
        chunkStatuses: Map.unmodifiable(_chunkStatuses),
      );
      _emitState();
    }
  }


  Future<bool> _streamAndEnqueueChunk({
    required int epoch,
    required String text,
    required int chapterIndex,
    required int chunkIndex,
    required bool isParagraphEnd,
    required String cacheKey,
  }) async {
    _chunkStatuses[chunkIndex] = ChunkStatus.loading;
    _emitState();

    bool attemptedRetry = false;

    while (epoch == _operationEpoch && !_isDisposed) {
      try {
        final tts = _ttsResolver(_currentSettings);
        final pcmDeltas = <Uint8List>[];
        int detectedSampleRate = _currentSettings.sampleRate;
        bool hasStartedPlaying = false;

        await for (final delta in tts.streamSpeech(text, _currentSettings)) {
          if (epoch != _operationEpoch) return false;
          detectedSampleRate = delta.sampleRate;
          pcmDeltas.add(delta.pcmBuffer);

          await _player.appendPcm(delta.pcmBuffer, sampleRate: delta.sampleRate);

          if (!hasStartedPlaying &&
              _currentState.status == PlaybackStatus.buffering &&
              chapterIndex == _currentState.chapterIndex &&
              chunkIndex == _currentState.chunkIndex) {
            hasStartedPlaying = true;
            _chunkStatuses[chunkIndex] = ChunkStatus.playing;
            await _player.play();
            _transitionTo(PlaybackStatus.playing);
          }
        }

        if (epoch != _operationEpoch) return false;

        // Concatenate PCM for caching
        final totalPcmLen = pcmDeltas.fold<int>(0, (sum, b) => sum + b.length);
        final fullPcm = Uint8List(totalPcmLen);
        int offset = 0;
        for (final b in pcmDeltas) {
          fullPcm.setRange(offset, offset + b.length, b);
          offset += b.length;
        }

        final actualDuration = totalPcmLen / (detectedSampleRate * 2.0);

        if (chapterIndex == _currentState.chapterIndex) {
          _chapterDurations[chunkIndex] = actualDuration;
        }

        _addBoundary(chapterIndex, chunkIndex, actualDuration, isParagraphEnd);

        // Inject silence padding
        final silence = AudioTimelineTracker.createSilencePadding(
          isParagraphEnd: isParagraphEnd,
          sampleRate: detectedSampleRate,
        );
        if (silence.isNotEmpty) {
          await _player.appendPcm(silence, sampleRate: detectedSampleRate);
        }

        // Cache completed chunk as WAV with exact duration
        final wavBytes = pcmToWav(
          fullPcm,
          sampleRate: detectedSampleRate,
          channels: 1,
        );
        await _cacheRepo.putAudioChunk(AudioCacheItem(
          key: cacheKey,
          bookId: _currentBook!.id,
          chapterIndex: chapterIndex,
          chunkIndex: chunkIndex,
          bytes: wavBytes,
          duration: actualDuration,
          timestamp: DateTime.now().millisecondsSinceEpoch,
          lastAccessedAt: DateTime.now().millisecondsSinceEpoch,
        ));

        _chunkStatuses[chunkIndex] = ChunkStatus.ready;
        _currentState = _currentState.copyWith(
          totalDuration: _calculateChapterTotalDuration(),
          chunkStatuses: Map.unmodifiable(_chunkStatuses),
        );
        _emitState();
        return true;
      } catch (e) {
        if (epoch != _operationEpoch) return false;
        debugPrint('[PlaybackOrchestrator] Error producing chunk ($chapterIndex, $chunkIndex): $e');

        // Error handling policy (D16)
        if (!attemptedRetry && _player.runwaySeconds > 0) {
          attemptedRetry = true;
          await Future.delayed(const Duration(seconds: 2));
          if (epoch != _operationEpoch) return false;
          continue; // retry once
        }

        if (_player.runwaySeconds == 0) {
          _chunkStatuses[chunkIndex] = ChunkStatus.error;
          await _player.pause();
          _transitionTo(PlaybackStatus.error, errorMessage: e.toString());
          return false;
        } else {
          // Skip failed chunk and continue forward
          _chunkStatuses[chunkIndex] = ChunkStatus.error;
          _emitState();
          return true;
        }
      }
    }

    return false;
  }

  void _addBoundary(
    int chapterIndex,
    int chunkIndex,
    double audioDuration,
    bool isParagraphEnd,
  ) {
    final silence = AudioTimelineTracker.getSilenceDuration(
      isParagraphEnd: isParagraphEnd,
    );
    final totalSegmentDuration = audioDuration + silence;
    final start = _currentTimelineEnd;
    final end = start + totalSegmentDuration;

    _boundaries.add(_SegmentBoundary(
      chapterIndex: chapterIndex,
      chunkIndex: chunkIndex,
      startSeconds: start,
      endSeconds: end,
    ));
    _currentTimelineEnd = end;
  }

  Future<void> dispose() async {
    _isDisposed = true;
    _operationEpoch++;
    _checkAndWakeProducer();
    await _playerEventsSub?.cancel();
    await _stateController.close();
  }
}
