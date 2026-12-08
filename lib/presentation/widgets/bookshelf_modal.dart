import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../domain/domain.dart';

class BookshelfModal extends StatefulWidget {
  final IBookRepository bookRepo;
  final String? currentBookId;
  final Function(EpubBook book) onSelectBook;
  final Function(PlatformFile file) onUploadFile;
  final VoidCallback? onLoadSample;
  final VoidCallback onBookDeleted;

  const BookshelfModal({
    super.key,
    required this.bookRepo,
    required this.currentBookId,
    required this.onSelectBook,
    required this.onUploadFile,
    this.onLoadSample,
    required this.onBookDeleted,
  });

  static Future<void> show(
    BuildContext context, {
    required IBookRepository bookRepo,
    required String? currentBookId,
    required Function(EpubBook book) onSelectBook,
    required Function(PlatformFile file) onUploadFile,
    VoidCallback? onLoadSample,
    required VoidCallback onBookDeleted,
  }) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isMobile = screenWidth < 768;

    if (isMobile) {
      return showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (ctx) => FractionallySizedBox(
          heightFactor: 0.88,
          child: BookshelfModal(
            bookRepo: bookRepo,
            currentBookId: currentBookId,
            onSelectBook: onSelectBook,
            onUploadFile: onUploadFile,
            onLoadSample: onLoadSample,
            onBookDeleted: onBookDeleted,
          ),
        ),
      );
    }

    return showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680, maxHeight: 720),
          child: BookshelfModal(
            bookRepo: bookRepo,
            currentBookId: currentBookId,
            onSelectBook: onSelectBook,
            onUploadFile: onUploadFile,
            onLoadSample: onLoadSample,
            onBookDeleted: onBookDeleted,
          ),
        ),
      ),
    );
  }

  @override
  State<BookshelfModal> createState() => _BookshelfModalState();
}

class _BookshelfModalState extends State<BookshelfModal> {
  List<EpubBook> _books = [];
  final Map<String, PlaybackProgress?> _progressMap = {};
  bool _isLoading = true;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _loadBooks();
  }

  Future<void> _loadBooks() async {
    setState(() => _isLoading = true);
    try {
      final list = await widget.bookRepo.getBooks();
      final progressMap = <String, PlaybackProgress?>{};
      for (final b in list) {
        progressMap[b.id] = await widget.bookRepo.getLastProgress(b.id);
      }
      if (mounted) {
        setState(() {
          _books = list;
          _progressMap.addAll(progressMap);
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _handleDeleteBook(EpubBook book) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xác nhận xóa sách'),
        content: Text('Bạn có chắc muốn xóa "${book.title}" khỏi thư viện?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Xóa'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await widget.bookRepo.deleteBook(book.id);
      widget.onBookDeleted();
      await _loadBooks();
    }
  }

  Future<void> _handlePickFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['epub'],
      withData: true,
    );

    if (result != null && result.files.isNotEmpty && mounted) {
      Navigator.of(context).pop();
      widget.onUploadFile(result.files.first);
    }
  }

  double _calculateProgress(EpubBook book) {
    final progress = _progressMap[book.id];
    if (progress == null || book.chapters.isEmpty) return 0.0;
    final totalChapters = book.chapters.length;
    final currentCh = progress.chapterIndex.clamp(0, totalChapters - 1);
    final chFraction = currentCh / totalChapters;
    final currentChapter = book.chapters[currentCh];
    final chunkFraction = (currentChapter.chunks.isNotEmpty)
        ? (progress.chunkIndex / currentChapter.chunks.length) / totalChapters
        : 0.0;
    return (chFraction + chunkFraction).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final filtered = _books.where((b) {
      if (_searchQuery.trim().isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return b.title.toLowerCase().contains(q) ||
          b.author.toLowerCase().contains(q);
    }).toList();

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF18181B) : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isDark ? const Color(0xFF27272A) : const Color(0xFFE4E4E7),
        ),
        boxShadow: const [
          BoxShadow(
            color: Colors.black38,
            blurRadius: 24,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 16, 14),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Colors.amber, Colors.indigo],
                        ),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.auto_stories_rounded,
                        size: 20,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Tủ sách cá nhân',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          '${_books.length} cuốn sách đã lưu',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.grey,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 22),
                  tooltip: 'Đóng',
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          const Divider(height: 1),

          // Search bar & Upload button
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    decoration: InputDecoration(
                      hintText: 'Tìm kiếm tựa sách hoặc tác giả...',
                      hintStyle: const TextStyle(fontSize: 13),
                      prefixIcon: const Icon(Icons.search, size: 18),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      filled: true,
                      fillColor: isDark
                          ? const Color(0xFF27272A).withValues(alpha: 0.5)
                          : const Color(0xFFF4F4F5),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    style: const TextStyle(fontSize: 13),
                    onChanged: (val) => setState(() => _searchQuery = val),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.icon(
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Thêm EPUB', style: TextStyle(fontSize: 13)),
                  onPressed: _handlePickFile,
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.indigo,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 11),
                  ),
                ),
              ],
            ),
          ),

          // Books List
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.menu_book_outlined,
                              size: 48,
                              color: isDark ? Colors.grey[700] : Colors.grey[400],
                            ),
                            const SizedBox(height: 12),
                            Text(
                              _searchQuery.isEmpty
                                  ? 'Tủ sách chưa có cuốn sách nào'
                                  : 'Không tìm thấy sách phù hợp',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            if (widget.onLoadSample != null &&
                                _searchQuery.isEmpty)
                              TextButton.icon(
                                icon: const Icon(Icons.book, size: 16),
                                label: const Text('Mở sách mẫu Hoàng Tử Bé'),
                                onPressed: () {
                                  Navigator.of(context).pop();
                                  widget.onLoadSample!();
                                },
                              ),
                          ],
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (context, idx) {
                          final book = filtered[idx];
                          final isCurrent = book.id == widget.currentBookId;
                          final progressPct = _calculateProgress(book);

                          return Material(
                            color: isCurrent
                                ? Colors.indigo.withValues(alpha: 0.1)
                                : isDark
                                    ? const Color(0xFF27272A).withValues(alpha: 0.4)
                                    : const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(12),
                            child: InkWell(
                              onTap: () {
                                Navigator.of(context).pop();
                                widget.onSelectBook(book);
                              },
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: isCurrent
                                        ? Colors.indigo
                                        : isDark
                                            ? const Color(0xFF27272A)
                                            : const Color(0xFFE2E8F0),
                                    width: isCurrent ? 1.5 : 1.0,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    // Cover art
                                    _buildCover(book),
                                    const SizedBox(width: 14),

                                    // Info & Progress
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Text(
                                                  book.title,
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 14,
                                                  ),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                              if (isCurrent) ...[
                                                const SizedBox(width: 6),
                                                Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                          horizontal: 6,
                                                          vertical: 2),
                                                  decoration: BoxDecoration(
                                                    color: Colors.indigo,
                                                    borderRadius:
                                                        BorderRadius.circular(6),
                                                  ),
                                                  child: const Text(
                                                    'Đang đọc',
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      fontWeight: FontWeight.bold,
                                                      color: Colors.white,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            book.author.isNotEmpty
                                                ? book.author
                                                : 'Không rõ tác giả',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: Colors.grey,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          const SizedBox(height: 8),

                                          // Progress Bar & Meta
                                          Row(
                                            children: [
                                              Expanded(
                                                child: ClipRRect(
                                                  borderRadius:
                                                      BorderRadius.circular(3),
                                                  child: LinearProgressIndicator(
                                                    value: progressPct,
                                                    minHeight: 4,
                                                    backgroundColor: isDark
                                                        ? Colors.white10
                                                        : Colors.grey[200],
                                                    valueColor:
                                                        const AlwaysStoppedAnimation<
                                                                Color>(
                                                            Colors.indigo),
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 10),
                                              Text(
                                                '${(progressPct * 100).toInt()}%',
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.bold,
                                                  fontFamily: 'monospace',
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            '${book.chapters.length} chương · ${book.totalChunks} đoạn TTS',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: isDark
                                                  ? Colors.grey[500]
                                                  : Colors.grey[600],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),

                                    // Delete action
                                    IconButton(
                                      icon: const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 20,
                                        color: Colors.grey,
                                      ),
                                      tooltip: 'Xóa sách',
                                      onPressed: () => _handleDeleteBook(book),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildCover(EpubBook book) {
    if (book.coverUrl != null && book.coverUrl!.startsWith('data:')) {
      try {
        final bytes = base64Decode(book.coverUrl!.split(',').last);
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.memory(
            bytes,
            width: 50,
            height: 70,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => _fallbackCover(),
          ),
        );
      } catch (_) {
        return _fallbackCover();
      }
    }
    return _fallbackCover();
  }

  Widget _fallbackCover() {
    return Container(
      width: 50,
      height: 70,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Colors.indigo.withValues(alpha: 0.3),
            Colors.indigo.withValues(alpha: 0.1),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.indigo.withValues(alpha: 0.2)),
      ),
      child: const Center(
        child: Icon(Icons.menu_book_rounded, size: 24, color: Colors.indigo),
      ),
    );
  }
}
