import 'package:epub_to_audio/domain/domain.dart';
import 'package:epub_to_audio/presentation/widgets/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeBookRepository implements IBookRepository {
  final List<EpubBook> books;
  final Map<String, PlaybackProgress> progressMap;

  FakeBookRepository({
    List<EpubBook>? books,
    Map<String, PlaybackProgress>? progressMap,
  })  : books = books ?? [],
        progressMap = progressMap ?? {};

  @override
  Future<List<EpubBook>> getBooks() async => List.unmodifiable(books);

  @override
  Future<EpubBook?> getBook(String id) async =>
      books.where((b) => b.id == id).firstOrNull;

  @override
  Future<void> saveBook(EpubBook book) async {
    final idx = books.indexWhere((b) => b.id == book.id);
    if (idx >= 0) {
      books[idx] = book;
    } else {
      books.add(book);
    }
  }

  @override
  Future<void> deleteBook(String id) async {
    books.removeWhere((b) => b.id == id);
    progressMap.remove(id);
  }

  @override
  Future<PlaybackProgress?> getLastProgress(String bookId) async =>
      progressMap[bookId];

  @override
  Future<void> saveProgress(String bookId, PlaybackProgress progress) async {
    progressMap[bookId] = progress;
  }

  @override
  Future<TTSSettings> getSettings() async => const TTSSettings();

  @override
  Future<void> saveSettings(TTSSettings settings) async {}
}

void main() {
  final dummyBook1 = EpubBook(
    id: 'book-1',
    title: 'Dế Mèn Phiêu Lưu Ký',
    author: 'Tô Hoài',
    chapters: [
      EpubChapter(
        id: 'c1',
        index: 0,
        title: 'Chương 1: Bài học đường đời đầu tiên',
        href: 'c1.html',
        contentHtml: '<p>Tôi sống độc lập từ thuở bé.</p>',
        rawText: 'Tôi sống độc lập từ thuở bé.',
        chunks: const [
          TextChunk(
            id: 'c1-0',
            index: 0,
            text: 'Tôi sống độc lập từ thuở bé.',
            charCount: 30,
          ),
        ],
      ),
    ],
    totalChunks: 1,
    fileName: 'demen.epub',
    fileSize: 1024,
    uploadedAt: DateTime.now().millisecondsSinceEpoch,
  );

  group('BookshelfModal Tests', () {
    testWidgets('renders books list, progress, and handles book selection',
        (tester) async {
      final fakeRepo = FakeBookRepository(
        books: [dummyBook1],
        progressMap: {
          'book-1': const PlaybackProgress(
            chapterIndex: 0,
            chunkIndex: 0,
            currentTime: 10.0,
            duration: 30.0,
            isPlaying: false,
            isLoading: false,
            autoNext: true,
            chunkStatuses: {},
          ),
        },
      );

      EpubBook? selectedBook;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BookshelfModal(
              bookRepo: fakeRepo,
              currentBookId: null,
              onSelectBook: (b) => selectedBook = b,
              onUploadFile: (_) {},
              onBookDeleted: () {},
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Tủ sách cá nhân'), findsOneWidget);
      expect(find.text('Dế Mèn Phiêu Lưu Ký'), findsOneWidget);
      expect(find.text('Tô Hoài'), findsOneWidget);

      await tester.tap(find.text('Dế Mèn Phiêu Lưu Ký'));
      await tester.pumpAndSettle();

      expect(selectedBook?.id, equals('book-1'));
    });

    testWidgets('renders empty state when no books exist', (tester) async {
      final fakeRepo = FakeBookRepository(books: []);
      bool sampleLoaded = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BookshelfModal(
              bookRepo: fakeRepo,
              currentBookId: null,
              onSelectBook: (_) {},
              onUploadFile: (_) {},
              onLoadSample: () => sampleLoaded = true,
              onBookDeleted: () {},
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Tủ sách chưa có cuốn sách nào'), findsOneWidget);
      expect(find.text('Mở sách mẫu Hoàng Tử Bé'), findsOneWidget);

      await tester.tap(find.text('Mở sách mẫu Hoàng Tử Bé'));
      await tester.pumpAndSettle();

      expect(sampleLoaded, isTrue);
    });
  });

  group('SleepTimerModal Tests', () {
    testWidgets('renders timer options and calls onSelectOption',
        (tester) async {
      SleepTimerOption? selectedOption;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SleepTimerModal(
              currentOption: SleepTimerOption.off,
              remainingTime: null,
              onSelectOption: (opt) => selectedOption = opt,
            ),
          ),
        ),
      );

      expect(find.text('Hẹn giờ tắt sách nói'), findsOneWidget);
      expect(find.text('15 phút'), findsOneWidget);
      expect(find.text('30 phút'), findsOneWidget);
      expect(find.text('Hết chương hiện tại'), findsOneWidget);

      await tester.tap(find.text('30 phút'));
      await tester.pumpAndSettle();

      expect(selectedOption, equals(SleepTimerOption.mins30));
    });
  });

  group('QuickVoiceModal Tests', () {
    testWidgets('renders voices list and searches by name', (tester) async {
      String? selectedVoice;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: QuickVoiceModal(
              currentVoice: 'Mai Anh',
              onSelectVoice: (v) => selectedVoice = v,
            ),
          ),
        ),
      );

      expect(find.text('Chọn giọng đọc AI'), findsOneWidget);
      expect(find.text('Mai Anh'), findsWidgets);

      await tester.enterText(find.byType(TextField), 'Minh Quân');
      await tester.pumpAndSettle();

      expect(find.text('Minh Quân Pro'), findsOneWidget);

      await tester.tap(find.text('Minh Quân Pro'));
      await tester.pumpAndSettle();

      expect(selectedVoice, equals('Minh Quân Pro'));
    });
  });

  group('KeyboardShortcutsModal Tests', () {
    testWidgets('renders desktop shortcuts table', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: KeyboardShortcutsModal(),
          ),
        ),
      );

      expect(find.text('Phím tắt bàn phím (Desktop)'), findsOneWidget);
      expect(find.text('Space'), findsOneWidget);
      expect(find.text('Phát / Tạm dừng phát sách'), findsOneWidget);
      expect(find.text('M'), findsOneWidget);
    });
  });
}
