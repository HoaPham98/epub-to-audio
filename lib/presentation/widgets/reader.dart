import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../domain/domain.dart';

class Reader extends StatefulWidget {
  final EpubBook? book;
  final int currentChapterIndex;
  final int currentChunkIndex;
  final Map<int, ChunkStatus> chunkStatuses;
  final bool isPlaying;
  final bool isLoading;
  final ({int chapterIndex, int chunkIndex})? bufferingChunk;
  final Function(int chapterIndex, int chunkIndex) onPlayChunk;

  const Reader({
    super.key,
    required this.book,
    required this.currentChapterIndex,
    required this.currentChunkIndex,
    required this.chunkStatuses,
    this.isPlaying = false,
    this.isLoading = false,
    this.bufferingChunk,
    required this.onPlayChunk,
  });

  @override
  State<Reader> createState() => _ReaderState();
}

class _ReaderState extends State<Reader> {
  final ScrollController _scrollController = ScrollController();
  final Map<int, GlobalKey> _chunkKeys = {};
  ReadingSettings _settings = const ReadingSettings();

  @override
  void initState() {
    super.initState();
    _loadReadingSettings();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadReadingSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('reading_settings');
      if (raw != null) {
        final json = jsonDecode(raw) as Map<String, dynamic>;
        setState(() {
          _settings = ReadingSettings.fromJson(json);
        });
        return;
      }
    } catch (_) {}
  }

  Future<void> _updateSettings(ReadingSettings newSettings) async {
    setState(() => _settings = newSettings);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          'reading_settings', jsonEncode(newSettings.toJson()));
    } catch (_) {}
  }

  @override
  void didUpdateWidget(Reader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.currentChunkIndex != oldWidget.currentChunkIndex ||
        widget.currentChapterIndex != oldWidget.currentChapterIndex) {
      _scrollToActiveChunkIfNeeded();
    }
  }

  void _scrollToActiveChunkIfNeeded() {
    if (!_settings.autoScroll) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final key = _chunkKeys[widget.currentChunkIndex];
      final ctx = key?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.25,
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeInOutCubic,
        );
      }
    });
  }

  GlobalKey _getKeyForChunk(int index) {
    return _chunkKeys.putIfAbsent(index, () => GlobalKey());
  }

  void _showReadingAppearanceSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          return Container(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF18181B) : Colors.white,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(20)),
              border: Border.all(
                color:
                    isDark ? const Color(0xFF27272A) : const Color(0xFFE4E4E7),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white24 : Colors.grey[300],
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Tùy chỉnh hiển thị đọc sách',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 16),

                // Theme selection
                const Text('Màu nền trang đọc',
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
                const SizedBox(height: 8),
                Row(
                  children: ReadingTheme.values.map((t) {
                    final selected = _settings.theme == t;
                    return Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: InkWell(
                          onTap: () {
                            final updated = _settings.copyWith(theme: t);
                            _updateSettings(updated);
                            setSheetState(() {});
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            decoration: BoxDecoration(
                              color: t.background,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: selected
                                    ? t.accent
                                    : Colors.grey.withValues(alpha: 0.3),
                                width: selected ? 2.0 : 1.0,
                              ),
                            ),
                            child: Column(
                              children: [
                                Text(
                                  'Aa',
                                  style: TextStyle(
                                    color: t.text,
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  t.displayName,
                                  style: TextStyle(
                                    color: t.text,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 20),

                // Font family
                const Text('Kiểu phông chữ',
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
                const SizedBox(height: 8),
                SegmentedButton<ReadingFontFamily>(
                  segments: const [
                    ButtonSegment(
                      value: ReadingFontFamily.sans,
                      label: Text('Sans-serif (Hiện đại)'),
                    ),
                    ButtonSegment(
                      value: ReadingFontFamily.serif,
                      label: Text('Serif (Sách in)'),
                    ),
                  ],
                  selected: {_settings.fontFamily},
                  onSelectionChanged: (set) {
                    final updated =
                        _settings.copyWith(fontFamily: set.first);
                    _updateSettings(updated);
                    setSheetState(() {});
                  },
                ),
                const SizedBox(height: 20),

                // Line height
                const Text('Khoảng cách dòng',
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
                const SizedBox(height: 8),
                SegmentedButton<double>(
                  segments: const [
                    ButtonSegment(value: 1.4, label: Text('Gọn (1.4)')),
                    ButtonSegment(value: 1.7, label: Text('Chuẩn (1.7)')),
                    ButtonSegment(value: 2.0, label: Text('Thoáng (2.0)')),
                  ],
                  selected: {_settings.lineHeight},
                  onSelectionChanged: (set) {
                    final updated =
                        _settings.copyWith(lineHeight: set.first);
                    _updateSettings(updated);
                    setSheetState(() {});
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final book = widget.book;
    final rTheme = _settings.theme;

    if (book == null || book.chapters.isEmpty) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.menu_book, size: 48, color: Colors.grey),
            SizedBox(height: 12),
            Text(
              'Chưa có sách nào được chọn',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            SizedBox(height: 4),
            Text(
              'Vui lòng tải lên file EPUB hoặc mở sách mẫu từ thanh bên.',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
      );
    }

    final chapter = (widget.currentChapterIndex < book.chapters.length)
        ? book.chapters[widget.currentChapterIndex]
        : null;

    if (chapter == null || chapter.chunks.isEmpty) {
      return const Center(
        child: Text('Chương này không có nội dung chữ để hiển thị.'),
      );
    }

    final textStyle = TextStyle(
      fontSize: _settings.fontSize,
      height: _settings.lineHeight,
      fontFamily: _settings.fontFamily == ReadingFontFamily.serif ? 'serif' : null,
      color: rTheme.text,
    );

    return Container(
      color: rTheme.background,
      child: Column(
        children: [
          // Sticky Reader Toolbar
          _buildReaderToolbar(context, chapter, book.chapters.length),

          // Main Reading Scroll Area
          Expanded(
            child: SingleChildScrollView(
              controller: _scrollController,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 800),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Chapter Title Header
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'CHƯƠNG ${widget.currentChapterIndex + 1} / ${book.chapters.length}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.2,
                              color: rTheme.accent,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            chapter.title,
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              color: rTheme.text,
                              fontFamily: _settings.fontFamily == ReadingFontFamily.serif
                                  ? 'serif'
                                  : null,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Divider(color: rTheme.text.withValues(alpha: 0.12), height: 1),
                      const SizedBox(height: 16),

                      // Chunks rendering: Flowing vs Segmented
                      if (_settings.layoutMode == ReaderLayoutMode.flowing)
                        _buildFlowingReader(chapter, textStyle, rTheme)
                      else
                        _buildSegmentedReader(chapter, textStyle, rTheme),

                      const SizedBox(height: 60),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReaderToolbar(
      BuildContext context, EpubChapter chapter, int totalChapters) {
    final rTheme = _settings.theme;
    final progressPct = chapter.chunks.isNotEmpty
        ? ((widget.currentChunkIndex + 1) / chapter.chunks.length).clamp(0.0, 1.0)
        : 0.0;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: rTheme.cardBackground.withValues(alpha: 0.95),
        border: Border(
          bottom: BorderSide(
            color: rTheme.text.withValues(alpha: 0.1),
            width: 1.0,
          ),
        ),
      ),
      child: Row(
        children: [
          // Progress in chapter
          Expanded(
            child: Row(
              children: [
                SizedBox(
                  width: 60,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: progressPct,
                      minHeight: 4,
                      backgroundColor: rTheme.text.withValues(alpha: 0.1),
                      valueColor: AlwaysStoppedAnimation<Color>(rTheme.accent),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'Đoạn ${widget.currentChunkIndex + 1}/${chapter.chunks.length}',
                  style: TextStyle(
                    fontSize: 11,
                    color: rTheme.text.withValues(alpha: 0.7),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),

          // Layout Mode switcher (Flowing vs Segmented)
          IconButton(
            icon: Icon(
              _settings.layoutMode == ReaderLayoutMode.flowing
                  ? Icons.menu_book_rounded
                  : Icons.view_agenda_outlined,
              size: 18,
              color: rTheme.accent,
            ),
            tooltip: _settings.layoutMode == ReaderLayoutMode.flowing
                ? 'Đang ở Chế độ Đọc sách (Bấm để chuyển sang Thẻ đoạn)'
                : 'Đang ở Chế độ Thẻ đoạn (Bấm để chuyển sang Đọc sách)',
            onPressed: () {
              final newMode = _settings.layoutMode == ReaderLayoutMode.flowing
                  ? ReaderLayoutMode.segmented
                  : ReaderLayoutMode.flowing;
              _updateSettings(_settings.copyWith(layoutMode: newMode));
            },
          ),

          // Auto-scroll toggle button
          IconButton(
            icon: Icon(
              Icons.vertical_align_center_rounded,
              size: 18,
              color: _settings.autoScroll
                  ? rTheme.accent
                  : rTheme.text.withValues(alpha: 0.35),
            ),
            tooltip: _settings.autoScroll
                ? 'Tự động cuộn theo giọng đọc: Đang BẬT'
                : 'Tự động cuộn theo giọng đọc: Đang TẮT',
            onPressed: () {
              final updated = _settings.copyWith(autoScroll: !_settings.autoScroll);
              _updateSettings(updated);
              if (updated.autoScroll) {
                _scrollToActiveChunkIfNeeded();
              }
            },
          ),

          // Reading Theme / Appearance button
          IconButton(
            icon: Icon(Icons.palette_outlined, size: 18, color: rTheme.text),
            tooltip: 'Giao diện & Cỡ chữ',
            onPressed: () => _showReadingAppearanceSheet(context),
          ),

          // Font size +/-
          Container(
            height: 28,
            decoration: BoxDecoration(
              border: Border.all(color: rTheme.text.withValues(alpha: 0.2)),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 26, minHeight: 28),
                  icon: Icon(Icons.remove, size: 14, color: rTheme.text),
                  tooltip: 'Giảm cỡ chữ',
                  onPressed: () {
                    _updateSettings(_settings.copyWith(
                      fontSize: (_settings.fontSize - 1).clamp(12.0, 28.0),
                    ));
                  },
                ),
                Text(
                  '${_settings.fontSize.toInt()}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: rTheme.text,
                  ),
                ),
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 26, minHeight: 28),
                  icon: Icon(Icons.add, size: 14, color: rTheme.text),
                  tooltip: 'Tăng cỡ chữ',
                  onPressed: () {
                    _updateSettings(_settings.copyWith(
                      fontSize: (_settings.fontSize + 1).clamp(12.0, 28.0),
                    ));
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFlowingReader(
      EpubChapter chapter, TextStyle textStyle, ReadingTheme rTheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: chapter.chunks.map((chunk) {
        final isCurrent = chunk.index == widget.currentChunkIndex;
        final status = widget.chunkStatuses[chunk.index] ?? ChunkStatus.idle;
        final key = _getKeyForChunk(chunk.index);

        return Container(
          key: key,
          margin: const EdgeInsets.symmetric(vertical: 4),
          decoration: BoxDecoration(
            color: isCurrent
                ? rTheme.accent.withValues(alpha: 0.1)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: Border(
              left: BorderSide(
                color: isCurrent ? rTheme.accent : Colors.transparent,
                width: 3.5,
              ),
            ),
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 12,
              vertical: isCurrent ? 8 : 6,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (isCurrent || status == ChunkStatus.ready) ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (status == ChunkStatus.ready && !isCurrent) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.green.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                                color: Colors.green.withValues(alpha: 0.5)),
                          ),
                          child: const Text(
                            '✓ Đã nạp sẵn',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: Colors.green,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      _buildChunkButton(
                        chunkIndex: chunk.index,
                        isCurrent: isCurrent,
                        status: status,
                        rTheme: rTheme,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                ],
                InkWell(
                  onTap: () => widget.onPlayChunk(
                      widget.currentChapterIndex, chunk.index),
                  borderRadius: BorderRadius.circular(6),
                  child: Text(
                    chunk.text,
                    style: textStyle.copyWith(
                      fontWeight:
                          isCurrent ? FontWeight.w500 : FontWeight.normal,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildSegmentedReader(
      EpubChapter chapter, TextStyle textStyle, ReadingTheme rTheme) {
    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: chapter.chunks.length,
      itemBuilder: (context, idx) {
        final chunk = chapter.chunks[idx];
        final isCurrent = chunk.index == widget.currentChunkIndex;
        final status =
            widget.chunkStatuses[chunk.index] ?? ChunkStatus.idle;
        final key = _getKeyForChunk(chunk.index);

        final isBuffering = widget.bufferingChunk?.chapterIndex ==
                widget.currentChapterIndex &&
            widget.bufferingChunk?.chunkIndex == chunk.index;

        return Container(
          key: key,
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isCurrent
                ? rTheme.accent.withValues(alpha: 0.12)
                : rTheme.cardBackground,
            border: Border.all(
              color: isCurrent
                  ? rTheme.accent
                  : rTheme.text.withValues(alpha: 0.1),
              width: isCurrent ? 1.5 : 1.0,
            ),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Meta bar
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      'Đoạn ${chunk.index + 1} (${chunk.charCount} ký tự)',
                      style: TextStyle(
                        fontSize: 11,
                        color: rTheme.text.withValues(alpha: 0.6),
                        fontFamily: 'monospace',
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Badges
                      if (isBuffering && !isCurrent) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.amber.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                                color: Colors.amber.withValues(alpha: 0.5)),
                          ),
                          child: const Text(
                            'Đang nạp sẵn...',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: Colors.amber,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ] else if (status == ChunkStatus.ready && !isCurrent) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.green.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                                color: Colors.green.withValues(alpha: 0.5)),
                          ),
                          child: const Text(
                            '✓ Đã nạp sẵn',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: Colors.green,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],

                      // Action Button
                      _buildChunkButton(
                        chunkIndex: chunk.index,
                        isCurrent: isCurrent,
                        status: status,
                        rTheme: rTheme,
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // Chunk text
              SelectableText(
                chunk.text,
                style: textStyle,
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildChunkButton({
    required int chunkIndex,
    required bool isCurrent,
    required ChunkStatus status,
    required ReadingTheme rTheme,
  }) {
    if (isCurrent && widget.isPlaying) {
      return FilledButton.icon(
        icon: const Icon(Icons.pause, size: 12),
        label: const Text('Tạm dừng', style: TextStyle(fontSize: 11)),
        onPressed: () =>
            widget.onPlayChunk(widget.currentChapterIndex, chunkIndex),
        style: FilledButton.styleFrom(
          backgroundColor: rTheme.accent,
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          minimumSize: Size.zero,
        ),
      );
    } else if (isCurrent && widget.isLoading) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.amber.withValues(alpha: 0.2),
          borderRadius: BorderRadius.circular(6),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 6),
            Text('Đang kết nối...',
                style: TextStyle(fontSize: 11, color: Colors.amber)),
          ],
        ),
      );
    } else if (isCurrent && !widget.isPlaying) {
      return OutlinedButton.icon(
        icon: const Icon(Icons.play_arrow, size: 12),
        label: const Text('Tiếp tục', style: TextStyle(fontSize: 11)),
        onPressed: () =>
            widget.onPlayChunk(widget.currentChapterIndex, chunkIndex),
        style: OutlinedButton.styleFrom(
          foregroundColor: rTheme.accent,
          side: BorderSide(color: rTheme.accent, width: 1.5),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          minimumSize: Size.zero,
        ),
      );
    } else if (status == ChunkStatus.ready) {
      return FilledButton.tonalIcon(
        icon: const Icon(Icons.play_arrow, size: 12),
        label: const Text('Phát ngay', style: TextStyle(fontSize: 11)),
        onPressed: () =>
            widget.onPlayChunk(widget.currentChapterIndex, chunkIndex),
        style: FilledButton.styleFrom(
          backgroundColor: Colors.green.withValues(alpha: 0.15),
          foregroundColor: Colors.green[800],
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          minimumSize: Size.zero,
        ),
      );
    } else {
      return TextButton.icon(
        icon: const Icon(Icons.play_arrow, size: 12),
        label: const Text('Nghe đoạn này', style: TextStyle(fontSize: 11)),
        onPressed: () =>
            widget.onPlayChunk(widget.currentChapterIndex, chunkIndex),
        style: TextButton.styleFrom(
          foregroundColor: rTheme.text.withValues(alpha: 0.7),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          minimumSize: Size.zero,
        ),
      );
    }
  }
}
