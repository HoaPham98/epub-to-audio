import 'dart:typed_data';

enum ChunkStatus {
  idle,
  loading,
  ready,
  playing,
  error;

  String get displayName {
    switch (this) {
      case ChunkStatus.idle:
        return 'Sẵn sàng';
      case ChunkStatus.loading:
        return 'Đang tải...';
      case ChunkStatus.ready:
        return 'Đã nạp sẵn';
      case ChunkStatus.playing:
        return 'Đang đọc';
      case ChunkStatus.error:
        return 'Lỗi';
    }
  }
}

class AudioChunk {
  final Uint8List pcmBuffer;
  final int sampleRate;
  final int channels;
  final bool isLast;

  const AudioChunk({
    required this.pcmBuffer,
    required this.sampleRate,
    required this.channels,
    this.isLast = false,
  });
}

class AudioCacheItem {
  final String key;
  final String bookId;
  final int chapterIndex;
  final int chunkIndex;
  final Uint8List bytes;
  final double? duration;
  final int timestamp;
  final int lastAccessedAt;

  const AudioCacheItem({
    required this.key,
    required this.bookId,
    required this.chapterIndex,
    required this.chunkIndex,
    required this.bytes,
    this.duration,
    required this.timestamp,
    required this.lastAccessedAt,
  });
}

class PlaybackProgress {
  final int chapterIndex;
  final int chunkIndex;
  final double currentTime;
  final double duration;
  final bool isPlaying;
  final bool isLoading;
  final bool autoNext;
  final Map<int, ChunkStatus> chunkStatuses;
  final String? errorMessage;

  const PlaybackProgress({
    required this.chapterIndex,
    required this.chunkIndex,
    required this.currentTime,
    required this.duration,
    required this.isPlaying,
    required this.isLoading,
    required this.autoNext,
    required this.chunkStatuses,
    this.errorMessage,
  });
}

sealed class PlayerEvent {
  const PlayerEvent();
}

class PositionUpdate extends PlayerEvent {
  final double playedSeconds;
  final double bufferedSeconds;

  const PositionUpdate({
    required this.playedSeconds,
    required this.bufferedSeconds,
  });
}

class BufferLow extends PlayerEvent {
  final double runwaySeconds;

  const BufferLow({required this.runwaySeconds});
}

class PlaybackFinished extends PlayerEvent {
  const PlaybackFinished();
}

class PlaybackError extends PlayerEvent {
  final String message;

  const PlaybackError({required this.message});
}

enum PlaybackStatus {
  idle,
  buffering,
  playing,
  paused,
  error,
  finished;

  bool get isPlaying => this == PlaybackStatus.playing;
  bool get isBuffering => this == PlaybackStatus.buffering;
  bool get isPaused => this == PlaybackStatus.paused;
}

class PlaybackState {
  final int chapterIndex;
  final int chunkIndex;
  final double playedSeconds;
  final double totalDuration;
  final double runwaySeconds;
  final double bufferedSeconds;
  final PlaybackStatus status;
  final Map<int, ChunkStatus> chunkStatuses;
  final ({int chapterIndex, int chunkIndex})? bufferingChunk;
  final String? errorMessage;
  final bool autoNext;

  const PlaybackState({
    required this.chapterIndex,
    required this.chunkIndex,
    required this.playedSeconds,
    required this.totalDuration,
    required this.runwaySeconds,
    required this.bufferedSeconds,
    required this.status,
    required this.chunkStatuses,
    this.bufferingChunk,
    this.errorMessage,
    this.autoNext = true,
  });

  factory PlaybackState.initial() => const PlaybackState(
        chapterIndex: 0,
        chunkIndex: 0,
        playedSeconds: 0.0,
        totalDuration: 0.0,
        runwaySeconds: 0.0,
        bufferedSeconds: 0.0,
        status: PlaybackStatus.idle,
        chunkStatuses: {},
        autoNext: true,
      );

  PlaybackState copyWith({
    int? chapterIndex,
    int? chunkIndex,
    double? playedSeconds,
    double? totalDuration,
    double? runwaySeconds,
    double? bufferedSeconds,
    PlaybackStatus? status,
    Map<int, ChunkStatus>? chunkStatuses,
    ({int chapterIndex, int chunkIndex})? Function()? bufferingChunk,
    String? Function()? errorMessage,
    bool? autoNext,
  }) {
    return PlaybackState(
      chapterIndex: chapterIndex ?? this.chapterIndex,
      chunkIndex: chunkIndex ?? this.chunkIndex,
      playedSeconds: playedSeconds ?? this.playedSeconds,
      totalDuration: totalDuration ?? this.totalDuration,
      runwaySeconds: runwaySeconds ?? this.runwaySeconds,
      bufferedSeconds: bufferedSeconds ?? this.bufferedSeconds,
      status: status ?? this.status,
      chunkStatuses: chunkStatuses ?? this.chunkStatuses,
      bufferingChunk: bufferingChunk != null ? bufferingChunk() : this.bufferingChunk,
      errorMessage: errorMessage != null ? errorMessage() : this.errorMessage,
      autoNext: autoNext ?? this.autoNext,
    );
  }
}


