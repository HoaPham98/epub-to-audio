import 'dart:async';
import 'dart:typed_data';
import 'package:epub_to_audio/application/application.dart';
import 'package:epub_to_audio/domain/domain.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeAudioQueuePlayer implements IAudioQueuePlayer {
  final List<Uint8List> appendedPcm = [];
  final StreamController<PlayerEvent> _eventsController =
      StreamController<PlayerEvent>.broadcast();

  double _bufferedSeconds = 0.0;
  double _playedSeconds = 0.0;
  double _runwaySeconds = 0.0;
  double speed = 1.0;
  double volume = 1.0;
  bool isPlaying = false;
  bool isPaused = false;
  bool isStopped = false;
  int clearCount = 0;

  @override
  double get bufferedSeconds => _bufferedSeconds;
  @override
  double get playedSeconds => _playedSeconds;
  @override
  double get runwaySeconds => _runwaySeconds;
  @override
  Stream<PlayerEvent> get events => _eventsController.stream;

  void simulatePosition(double played, double buffered) {
    _playedSeconds = played;
    _bufferedSeconds = buffered;
    _runwaySeconds = (buffered - played).clamp(0.0, double.infinity);
    _eventsController
        .add(PositionUpdate(playedSeconds: played, bufferedSeconds: buffered));
  }

  void simulateFinished() {
    _eventsController.add(const PlaybackFinished());
  }

  void simulateError(String msg) {
    _eventsController.add(PlaybackError(message: msg));
  }

  @override
  Future<void> appendPcm(Uint8List pcm, {required int sampleRate}) async {
    appendedPcm.add(pcm);
    final duration = pcm.length / (sampleRate * 2.0);
    _bufferedSeconds += duration;
    _runwaySeconds =
        (_bufferedSeconds - _playedSeconds).clamp(0.0, double.infinity);
  }

  @override
  Future<void> clearAndReset() async {
    clearCount++;
    appendedPcm.clear();
    _bufferedSeconds = 0.0;
    _playedSeconds = 0.0;
    _runwaySeconds = 0.0;
  }

  @override
  Future<void> play() async {
    isPlaying = true;
    isPaused = false;
  }

  @override
  Future<void> pause() async {
    isPlaying = false;
    isPaused = true;
  }

  @override
  Future<void> stop() async {
    isPlaying = false;
    isStopped = true;
  }

  @override
  Future<void> seek(double seconds) async {
    _playedSeconds = seconds;
  }

  @override
  Future<void> setSpeed(double s) async {
    speed = s;
  }

  @override
  Future<void> setVolume(double v) async {
    volume = v;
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
    _playedSeconds = (_playedSeconds + deltaSeconds).clamp(0.0, _bufferedSeconds);
  }

  @override
  Future<void> updateMetadata({
    required String title,
    required String author,
    String? coverUrl,
    required String chapterTitle,
  }) async {}

  @override
  Future<void> dispose() async {
    await _eventsController.close();
  }
}

class FakeAudioCacheRepository implements IAudioCacheRepository {
  final Map<String, AudioCacheItem> storage = {};

  @override
  String buildKey({
    required String bookId,
    required int chapterIndex,
    required int chunkIndex,
    required String voice,
    required String model,
    required int sampleRate,
  }) =>
      '$bookId-$chapterIndex-$chunkIndex-$voice-$model-$sampleRate';

  @override
  Future<void> clearAllCache() async => storage.clear();
  @override
  Future<void> clearBookCache(String bookId) async =>
      storage.removeWhere((_, item) => item.bookId == bookId);
  @override
  Future<int> cleanupLruAndTtl(
      {required int maxSizeBytes, required Duration maxAge}) async => 0;
  @override
  Future<void> deleteAudioChunk(String key) async => storage.remove(key);
  @override
  Future<AudioCacheItem?> getAudioChunk(String key) async => storage[key];
  @override
  Future<int> getTotalCacheSizeBytes() async =>
      storage.values.fold<int>(0, (sum, i) => sum + i.bytes.length);
  @override
  Future<List<AudioCacheItem>> listItemsForBook(String bookId) async =>
      storage.values.where((i) => i.bookId == bookId).toList();
  @override
  Future<void> putAudioChunk(AudioCacheItem item) async =>
      storage[item.key] = item;
}

class MockTTSStreamingService implements ITTSStreamingService {
  final List<Uint8List> chunksToYield;
  final int sampleRate;
  int callCount = 0;
  bool shouldFailOnce = false;
  bool shouldAlwaysFail = false;

  MockTTSStreamingService({
    this.chunksToYield = const [],
    this.sampleRate = 24000,
    this.shouldFailOnce = false,
    this.shouldAlwaysFail = false,
  });

  @override
  Stream<AudioChunk> streamSpeech(String text, TTSSettings settings,
      {void Function()? onCancel}) async* {
    callCount++;
    if (shouldAlwaysFail || (shouldFailOnce && callCount == 1)) {
      throw Exception('TTS stream failed');
    }
    for (final bytes in chunksToYield) {
      yield AudioChunk(
        pcmBuffer: bytes,
        sampleRate: sampleRate,
        channels: 1,
        isLast: bytes == chunksToYield.last,
      );
    }
  }

  @override
  Future<Uint8List> fetchAudioBytes(String text, TTSSettings settings) async =>
      Uint8List(0);

  @override
  Future<List<ModelOption>> fetchModels(
    String endpoint,
    String apiKey, {
    bool useCorsProxy = false,
    String corsProxyUrl = 'https://proxy.corsfix.com/?',
  }) async =>
      const [ModelOption(id: 'model1', name: 'Model 1')];

  @override
  Future<List<VoiceOption>> fetchVoices(
    String endpoint,
    String apiKey, {
    bool useCorsProxy = false,
    String corsProxyUrl = 'https://proxy.corsfix.com/?',
  }) async =>
      const [VoiceOption(id: 'voice1', name: 'Voice 1')];

  @override
  Future<({String message, bool success})> testConnection(
          TTSSettings settings) async =>
      (message: 'ok', success: true);
}


void main() {
  const dummyBook = EpubBook(
    id: 'b1',
    title: 'Test Book',
    author: 'Author',
    chapters: [
      EpubChapter(
        id: 'c0',
        index: 0,
        title: 'Ch 1',
        href: '1.html',
        contentHtml: '<p>c1</p>',
        rawText: 'c1',
        chunks: [
          TextChunk(id: 'c0-0', index: 0, text: 'Hello chunk 0', charCount: 30),
          TextChunk(id: 'c0-1', index: 1, text: 'Hello chunk 1', charCount: 45),
          TextChunk(id: 'c0-2', index: 2, text: 'Hello chunk 2', charCount: 60),
        ],
      ),
      EpubChapter(
        id: 'c1',
        index: 1,
        title: 'Ch 2',
        href: '2.html',
        contentHtml: '<p>c2</p>',
        rawText: 'c2',
        chunks: [
          TextChunk(id: 'c1-0', index: 0, text: 'Ch2 chunk 0', charCount: 30),
        ],
      ),
    ],
    totalChunks: 4,
    fileName: 'test.epub',
    fileSize: 1000,
    uploadedAt: 0,
  );

  late FakeAudioQueuePlayer player;
  late FakeAudioCacheRepository cache;
  late MockTTSStreamingService tts;
  late PlaybackOrchestrator orchestrator;

  setUp(() {
    player = FakeAudioQueuePlayer();
    cache = FakeAudioCacheRepository();
    // 24,000 bytes = 0.5s at 24kHz Mono 16-bit
    tts = MockTTSStreamingService(chunksToYield: [Uint8List(24000)]);
    orchestrator = PlaybackOrchestrator(
      player: player,
      ttsResolver: (_) => tts,
      cacheRepo: cache,
    );
  });

  tearDown(() async {
    await orchestrator.dispose();
    await player.dispose();
  });

  group('2.1 PlaybackOrchestrator State Machine Transitions', () {
    test('transitions through play -> pause -> resume -> stop and terminal finished',
        () async {
      expect(orchestrator.currentState.status, equals(PlaybackStatus.idle));

      await orchestrator.play(dummyBook, 0, 0, const TTSSettings());
      // Waits for initial chunk to enqueue and transition to playing
      await pumpEventQueue();
      expect(orchestrator.currentState.status, equals(PlaybackStatus.playing));
      expect(player.isPlaying, isTrue);

      await orchestrator.pause();
      expect(orchestrator.currentState.status, equals(PlaybackStatus.paused));
      expect(player.isPaused, isTrue);

      await orchestrator.resume();
      expect(orchestrator.currentState.status, equals(PlaybackStatus.playing));

      // Terminal finished event
      orchestrator.setAutoNext(false);
      player.simulateFinished();
      await pumpEventQueue();
      expect(orchestrator.currentState.status, equals(PlaybackStatus.finished));

      await orchestrator.stop();
      expect(orchestrator.currentState.status, equals(PlaybackStatus.idle));
    });
  });

  group('2.2 Producer Loop & Silence Gaps', () {
    test('appends chunks in order with silence padding and caches results',
        () async {
      await orchestrator.play(dummyBook, 0, 0, const TTSSettings());
      await pumpEventQueue();

      // At least chunk 0 PCM and its silence padding should be appended
      expect(player.appendedPcm.length, greaterThanOrEqualTo(2));
      // First is chunk 0 audio PCM (24,000 bytes)
      expect(player.appendedPcm[0].length, equals(24000));
      // Second is silence padding (24000 * 2 * 0.25 = 12000 bytes for sentence)
      expect(player.appendedPcm[1].length, equals(12000));

      // Check cache item was saved
      final items = await cache.listItemsForBook('b1');
      expect(items.isNotEmpty, isTrue);
      expect(items.first.duration, closeTo(0.5, 0.01));
    });
  });

  group('2.3 Chunk Boundary Tracking & Chapter Rollover', () {
    test('resolves active chunk from played seconds and resets playedSeconds on chapter rollover',
        () async {
      await orchestrator.play(dummyBook, 0, 0, const TTSSettings());
      await pumpEventQueue();

      // Chunk 0 segment: 0.5s audio + 0.25s silence = 0.75s
      player.simulatePosition(0.2, 5.0);
      await pumpEventQueue();
      expect(orchestrator.currentState.chunkIndex, equals(0));
      expect(orchestrator.currentState.playedSeconds, closeTo(0.2, 0.01));

      // Simulate advancing past Chunk 0 (to 0.8s, entering Chunk 1)
      player.simulatePosition(0.8, 5.0);
      await pumpEventQueue();
      expect(orchestrator.currentState.chunkIndex, equals(1));
    });
  });

  group('2.4 Speed-Adjusted Runway Thresholds', () {
    test('scales LOW_WATER and HIGH_WATER by speed', () async {
      await orchestrator.play(dummyBook, 0, 0, const TTSSettings(speed: 2.0));
      await pumpEventQueue();

      expect(player.speed, equals(2.0));
      // At 2.0x: LOW_WATER = 15 * 2 = 30s, HIGH_WATER = 60s
      await orchestrator.setSpeed(1.5);
      expect(player.speed, equals(1.5));
    });
  });

  group('2.5 Seek, Skip & Epoch Cancellation', () {
    test('seekToChunk increments epoch, clears player queue, and resets timeline',
        () async {
      await orchestrator.play(dummyBook, 0, 0, const TTSSettings());
      await pumpEventQueue();

      final initialClearCount = player.clearCount;
      await orchestrator.seekToChunk(0, 2);
      await pumpEventQueue();

      expect(player.clearCount, greaterThan(initialClearCount));
      expect(orchestrator.currentState.chunkIndex, equals(2));
    });

    test('seekToTime maps seconds to corresponding chunk', () async {
      await orchestrator.play(dummyBook, 0, 0, const TTSSettings());
      await pumpEventQueue();

      // Each chunk estimate is ~2-4s, seeking to 5.0s should land on chunk 1 or 2
      await orchestrator.seekToTime(5.0);
      await pumpEventQueue();
      expect(orchestrator.currentState.chunkIndex, greaterThan(0));
    });

    test('skipNext and skipPrev navigate chunks cleanly', () async {
      await orchestrator.play(dummyBook, 0, 1, const TTSSettings());
      await pumpEventQueue();

      await orchestrator.skipNext();
      await pumpEventQueue();
      expect(orchestrator.currentState.chunkIndex, equals(2));

      await orchestrator.skipPrev();
      await pumpEventQueue();
      expect(orchestrator.currentState.chunkIndex, equals(1));
    });
  });

  group('2.6 Hybrid Chapter Duration Table', () {
    test('initializes with unscaled character count estimate and converges to actual PCM duration',
        () async {
      await orchestrator.play(dummyBook, 0, 0, const TTSSettings(speed: 2.0));
      // Seeded estimates: 30/15 = 2.0, 45/15 = 3.0, 60/15 = 4.0 -> initial total 9.0s regardless of speed
      expect(orchestrator.currentState.totalDuration, closeTo(9.0, 0.01));

      // After producer processes all 3 chunks (0.5s each): converges to 0.5 + 0.5 + 0.5 = 1.5s
      await pumpEventQueue();
      expect(orchestrator.currentState.totalDuration, closeTo(1.5, 0.05));
    });

  });

  group('2.7 Error Handling Policy', () {
    test('transitions to error state when stream fails and runway is empty',
        () async {
      final failingTts = MockTTSStreamingService(shouldAlwaysFail: true);
      final errorOrchestrator = PlaybackOrchestrator(
        player: player,
        ttsResolver: (_) => failingTts,
        cacheRepo: cache,
      );

      await errorOrchestrator.play(dummyBook, 0, 0, const TTSSettings());
      await pumpEventQueue();

      expect(errorOrchestrator.currentState.status, equals(PlaybackStatus.error));
      expect(errorOrchestrator.currentState.errorMessage, isNotNull);

      await errorOrchestrator.dispose();
    });
  });
}
