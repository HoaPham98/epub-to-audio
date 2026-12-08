# audio-streaming Specification

## Purpose

Enables low-latency real-time audio playback using Web Audio API streaming from VieNeu-TTS via Server-Sent Events (SSE) with lead-in pre-buffering, gapless chunk transitions, and immediate server slot cancellation.

## Requirements

### Requirement: Low-Latency SSE Audio Streaming
The system SHALL ingest audio chunks streamed either via direct HTTP or Web CORS-proxied Server-Sent Events (SSE) from the remote TTS endpoint (`POST /v1/audio/speech` with `stream_format=sse` and `response_format=pcm` on Web and Remote mode) or via on-device `vieneu_tts` v0.1.1 24 kHz Mono raw PCM stream chunks on Windows and Mobile, dispatching audio deltas immediately to the playback pipeline without enforcing low server-side character limits (`max_chars`) that cause phoneme re-segmentation and repetition.

#### Scenario: Successful SSE stream ingestion
- **WHEN** the user initiates playback for a text chunk on Flutter Web or in Remote Server mode
- **THEN** the system sends a request (routed via CORS proxy prefix on Web when enabled) with `stream_format=sse` and `response_format=pcm`
- **AND** processes each `speech.audio.delta` base64 payload as it arrives

#### Scenario: Stream completion
- **WHEN** the remote server sends `speech.audio.done` or the on-device `VieneuTts.stream` completes
- **THEN** the system marks the streaming phase complete and triggers cache persistence

#### Scenario: Prevention of redundant server-side chunk splitting
- **WHEN** a client-side chunk is dispatched for streaming synthesis
- **THEN** the client does NOT pass a restrictive `max_chars` threshold (e.g. 200) in the request body
- **AND** the synthesizer relies on the client's semantic chunk boundaries without splitting phonemized text mid-sentence or repeating phrases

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

### Requirement: Audio Cache Persistence
The system SHALL collect completed audio chunks into standard 24 kHz Mono 16-bit WAV files stored directly on the local filesystem on Windows and Mobile (or in IndexedDB on Web), indexing entries with a speed-independent cache key, and enforcing an LRU quota (200MB Mobile/Web, 500MB Desktop) and a 7-day sliding TTL based on last access time.

#### Scenario: Replaying a previously cached chunk
- **WHEN** playback is requested for a chunk already present in the local audio cache
- **THEN** the system plays the cached audio immediately without invoking `vieneu_tts` inference or contacting the remote TTS server

#### Scenario: Playback speed adjustment reuses cached audio
- **WHEN** the user modifies playback speed (e.g. 1.25x or 1.5x) for a previously cached chunk
- **THEN** the system retrieves the existing 1.0x cached WAV audio and scales playback dynamically in the player
- **AND** does NOT re-synthesize or create duplicate cache entries for different speeds

#### Scenario: Automatic LRU eviction and sliding TTL cleanup
- **WHEN** the total audio cache size exceeds the configured quota (200 MB on Mobile/Web, 500 MB on Desktop) or chunks have not been accessed for more than 7 days
- **THEN** the system automatically purges the oldest accessed audio cache files from disk

### Requirement: Server Busy and HTTP 429 Resilience
The system SHALL intercept HTTP 429 (Too Many Requests) and server busy responses, executing automatic exponential backoff retries without crashing or requiring application reload.

#### Scenario: Automatic retry on HTTP 429 response
- **WHEN** the TTS endpoint returns HTTP 429
- **THEN** the client waits for the delay specified in `Retry-After` (or exponential backoff intervals of 1s, 2s, 4s) and retries the request up to 3 times
- **AND** displays an informative status message to the user during the retry interval

#### Scenario: Recovery after retries exhausted
- **WHEN** all automatic retries fail
- **THEN** the system displays a clear error message with a manual "Thử lại" action button that restarts the stream without requiring a full page refresh

### Requirement: First-Packet Ready State and Contextual Chunk Playback Controls
The system SHALL transition the playback state machine from connecting to playing as soon as the first playable audio packet arrives, immediately unlocking user pause controls, and SHALL render contextual action labels on chunk items.

#### Scenario: Unlocking pause control upon first packet arrival
- **WHEN** audio streaming initiates and the first audio delta (~300ms lead-in) is decoded and queued
- **THEN** the system sets `isLoading = false` and `isPlaying = true`
- **AND** enables the Pause button in the audio player bar immediately without waiting for stream completion

#### Scenario: Contextual action labels on Reader chunks
- **WHEN** a chunk is currently playing
- **THEN** its action button displays `Tạm dừng`
- **AND** when the active chunk is paused, its action button displays `Tiếp tục`
- **AND** while a subsequent chunk is pre-buffering in background, it displays an isolated pre-buffering indicator `Đang nạp sẵn...` without marking the paused chunk as buffering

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

### Requirement: Cross-Chapter Prefetch Continuity
The system SHALL allow the prefetch sliding window to cross chapter boundaries when `autoNext` is enabled and remaining text in the active chapter is insufficient to satisfy the buffer threshold.

#### Scenario: Seamless prefetching across chapter boundaries
- **WHEN** the active chapter has fewer than 800 unplayed characters remaining across all its pending chunks
- **AND** `autoNext` is enabled and a subsequent chapter exists
- **THEN** the prefetch evaluator chains into chunk 0 of the next chapter without interrupting current audio playback

#### Scenario: Halting at chapter end when autoNext is disabled
- **WHEN** the active chapter ends and `autoNext` is disabled
- **THEN** the system does not prefetch into the next chapter and stops once the current chapter's chunks are fully queued

### Requirement: Chapter-Scoped Scrubbing and Playhead Mapping
The system SHALL map scrubber seek actions across the entire active chapter, jumping playback to the corresponding chunk and synchronizing Reader highlighting.

#### Scenario: User seeks across chapter timeline
- **WHEN** the user drags or clicks on the chapter scrubber bar at timestamp $T$
- **THEN** the system calculates which chunk in the chapter contains timestamp $T$
- **AND** jumps playback to that chunk, scrolling the Reader view to the active text position
- **AND** cancels any stale prefetch streams to begin streaming fresh from the target chunk

#### Scenario: Chapter transition resets timeline
- **WHEN** playback naturally completes the final chunk of a chapter and transitions to the next chapter
- **THEN** the chapter scrubber resets its timeline to `00:00` spanning the duration of the new chapter

### Requirement: System and Notification Playback State Synchronization
The system SHALL maintain synchronous and bidirectional playback state alignment between the Web Audio player, the application UI state, and the native operating system MediaSession notification, keeping the background audio bridge active via gain-level muting during pause to prevent notification shade dismissal, and supporting responsive notification playback control.

#### Scenario: User pauses playback from Android notification shade
- **WHEN** the user taps the pause action on the Android notification or lockscreen controls
- **THEN** the system immediately and synchronously sets `navigator.mediaSession.playbackState = 'paused'`
- **AND** mutes audio output via the audio graph gain node without suspending the MediaStream or tearing down the audio element
- **AND** updates the application playback state `isPlaying` to `false`

#### Scenario: User resumes playback from Android notification shade
- **WHEN** the user taps the play action on the Android notification or lockscreen controls while paused
- **THEN** the system sets `navigator.mediaSession.playbackState = 'playing'`
- **AND** restores audio output volume and validates that scheduled audio buffers are valid
- **AND** if buffered audio nodes expired during the pause duration, seamlessly re-streams from the active playback position without stalling

#### Scenario: External hardware or OS pause event
- **WHEN** the underlying audio playback is paused by the operating system (e.g. headphone unplug, Bluetooth disconnection, or native audio focus interruption)
- **THEN** the audio player dispatches a playback state change notification
- **AND** the application state synchronizes `isPlaying` to `false` and reflects `paused` across the UI and MediaSession

#### Scenario: Persistent notification shade across media control interactions
- **WHEN** the user taps any media control button (play, pause, rewind 10s, fast-forward 10s, prev track, next track) on the notification shade
- **THEN** the system executes the requested action without causing the MediaStream to terminate or the notification drawer to auto-close
- **AND** the Android notification shade remains expanded for subsequent user interactions

#### Scenario: Focused 3-button audiobook notification layout
- **WHEN** the media session notification is displayed on Android
- **THEN** it exposes rewind 10s (`seekbackward`), play/pause (`play`, `pause`), and fast-forward 10s (`seekforward`), plus timeline scrubbing (`seekto`) and track skip handlers (`previoustrack`, `nexttrack`)
- **AND** routes media hardware actions to their corresponding player navigation controls

#### Scenario: MediaSession action handler mapping for navigation and seeking
- **WHEN** the media session notification is displayed on Android or desktop
- **THEN** it exposes seek backward (`seekbackward`), seek forward (`seekforward`), play/pause (`play`, `pause`), timeline scrubbing (`seekto`), and chunk navigation (`previoustrack`, `nexttrack`)
- **AND** each registered handler routes to the corresponding audio streamer navigation routine

#### Scenario: Full media session action handlers for OS shortcuts and hardware media keys
- **WHEN** the media session initializes
- **THEN** the system registers action handlers for `play`, `pause`, `previoustrack`, `nexttrack`, `seekbackward`, `seekforward`, and `seekto`
- **AND** hardware media keys (Play/Pause, Previous Track, Next Track) and Windows SMTC / macOS / mobile OS controls map directly to chunk navigation and audio playback controls

#### Scenario: Throttled MediaSession position synchronization
- **WHEN** the Web Audio player ticks high-frequency playback time updates (50ms)
- **THEN** `navigator.mediaSession.setPositionState` dispatches are throttled to a minimum interval of 500ms
- **AND** full position state is synchronized immediately upon explicit user seek or chunk change

### Requirement: iOS and Multiplatform Background Audio Continuity
The system SHALL maintain active OS media session continuity and background audio playback across desktop and mobile platforms, using an HTML5 audio element bridge that represents the actual speech playback state and remains available for system media controls while paused.

#### Scenario: iOS background playback on device lock
- **WHEN** audio playback is actively progressing and the user locks the mobile device (e.g. iOS Safari) or minimizes the browser
- **THEN** audio playback continues through the audio element bridge without suspension
- **AND** the system does not prematurely cancel or pause the playback queue

#### Scenario: AudioSession playback mode configuration
- **WHEN** the audio player initializes on a platform supporting W3C AudioSession (`navigator.audioSession`)
- **THEN** the system sets `navigator.audioSession.type = 'playback'`
- **AND** playback is not interrupted by physical silent/mute switches

#### Scenario: Real media stream binding replaces dummy silence bridge
- **WHEN** a platform spike confirms that a MediaStream-backed audio element can retain system media controls and accurately represent speech state
- **THEN** the system routes speech audio through that media element bridge
- **AND** does not use a separately playing silent loop to represent speech playback

#### Scenario: Silent audio loop bridge with immediate user gesture unlock
- **WHEN** a platform requires a silent audio loop bridge to establish system media controls
- **THEN** the system starts the bridge during the initial user gesture
- **AND** its reported playback state is synchronized with confirmed speech playback

#### Scenario: Silent audio bridge retention on pause
- **WHEN** the silent audio loop is the selected supported bridge and speech playback is paused
- **THEN** the bridge lifecycle preserves an available paused media session with a Play action
- **AND** the notification reports paused rather than playing

#### Scenario: Media bridge follows confirmed speech state
- **WHEN** speech playback is paused or resumed
- **THEN** the HTML audio bridge and Media Session report the confirmed speech playback state
- **AND** the paused media session remains available with a Play action
- **AND** the chosen bridge lifecycle is verified on Windows Chrome and Android Chrome

#### Scenario: Bridge paused on explicit stop
- **WHEN** playback is explicitly stopped or reset by the reader
- **THEN** the HTML5 audio element bridge is paused and the media session is released

### Requirement: Notification Playback State Follows Confirmed Speech Output
The system SHALL keep the reader and native media notification aligned with confirmed speech playback state, independently of TTS network streaming or prefetch activity.

#### Scenario: Pausing while TTS data continues to arrive
- **WHEN** speech playback is paused while a TTS request or prefetch is still receiving audio data
- **THEN** the reader and media notification remain in the paused state
- **AND** incoming data does not change playback state to playing

#### Scenario: Paused notification remains resumable
- **WHEN** speech playback is paused from the reader or a system media control
- **THEN** the media notification shows the paused state and provides a Play action while the media session remains available

#### Scenario: Successful resume from a media control
- **WHEN** the user requests Play from a notification or hardware media control
- **AND** speech audio output resumes successfully
- **THEN** the reader and media notification report playing
- **AND** the notification does not report playing before output has resumed

#### Scenario: Resume fails
- **WHEN** the user requests Play but audio output cannot resume
- **THEN** the reader and media notification remain paused
- **AND** the reader presents a recoverable playback error

#### Scenario: Playback is interrupted externally
- **WHEN** the browser or operating system suspends speech output while playback is reported as playing
- **THEN** the reader and media notification transition to paused

### Requirement: Screen-Off Background Audio Playback via HTMLMediaElement Bridge
The system SHALL route Web Audio API (`AudioContext`) output to a `MediaStreamAudioDestinationNode` connected to an HTML `<audio>` element (`srcObject = destination.stream`), keeping the OS background audio session alive when the screen is turned off or when the application is placed in the background on mobile and desktop browsers.

#### Scenario: Continuous background playback when device screen locks
- **WHEN** audio is actively playing or streaming a book chunk
- **AND** the user locks the mobile device or switches to another application
- **THEN** audio continues playing seamlessly through the bridged HTML `<audio>` element without stopping or stuttering
- **AND** the system continues receiving and scheduling sequential audio chunks over the network.

#### Scenario: Audio pipeline initialization on user gesture
- **WHEN** the user initiates playback for the first time
- **THEN** both the `AudioContext` and the bridged HTML `<audio>` element are unlocked simultaneously within the user gesture handler
- **AND** the `<audio>` element plays silence or the piped media stream without throwing autoplay errors.

### Requirement: Media Session API Integration for System Notification and Lock Screen Controls
The system SHALL synchronize playback state, track metadata, and hardware/notification controls via `navigator.mediaSession`, allowing the user to view track information and control playback from the system notification shade and lock screen.

#### Scenario: Displaying rich book and chunk metadata
- **WHEN** audio playback starts or transitions to chunk $Y$ of chapter $X$ in book $B$
- **THEN** the system sets `navigator.mediaSession.metadata` with:
  - `title`: `[Tên chương] - Đoạn Y/TotalChunks`
  - `artist`: `[Tên tác giả]`
  - `album`: `[Tên sách]`
  - `artwork`: The book cover URL (if present) and fallback high-resolution application icons.

#### Scenario: Controlling playback via notification Play/Pause action
- **WHEN** the user triggers the `play` or `pause` action on the system notification or lock screen
- **THEN** the system toggles `AudioPlayer` state between playing and paused
- **AND** updates `navigator.mediaSession.playbackState` to reflect `'playing'` or `'paused'`.

#### Scenario: Navigating chunks via notification Next/Previous Track action
- **WHEN** the user triggers `nexttrack` from the lock screen or notification
- **THEN** the system advances to chunk $Y+1$ (or chunk 0 of chapter $X+1$ if at the end of the chapter)
- **AND** when the user triggers `previoustrack`, the system navigates to chunk $Y-1$ (or the previous chapter if at the start).

#### Scenario: Relative seeking via notification Seek Backward/Forward action
- **WHEN** the user triggers `seekbackward` or `seekforward` with an offset (defaulting to 10 seconds)
- **THEN** the player adjusts playback position backward or forward by the specified amount
- **AND** updates `navigator.mediaSession.setPositionState` with the new position and duration.

### Requirement: Audio Interruption and Audio Focus Handling
The system SHALL automatically respond to external audio interruptions and device audio route changes, pausing audio cleanly when headphones or Bluetooth devices disconnect.

#### Scenario: Headphone or Bluetooth disconnection
- **WHEN** audio is playing and the output audio device is disconnected (headphone unplugged or Bluetooth turned off)
- **THEN** the system pauses audio playback automatically
- **AND** updates the UI and notification state to paused to prevent sudden loudspeaker playback.

#### Scenario: Audio focus loss due to incoming call
- **WHEN** the operating system interrupts the audio session (e.g. incoming call or another media app starts)
- **THEN** the bridged `<audio>` element receives the pause/interruption event
- **AND** the system transitions to paused state, preserving the exact resume position.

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