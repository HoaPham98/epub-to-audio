import 'dart:async';
import 'dart:typed_data';
import 'package:epub_to_audio/application/application.dart';
import 'package:epub_to_audio/domain/domain.dart';
import 'package:flutter_test/flutter_test.dart';

// --- FAKES / MOCKS ---

class FakeBookRepository implements IBookRepository {
  final Map<String, EpubBook> books = {};
  PlaybackProgress? lastProgress;
  TTSSettings settings = const TTSSettings();

  @override
  Future<void> deleteBook(String id) async => books.remove(id);

  @override
  Future<EpubBook?> getBook(String id) async => books[id];

  @override
  Future<List<EpubBook>> getBooks() async => books.values.toList();

  @override
  Future<PlaybackProgress?> getLastProgress(String bookId) async =>
      lastProgress;

  @override
  Future<TTSSettings> getSettings() async => settings;

  @override
  Future<void> saveBook(EpubBook book) async => books[book.id] = book;

  @override
  Future<void> saveProgress(
          String bookId, PlaybackProgress progress) async =>
      lastProgress = progress;

  @override
  Future<void> saveSettings(TTSSettings settings) async =>
      this.settings = settings;
}

class FakeEpubParser implements IEpubParser {
  @override
  Future<EpubBook> parse(Uint8List bytes, {String? fileName}) async {
    return EpubBook(
      id: 'test-book-1',
      title: 'Sample Test Book',
      author: 'Author Name',
      chapters: [
        const EpubChapter(
          id: 'ch-0',
          index: 0,
          title: 'Chương 1',
          href: 'ch1.html',
          contentHtml: '<p>Content</p>',
          rawText: 'Content',
          chunks: [
            TextChunk(
              id: 'ch-0-ck-0',
              index: 0,
              text: 'Câu mở đầu chương 1 rất hay.',
              charCount: 28,
              isParagraphEnd: true,
            ),
          ],
        )
      ],
      totalChunks: 1,
      fileName: fileName ?? 'sample.epub',
      fileSize: bytes.length,
      uploadedAt: 12345678,
    );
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
  }) {
    return '$bookId-$chapterIndex-$chunkIndex-$voice-$model-$sampleRate';
  }

  @override
  Future<void> clearAllCache() async => storage.clear();

  @override
  Future<void> clearBookCache(String bookId) async {
    storage.removeWhere((_, item) => item.bookId == bookId);
  }

  @override
  Future<int> cleanupLruAndTtl({
    required int maxSizeBytes,
    required Duration maxAge,
  }) async {
    final initialCount = storage.length;
    final cutoff =
        DateTime.now().subtract(maxAge).millisecondsSinceEpoch;
    storage.removeWhere((_, item) => item.lastAccessedAt < cutoff);
    return initialCount - storage.length;
  }

  @override
  Future<void> deleteAudioChunk(String key) async => storage.remove(key);

  @override
  Future<AudioCacheItem?> getAudioChunk(String key) async => storage[key];

  @override
  Future<int> getTotalCacheSizeBytes() async {
    return storage.values.fold<int>(0, (sum, i) => sum + i.bytes.length);
  }

  @override
  Future<List<AudioCacheItem>> listItemsForBook(String bookId) async {
    return storage.values.where((i) => i.bookId == bookId).toList();
  }

  @override
  Future<void> putAudioChunk(AudioCacheItem item) async {
    storage[item.key] = item;
  }
}


class FakeTTSStreamingService implements ITTSStreamingService {
  int streamCalls = 0;
  int fetchCalls = 0;

  @override
  Stream<AudioChunk> streamSpeech(
    String text,
    TTSSettings settings, {
    void Function()? onCancel,
  }) async* {
    streamCalls++;
    yield AudioChunk(
      pcmBuffer: Uint8List.fromList([0, 1, 2, 3]),
      sampleRate: settings.sampleRate,
      channels: settings.channels,
    );
    yield AudioChunk(
      pcmBuffer: Uint8List.fromList([4, 5, 6, 7]),
      sampleRate: settings.sampleRate,
      channels: settings.channels,
      isLast: true,
    );
  }

  @override
  Future<Uint8List> fetchAudioBytes(
      String text, TTSSettings settings) async {
    fetchCalls++;
    return Uint8List.fromList([10, 20, 30, 40]);
  }

  @override
  Future<List<ModelOption>> fetchModels(
    String endpoint,
    String apiKey, {
    bool useCorsProxy = false,
    String corsProxyUrl = 'https://proxy.corsfix.com/?',
  }) async =>
      const [ModelOption(id: 'model-1', name: 'Model 1')];

  @override
  Future<List<VoiceOption>> fetchVoices(
    String endpoint,
    String apiKey, {
    bool useCorsProxy = false,
    String corsProxyUrl = 'https://proxy.corsfix.com/?',
  }) async =>
      const [VoiceOption(id: 'mai_anh', name: 'Mai Anh')];

  @override
  Future<({String message, bool success})> testConnection(
          TTSSettings settings) async =>
      (success: true, message: 'Connected');
}

class FakeOfflineModelManager implements IOfflineModelManager {
  bool modelDownloaded = false;
  bool dictDownloaded = false;
  bool engineInit = false;

  @override
  Future<void> deleteModelFiles() async {
    modelDownloaded = false;
    dictDownloaded = false;
  }

  @override
  Future<void> disposeEngine() async {
    engineInit = false;
  }

  @override
  Stream<ModelDownloadProgress> downloadDictionary({
    String? customUrl,
    void Function()? onCancel,
  }) async* {
    yield const ModelDownloadProgress(
      fileName: 'sea_g2p.bin',
      progress: 0.5,
      bytesDownloaded: 30000000,
      totalBytes: 60000000,
    );
    dictDownloaded = true;
    yield const ModelDownloadProgress(
      fileName: 'sea_g2p.bin',
      progress: 1.0,
      bytesDownloaded: 60000000,
      totalBytes: 60000000,
      isCompleted: true,
    );
  }

  @override
  Stream<ModelDownloadProgress> downloadModel({
    String? customUrl,
    void Function()? onCancel,
  }) async* {
    yield const ModelDownloadProgress(
      fileName: 'model.gguf',
      progress: 0.5,
      bytesDownloaded: 90000000,
      totalBytes: 180000000,
    );
    modelDownloaded = true;
    yield const ModelDownloadProgress(
      fileName: 'model.gguf',
      progress: 1.0,
      bytesDownloaded: 180000000,
      totalBytes: 180000000,
      isCompleted: true,
    );
  }

  @override
  Future<String> getDictionaryPath() async => '/mock/sea_g2p.bin';

  @override
  Future<String> getModelPath() async => '/mock/model.gguf';

  @override
  Future<void> initializeEngine({int threads = 4}) async {
    engineInit = true;
  }

  @override
  Future<bool> isDictionaryDownloaded() async => dictDownloaded;

  @override
  Future<bool> isEngineInitialized() async => engineInit;

  @override
  Future<bool> isModelDownloaded() async => modelDownloaded;
}

// --- TESTS ---

void main() {
  group('ParseAndLoadBookUseCase', () {
    test('parses file bytes, saves book to repository, and returns book',
        () async {
      final bookRepo = FakeBookRepository();
      final parser = FakeEpubParser();
      final useCase = ParseAndLoadBookUseCase(
        bookRepo: bookRepo,
        parser: parser,
      );

      final dummyBytes = Uint8List.fromList([1, 2, 3, 4]);
      final book = await useCase.execute(dummyBytes, fileName: 'demo.epub');

      expect(book.id, equals('test-book-1'));
      expect(book.title, equals('Sample Test Book'));
      expect(bookRepo.books.containsKey('test-book-1'), isTrue);
    });
  });

  group('ManageAudioCacheUseCase', () {
    test('correctly handles CRUD and cleanup stats', () async {
      final cacheRepo = FakeAudioCacheRepository();
      final useCase = ManageAudioCacheUseCase(cacheRepo: cacheRepo);

      expect(await useCase.getTotalSizeBytes(), equals(0));

      final item = AudioCacheItem(
        key: 'k1',
        bookId: 'b1',
        chapterIndex: 0,
        chunkIndex: 0,
        bytes: Uint8List.fromList([10, 20]),
        timestamp: DateTime.now().millisecondsSinceEpoch,
        lastAccessedAt: DateTime.now().millisecondsSinceEpoch,
      );

      await useCase.put(item);
      expect(await useCase.getTotalSizeBytes(), equals(2));
      expect(await useCase.get('k1'), isNotNull);

      await useCase.clearBook('b1');
      expect(await useCase.getTotalSizeBytes(), equals(0));
    });
  });


  group('ManageOfflineModelUseCase', () {
    test('checks readiness, downloads model and dict, and initializes engine',
        () async {
      final modelMgr = FakeOfflineModelManager();
      final useCase = ManageOfflineModelUseCase(modelManager: modelMgr);

      expect(await useCase.isModelReady(), isFalse);
      expect(await useCase.areFilesDownloaded(), isFalse);

      final updates = await useCase.downloadAllFiles().toList();
      expect(updates.length, equals(4)); // 2 for model, 2 for dict
      expect(await useCase.areFilesDownloaded(), isTrue);

      await useCase.initializeEngine(threads: 4);
      expect(await useCase.isModelReady(), isTrue);
    });
  });
}
