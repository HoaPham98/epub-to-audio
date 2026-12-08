# Spec Delta: audio-streaming

## ADDED Requirements

### Requirement: Book-Level Chapter Playlist
The system SHALL represent a loaded book as a contiguous playlist of all its constituent chapters in the underlying audio player, maintaining `currentIndex` as the active chapter index, and advancing gaplessly across chapter boundaries when `autoNext` is enabled.

#### Scenario: Initializing playlist with all chapters of the book
- **WHEN** a book is loaded into the reader
- **THEN** the audio player initializes its playlist with audio sources corresponding to each chapter of the book
- **AND** sets the active chapter to the persisted progress chapter or chapter 0

#### Scenario: Chapter rollover transitions seamlessly to the next chapter
- **WHEN** playback completes the final chunk of chapter $X$ and `autoNext` is true
- **THEN** the audio player automatically advances to chapter $X+1$ without clearing the playlist or tearing down the audio player engine
- **AND** updates the UI to display chapter $X+1$ with its timeline reset to `00:00`

#### Scenario: Natural halt at chapter end when autoNext is disabled
- **WHEN** playback reaches the end of chapter $X$ and `autoNext` is false
- **THEN** the player transitions to paused/completed state at the end of chapter $X$
- **AND** does NOT advance to chapter $X+1$

### Requirement: Standard Audiobook Relative Seeking (Rewind 15s and Fast-Forward 30s)
The system SHALL support standard audiobook relative seeking controls, allowing the user to rewind by 15 seconds or fast-forward by 30 seconds via UI buttons, desktop keyboard shortcuts, and operating system media control notifications.

#### Scenario: User triggers Rewind 15s
- **WHEN** the user triggers the Rewind action from the UI, keyboard shortcut, or notification
- **THEN** the system resolves the target chunk containing the timestamp `max(0, currentChapterPosition - 15)` and restarts playback from the beginning of that chunk
- **AND** active text highlighting synchronizes with the resolved chunk

#### Scenario: User triggers Fast-Forward 30s
- **WHEN** the user triggers the Fast-Forward action from the UI, keyboard shortcut, or notification
- **THEN** the system resolves the target chunk containing the timestamp `min(chapterDuration, currentChapterPosition + 30)` and restarts playback from the beginning of that chunk
- **AND** active text highlighting synchronizes with the resolved chunk

#### Scenario: Seek granularity is chunk-level, not second-level
- **WHEN** the user triggers any relative seek (rewind 15s or fast-forward 30s)
- **THEN** the resulting playback position is the start of the resolved target chunk
- **AND** the UI reflects the actual resolved position rather than the nominal `-15s` / `+30s` offset

### Requirement: In-Memory Audio Streaming Pipeline Without Disk Files
The system SHALL stream synthesized PCM audio data directly into the active chapter's audio stream in memory, eliminating the creation and storage of per-chunk temporary WAV files on disk, while providing HTTP backpressure as the synthesis throttle.

#### Scenario: Continuous PCM delivery into active chapter stream
- **WHEN** TTS synthesis produces PCM audio deltas for a chunk in the active chapter
- **THEN** the system pipes the audio data directly into the chapter's in-memory stream without writing temporary `.wav` files to disk
- **AND** playback consumes the data progressively without waiting for the full chapter to synthesize

#### Scenario: Backpressure governs synthesis rate
- **WHEN** the audio engine consumes bytes slower than TTS produces them
- **THEN** the write to the chapter stream backpressures the producer loop instead of buffering without bound
- **AND** the producer resumes only as the engine drains the socket

#### Scenario: No temporary audio directory is created
- **WHEN** a book is loaded and played on a Native platform
- **THEN** no `epub_to_audio_stream_<pid>` directory or `chunk_*.wav` file is created under the system temp directory

### Requirement: Multiplatform Behaviour Parity and Background Web Audio Bridge
The system SHALL maintain equivalent audiobook playback behaviours across Native and Web platforms (chapter-level next/previous, rewind 15s, fast-forward 30s, rich media metadata), utilizing an HTMLMediaElement MediaStream destination bridge on Web to prevent background tab and mobile lockscreen audio suspension. Behavioural parity is required; the underlying playback mechanism may differ per platform.

#### Scenario: Web background audio persistence on mobile screen lock
- **WHEN** playback is active on a mobile browser (iOS Safari or Android Chrome) and the screen is locked
- **THEN** speech audio continues playing through the bridged HTML `<audio>` element without browser throttling
- **AND** the browser media session notification remains active and interactive

## MODIFIED Requirements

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
- **THEN** the system toggles playback state between playing and paused
- **AND** updates `navigator.mediaSession.playbackState` to reflect `'playing'` or `'paused'`.

#### Scenario: Navigating chunks via notification Next/Previous Track action
- **WHEN** the user triggers `nexttrack` from the lock screen or notification
- **THEN** the system navigates to the next chapter (chapter $X+1$), preserving the position of chapter $X$ for later return
- **AND** when the user triggers `previoustrack`, the system navigates to the previous chapter (chapter $X-1$), or to the start of the current chapter if none precedes it

#### Scenario: Relative seeking via notification Seek Backward/Forward action
- **WHEN** the user triggers `seekbackward` or `seekforward`
- **THEN** the player applies the audiobook standard offsets of 15 seconds backward and 30 seconds forward respectively, resolved to chunk granularity
- **AND** updates `navigator.mediaSession.setPositionState` with the new position and duration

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
- **WHEN** the user taps any media control button (play, pause, rewind 15s, fast-forward 30s, prev track, next track) on the notification shade
- **THEN** the system executes the requested action without causing the MediaStream to terminate or the notification drawer to auto-close
- **AND** the Android notification shade remains expanded for subsequent user interactions

#### Scenario: Focused 3-button audiobook notification layout
- **WHEN** the media session notification is displayed on Android
- **THEN** it exposes rewind 15s (`seekbackward`), play/pause (`play`, `pause`), and fast-forward 30s (`seekforward`), plus timeline scrubbing (`seekto`) and chapter navigation handlers (`previoustrack`, `nexttrack`)
- **AND** routes media hardware actions to their corresponding player navigation controls

#### Scenario: MediaSession action handler mapping for navigation and seeking
- **WHEN** the media session notification is displayed on Android or desktop
- **THEN** it exposes seek backward (`seekbackward`), seek forward (`seekforward`), play/pause (`play`, `pause`), timeline scrubbing (`seekto`), and chapter navigation (`previoustrack`, `nexttrack`)
- **AND** each registered handler routes to the corresponding audio streamer navigation routine

#### Scenario: Full media session action handlers for OS shortcuts and hardware media keys
- **WHEN** the media session initializes
- **THEN** the system registers action handlers for `play`, `pause`, `previoustrack`, `nexttrack`, `seekbackward`, `seekforward`, and `seekto`
- **AND** hardware media keys (Play/Pause, Previous Track, Next Track) and Windows SMTC / macOS / mobile OS controls map directly to chapter navigation and audio playback controls

#### Scenario: Native OS notification scope in this change
- **WHEN** the application runs on a Native platform (Windows, Android, iOS, macOS)
- **THEN** this change does NOT introduce an OS notification, SMTC session, or `MPNowPlayingInfoCenter` entry, because no `AudioService`/`BaseAudioHandler` is activated here
- **AND** `IAudioQueuePlayer.updateMetadata()` remains a no-op stub on Native until the follow-up `audio_service` change
- **AND** the notification, lock-screen, and hardware media key scenarios above apply only to the Web platform through `navigator.mediaSession`

#### Scenario: Throttled MediaSession position synchronization
- **WHEN** the Web Audio player ticks high-frequency playback time updates (50ms)
- **THEN** `navigator.mediaSession.setPositionState` dispatches are throttled to a minimum interval of 500ms
- **AND** full position state is synchronized immediately upon explicit user seek or chunk change
