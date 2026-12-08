# Tasks

## 1. Domain Ports & Player Contract

- [x] 1.1 Extend `IAudioQueuePlayer` in `lib/domain/ports/audio.dart` with chapter playlist operations (`loadBookPlaylist(EpubBook book, {int initialChapterIndex = 0, int initialChunkIndex = 0})`, `skipToChapter(int chapterIndex)`) and relative seeking (`seekRelative(double deltaSeconds)`), documenting which operations are push-oriented (Web) vs playlist-oriented (Native). Verify: `dart analyze lib/domain/` passes and `lib/domain/` imports no `dart:io`, `dart:js_interop`, `package:flutter`, or `package:just_audio`.

## 2. Platform Prerequisites (must land before task 3)

- [x] 2.1 Add `android/app/src/main/res/xml/network_security_config.xml` permitting cleartext only for `127.0.0.1`, reference it via `<application android:networkSecurityConfig="@xml/network_security_config">`, and add `<uses-permission android:name="android.permission.INTERNET"/>` to the main manifest. Verify: release manifest contains both entries.
- [x] 2.2 Add `NSAppTransportSecurity` → `NSAllowsLocalNetworking = true` and `UIBackgroundModes` → `audio` to `ios/Runner/Info.plist`. Verify: `plutil -lint ios/Runner/Info.plist` passes.
- [ ] 2.3 **Spike (blocking) — CHẠY MỘT PHẦN, ĐANG CHẶN 3.x:** verify on real targets that a chunked WAV stream (`Content-Length` absent, RIFF `dataChunkSize = 0xFFFFFFFF`) plays progressively on ExoPlayer (Android), AVPlayer (iOS/macOS), and WinRT `MediaPlayer` (Windows via `just_audio_windows_plus`), and record whether `player.duration` is `null`, how `currentIndexStream` behaves, and how many concurrent sockets are opened with `useLazyPreparation: true`. Verify: design D10 is updated with measured outcomes; if any platform rejects chunked WAV, escalate before task 3.2.
  - **Windows: ĐÃ ĐO — chunked WAV HỎNG** (`duration=0.34s`, `ProcessingState.completed` ngay). Declared `Content-Length` thì **chạy tốt**. Detected: `StreamAudioSource` + `contentLength=null` crash trong just_audio; `useLazyPreparation:true` mở **3 socket đồng thời**; `seek` vào vùng chưa ghi **treo im lặng**. Chi tiết + bảng đo ở `design.md` → D10.
  - **Android/iOS: CHƯA ĐO** (môi trường không có emulator/thiết bị Android, không có host macOS).
  - **BLOCKER:** D1/D3 dựa trên chunked WAV đã bị bác bỏ trên Windows → phải sửa D1/D3 (declared `Content-Length` + biết trước tổng độ dài chương) trước khi làm 3.1/3.2.

## 3. Native In-Memory Streaming Pipeline (Local Loopback HTTP)

- [ ] 3.1 Implement `LocalAudioStreamServer` in `lib/infrastructure/audio/local_audio_stream_server.dart` binding to `InternetAddress.loopbackIPv4` on ephemeral port 0, serving HTTP chunked WAV streams (`contentLength = -1`) per chapter with a `gen` query parameter carrying the start-chunk offset, and exposing socket backpressure to the producer. Verify: unit test asserting HTTP chunked delivery, `gen`-derived start offset, and EOF/hold-on-completion closure.
- [ ] 3.2 Refactor `NativeAudioStreamPlayerAdapter` in `lib/infrastructure/audio/native_audio_player_io.dart` to build `ConcatenatingAudioSource` from `LocalAudioStreamServer` chapter URIs (with `gen` token), delete all temp `.wav` file writes (`_getTempDir`, `_cleanupTempFiles`, `_chunkCounter`), and track `player.currentIndexStream` to emit chapter transitions. Verify: `dart analyze lib/infrastructure/audio/` passes; no `Directory.systemTemp` or `epub_to_audio_stream_*` reference remains in the file.
- [ ] 3.3 Define `bufferedSeconds` / `playedSeconds` / `runwaySeconds` for the playlist model so `BufferLow` and the producer watermark keep working (design D7). Verify: a unit test asserts `runwaySeconds` decreases as playback advances and that `BufferLow` fires below 2.0s.
- [ ] 3.4 Implement `autoNext = false` chapter halt by holding the chapter socket open until the orchestrator allows closure (design D8). Verify: unit test covers both `autoNext` true (advance) and false (halt at chapter end).

## 4. Web Platform Parity & MediaStream Background Bridge

- [ ] 4.1 Update `web/index.html` to create a hidden `<audio id="bgAudioBridge">`, wire `gainNode` → `MediaStreamAudioDestinationNode` → `bgAudioBridge.srcObject` inside the existing user-gesture unlock handler, and register `navigator.mediaSession.setActionHandler` for `nexttrack`, `previoustrack`, `seekbackward` (15s), `seekforward` (30s), `play`, `pause`, and `seekto`. Verify: JS syntax check plus manual DevTools verification that handlers are registered.
- [ ] 4.2 Assign the currently-dead `WebAudioEngine` hooks (`onPlaybackStateChanged`, `onSeek`, `onChunkChange`) from Dart via `dart:js_interop` so MediaSession actions reach the orchestrator, and set `navigator.mediaSession.metadata` / `setPositionState` (throttled ≥500ms) on chapter and chunk changes. Verify: `dart analyze lib/infrastructure/audio/` passes.
- [ ] 4.3 Update `WebAudioStreamPlayerAdapter` in `lib/infrastructure/audio/web_audio_player_web.dart` to implement `seekRelative` and the chapter navigation entry points used by MediaSession callbacks. Verify: `dart analyze lib/infrastructure/audio/` passes.
- [ ] 4.4 Rewrite `scripts/verify-browser-media-session.js` for the MediaStream bridge (it currently asserts a `silence-10s.wav` silent-loop bridge that this change supersedes). Verify: running the script against the built web app reports all assertions passing.

## 5. Application Layer Orchestration & Chapter Rollover

- [ ] 5.1 Update `PlaybackOrchestrator` in `lib/application/playback_orchestrator.dart` to load and manage the book playlist, coordinate PCM delivery into the active chapter stream, and provide `skipToNextChapter()`, `skipToPrevChapter()`, `rewind([double seconds = 15.0])`, and `fastForward([double seconds = 30.0])`. Verify: unit tests in `test/unit/playback_orchestrator_test.dart` for chapter navigation and relative seeking.
- [ ] 5.2 Implement the chunk-granularity seek contract (design D6): resolve the target chunk from `position ± offset`, bump epoch, close the old socket, increment the `gen` token, rebuild the playlist at `chapterIndex`, and restart the producer at the resolved chunk. Verify: unit test asserts the resolved position equals the target chunk start and that the UI never reports a nominal ±15/30 offset.
- [ ] 5.3 Verify seamless chapter rollover: when the active chapter finishes and `autoNext` is true, the orchestrator and player advance to chapter $X+1$ with a clean timeline reset. Verify: unit test covering chapter boundary progression.
- [ ] 5.4 Redefine `PlaybackStatus.finished` as "chapter ended and `autoNext` is false" (driven by the orchestrator, not by `ProcessingState.completed`). Verify: unit test asserts finished is not emitted on chapter boundaries while `autoNext` is on.

## 6. Presentation Layer & UI Controls

- [ ] 6.1 Update `AudioPlayerBar` and `FullPlayerSheet` in `lib/presentation/widgets/` to render −15s and +30s controls (replacing `replay_10`/`forward_10`) and map Next/Prev buttons to Next/Prev Chapter. Verify: widget tests render the new controls and trigger the corresponding orchestrator actions.
- [ ] 6.2 Update `DesktopShortcutsWrapper` in `lib/presentation/widgets/desktop_shortcuts_wrapper.dart` to bind Left/Right to relative seeking (−15s/+30s) and Ctrl/Cmd + Left/Right to chapter navigation, keeping `[`/`]` as speed controls. Verify: `flutter test test/widget/settings_and_shortcuts_test.dart` passes with updated expectations.
- [ ] 6.3 Remove the hardcoded `±10` offsets in `lib/presentation/screens/home_screen.dart` (`_handleSkipRelative(-10)`/`(10)` and the shortcut wiring) in favour of shared constants matching −15s/+30s. Verify: no `-10`/`10` seek offsets remain in `lib/`.

## 7. Test & Documentation Reconciliation

- [ ] 7.1 Update `test/unit/native_gapless_append_test.dart` (currently asserts `bufferedSeconds` = 1/2/3 after three `appendPcm` calls) for the playlist-based player. Verify: test passes on the new adapter.
- [ ] 7.2 Update the `NativeAudioStreamPlayerAdapter` group in `test/unit/audio_stream_player_test.dart` for the playlist-based player. Verify: test passes.
- [ ] 7.3 Confirm `openspec validate "book-chapter-playlist-pipeline" --strict` passes and that the four delta specs (`audio-streaming`, `desktop-playback-shortcuts`, `mobile-responsive-ui`, `clean-architecture`) are coherent with no 10-second seek references left in the change.

## 8. Integration Verification

- [ ] 8.1 Run full `dart analyze .` and confirm zero errors or warnings across the codebase.
- [ ] 8.2 Run `flutter test` and confirm all tests pass cleanly.

