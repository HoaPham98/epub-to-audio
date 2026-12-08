import 'dart:async';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle, HapticFeedback;

import '../../application/application.dart';
import '../../domain/domain.dart';
import '../../infrastructure/audio/audio_stream_player.dart';
import '../../infrastructure/parser/epub_parser_adapter.dart';
import '../../infrastructure/storage/audio_cache_repository.dart';
import '../../infrastructure/storage/book_repository.dart';
import '../../infrastructure/tts/on_device_tts.dart';
import '../../infrastructure/tts/tts_client_factory.dart';
import '../widgets/widgets.dart';

class HomeScreen extends StatefulWidget {
  final IBookRepository? bookRepository;
  final IAudioCacheRepository? cacheRepository;
  final IEpubParser? epubParser;
  final IOfflineModelManager? modelManager;
  final IAudioQueuePlayer? audioPlayer;
  final ITTSStreamingService? ttsService;

  const HomeScreen({
    super.key,
    this.bookRepository,
    this.cacheRepository,
    this.epubParser,
    this.modelManager,
    this.audioPlayer,
    this.ttsService,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final IBookRepository _bookRepo;
  late final IAudioCacheRepository _cacheRepo;
  late final IEpubParser _parser;
  late final IOfflineModelManager _modelManager;
  late final IAudioQueuePlayer _audioPlayer;
  late final PlaybackOrchestrator _orchestrator;

  late final ParseAndLoadBookUseCase _loadBookUseCase;
  late final ManageAudioCacheUseCase _cacheUseCase;
  late final ManageOfflineModelUseCase _modelUseCase;

  EpubBook? _currentBook;
  PlaybackState _playbackState = PlaybackState.initial();

  TTSSettings _settings = const TTSSettings();
  bool _isSidebarOpen = true;
  bool _isLoading = false;
  bool _isParsing = false;
  double _volume = 1.0;
  double _prevVolume = 1.0;
  int _cacheCount = 0;

  SleepTimerOption _sleepTimerOption = SleepTimerOption.off;
  Timer? _sleepCountdownTimer;
  Duration? _sleepTimerRemaining;

  StreamSubscription<PlaybackState>? _orchestratorSub;
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    _bookRepo = widget.bookRepository ?? BookRepository();
    _cacheRepo = widget.cacheRepository ?? AudioCacheRepository();
    _parser = widget.epubParser ?? const EpubParserAdapter();
    _modelManager = widget.modelManager ?? const OfflineModelManagerService();
    _audioPlayer = widget.audioPlayer ?? createPlatformAudioPlayer();

    _loadBookUseCase =
        ParseAndLoadBookUseCase(bookRepo: _bookRepo, parser: _parser);
    _cacheUseCase = ManageAudioCacheUseCase(cacheRepo: _cacheRepo);
    _modelUseCase = ManageOfflineModelUseCase(modelManager: _modelManager);

    _orchestrator = PlaybackOrchestrator(
      player: _audioPlayer,
      ttsResolver: (settings) =>
          widget.ttsService ?? TTSClientFactory.create(settings),
      cacheRepo: _cacheRepo,
    );

    _initApp();
  }

  @override
  void dispose() {
    _sleepCountdownTimer?.cancel();
    _orchestratorSub?.cancel();
    _orchestrator.dispose();
    _audioPlayer.dispose();
    super.dispose();
  }

  Future<void> _initApp() async {
    setState(() => _isLoading = true);
    try {
      _settings = await _bookRepo.getSettings();

      _orchestratorSub = _orchestrator.stateStream.listen((state) {
        if (!mounted) return;
        final prevChunk = _playbackState.chunkIndex;
        final prevChapter = _playbackState.chapterIndex;
        final prevStatus = _playbackState.status;

        setState(() {
          _playbackState = state;
        });

        // Persist progress when active chunk/chapter changes, or on pause/finished
        if (_currentBook != null &&
            (state.chunkIndex != prevChunk ||
                state.chapterIndex != prevChapter ||
                (state.status == PlaybackStatus.paused &&
                    prevStatus != PlaybackStatus.paused) ||
                state.status == PlaybackStatus.finished)) {
          _bookRepo.saveProgress(
            _currentBook!.id,
            PlaybackProgress(
              chapterIndex: state.chapterIndex,
              chunkIndex: state.chunkIndex,
              currentTime: state.playedSeconds,
              duration: state.totalDuration,
              isPlaying: state.status == PlaybackStatus.playing,
              isLoading: state.status == PlaybackStatus.buffering,
              autoNext: state.autoNext,
              chunkStatuses: state.chunkStatuses,
            ),
          );
        }

        // Check if sleep timer for End of Chapter should trigger
        if (_sleepTimerOption == SleepTimerOption.endOfChapter &&
            (state.chapterIndex != prevChapter ||
                state.status == PlaybackStatus.finished)) {
          _handleSleepTimerFired();
        }

        // Display playback error if any
        if (state.status == PlaybackStatus.error &&
            prevStatus != PlaybackStatus.error &&
            state.errorMessage != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Lỗi phát âm thanh: ${state.errorMessage}'),
              backgroundColor: Colors.red,
              duration: const Duration(seconds: 4),
            ),
          );
        }
      });

      final books = await _bookRepo.getBooks();
      if (books.isNotEmpty) {
        final lastBook = books.first;
        final progress = await _bookRepo.getLastProgress(lastBook.id);
        if (mounted) {
          setState(() {
            _currentBook = lastBook;
            if (progress != null) {
              final chIdx = progress.chapterIndex
                  .clamp(0, lastBook.chapters.length - 1);
              _playbackState = _playbackState.copyWith(
                chapterIndex: chIdx,
                chunkIndex: progress.chunkIndex,
                autoNext: progress.autoNext,
              );
              _orchestrator.setAutoNext(progress.autoNext);
            }
          });
        }
      } else {
        await _loadSampleBook();
      }

      await _refreshCacheCount();

      // Auto-initialize offline TTS model if downloaded
      if (!kIsWeb && _settings.ttsMode == TtsMode.offline) {
        _autoInitOfflineModel();
      }
    } catch (e) {
      debugPrint('HomeScreen init error: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _autoInitOfflineModel() async {
    if (kIsWeb || widget.ttsService != null) return;
    try {
      final isDownloaded = await _modelManager.isModelDownloaded();
      final isInit = await _modelManager.isEngineInitialized();
      if (isDownloaded && !isInit) {
        debugPrint(
            '[HomeScreen] Auto-initializing on-device VieNeu-TTS engine...');
        await _modelUseCase.initializeEngine(threads: _settings.threads);
        debugPrint(
            '[HomeScreen] On-device VieNeu-TTS engine initialized successfully.');
      }
    } catch (e) {
      debugPrint('[HomeScreen] Auto-init offline engine error: $e');
    }
  }

  Future<bool> _ensureOfflineReady() async {
    if (kIsWeb ||
        widget.ttsService != null ||
        _settings.ttsMode != TtsMode.offline) {
      return true;
    }
    try {
      final isInit = await _modelManager.isEngineInitialized();
      if (!isInit) {
        final isDownloaded = await _modelManager.isModelDownloaded();
        if (isDownloaded) {
          debugPrint(
              '[HomeScreen] Initializing offline engine before playback...');
          await _modelUseCase.initializeEngine(threads: _settings.threads);
          return true;
        } else {
          if (mounted) {
            _openModelDownload();
          }
          return false;
        }
      }
      return true;
    } catch (e) {
      debugPrint('[HomeScreen] _ensureOfflineReady error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Lỗi khởi tạo mô hình TTS: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
      return false;
    }
  }

  Future<void> _refreshCacheCount() async {
    if (_currentBook == null) return;
    try {
      final items = await _cacheUseCase.listBookItems(_currentBook!.id);
      if (mounted) {
        setState(() => _cacheCount = items.length);
      }
    } catch (_) {}
  }

  Future<void> _loadSampleBook() async {
    setState(() => _isParsing = true);
    try {
      final byteData = await rootBundle.load('assets/sample-book.epub');
      final bytes = byteData.buffer.asUint8List();
      final book =
          await _loadBookUseCase.execute(bytes, fileName: 'sample-book.epub');
      if (mounted) {
        setState(() {
          _currentBook = book;
          _playbackState = PlaybackState.initial();
        });
      }
    } catch (e) {
      debugPrint('Load sample book error: $e');
    } finally {
      if (mounted) setState(() => _isParsing = false);
    }
  }

  Future<void> _handleUploadFile(PlatformFile file) async {
    if (file.bytes == null) return;
    setState(() => _isParsing = true);
    try {
      final book =
          await _loadBookUseCase.execute(file.bytes!, fileName: file.name);
      if (mounted) {
        setState(() {
          _currentBook = book;
          _playbackState = PlaybackState.initial();
        });
        await _refreshCacheCount();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Không thể đọc file EPUB: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isParsing = false);
    }
  }

  Future<void> _handleSelectChapter(int index) async {
    HapticFeedback.selectionClick();
    if (_currentBook == null ||
        index < 0 ||
        index >= _currentBook!.chapters.length) {
      return;
    }
    final shouldPlay = _playbackState.status.isPlaying;
    if (shouldPlay) {
      if (await _ensureOfflineReady()) {
        await _orchestrator.play(_currentBook!, index, 0, _settings);
      }
    } else {
      await _orchestrator.seekToChunk(index, 0);
    }
  }

  Future<void> _handleTogglePlayPause() async {
    HapticFeedback.lightImpact();
    if (_playbackState.status.isPlaying) {
      await _orchestrator.pause();
    } else if (_playbackState.status.isPaused) {
      await _orchestrator.resume();
    } else if (_currentBook != null && _currentBook!.chapters.isNotEmpty) {
      if (await _ensureOfflineReady()) {
        await _orchestrator.play(
          _currentBook!,
          _playbackState.chapterIndex,
          _playbackState.chunkIndex,
          _settings,
        );
      }
    }
  }

  void _handleToggleAutoNext() {
    _orchestrator.setAutoNext(!_playbackState.autoNext);
  }

  void _handleSkipRelative(double seconds) {
    final target = (_playbackState.playedSeconds + seconds)
        .clamp(0.0, _playbackState.totalDuration);
    _orchestrator.seekToTime(target);
  }

  void _handleSeek(double seconds) {
    _orchestrator.seekToTime(seconds);
  }

  void _handlePrevChapter() {
    if (_playbackState.chapterIndex > 0) {
      _handleSelectChapter(_playbackState.chapterIndex - 1);
    }
  }

  void _handleNextChapter() {
    if (_currentBook != null &&
        _playbackState.chapterIndex < _currentBook!.chapters.length - 1) {
      _handleSelectChapter(_playbackState.chapterIndex + 1);
    }
  }

  void _handleChangeSpeed(double speed) {
    _orchestrator.setSpeed(speed);
    _settings = _settings.copyWith(speed: speed);
    _bookRepo.saveSettings(_settings);
    setState(() {});
  }

  void _handleChangeVolume(double volume) {
    setState(() => _volume = volume);
    _audioPlayer.setVolume(volume);
  }

  void _handleToggleMute() {
    if (_volume > 0) {
      _prevVolume = _volume;
      _handleChangeVolume(0.0);
    } else {
      _handleChangeVolume(_prevVolume > 0 ? _prevVolume : 1.0);
    }
  }

  void _openSettings() {
    SettingsModal.show(
      context,
      settings: _settings,
      onSave: (updated) {
        setState(() {
          _settings = updated;
        });
        _bookRepo.saveSettings(updated);
        _orchestrator.setSpeed(updated.speed);
        if (!kIsWeb && updated.ttsMode == TtsMode.offline) {
          _autoInitOfflineModel();
        }
      },
      onOpenModelDownload: _openModelDownload,
    );
  }

  void _openModelDownload() {
    OfflineModelDownloadModal.show(
      context,
      modelUseCase: _modelUseCase,
      threads: _settings.threads,
    );
  }

  void _openCache() {
    CacheModal.show(
      context,
      cacheUseCase: _cacheUseCase,
      currentBookId: _currentBook?.id,
      currentBookTitle: _currentBook?.title,
    );
  }

  Future<void> _handleSelectBook(EpubBook book) async {
    if (_currentBook?.id == book.id) return;
    if (_playbackState.status.isPlaying) {
      await _orchestrator.stop();
    }
    final progress = await _bookRepo.getLastProgress(book.id);
    if (!mounted) return;
    setState(() {
      _currentBook = book;
      if (progress != null) {
        final chIdx = progress.chapterIndex.clamp(0, book.chapters.length - 1);
        _playbackState = _playbackState.copyWith(
          chapterIndex: chIdx,
          chunkIndex: progress.chunkIndex,
          autoNext: progress.autoNext,
          status: PlaybackStatus.idle,
          playedSeconds: progress.currentTime,
        );
        _orchestrator.setAutoNext(progress.autoNext);
      } else {
        _playbackState = PlaybackState.initial();
      }
    });
    await _refreshCacheCount();
  }

  void _openBookshelf() {
    BookshelfModal.show(
      context,
      bookRepo: _bookRepo,
      currentBookId: _currentBook?.id,
      onSelectBook: _handleSelectBook,
      onUploadFile: _handleUploadFile,
      onLoadSample: _loadSampleBook,
      onBookDeleted: () async {
        final books = await _bookRepo.getBooks();
        if (books.isEmpty) {
          await _loadSampleBook();
        } else if (_currentBook != null && !books.any((b) => b.id == _currentBook!.id)) {
          await _handleSelectBook(books.first);
        }
      },
    );
  }

  void _setSleepTimer(SleepTimerOption option) {
    _sleepCountdownTimer?.cancel();
    setState(() {
      _sleepTimerOption = option;
      _sleepTimerRemaining = option.duration;
    });

    if (option.duration != null) {
      _sleepCountdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted || _sleepTimerRemaining == null) {
          t.cancel();
          return;
        }
        final next = _sleepTimerRemaining! - const Duration(seconds: 1);
        if (next.inSeconds <= 0) {
          t.cancel();
          _handleSleepTimerFired();
        } else {
          setState(() => _sleepTimerRemaining = next);
        }
      });
    }

    if (option != SleepTimerOption.off && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            option == SleepTimerOption.endOfChapter
                ? '🌙 Đã đặt hẹn giờ: Dừng sau khi hết chương hiện tại.'
                : '🌙 Đã đặt hẹn giờ dừng phát sau ${option.label}.',
          ),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _handleSleepTimerFired() {
    _sleepCountdownTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _sleepTimerOption = SleepTimerOption.off;
      _sleepTimerRemaining = null;
    });
    _orchestrator.pause();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('🌙 Hẹn giờ ngủ: Đã tự động tạm dừng phát sách nói.'),
        duration: Duration(seconds: 4),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _openSleepTimer() {
    SleepTimerModal.show(
      context,
      currentOption: _sleepTimerOption,
      remainingTime: _sleepTimerRemaining,
      onSelectOption: _setSleepTimer,
    );
  }

  void _openQuickVoice() {
    QuickVoiceModal.show(
      context,
      currentVoice: _settings.voice,
      onSelectVoice: (newVoice) {
        setState(() {
          _settings = _settings.copyWith(voice: newVoice);
        });
        _bookRepo.saveSettings(_settings);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Đã đổi giọng đọc sang: $newVoice'),
            duration: const Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ),
        );
      },
    );
  }

  void _openShortcuts() {
    KeyboardShortcutsModal.show(context);
  }

  @override
  Widget build(BuildContext context) {
    final currentChapter = (_currentBook != null &&
            _playbackState.chapterIndex < _currentBook!.chapters.length)
        ? _currentBook!.chapters[_playbackState.chapterIndex]
        : null;

    final screenWidth = MediaQuery.of(context).size.width;
    final isDesktop = screenWidth >= 768;

    return DesktopShortcutsWrapper(
      onTogglePlayPause: _handleTogglePlayPause,
      onSeekBackward: () => _handleSkipRelative(-10),
      onSeekForward: () => _handleSkipRelative(10),
      onVolumeUp: () => _handleChangeVolume((_volume + 0.1).clamp(0.0, 1.0)),
      onVolumeDown: () => _handleChangeVolume((_volume - 0.1).clamp(0.0, 1.0)),
      onToggleMute: _handleToggleMute,
      onSpeedDown: () =>
          _handleChangeSpeed((_settings.speed - 0.25).clamp(0.5, 3.0)),
      onSpeedUp: () =>
          _handleChangeSpeed((_settings.speed + 0.25).clamp(0.5, 3.0)),
      onNextChunk: () => _orchestrator.skipNext(),
      onPrevChunk: () => _orchestrator.skipPrev(),
      onHelp: _openShortcuts,
      child: Scaffold(
        key: _scaffoldKey,
        drawer: !isDesktop
            ? Drawer(
                child: SafeArea(
                  child: Sidebar(
                    book: _currentBook,
                    currentChapterIndex: _playbackState.chapterIndex,
                    isPlaying: _playbackState.status.isPlaying,
                    isParsing: _isParsing,
                    onSelectChapter: (idx) {
                      _handleSelectChapter(idx);
                      Navigator.of(context).pop();
                    },
                    onUploadFile: (file) {
                      _handleUploadFile(file);
                      Navigator.of(context).pop();
                    },
                    onLoadSample: () {
                      _loadSampleBook();
                      Navigator.of(context).pop();
                    },
                    onOpenBookshelf: () {
                      Navigator.of(context).pop();
                      _openBookshelf();
                    },
                    onClose: () => Navigator.of(context).pop(),
                  ),
                ),
              )
            : null,
        appBar: Header(
          book: _currentBook,
          cacheCount: _cacheCount,
          isSidebarOpen: isDesktop ? _isSidebarOpen : false,
          onToggleSidebar: () {
            if (isDesktop) {
              setState(() => _isSidebarOpen = !_isSidebarOpen);
            } else {
              _scaffoldKey.currentState?.openDrawer();
            }
          },
          onOpenBookshelf: _openBookshelf,
          onOpenShortcuts: _openShortcuts,
          onOpenSettings: _openSettings,
          onOpenCache: _openCache,
        ),
        body: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : Row(
                children: [
                  if (_isSidebarOpen && isDesktop)
                    SizedBox(
                      width: 320,
                      child: Sidebar(
                        book: _currentBook,
                        currentChapterIndex: _playbackState.chapterIndex,
                        isPlaying: _playbackState.status.isPlaying,
                        isParsing: _isParsing,
                        onSelectChapter: _handleSelectChapter,
                        onUploadFile: _handleUploadFile,
                        onLoadSample: _loadSampleBook,
                        onOpenBookshelf: _openBookshelf,
                        onClose: () => setState(() => _isSidebarOpen = false),
                      ),
                    ),
                  Expanded(
                    child: Reader(
                      book: _currentBook,
                      currentChapterIndex: _playbackState.chapterIndex,
                      currentChunkIndex: _playbackState.chunkIndex,
                      chunkStatuses: _playbackState.chunkStatuses,
                      isPlaying: _playbackState.status.isPlaying,
                      isLoading: _playbackState.status.isBuffering,
                      bufferingChunk: _playbackState.bufferingChunk,
                      onPlayChunk: (chapIdx, chunkIdx) async {
                        if (chapIdx == _playbackState.chapterIndex &&
                            chunkIdx == _playbackState.chunkIndex) {
                          if (_playbackState.status.isPlaying) {
                            await _orchestrator.pause();
                          } else if (_playbackState.status.isPaused) {
                            await _orchestrator.resume();
                          } else {
                            if (await _ensureOfflineReady()) {
                              await _orchestrator.play(
                                _currentBook!,
                                chapIdx,
                                chunkIdx,
                                _settings,
                              );
                            }
                          }
                        } else {
                          if (await _ensureOfflineReady()) {
                            await _orchestrator.play(
                              _currentBook!,
                              chapIdx,
                              chunkIdx,
                              _settings,
                            );
                          }
                        }
                      },
                    ),
                  ),
                ],
              ),
        bottomNavigationBar: AudioPlayerBar(
          currentChapterTitle: currentChapter?.title ?? 'Chưa chọn chương',
          currentChunkIndex: _playbackState.chunkIndex,
          totalChunks: currentChapter?.chunks.length ?? 0,
          currentTime: _playbackState.playedSeconds,
          duration: _playbackState.totalDuration,
          bufferedTime:
              _playbackState.playedSeconds + _playbackState.runwaySeconds,
          isPlaying: _playbackState.status.isPlaying,
          isLoading: _playbackState.status.isBuffering,
          autoNext: _playbackState.autoNext,
          speed: _settings.speed,
          volume: _volume,
          voice: _settings.voice,
          sleepTimerOption: _sleepTimerOption,
          sleepTimerRemaining: _sleepTimerRemaining,
          onOpenSleepTimer: _openSleepTimer,
          onOpenQuickVoice: _openQuickVoice,
          onOpenSettings: _openSettings,
          onTogglePlayPause: _handleTogglePlayPause,
          onPrevChapter: _handlePrevChapter,
          onNextChapter: _handleNextChapter,
          onSkipRelative: _handleSkipRelative,
          onSeek: _handleSeek,
          onToggleAutoNext: _handleToggleAutoNext,
          onChangeSpeed: _handleChangeSpeed,
          onChangeVolume: _handleChangeVolume,
        ),
      ),
    );
  }
}
