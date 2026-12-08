import 'dart:typed_data';
import '../entities/audio.dart';
import '../entities/book.dart';

/// Helper function to estimate speech duration based on character count and speech speed.
/// Average Vietnamese reading speed is approximately 14-16 characters per second at 1.0x.
double estimateSpeechDuration(
  int charCount, {
  double speed = 1.0,
  double charsPerSecond = 15.0,
}) {
  if (charCount <= 0 || charsPerSecond <= 0) return 0.0;
  final effectiveSpeed = speed <= 0 ? 1.0 : speed;
  return (charCount / charsPerSecond) / effectiveSpeed;
}

/// Port for audio playback.
///
/// Operations fall into two families:
///
/// * **Push-oriented** ([appendPcm]) — the caller synthesizes PCM and pushes it
///   into an append-only queue. Used by the Web adapter, which schedules buffers
///   through `AudioContext` in RAM.
/// * **Playlist-oriented** ([loadBookPlaylist], [skipToChapter]) — the caller
///   hands the player the whole book so the underlying engine owns the
///   chapter sequence and can report a chapter-accurate `currentIndex`. Used by
///   the Native adapter.
///
/// A given implementation is expected to use one family as its primary path and
/// degrade gracefully on the other. Both families must honour [seekRelative] and
/// the state getters below.
///
/// Note: this chapter-aware surface intentionally supersedes decision D2 of the
/// `continuous-playback-pipeline` change, which restricted the port to
/// `appendPcm` only so the player stayed free of domain concepts.
abstract interface class IAudioQueuePlayer {
  /// Push-oriented path: append interleaved 16-bit mono PCM to the active queue.
  Future<void> appendPcm(Uint8List pcm, {required int sampleRate});

  /// Playlist-oriented path: publish the book's full chapter sequence to the
  /// player and position it at [initialChapterIndex] / [initialChunkIndex].
  Future<void> loadBookPlaylist(
    EpubBook book, {
    int initialChapterIndex = 0,
    int initialChunkIndex = 0,
  });

  /// Jump to the start of [chapterIndex], rebuilding the playlist if the
  /// underlying engine cannot seek within a chapter stream.
  Future<void> skipToChapter(int chapterIndex);

  Future<void> clearAndReset();

  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(double seconds);

  /// Seek by [deltaSeconds] relative to the current position (negative rewinds).
  /// Implementations resolve the target to the closest playable frame, which for
  /// playlist streaming means the start of the containing chunk.
  Future<void> seekRelative(double deltaSeconds);

  Future<void> setSpeed(double speed);
  Future<void> setVolume(double volume);

  double get bufferedSeconds;
  double get playedSeconds;
  double get runwaySeconds;
  Stream<PlayerEvent> get events;

  /// Zero-based index of the chapter the player is currently positioned at.
  /// Push-oriented adapters that cannot know the chapter must still report the
  /// last chapter announced via [loadBookPlaylist].
  int get currentChapterIndex;

  Future<void> updateMetadata({
    required String title,
    required String author,
    String? coverUrl,
    required String chapterTitle,
  });

  Future<void> dispose();
}
