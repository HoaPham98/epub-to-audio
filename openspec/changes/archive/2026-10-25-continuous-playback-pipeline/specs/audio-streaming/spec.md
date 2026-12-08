# Spec Delta

## MODIFIED Requirements

### Requirement: Pre-Buffered Web Audio Playback
The system SHALL provide a continuous append-only audio queue that accepts PCM s16le buffers from a producer loop and plays them back gaplessly through Web Audio API (`AudioContext`) or platform-native audio, using a dynamic lookahead scheduler (100–200ms lookahead window) that adapts instantly to playback speed adjustments, and support non-destructive suspend/resume on pause with a strict audio output suspension lock. The queue SHALL report `bufferedSeconds` (total audio enqueued), `playedSeconds` (consumed position), and `runwaySeconds` (buffered minus played) to upstream consumers.

#### Scenario: Starting playback after lead-in buffer
- **WHEN** incoming PCM audio reaches the lead-in buffer threshold (150–300ms of runway)
- **THEN** playback starts immediately through AudioContext before the producer finishes

#### Scenario: Gapless transition between chunk audio segments
- **WHEN** the producer appends PCM buffers from consecutive text chunks into the queue
- **THEN** the player transitions between chunk audio segments without audible silence, pop, or gap
- **AND** the player does NOT clear or reset the queue between chunks

#### Scenario: Graceful re-buffering on buffer underrun
- **WHEN** the audio queue runway reaches zero before the producer supplies the next buffer
- **THEN** the system pauses audio output cleanly without pops or crackles and resumes once 300ms lead-in buffer is refilled

#### Scenario: Suspending and resuming audio on pause
- **WHEN** the user pauses playback while audio is actively playing or streaming
- **THEN** the system calls `AudioContext.suspend()` to freeze audio output while preserving scheduled nodes in memory
- **AND** when the user unpauses, the system calls `AudioContext.resume()` to immediately continue playback from the exact paused millisecond without re-fetching

#### Scenario: Background pre-buffering while paused
- **WHEN** playback is paused while the producer loop is streaming or caching upcoming chunks
- **THEN** the producer continues appending audio into the queue until runway reaches the high-water threshold
- **AND** the system strictly maintains `AudioContext` in suspended state so that background buffers never produce unexpected audible sound

#### Scenario: Dynamic lookahead scheduling without eager timeline lock
- **WHEN** audio buffers are appended to the queue from network or cache
- **THEN** the system dispatches nodes to `AudioContext` only within a short lookahead window (100–200ms)
- **AND** does NOT eagerly commit nodes seconds into the future at rigid absolute timestamps

#### Scenario: Instant playback speed adjustment across queued buffers
- **WHEN** the user modifies playback speed (e.g. from 1.0x to 1.5x or 2.0x) during active playback or while paused
- **THEN** the active playing node's playback rate is updated immediately
- **AND** subsequent queued buffers in the in-memory queue are scheduled with their duration scaled by the new playback speed
- **AND** the next chunk's audio starts immediately upon conclusion of the current chunk's scaled speech output without waiting for the 1.0x duration to elapse

#### Scenario: Runway reporting accuracy
- **WHEN** the player is actively playing or paused with buffered audio
- **THEN** `runwaySeconds` SHALL reflect the actual unconsumed audio duration within ±200ms accuracy
- **AND** `bufferedSeconds` and `playedSeconds` SHALL update on every scheduler tick (≤100ms interval)

#### Scenario: Correct playedSeconds across speed changes
- **WHEN** the user changes playback speed during active playback
- **THEN** the engine re-anchors its internal accumulator, preserving the content seconds consumed under the previous speed
- **AND** `playedSeconds` remains monotonically increasing without retroactive recalculation of time elapsed at the old speed

### Requirement: Strict Sequential Chaining for Single-Stream Endpoints
The system SHALL run a continuous producer loop that sequentially streams or retrieves cached audio for text chunks, appending PCM buffers directly into the player queue without waiting for the player to finish the current chunk. The producer loop SHALL self-throttle using queue runway depth evaluated at chunk boundaries: producing when `runwaySeconds` falls below a low-water threshold and pausing chunk acquisition when it exceeds a high-water threshold, allowing in-flight HTTP SSE streams to complete uninterrupted while respecting exactly ≤1 active TTS network request at all times.

#### Scenario: Immediate chaining of next chunk stream
- **WHEN** a chunk's TTS stream completes or its cached audio is enqueued
- **AND** `runwaySeconds` is below the low-water threshold
- **THEN** the producer immediately begins streaming or retrieving the next sequential chunk without waiting for the player to reach the current chunk's end

#### Scenario: Producer self-throttling at high-water mark
- **WHEN** a chunk finishes streaming or cache loading and `runwaySeconds` exceeds the high-water threshold
- **THEN** the producer pauses new chunk acquisition and resumes only when `runwaySeconds` drops below the low-water threshold
- **AND** active network streams are never paused mid-stream to avoid network timeouts or socket stalls

#### Scenario: Single active network stream guarantee
- **WHEN** a chunk is actively streaming from the TTS server
- **THEN** no other TTS network requests are initiated until the current stream closes

#### Scenario: Cross-chapter boundary continuation
- **WHEN** the producer exhausts all chunks in the current chapter and `autoNext` is enabled
- **THEN** the producer seamlessly continues with chunk 0 of the next chapter without player reset or queue clear

### Requirement: Token-Based Sliding Window Prefetch Evaluation
The system SHALL calculate runway depth in seconds (scaled by playback speed) rather than unplayed character count, triggering the producer loop when runway falls below a speed-adjusted threshold.

#### Scenario: Maintaining forward buffer during playback
- **WHEN** audio playback advances and `runwaySeconds` in the player queue falls below the speed-adjusted low-water threshold
- **AND** no TTS network stream is currently active
- **THEN** the producer loop resumes chunk retrieval to maintain continuous playback without audio gaps

#### Scenario: Throttling prefetch when safe threshold is met
- **WHEN** `runwaySeconds` in the audio queue reaches or exceeds the speed-adjusted high-water threshold
- **THEN** the producer suspends further chunk streaming until playback consumes the buffer below the low-water threshold

#### Scenario: Speed-adjusted runway threshold
- **WHEN** playback speed is set to S× (e.g. 1.5× or 2.0×)
- **THEN** the low-water runway threshold SHALL be `BASE_SECONDS × S` where BASE_SECONDS defaults to 15 seconds
- **AND** the high-water threshold SHALL be `BASE_SECONDS × S × 2`

#### Scenario: Maintaining continuous playback at high speed
- **WHEN** playback speed is 2.0× and TTS generates audio at 1.0× real-time
- **THEN** the producer maintains sufficient runway so that the player never stalls waiting for the next chunk's audio
- **AND** the runway buffer absorbs the 2:1 consumption-to-production rate difference

#### Scenario: Threshold recalculation on speed change
- **WHEN** the user changes playback speed during active playback
- **THEN** the orchestrator recalculates low-water and high-water thresholds immediately
- **AND** if current runway is below the new low-water threshold, the producer resumes production without delay

### Requirement: Timeline-Based Reader Highlighting Synchronization
The architecture SHALL track chunk timeline boundaries `{ chapterIndex, chunkIndex, startTime, endTime }` in a single owner representing all scheduled chunks, and notify presentation components as playback transitions across chunk boundaries, isolating viewport auto-scrolling to chunk index changes while suppressing scroll events during playback state toggles, and resolving the active chunk against boundaries expressed in unscaled audio-content seconds so playback speed changes require no boundary recomputation.

#### Scenario: Chunk boundary transition
- **WHEN** the current playback time crosses the start time of the next scheduled chunk
- **THEN** the owning timeline state emits an updated active chunk index on its playback state stream
- **AND** the Reader component updates active highlight and scrolls into view without interrupting audio playback

#### Scenario: Play and pause state toggles suppress viewport scroll
- **WHEN** the user toggles play or pause state via the UI, MediaSession, or hardware controls without changing the active chunk
- **THEN** the reader updates playback state indicators without executing any viewport scroll animation

#### Scenario: Background chunk transition suppresses auto-scroll
- **WHEN** audio playback transitions chunk boundaries while the tab is hidden or backgrounded
- **THEN** the reader updates active chunk indexes without executing `scrollIntoView`

#### Scenario: Recalculating boundary timestamps on speed adjustment
- **WHEN** playback speed is changed while chunk boundaries are tracked
- **THEN** boundaries remain stored in unscaled audio-content seconds, so no boundary end times require recomputation
- **AND** the active chunk is resolved by comparing the player's speed-scaled played position against those unchanged boundaries
- **AND** chunk-change notifications and scrubber progress stay synchronous with the actual end of the current chunk at the new speed

#### Scenario: Player no longer owns chunk boundaries
- **WHEN** the audio player receives raw PCM for playback
- **THEN** it exposes only `bufferedSeconds`, `playedSeconds`, and `runwaySeconds`
- **AND** it does not maintain chapter/chunk boundary structures or a chunk-change callback registry

### Requirement: Natural Silence Padding Between Audio Chunks
The system SHALL insert configurable silence padding when scheduling and concatenating audio chunks, applying 250ms–300ms pause between sentence-level chunks and 400ms–600ms pause between paragraph breaks.

#### Scenario: Inter-sentence silence padding
- **WHEN** subsequent sentence-level chunks within the same paragraph are scheduled for playback
- **THEN** the audio pipeline inserts a 250ms–300ms silence gap between the end of the previous chunk and the start of the next chunk

#### Scenario: Paragraph boundary silence padding
- **WHEN** subsequent chunks cross a paragraph break
- **THEN** the audio pipeline inserts a 400ms–600ms silence gap to provide a natural cadence break

#### Scenario: Silence decided by chunk metadata owner
- **WHEN** silence padding must be inserted between two chunks
- **THEN** the decision and buffer generation occur in the layer that owns chunk metadata (`isParagraphEnd`)
- **AND** the audio player receives the silence as ordinary PCM and holds no paragraph-aware logic

### Requirement: Scrubber and Speech Duration Buffer Estimation
The system SHALL present playback progress and buffer depth relative to the active chapter duration, using a hybrid duration model in unscaled audio-content seconds (1.0× timebase): produced chunk durations are taken from actual PCM length (`pcm.length / (sampleRate × 2)`), while chunks not yet produced are estimated from chunk character counts (`charCount / 15.0` at 1.0× speed), refining the chapter total as chunks decode. Actual PCM durations SHALL also be persisted on cached audio items so subsequent cache hits skip estimation.

#### Scenario: Visual buffer bar progression during stream reception
- **WHEN** audio is enqueued into the player queue
- **THEN** the scrubber bar displays a buffered range overlay derived from the player's reported `bufferedSeconds` for the active chapter
- **AND** displays an informative status badge `Đệm trước: +Xs` indicating forward buffer seconds ahead of current playback position, derived from `runwaySeconds`

#### Scenario: Snapping to exact duration on stream completion
- **WHEN** a chunk finishes decoding or streaming
- **THEN** the system records its exact decoded audio length and replaces that chunk's estimate in the chapter duration table, refining total chapter duration without jitter

#### Scenario: Duration of not-yet-produced chunks remains estimated
- **WHEN** the scrubber renders before the producer has reached later chunks in the chapter
- **THEN** those chunks contribute character-count estimates to the chapter total
- **AND** the total converges on the exact value as the producer replaces estimates with actual PCM durations

### Requirement: Immediate Stream Cancellation on User Action
The system SHALL abort in-flight TTS streaming requests and halt active playback nodes when the user seeks or jumps to another chunk or chapter, while preserving in-flight streams on pause and toggling pause/resume when interacting with the active chunk, and SHALL discard any audio delta that arrives after its originating operation was superseded.

#### Scenario: User pauses during streaming
- **WHEN** playback is paused while a TTS stream is active
- **THEN** the system suspends audio output but keeps the network stream active to buffer ahead

#### Scenario: User clicks active playing chunk in Reader
- **WHEN** the user clicks the action button of the chunk currently being played
- **THEN** the system pauses playback without aborting or restarting the active stream

#### Scenario: User clicks active paused chunk in Reader
- **WHEN** the user clicks the action button of the active chunk while paused
- **THEN** the system resumes playback from the exact paused position

#### Scenario: User skips to a different chunk
- **WHEN** the user clicks on a different chunk or navigates to another chapter while streaming
- **THEN** the previous stream is cancelled immediately via AbortSignal to release the TTS server slot and the new chunk stream begins

#### Scenario: Late delta from a superseded stream is dropped
- **WHEN** an audio delta resolves after its originating operation was cancelled by a seek, skip, or stop
- **THEN** the system discards the delta without appending it to the player queue
- **AND** playback continues from the new target position without audio contamination

## ADDED Requirements

### Requirement: Producer–Consumer Playback Orchestration
The system SHALL decouple audio production (TTS streaming and cache retrieval) from audio consumption (player playback) into independent asynchronous loops coordinated through the player's append-only queue, with all orchestration logic residing in the application layer independent of UI framework.

#### Scenario: Independent producer and consumer lifecycles
- **WHEN** the user initiates playback for a chapter starting at a given chunk
- **THEN** the producer loop begins sequentially streaming/retrieving chunks into the queue
- **AND** the player begins consuming from the queue as soon as lead-in buffer is met
- **AND** both loops run concurrently without one blocking the other

#### Scenario: Orchestrator emits unified playback state
- **WHEN** playback is active, paused, buffering, or in error
- **THEN** the orchestrator emits a single `PlaybackState` stream containing chapter index, chunk index, played seconds, duration, runway seconds, playback status, and per-chunk status map
- **AND** the UI layer renders this state without performing any orchestration logic

#### Scenario: Producer cancellation on user seek or chapter change
- **WHEN** the user skips to a different chunk or navigates to another chapter
- **THEN** the orchestrator advances its internal operation epoch
- **AND** cancels the active producer loop and any in-flight TTS stream
- **AND** clears the player queue
- **AND** discards any late-arriving audio deltas from cancelled operations
- **AND** starts a new producer loop from the target chunk position

#### Scenario: Pause preserves producer and queue state
- **WHEN** the user pauses playback
- **THEN** the player suspends audio output
- **AND** the producer loop continues filling the queue until the high-water threshold is reached
- **AND** resume continues from the exact paused position without re-queuing or re-streaming

#### Scenario: Producer error with remaining runway
- **WHEN** a TTS stream or cache retrieval fails for a chunk and `runwaySeconds` is above zero
- **THEN** the orchestrator retries the failed chunk once after a 2-second delay within the same operation epoch
- **AND** if the retry also fails, the orchestrator marks the chunk as error and advances to the next chunk
- **AND** playback continues uninterrupted from the remaining buffered audio

#### Scenario: Producer error with empty runway
- **WHEN** a TTS stream or cache retrieval fails and `runwaySeconds` is zero
- **THEN** the orchestrator transitions to error status with a user-facing error message
- **AND** pauses audio output
- **AND** awaits a user action (resume/retry or skip) before resuming the producer loop

#### Scenario: Chapter-relative playback position
- **WHEN** the producer crosses a chapter boundary during continuous playback
- **THEN** `PlaybackState.playedSeconds` resets to 0 for the new chapter
- **AND** `PlaybackState.totalDuration` reflects the new chapter's hybrid duration estimate
- **AND** the player queue is NOT cleared; audio flows continuously across the boundary
