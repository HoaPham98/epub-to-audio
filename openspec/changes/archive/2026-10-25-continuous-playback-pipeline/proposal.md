# Proposal

## Why

The current audio playback pipeline uses a chunk-by-chunk orchestration model where each 150–250 character text chunk is independently streamed, played to completion, and then the next chunk is triggered via an auto-advance heuristic (`currentTime >= duration - 0.3`). This architecture causes audible gaps at every chunk boundary (every ~10–17 seconds), and the problem worsens at playback speeds above 1x because the TTS model always generates audio at 1x real-time while the player consumes faster. The prefetch mechanism (`SlidingWindowPrefetchUseCase`) mitigates this only partially because it fetches audio to cache without pre-queuing it into the player, and the player clears its queue on every chunk transition.

Additionally, the orchestration logic (chunk sequencing, prefetch triggering, auto-advance detection, playback state management) currently lives inside `HomeScreen`—a Flutter widget—violating the project's clean architecture principle and making the pipeline untestable without a widget harness.

## What Changes

- **Replace chunk-by-chunk stop-start playback with a continuous producer–consumer pipeline**: A `PlaybackOrchestrator` in the application layer runs an async producer loop that streams/caches text chunks sequentially into the player's audio queue, always staying ahead of the playback position. The player consumes audio continuously without needing per-chunk triggers.
- **Introduce runway-aware queue monitoring with inter-chunk throttling**: The orchestrator tracks how many seconds of unconsumed audio sit in the player queue ("runway") and adjusts production pacing based on `runway_threshold = BASE_SECONDS × playback_speed`. Throttling pauses chunk retrieval at chunk boundaries without interrupting active in-flight HTTP SSE streams.
- **Simplify `IAudioStreamPlayer` to a pure queue-oriented interface**: Remove chunk/chapter awareness entirely from the player interface (`IAudioQueuePlayer`). The player is a dumb audio queue accepting raw PCM buffers with sample rate, reporting `bufferedSeconds`, `playedSeconds`, and `runwaySeconds`. Chunk/chapter boundary tracking moves entirely into the orchestrator.
- **Introduce epoch-based cancellation on seek/skip**: Fast user seeks or skips advance an `_operationEpoch`, cancelling active streams and dropping late-arriving PCM deltas so stale audio never pollutes a newly cleared queue.
- **Implement short lookahead scheduling in WebAudioEngine (`web/index.html`)**: Replace eager timeline scheduling with a 100–200ms lookahead window, support dynamic `playbackRate` on active buffer nodes, and prevent auto-resuming `AudioContext` during paused pre-buffering.
- **Extract all orchestration logic from `HomeScreen`**: The widget becomes a thin binding that sends intents (play, pause, skip, setSpeed) to the orchestrator and renders its `PlaybackState` stream. `HomeScreen` guards offline model/engine readiness before initiating playback. No TTS lifecycle, prefetch triggering, or auto-advance logic in presentation.
- **Remove `StreamAndPlayChunkUseCase`, `SlidingWindowPrefetchUseCase`, and `AbortActiveStreamUseCase`**: Their responsibilities are absorbed by the orchestrator's producer loop, queue monitor, and `_operationEpoch` cancellation mechanism, eliminating redundant indirection.

## Capabilities

### New Capabilities

_None — no new user-facing capability is introduced. The change restructures the internal playback pipeline._

### Modified Capabilities

- `audio-streaming`: Requirements for playback continuity, buffer management, and prefetch evaluation change from a per-chunk trigger model to a continuous producer–consumer model with runway-aware queue depth tracking. Specifically affected requirements:
  - **Pre-Buffered Web Audio Playback** — queue model changes; runway reporting added.
  - **Strict Sequential Chaining** — producer loop replaces explicit per-chunk chaining; throttling moved to chunk boundaries.
  - **Token-Based Sliding Window Prefetch Evaluation** — runway monitor (seconds) replaces character-based threshold.
  - **Timeline-Based Reader Highlighting Synchronization** — boundary ownership moves from the audio player to the orchestrator; boundaries are stored in unscaled content seconds instead of being rescaled inside the player.
  - **Natural Silence Padding Between Audio Chunks** — silence injection moves from the player to the orchestrator.
  - **Scrubber and Speech Duration Buffer Estimation** — buffer depth derives from `runwaySeconds`; total duration becomes a hybrid of actual PCM durations (enqueued chunks) and character-count estimates (not-yet-produced chunks).
  - **Immediate Stream Cancellation on User Action** — adds the operation-epoch guarantee that late deltas from a cancelled stream are discarded.

`TTSSettings.enablePrefetch` no longer controls scheduler behaviour: the producer loop is always active and self-throttles on runway. The flag remains in settings for backward compatibility but has no effect on the pipeline.

## Impact

- **Application layer**: New `PlaybackOrchestrator` (with an internal producer loop, `_operationEpoch`, and re-anchoring playedSeconds accumulator) replaces `StreamAndPlayChunkUseCase`, `SlidingWindowPrefetchUseCase`, `AbortActiveStreamUseCase`, and orchestration logic scattered in `HomeScreen`.
- **Domain ports**: `IAudioStreamPlayer` interface narrows to `IAudioQueuePlayer` — removes `setChunkStatus` and domain chunk metadata, adds `runwaySeconds`/`bufferedSeconds` reporting. Existing implementations (`WebAudioStreamPlayerAdapter`, `NativeAudioStreamPlayerAdapter`) must adapt.
- **Infrastructure audio**: `AudioTimelineTracker` standalone usage is removed from players and internalized into the orchestrator for boundary mapping. `web/index.html` (`WebAudioEngine`) is updated with a lookahead scheduler (100–200ms) and dynamic `playbackRate`. `NativeAudioStreamPlayerAdapter` replaces file-switching with gapless audio source feeding.
- **Presentation**: `HomeScreen` loses ~150 lines of orchestration code, replaced by a stream listener on `PlaybackOrchestrator.stateStream`. It maintains an offline engine check before invoking `play()`, and derives the Reader widget's `bufferingChunk`/`bufferedTime` from the emitted `PlaybackState`.
- **Tests**: Existing integration tests for `StreamAndPlayChunkUseCase` and `SlidingWindowPrefetchUseCase` are removed, along with the auto-advance widget test that asserts the old `currentTime >= duration - 0.3` heuristic. They are replaced by orchestrator unit tests and a widget test for the new intent→state binding. Player adapter tests update to the narrowed interface.
- **No external API or dependency changes.**
