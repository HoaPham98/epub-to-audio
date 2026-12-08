# Design

## Context

The current pipeline orchestrates playback chunk-by-chunk from within `HomeScreen` (see proposal.md — Why). Three files carry the bulk of the logic being replaced:

- `lib/application/usecases/stream_and_play_chunk_usecase.dart` — streams one chunk from TTS, queues PCM into player, caches the result. Called once per chunk.
- `lib/application/usecases/stream_lifecycle_usecases.dart` — `SlidingWindowPrefetchUseCase` fetches upcoming chunks to cache (not to player queue) within an 800–1200 character window.
- `lib/presentation/screens/home_screen.dart` — `_playChunk`, `_playNextChunk`, `_triggerPrefetch`, and `_onProgressUpdate` (auto-advance heuristic via `currentTime >= duration - 0.3`).

The player interface (`IAudioStreamPlayer`) currently exposes `setChunkStatus(chapterIndex, chunkIndex, status)` and `queueAudioChunk(chapterIndex, chunkIndex, ...)` — coupling the player to domain concepts it should not own.

`AudioTimelineTracker` maintains estimated chunk boundaries used for progress display and chunk-change detection. These estimates drift because TTS output duration varies from the `charCount / 15.0` heuristic.

## Goals / Non-Goals

**Goals:**

- Eliminate audible gaps between chunk boundaries during continuous playback
- Sustain gapless playback at ≥2.0× speed despite TTS generating at 1.0× real-time
- Move all orchestration logic into a testable pure-Dart `PlaybackOrchestrator` in the application layer
- Narrow the player interface to a queue-oriented contract (`IAudioQueuePlayer`) with no domain concept leakage
- Maintain backward compatibility with existing cache format and TTS service interface

**Non-Goals:**

- Parallel TTS requests (multi-stream) — the pipeline remains single-stream per existing endpoint constraints
- Seeking within a chunk (sub-chunk scrubbing) — seek granularity stays at chunk level
- Changing the text chunking strategy or chunk sizes
- Modifying the TTS service interface (`ITTSStreamingService`)
- Modifying the cache storage interface (`IAudioCacheRepository`)

## Decisions

### D1: PlaybackOrchestrator as a pure-Dart application-layer class

**Decision:** Create `PlaybackOrchestrator` in `lib/application/` as a plain Dart class (no Flutter dependency) that owns the playback state machine and producer loop. It is injected with `IAudioQueuePlayer`, a `TtsServiceResolver` (see D11), and `IAudioCacheRepository`.

**Rationale:** The orchestrator must be unit-testable without Flutter widget testing infrastructure. Placing it in the application layer (not infrastructure) follows the project's existing clean-architecture convention where use cases live.

**Alternatives considered:**
- *Riverpod/BLoC state manager* — adds framework coupling for something that is fundamentally an async loop + state machine. Rejected to keep pure Dart.
- *Separate `ChunkProducer` class* — considered extracting the producer loop into its own file. Decided to keep it as a private method within `PlaybackOrchestrator` for now, since it shares cancellation tokens, runway state, and chunk position with the orchestrator. Can be extracted later if it grows.

### D2: IAudioQueuePlayer — narrowed queue-oriented interface

**Decision:** Replace `IAudioStreamPlayer` with `IAudioQueuePlayer`:

```dart
abstract interface class IAudioQueuePlayer {
  // Queue operations
  Future<void> appendPcm(Uint8List pcm, {required int sampleRate});
  Future<void> clearAndReset();

  // Playback controls
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(double seconds);
  Future<void> setSpeed(double speed);
  Future<void> setVolume(double volume);

  // State reporting
  double get bufferedSeconds;
  double get playedSeconds;
  double get runwaySeconds;
  Stream<PlayerEvent> get events;

  // MediaSession metadata
  Future<void> updateMetadata({required String title, required String author, String? coverUrl, required String chapterTitle});

  Future<void> dispose();
}
```

Key differences from current `IAudioStreamPlayer`:
- `queueAudioChunk(chapterIndex, chunkIndex, ...)` → `appendPcm(pcm, sampleRate:)` — strictly no chapter/chunk awareness
- `setChunkStatus(...)` — removed entirely. Orchestrator tracks chunk status.
- `progressStream` → `events` stream emitting typed events (`positionUpdate`, `bufferLow`, `playbackFinished`, `error`)
- Added `bufferedSeconds`, `playedSeconds`, `runwaySeconds` getters

**Rationale:** The player should be a dumb audio queue. Domain concepts (chapters, chunks, statuses) belong in the orchestrator. This makes the player interface reusable and testable in isolation.

**Alternatives considered:**
- *Keep current interface, add runway getters* — less disruption but perpetuates the abstraction leak. Rejected because the whole point is architectural cleanup.

### D3: Orchestrator-owned chunk boundary tracking (no player leakage)

**Decision:** The orchestrator maintains segment boundary tracking internally via private records:

```dart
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
```

The orchestrator builds this timeline from real PCM byte lengths (`pcm.length / (sampleRate * 2)`) plus silence padding as the producer feeds data, eliminating estimation drift. Boundaries are stored in **unscaled audio-content seconds** (1.0× timebase); playback speed is applied only when resolving the active chunk by comparing the player's speed-scaled `playedSeconds` against them. On player `positionUpdate` events, the orchestrator resolves the active chunk by binary search over this timeline.

**Rationale:** This completely keeps domain concepts out of `IAudioQueuePlayer`. The player receives only raw audio bytes and sample rate. Storing boundaries unscaled also means a speed change never requires mutating the boundary list — the previous implementation rescaled every boundary in place, which is exactly where its drift came from.

**Alternatives considered:**
- *Pass AudioSegmentMeta to player* — rejected because the player would have domain awareness that it doesn't even need.
- *Rescale boundaries in the orchestrator on speed change* — rejected; scaling the lookup key is equivalent and leaves the timeline immutable.

### D4: Inter-chunk runway-based producer throttling with speed scaling

**Decision:** The producer loop uses a water-level model:

```
LOW_WATER  = BASE_SECONDS × speed    (default BASE_SECONDS = 15)
HIGH_WATER = BASE_SECONDS × speed × 2

Producer state:
  PRODUCING: runway < LOW_WATER  → stream/retrieve next chunk
  WAITING:   runway ≥ HIGH_WATER → await until runway < LOW_WATER
```

**Throttling occurs strictly at chunk boundaries (inter-chunk)**:
1. When a chunk is actively streaming via HTTP SSE, all incoming audio deltas are appended to the player and accumulated to completion without pausing the network connection, avoiding TCP buffer stalls or server timeouts.
2. After a chunk completes, is cached, and its silence padding enqueued: if `player.runwaySeconds >= HIGH_WATER`, the producer loop awaits until runway drops below `LOW_WATER` before initiating the next chunk request.

**Rationale:**
- At 1.0× speed: LOW=15s, HIGH=30s → producer stays ~2–3 chunks ahead
- At 2.0× speed: LOW=30s, HIGH=60s → producer stays ~4–6 chunks ahead, compensating for the 2:1 consumption rate
- Inter-chunk evaluation preserves network reliability for single-stream SSE connections.

**Alternatives considered:**
- *Pause mid-stream during SSE* — rejected because pausing an HTTP SSE stream without reading causes server timeouts or client socket disconnection.
- *Fixed buffer count (e.g. always 3 chunks ahead)* — chunk durations vary, so a count-based buffer gives inconsistent runway. Rejected.

### D5: Silence padding injected by the orchestrator, not the player

**Decision:** The orchestrator appends silence PCM buffers (250ms inter-sentence, 500ms inter-paragraph) between chunks when feeding the queue, using the existing `AudioTimelineTracker.createSilencePadding` utility. The player does not know about silence padding.

**Rationale:** Silence padding is a domain decision (paragraph vs sentence boundary) that shouldn't leak into the player. The orchestrator has chunk metadata (`isParagraphEnd`) to make this decision.

**Alternatives considered:**
- *Keep silence generation inside the player adapters* — rejected; it splits one padding policy across two platform implementations and duplicates the paragraph flag in each. Today both adapters call `createSilencePadding` independently, which is why the rule is stated twice in the code.

### D6: `AudioTimelineTracker` internalized as orchestrator state

**Decision:** Move the chunk-boundary-to-time mapping logic into `PlaybackOrchestrator` as private state. Remove the standalone `AudioTimelineTracker` instance/state usage from players; retain only its static `createSilencePadding` helper for the orchestrator. The orchestrator accumulates actual PCM durations (from `appendPcm` calls) instead of estimated durations.

**Rationale:** The tracker's purpose — mapping playback time to chunk indexes — is inherently orchestration logic. With actual durations from PCM byte lengths, the drift issue disappears.

### D7: HomeScreen becomes a thin intent→state binding

**Decision:** `HomeScreen` retains:
- `PlaybackOrchestrator` instance (created in `initState`, disposed in `dispose`)
- `orchestrator.stateStream.listen(...)` → `setState()` for rendering
- Intent methods: `orchestrator.play(book, chapter, chunk, settings)`, `.pause()`, `.resume()`, `.skipNext()`, `.skipPrev()`, `.setSpeed(s)`, `.setAutoNext(v)`, `.seekToChunk(ch, idx)`

Removed from `HomeScreen`: `_playChunk`, `_playNextChunk`, `_playPrevChunk`, `_triggerPrefetch`, `_onProgressUpdate` auto-advance heuristic, `StreamAndPlayChunkUseCase`, `SlidingWindowPrefetchUseCase`, all `_chunkStatuses` management, `_bufferingChunk`, and the hardcoded `_bufferedTime = 0.0` field.

`HomeScreen` also keeps two UI-only responsibilities: the offline engine readiness guard (D10) and mapping `PlaybackState` onto widget inputs (D13).

### D8: Lookahead scheduler and dynamic playback rate in WebAudioEngine (`web/index.html`)

**Decision:** Update `WebAudioEngine` in `web/index.html` to:
1. Store incoming PCM buffers in an in-memory queue rather than scheduling them immediately across tens of seconds.
2. Run a lookahead ticker (every ~50ms) that schedules nodes only within a short 100–200ms lookahead window ahead of `AudioContext.currentTime`.
3. Support dynamic speed scaling: when `setSpeed(speed)` is called, actively playing `AudioBufferSourceNode`s have their `playbackRate.value` updated immediately, and subsequent queued buffers are scheduled with durations scaled by `1 / speed`.
4. Fix `ensureContext()` to respect the suspended pause state: appending PCM to the queue while `AudioContext.state === 'suspended'` will NOT call `ctx.resume()`, ensuring zero unexpected audible sound during background pre-buffering.
5. Report consumed position in **audio-content seconds**, not wall-clock seconds, using a re-anchoring accumulator that handles mid-playback speed changes correctly. The engine maintains:

```
_accumulatedContentSeconds  = 0.0   // accumulated content consumed before last speed change
_anchorCtxTime              = ctx.currentTime at last re-anchor
_activeSpeed                = current playback speed

On setSpeed(newSpeed):
  _accumulatedContentSeconds += (ctx.currentTime - _anchorCtxTime) * _activeSpeed
  _anchorCtxTime = ctx.currentTime
  _activeSpeed = newSpeed

playedSeconds = _accumulatedContentSeconds
              + (ctx.currentTime - _anchorCtxTime) * _activeSpeed
              (clamped to bufferedSeconds)
runwaySeconds = max(0, bufferedSeconds - playedSeconds)
```

The accumulator re-anchors on every speed change so that wall-clock elapsed under the *previous* speed is correctly converted to content seconds before the new speed takes effect. A naïve `elapsed × currentSpeed` formula would retroactively apply the new speed to time elapsed at the old speed, producing incorrect `playedSeconds` after any mid-playback speed change.

Without the `× speed` factor at all, runway would be 2× too large at 2.0× playback, letting the producer under-fill the queue and cause an underrun.
6. Preserve the MediaSession / HTMLMediaElement bridge hooks. `navigator.mediaSession` action handlers, `MediaStreamAudioDestinationNode` routing, and the `<audio>` bridge are owned by separate `audio-streaming` requirements; the lookahead rewrite must keep emitting the same playback-state anchors they consume (play, pause, seek, chunk change) rather than replacing them. Where a hook does not yet exist in `web/index.html`, leave an explicit, documented integration point instead of silently dropping the requirement.

**Rationale:** Eagerly scheduling 30–60 seconds of audio into Web Audio API locks start timestamps rigidly into the timeline, causing massive dead silences if the user increases playback speed mid-stream. Lookahead scheduling decouples buffer receipt from timeline commitment.

### D9: `_operationEpoch` to prevent race conditions on rapid seek/skip

**Decision:** The orchestrator maintains an integer `_operationEpoch` that increments on every user intent that invalidates existing audio (`play`, `seekToChunk`, `skipNext`, `skipPrev`, `stop`).
1. Active TTS streaming loops and async PCM append tasks capture their current epoch upon entry.
2. Any incoming stream delta or cache retrieval callback verifies `if (capturedEpoch != _operationEpoch) return;` before calling `player.appendPcm(...)`.

**Rationale:** When the user skips chunks repeatedly, network responses and async tasks can complete out of order. An epoch counter guarantees that stale audio deltas from cancelled chunks are discarded and never pollute a freshly cleared queue.

### D10: HomeScreen guards offline engine initialization before play

**Decision:** `HomeScreen` checks `_modelManager.isEngineInitialized()` and `_modelManager.isModelDownloaded()` before calling `orchestrator.play(...)`. If the model is not ready, `HomeScreen` opens the download modal.

**Rationale:** `PlaybackOrchestrator` is a pure Dart application-layer class with no UI dependencies. It should receive a valid `ITTSStreamingService` that is ready to stream. Triggering download modals is a presentation-layer concern.

### D11: TTS service is supplied per playback start, not frozen at construction

**Decision:** `PlaybackOrchestrator` does not hold a single `ITTSStreamingService` for its whole lifetime. It accepts a resolver:

```dart
typedef TtsServiceResolver = ITTSStreamingService Function(TTSSettings settings);
```

`play(...)` and any settings change call the resolver to obtain the current client. `HomeScreen` passes `(settings) => widget.ttsService ?? TTSClientFactory.create(settings)`, preserving today's behaviour where the client is built from the live settings object each time playback starts.

**Rationale:** `TTSClientFactory.create()` switches implementation based on `ttsMode`, `endpoint`, and `model`, and the settings modal mutates those at runtime. A constructor-injected singleton would silently ignore a Offline → Remote switch until app restart.

**Alternatives considered:**
- *Inject `ITTSStreamingService` once* — simplest, but breaks runtime mode switching. Rejected.
- *Inject the factory type and have the orchestrator read settings from the repository* — pulls `IBookRepository` into the orchestrator for a concern it doesn't own. Rejected.

### D12: `autoNext` is an orchestrator-owned flag exposed through an explicit setter

**Decision:** Add `setAutoNext(bool enabled)` to `PlaybackOrchestrator`, alongside the value carried in its `PlaybackState`. `HomeScreen` calls it when the user toggles the control and seeds it from persisted progress at startup. Cross-chapter continuation in the producer loop reads this flag.

**Rationale:** The base `Cross-Chapter Prefetch Continuity` requirement is conditioned on `autoNext`. The orchestrator owns chapter traversal, so it must own the flag that governs it; leaving it inside `HomeScreen` would make the producer loop unable to decide when to stop at a chapter end.

### D13: Presentation derives Reader and scrubber inputs from `PlaybackState`

**Decision:** `PlaybackState` carries enough for the widget tree to render without extra orchestration. `HomeScreen` maps it as follows:

| Widget input | Source |
| --- | --- |
| `Reader.chunkStatuses` | `PlaybackState.chunkStatuses` |
| `Reader.bufferingChunk` | derived: the chunk currently being produced when it is not the active chunk |
| `Reader.currentChunkIndex` | `PlaybackState.chunkIndex` |
| `AudioPlayerBar.currentTime` | `PlaybackState.playedSeconds` (chapter-relative) |
| `AudioPlayerBar.bufferedTime` | `PlaybackState.playedSeconds + PlaybackState.runwaySeconds` |
| `AudioPlayerBar.duration` | `PlaybackState.totalDuration` |
| `isLoading` | `PlaybackState.status == buffering` |
| `isPlaying` | `PlaybackState.status == playing` |

**Rationale:** `Reader` and `AudioPlayerBar` already accept `bufferingChunk` and `bufferedTime` today, but `_bufferedTime` is a hardcoded `0.0` in `HomeScreen`, so the buffer overlay never renders. Mapping `runwaySeconds` into `bufferedTime` fixes the base `Scrubber and Speech Duration Buffer Estimation` requirement as a side effect of this change rather than leaving it permanently broken.

### D14: Chapter duration uses a hybrid actual-plus-estimate model with unscaled timebase

**Decision:** The orchestrator maintains a per-chapter duration table in **unscaled audio-content seconds** (1.0× timebase). Each chunk starts as `charCount / 15.0` (raw character-count estimate at 1.0×, without dividing by speed) and is replaced by its exact PCM duration (`pcm.length / (sampleRate * 2)`) once produced. `PlaybackState.totalDuration` is the sum of the table for the active chapter. Chunk-to-time mapping for seeking uses actual durations for produced chunks and estimates for the remainder, then re-anchors once the producer overtakes the seek target.

**Important:** The existing `estimateSpeechDuration(charCount, speed: speed)` divides by speed, producing a *scaled* duration. The duration table must NOT use this function with a speed parameter because boundaries and durations are stored in unscaled content seconds. Use `charCount / 15.0` directly, or equivalently `estimateSpeechDuration(charCount, speed: 1.0)`.

When caching a completed chunk, the orchestrator records the actual PCM duration (unscaled) on the `AudioCacheItem.duration` field, replacing the character-count estimate. Subsequent cache hits skip duration estimation entirely.

**Rationale:** Output duration cannot be known before TTS runs. Pure-actual tracking would make the scrubber show 0 for unseen chunks; pure-estimate tracking drifts for played ones. The hybrid converges toward exact while remaining usable from the first frame.

### D15: MediaSession and HTML audio bridge scope is documented, not silently dropped

**Decision:** The `WebAudioEngine` rewrite must not regress the three background-audio requirements in `audio-streaming` (`System and Notification Playback State Synchronization`, `iOS and Multiplatform Background Audio Continuity`, `Screen-Off Background Audio Playback via HTMLMediaElement Bridge`). Since `web/index.html` currently contains no `navigator.mediaSession` or `MediaStreamAudioDestinationNode` code, the rewrite records this gap explicitly and keeps a named hook surface (`onPlaybackStateChanged`, `onSeek`, `onChunkChange`) so the bridge can be attached without another engine rewrite.

**Rationale:** Those requirements are currently unimplemented rather than satisfied. Folding them into this change would silently expand scope; dropping them without a note would make the spec claim behaviour the code never had. An explicit hook surface keeps the rewrite honest and bounded.

### D16: Producer error handling policy

**Decision:** When the producer loop encounters a TTS or network error for a chunk:
1. The orchestrator marks the chunk as `ChunkStatus.error` in `PlaybackState.chunkStatuses`.
2. If audio is still playing from the queue runway, the producer retries the failed chunk once after a 2-second delay within the same operation epoch. If the retry also fails, the producer skips the failed chunk and advances to the next one.
3. If the queue is empty (runway = 0) and the chunk fails, the orchestrator transitions to `PlaybackStatus.error` with the error message, pauses audio output, and awaits a user action (resume/retry or skip). `PlaybackState.errorMessage` carries a user-facing description.
4. The producer never retries across an epoch boundary — if the user seeks or skips during the retry delay, the retry is cancelled by the epoch check.

**Rationale:** Silent skip is acceptable when there is buffered audio to sustain playback, but a hard stop with user notification is necessary when the pipeline stalls. A single retry absorbs transient network glitches without infinite retry loops.

### D17: `PlaybackState.playedSeconds` is chapter-relative; the orchestrator converts internally

**Decision:** `PlaybackState.playedSeconds` and `PlaybackState.totalDuration` are **chapter-scoped** — `playedSeconds` starts at 0 when a chapter begins and resets to 0 on cross-chapter rollover. Internally, the orchestrator tracks book-relative `_bookPlayedSeconds` derived from the player's accumulator (D8) and the segment boundary timeline. It converts to chapter-relative by subtracting the active chapter's starting offset in the boundary timeline:

```dart
chapterPlayedSeconds = _bookPlayedSeconds - _chapterStartOffset
```

When the active chunk crosses a chapter boundary during cross-chapter continuity (D4), the orchestrator:
1. Records `_chapterStartOffset = boundaryStartSeconds` of the first chunk in the new chapter.
2. Resets the per-chapter duration table for the new chapter (D14).
3. Emits a `PlaybackState` with `playedSeconds = 0`, the new `chapterIndex`, and a fresh `totalDuration` for the new chapter.

The player queue is **not** cleared on chapter rollover; audio flows continuously. Only the orchestrator's chapter-scoped accounting resets.

**Rationale:** The scrubber is chapter-scoped, so `playedSeconds` must track within the current chapter. Leaving it book-relative would cause the scrubber to show ever-increasing values across chapters, and backwards jumps when chapter boundaries don't align with scrubber range.



**[Risk: Regression in edge cases around pause/resume/seek during active streaming]**
→ Mitigation: The orchestrator uses `_operationEpoch` and cancellation tokens for the producer loop. Seek/skip cancels the current loop, discards stale deltas, and starts a new one from the target position. Unit tests will cover: pause during stream → resume, seek during stream → cancel and restart, speed change during stream → threshold recalculation.

**[Risk: Native player (just_audio) may not support true append-only queueing]**
→ Mitigation: `NativeAudioStreamPlayerAdapter` will evaluate `StreamAudioSource` (streaming continuous PCM/WAV bytes through a custom audio source) or pre-chunked WAV files fed into `ConcatenatingAudioSource`. It avoids replacing the active file via `setFilePath` on every chunk to eliminate gap clicks.

**[Risk: runwaySeconds accuracy depends on player reporting real consumed position]**
→ Mitigation: Web player derives `playedSeconds` from `AudioContext.currentTime` relative to the scheduled start time, multiplied by the active speed to convert wall-clock elapsed into consumed audio-content seconds (see D8). Native player uses `just_audio`'s position stream. Both report audio-content consumed seconds, allowing direct comparison with `bufferedSeconds`.

**[Risk: Scrubber total duration is only an estimate for unproduced chunks]**
→ Mitigation: D14's hybrid model keeps the scrubber usable from the first frame while converging on exact values as PCM arrives. The UI must not assume `totalDuration` is final; it re-renders from each `PlaybackState` emission.

**[Risk: Background audio and MediaSession requirements are currently unimplemented]**
→ Mitigation: D15 records the gap explicitly and preserves a hook surface in the rewritten engine so the bridge work can land separately, instead of the rewrite silently discarding the requirement or this change silently absorbing it.

**[Trade-off: Removing StreamAndPlayChunkUseCase and SlidingWindowPrefetchUseCase]**
The orchestrator replaces two well-tested use cases with a single larger class. This trades granular unit-testability for reduced indirection. Mitigation: the orchestrator's producer loop is a private method that can be extracted if testing proves unwieldy.

**[Trade-off: Interface break for IAudioStreamPlayer consumers]**
→ All direct consumers (`HomeScreen`, the two removed use cases) are being changed in this PR. No external consumers exist. The break is contained.

## Open Questions

- **Native `ConcatenatingAudioSource` vs `StreamAudioSource` latency**: Verify whether `StreamAudioSource` or chunk-level `ConcatenatingAudioSource` achieves zero micro-gaps across Windows, macOS, Android, and iOS. Focused integration tests in Task 3.3 will validate gapless playback.
- **`enablePrefetch` UI treatment**: The setting becomes inert under the producer model. Decide whether Task 4.5 hides the toggle or leaves it visible with an explanatory label. Neither is a blocker; the pipeline ignores the flag either way.
