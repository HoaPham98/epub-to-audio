# Spec Delta: clean-architecture

## MODIFIED Requirements

### Requirement: Domain Interfaces for External Services
The Domain layer SHALL define abstract interfaces (Ports) for audio streaming, audio playback, cache storage, book persistence, and text chunking.

#### Scenario: Interface abstraction
- **WHEN** a use case requires TTS synthesis or audio playback
- **THEN** it communicates solely via `ITTSStreamingService` or `IAudioQueuePlayer` interfaces without binding to concrete implementations

#### Scenario: Chapter playlist port without framework leakage
- **WHEN** the audio player port is extended to support book-level chapter playlists and relative seeking
- **THEN** the port declares book/chapter playlist operations (`loadBookPlaylist`, `skipToChapter`, `seekRelative`) using only Domain entities (`EpubBook`, `EpubChapter`) with no Flutter, `just_audio`, `dart:io`, or `dart:js_interop` types in its signature
- **AND** no concrete audio engine, HTTP server, or browser API type appears in `lib/domain/`

#### Scenario: Acknowledged departure from the queue-only player port
- **WHEN** the player port gains chapter-aware operations
- **THEN** the change records that this supersedes decision D2 of the `continuous-playback-pipeline` change (which restricted the port to `appendPcm` only)
- **AND** the port documents which operations are push-oriented (`appendPcm`, used by Web) and which are pull/playlist-oriented (`loadBookPlaylist`, `skipToChapter`, used by Native)
