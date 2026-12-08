# Design: Book-Level Chapter Playlist & Unified Multiplatform Audiobook Pipeline

## Context

Trong change `continuous-playback-pipeline`, hệ thống đã chuẩn hóa việc nạp âm thanh liên tục (continuous lookahead, unscaled timeline, water-level buffer). Tuy nhiên, trên Native, `NativeAudioStreamPlayerAdapter` đang quản lý playlist bằng cách thêm từng chunk câu (vài giây) thành các file WAV tạm vào `ConcatenatingAudioSource`. Điều này khiến:
- `just_audio.currentIndex` trỏ vào chunk chứ không phải Chapter.
- Hàng trăm file WAV tạm được ghi ra đĩa mỗi phiên đọc.

Các sự thật hiện trạng cần ghi nhận chính xác (đã đối chiếu mã nguồn nhánh hiện tại):

| Thành phần | Trạng thái thực tế |
|---|---|
| `IAudioQueuePlayer.updateMetadata()` | **Stub no-op** ở cả `native_audio_player_io.dart` và `web_audio_player_web.dart` |
| `AudioService` / `BaseAudioHandler` | **Không tồn tại** trong `lib/` (dù `audio_service` có trong `pubspec.yaml`) |
| Windows SMTC | `just_audio_windows_plus` **chủ động de-conflict** SMTC (README package) |
| `navigator.mediaSession` trong `web/index.html` | **0 match** |
| `MediaStreamAudioDestinationNode` / `<audio>` bridge | **Không tồn tại** |
| Hook `onPlaybackStateChanged` / `onSeek` / `onChunkChange` | **Dead code** — chưa từng được gán từ Dart |
| Mốc tua hiện tại | **10s** (`replay_10`/`forward_10`; `_handleSkipRelative(-10)`/`(10)`) |
| `[` / `]` trên Desktop | Hiện là **giảm/tăng tốc độ**, không phải chuyển chương |

Hệ quả: mục tiêu "Next/Prev Track trên tai nghe, màn hình khóa nhảy chương" **hiện chưa có nền tảng nào để sửa** — phải xây mới.

Xem `proposal.md` để biết thêm động lực và mục tiêu cấp cao.

## Goals / Non-Goals

**Goals:**
- Biểu diễn cuốn sách thành một Playlist gồm $N$ Chapter (`ConcatenatingAudioSource` trên Native).
- Bơm PCM trực tiếp từ RAM vào luồng phát của từng Chapter thông qua Local Loopback HTTP Server (`127.0.0.1:{port}`), loại bỏ hoàn toàn việc tạo file WAV tạm trên ổ cứng.
- Phím Next Track / Prev Track (UI; và tầng OS khi được kích hoạt sau này) chuyển đổi giữa các Chương.
- Hỗ trợ chuẩn nút điều hướng sách nói: **Lùi 15s** và **Tới 30s** trên UI và phím tắt Desktop, thay thế mốc 10s hiện tại.
- Chốt rõ ngữ nghĩa seek/resume khi stream là unseekable (D6) và mô hình buffer thay thế (D7).
- Xây mới tầng Web MediaSession + MediaStream background bridge (D4) và cấu hình nền tảng bắt buộc (D9).

**Non-Goals:**
- Tự viết mã nguồn Java/Kotlin native cho Android Auto (`MediaBrowserServiceCompat`) trong change này.
- **Kích hoạt `audio_service`** (`BaseAudioHandler`, foreground service, SMTC/MPNowPlayingInfoCenter) — đóng gói ở change tích hợp sâu tiếp theo. Vì vậy `updateMetadata()` vẫn là stub trong change này; xem *Dependency Note*.
- Thay đổi thuật toán ngắt câu ngữ nghĩa 150–250 ký tự trong `SentenceBoundaryChunker`.
- Seek chính xác đến từng giây bên trong một Chapter (xem D6 — granularity là chunk).

## Decisions

### D1: Cấp phát luồng Chapter qua Local Loopback HTTP Streaming Proxy trên Native
- **Quyết định:** Sử dụng một `HttpServer` nhẹ chạy ngầm trong ứng dụng, gắn với địa chỉ loopback nội bộ `InternetAddress.loopbackIPv4` trên cổng ngẫu nhiên `0`.
- **Lý do:**
  - Cần một endpoint HTTP ổn định, địa chỉ cố định theo `(bookId, chapterIndex)` để đưa vào `ConcatenatingAudioSource` **một lần** khi mở sách (D2).
  - Kiểm soát hoàn toàn vòng đời socket: đóng ngay khi người dùng đổi chương để giải phóng producer đang chạy (D3, D6).
  - Không sinh ra bất kỳ file rác nào trên đĩa, giải phóng I/O.
- **Đính chính so với bản trước:** Lý do "tránh lỗi phân đoạn của `StreamAudioSource` vì không rõ Content-Length" là **không chính xác**. Đọc `just_audio-0.9.46` (`_proxyHandlerForSource`, `lib/just_audio.dart:3285`) cho thấy khi `contentLength` là `null`, proxy nội bộ của package gán `response.contentLength = -1`, tức `HttpResponse` của Dart phát ra **đúng wire format chunked** mà D3 mô tả. Nói cách khác `StreamAudioSource` **đã chạy trên chính local HTTP proxy loopback** (`_ProxyHttpServer`, `HttpServer.bind(InternetAddress.loopbackIPv4, 0)`, `lib/just_audio.dart:2108+`). Rủi ro "bị ExoPlayer/AVPlayer ngắt do thiếu Content-Length" là rủi ro của **mọi** progressive stream chưa buffer đủ, không riêng `StreamAudioSource` — tự viết `HttpServer` **không loại bỏ** rủi ro đó.
  - **Hệ quả:** lựa chọn A (tự viết server, được chọn cho change này) và phương án dùng `StreamAudioSource` (E/E') có **cùng rủi ro nền tảng**. Khác biệt duy nhất là ai sở hữu HTTP layer. Phương án E' (một `StreamAudioSource` mỗi chương, byte-stream progressive) đã được cân nhắc, giữ được `appendPcm` push-model hiện tại và ~120 dòng thay vì ~200+, nhưng **hoãn sang change sau**. Xem D10 cho các điểm chưa xác minh.

### D2: Cấu trúc Playlist 1 Cuốn Sách = $N$ Chapters
- **Quyết định:** Khi mở một cuốn sách, khởi tạo `ConcatenatingAudioSource` với danh sách URI của tất cả các chương:
  ```dart
  final playlist = ConcatenatingAudioSource(
    children: book.chapters.map((ch) => AudioSource.uri(
      Uri.parse('http://127.0.0.1:$port/stream/${book.id}/${ch.index}.wav'),
      tag: ch,
    )).toList(),
  );
  await player.setAudioSource(playlist, initialIndex: savedChapterIndex);
  ```
- **Hệ quả:**
  - `player.currentIndex` luôn là `chapterIndex`.
  - Sự kiện chuyển track tự nhiên của `just_audio` kích hoạt chuyển chapter trên UI.
  - Khi `autoNext` bật, khi stream Chapter $X$ kết thúc (server đóng socket), player tự động phát tiếp Chapter $X+1$.
- **Ràng buộc bổ sung (bắt buộc bởi D6):** URI của item playlist phải nhúng một **generation token**, ví dụ `/stream/{bookId}/{chapterIndex}.wav?gen={n}`. Lý do: địa chỉ HTTP là cố định, nên để seek trong cùng một chương hoạt động, server phải phục vụ nội dung **bắt đầu từ chunk khác** trên cùng path. Không có token thì `player.setAudioSource` lại với cùng URI có thể bị engine coi là cùng resource và dùng cache cũ. Mỗi lần seek/bump epoch phải tăng `gen` và rebuild playlist.
- **Ghi nhận supersede:** Quyết định này **đảo ngược** D2 của change `continuous-playback-pipeline` ("the player should be a dumb audio queue. Domain concepts (chapters, chunks, statuses) belong in the orchestrator" — lý do `IAudioQueuePlayer` chỉ có `appendPcm`). Đây là đánh đổi có chủ đích để có `currentIndex == chapterIndex`. Port mới phải ghi rõ trong `clean-architecture` delta.

### D3: Bơm dữ liệu PCM vào HTTP Response Sink
- **Quyết định:**
  - Khi player gửi `GET /stream/{bookId}/{chapterIndex}.wav?gen={n}`:
    1. Server phản hồi HTTP 200 với header `Content-Type: audio/wav`, `Transfer-Encoding: chunked` (đạt được bằng `response.contentLength = -1`).
    2. Ghi 44-byte WAV header chuẩn streaming (`dataChunkSize = 0xFFFFFFFF`).
    3. `PlaybackOrchestrator` nhận tín hiệu kết nối (kèm `chapterIndex` và `startChunkIndex` suy ra từ `gen`), kích hoạt TTS Producer tổng hợp các chunk của chương đó **bắt đầu từ `startChunkIndex`**.
    4. Mỗi khi một chunk hoàn thành, dữ liệu PCM (kèm silence padding 250ms/500ms) được ghi trực tiếp vào `response` socket.
    5. Khi kết thúc chương, gọi `await response.close()` — **trừ khi** D8 yêu cầu giữ socket mở.
  - Nếu người dùng seek/skip sang chapter khác, socket cũ bị đóng lập tức, giải phóng tài nguyên.
  - **Backpressure là throttle thật:** không được `response.add()` không giới hạn. Producer phải `await response.flush()` (hoặc dùng `response.addStream` với một `StreamController` có `onPause`/`onResume`) để tốc độ synthesize tự bám theo tốc độ tiêu thụ của player. Đây là thay thế cho `_throttleCompleter` hiện tại — xem D7.

### D6: Ngữ nghĩa Seek và Resume trên stream unseekable
- **Bối cảnh:** Mỗi Chapter là **một** item playlist và là **một** progressive stream unseekable (không `Content-Length`, không `Range`). Vì vậy `player.seek(position)` bên trong một Chapter **không thể** thực hiện. Đây là mâu thuẫn trực tiếp với yêu cầu "rewind 15s" nếu hiểu là dịch chuyển chính xác từng giây.
- **Quyết định (đã chốt):**
  1. **Granularity = chunk**, không phải giây. `rewind 15s` / `FF 30s` / scrubber / resume đều quy về: *xác định chunk chứa mốc thời gian đích, rồi phát lại từ đầu chunk đó*. Điều này khớp hành vi hiện có của `seekToTime()` → `seekToChunk()` trong `playback_orchestrator.dart`.
  2. **Rebuild playlist khi seek trong cùng chương** (đã chốt: chấp nhận). Trình tự: `epoch++` → huỷ producer → đóng socket cũ → `gen++` → `setAudioSource(playlist, initialIndex: chapterIndex, initialPosition: Duration.zero)` → producer bắt đầu lại từ `startChunkIndex`. UI phải phản ánh vị trí thực tế (đầu chunk), **không** phải mốc ±15s/±30s danh nghĩa.
  3. **Nhánh chưa cache:** nếu `startChunkIndex > 0` và các chunk trước đó chưa có trong cache, server phải chọn một trong hai và ghi rõ ở implementation: (a) synthesize lại từ chunk 0 và **bỏ** phần byte đầu cho tới hết `startChunkIndex` (chính xác nhưng tốn thời gian), hoặc (b) chèn silence đệm có độ dài bằng tổng duration ước tính của các chunk bị bỏ (nhanh, lệch timeline). Mặc định đề xuất: **(a)** vì cache thường đã có sau lần đọc đầu.
  4. **Hệ quả cho spec:** requirement "Rewind 15s ... clamping to a minimum of 0.0 seconds" phải diễn đạt là *nhảy tới chunk chứa (vị trí − 15s), tối thiểu chunk 0*, không phải "position −15s".

### D7: Mô hình buffer thay thế (thay cho watermark push-model)
- **Bối cảnh:** `PlaybackOrchestrator` hiện là push-loop có watermark: `_lowWater = 15 × speed`, `_highWater = lowWater × 2`, throttle bằng `_throttleCompleter`, và `BufferLow` khi `runway < 2.0`. Toàn bộ các số này dựa trên `_player.runwaySeconds = bufferedSeconds − playedSeconds`. Khi chuyển sang pull/socket model, hai getter này mất nguồn dữ liệu.
- **Quyết định:**
  - `bufferedSeconds` / `playedSeconds` **giữ nguyên ý nghĩa** đối với tầng orchestrator: vẫn là số giây nội dung đã synthesize cho chương hiện tại vs. đã phát. Tầng player chịu trách nhiệm báo lại hai con số này (native báo cáo theo byte đã ghi socket và `player.position`; web báo cáo qua `getBufferedContentSeconds`/`getPlayedContentSeconds` như hiện nay).
  - Throttle chuyển sang **backpressure socket** (D3) **kết hợp** watermark: watermark vẫn dùng để quyết định khi nào *bắt đầu* synthesize chunk kế tiếp (`runway < lowWater`), nhưng *tốc độ* ghi bị chặn bởi `flush()`. Không xoá watermark, vì `BufferLow` và error policy (`runwaySeconds > 0`) phụ thuộc vào nó.
  - `BufferLow` giữ ngưỡng 2.0s. Phải có test khẳng định lại sau refactor.

### D8: Ranh giới chương khi `autoNext = false`
- **Bối cảnh:** `ConcatenatingAudioSource(useLazyPreparation: true)` là mặc định → item kế tiếp đã được prepare sẵn, và ExoPlayer/AVPlayer advance gapless trong vài ms. Dart **không kịp** `pause()` để dừng ở cuối chương. Đồng thời `ProcessingState.completed` chỉ bắn ở **cuối toàn bộ playlist**, không phải cuối chương → `_onPlaybackFinished()` và `PlaybackStatus.finished` đổi nghĩa hoàn toàn.
- **Quyết định:**
  - Server **giữ socket mở** ở cuối chương (ghi xong byte cuối nhưng chưa `close()`) và chỉ đóng khi orchestrator cho phép: đóng ngay nếu `autoNext == true`; nếu `autoNext == false` thì đóng khi orchestrator đã gọi `pause()`.
  - Kèm theo: `PlaybackStatus.finished` được định nghĩa lại là "hết chương hiện tại và không autoNext" (phát sinh từ orchestrator), **không** map trực tiếp từ `ProcessingState.completed`.
  - Phải có test cho cả hai nhánh (autoNext true/false) tại ranh giới chương.

### D9: Điều kiện tiên quyết nền tảng (bắt buộc cho mọi phương án)
- **Bối cảnh:** `just_audio` README nêu rõ `StreamAudioSource` và proxy nội bộ chạy trên localhost HTTP, nên trên Android/iOS/macOS cần cho phép cleartext. Repo hiện **thiếu toàn bộ**:
  - `android/app/src/main/AndroidManifest.xml`: không có `android:usesCleartextTraffic`, không có `android:networkSecurityConfig`, không có `INTERNET` permission ở manifest chính (chỉ có ở `debug`/`profile`).
  - `ios/Runner/Info.plist`: không có `NSAppTransportSecurity` → `NSAllowsLocalNetworking`, không có `UIBackgroundModes` → `audio`.
- **Quyết định:**
  - Thêm `android/app/src/main/res/xml/network_security_config.xml` chỉ cho phép cleartext với `127.0.0.1` (không mở `usesCleartextTraffic` toàn cục), tham chiếu từ `<application android:networkSecurityConfig="@xml/network_security_config">`.
  - Thêm `<uses-permission android:name="android.permission.INTERNET"/>` vào manifest chính (cần cho release build vì HTTP server + TTS remote).
  - iOS: thêm `NSAppTransportSecurity`/`NSAllowsLocalNetworking = true` và `UIBackgroundModes` chứa `audio`.
  - Đây là **task bắt buộc trước** task implement server/player, không phải bước "polish".

### D10: Kết quả spike (task 2.3) — **D1/D3 hiện tại KHÔNG hoạt động**
Spike được chạy thật trên Windows (`just_audio` 0.9.46 + `just_audio_windows_plus` 0.5.5, engine WinRT `Windows.Media.Playback.MediaPlayer`). Harness: `integration_test/chunked_wav_spike_test.dart`, `..._variant_spike_test.dart`, `..._eof_spike_test.dart`.

**Kết quả đo:**

| Biến thể | Kết quả | Kết luận |
|---|---|---|
| **V1** chunked (`Content-Length` absent) + RIFF/data size `0xFFFFFFFF` — **chính là D3** | `duration = 0:00:00.340416`, `ProcessingState.completed` ngay lập tức, `maxPositionMs = 340` | **HỎNG.** Engine đọc EOF ở cuối phần đã buffer và coi stream đã hết. |
| **V2** khai báo `Content-Length` 600 s + RIFF size khớp + ghi body progressive | `duration = 0:10:00`, `state = ready`, `maxPositionMs = 5123`, 33 position update | **CHẠY.** Phát progressive bình thường. |
| **V3** `StreamAudioSource` với `contentLength = null` | Crash `_TypeError: Null check operator used on a null value` tại `just_audio.dart:3318` (`_proxyHandlerForSource`) | **HỎNG** (bug trong just_audio, không phải lỗi cấu hình). |
| **V4** `StreamAudioSource` khai báo `contentLength` | `duration = 0:10:00`, `state = ready`, `maxPositionMs = 5155` | **CHẠY.** |
| **V1 playlist** 3 chương, `useLazyPreparation: true` | `currentIndexStream = [null, 0, 1, 2]`, `currentIndex = 2`, `sequenceLength = 3` | **currentIndex ĐÚNG là chapterIndex** — mục tiêu D2 đạt được. |
| **Concurrency** `useLazyPreparation: true` | `totalRequests = 3`, `maxConcurrent = 3` | **CẢ 3 chương được request đồng thời**, không phải lazy như tên gọi. Producer phải xử lý đa socket. |
| **E1** khai báo 600 s nhưng chỉ ghi ~4 s rồi `close()` | `duration = 10:00`; `states = [ready, buffering, ready]`; `maxPositionMs = 6377`; `finalState = ready`; `playing = true` | Engine **không** coi EOF thật là kết thúc: nó vẫn báo còn thời gian và tiếp tục ở trạng thái `ready`. |
| **E2** `seek(2s)` sau EOF sớm | `error = null`, `position = 0:00:02`, `state = buffering` | Seek **không** báo lỗi. |
| **E3** `seek(300s)` vào vùng chưa ghi | `error = null`, `position = 0:05:00`, `state = buffering` (kẹt) | Seek **im lặng thành công** rồi treo ở `buffering` — **không có lỗi để phát hiện**. |
| **E4** header `Accept-Ranges` bị bỏ | Engine vẫn gửi `Range: bytes=0-` | Engine **luôn** cố Range request đầu tiên. |

**Hệ quả bắt buộc — 3 điều khoản của D1/D3 phải bị đảo:**

1. **D3 "`Transfer-Encoding: chunked` + `dataChunkSize = 0xFFFFFFFF`" là không khả thi.** Phải khai báo `Content-Length` (và RIFF size khớp). Tức server buộc phải **biết trước tổng độ dài chương** trước khi phát byte đầu.
2. **D1 "tránh được lỗi của `StreamAudioSource`" là sai theo cả hai nghĩa:** (a) `StreamAudioSource` với length khai báo **chạy tốt** (V4), (b) tự viết `HttpServer` với chunked **hỏng** (V1). Nghĩa là phương án tự viết server hiện **tệ hơn** phương án thư viện, đúng ngược lại lý do ban đầu.
3. **D8 "giữ socket mở" (hold-open) không còn cần thiết nhưng lại sinh rủi ro mới:** với declared-length, engine tự coi "hết byte đã ghi" là tạm dừng (`buffering`), không phải EOF. Nhưng E3 cho thấy seek vào vùng chưa ghi **treo im lặng** — không thể phân biệt với "đang chờ TTS". Cần cơ chế timeout riêng ở tầng orchestrator.

**Điểm chưa đo được (môi trường):** chưa có emulator/thiết bị Android và không có host macOS/iOS, nên mục 1–2 của danh sách cũ (ExoPlayer, AVPlayer) **vẫn chưa được xác minh**. Với bằng chứng WinRT ở trên, giả định "chunked WAV chạy được" đã bị bác bỏ trên 1/3 nền tảng; không nên giả định 2 nền tảng còn lại khác.

**Kiến nghị:** dừng task 3.x và cập nhật D1/D3 trước khi viết code production (xem ghi chú escalate ở `tasks.md` 2.3).

### D4: Đảm bảo tương đồng hành vi trên Web Platform (Web Behaviour Parity)
- **Quyết định:**
  - Web không có `dart:io` để mở `HttpServer`. Do đó, `WebAudioStreamPlayerAdapter` tiếp tục sử dụng `WebAudioEngine` (`AudioContext` lookahead scheduler trong RAM).
  - Tầng `PlaybackOrchestrator` đứng trên quản lý danh sách Chapter và ánh xạ đồng nhất các hàm `skipToNextChapter()`, `skipToPrevChapter()`, `rewind(15)`, `fastForward(30)`.
  - Trong `web/index.html` (tất cả đều **xây mới**, hiện không có dòng nào):
    - Tạo `<audio id="bgAudioBridge">` ngầm; nối `gainNode` → `MediaStreamAudioDestinationNode` → `bgAudioBridge.srcObject`. Điều này ngăn trình duyệt mobile (iOS Safari / Android Chrome) đóng băng tab khi khóa màn hình.
    - Việc tạo `MediaStreamAudioDestinationNode` và gán `srcObject` **phải nằm trong cùng user-gesture handler** đã unlock `AudioContext` (`pointerdown`/`click`), nếu không autoplay policy sẽ chặn.
    - Đăng ký đầy đủ `navigator.mediaSession.setActionHandler`:
      - `'previoustrack'` $\rightarrow$ Báo Dart nhảy Chapter trước.
      - `'nexttrack'` $\rightarrow$ Báo Dart nhảy Chapter sau.
      - `'seekbackward'` $\rightarrow$ Báo Dart lùi 15s.
      - `'seekforward'` $\rightarrow$ Báo Dart tới 30s.
      - `'play'` / `'pause'` $\rightarrow$ Báo Dart play/pause.
      - `'seekto'` $\rightarrow$ Báo Dart seek tới mốc thời gian.
    - Gán `navigator.mediaSession.metadata` (title/artist/album/artwork) mỗi khi chương hoặc chunk đổi, và `setPositionState` throttle ≥ 500ms.
    - Cầu nối callback: các hook `onPlaybackStateChanged` / `onSeek` / `onChunkChange` sẵn có trong `WebAudioEngine` hiện là dead code; change này phải **gán chúng từ Dart** qua `dart:js_interop` (`@JS` interop) để MediaSession gọi ngược vào orchestrator.
- **Sự khác biệt có chủ đích giữa Web và Native:** Web dùng pull-model *không* playlist (`WebAudioEngine` lookahead scheduler), nên `player.currentIndex` không tồn tại. Vì vậy "feature parity" ở đây là **parity về hành vi người dùng** (next/prev = chương, ±15/30, metadata, background), **không** phải parity về cơ chế. Không được hứa "100% tương đồng" ở mức kiến trúc.

### D5: Điều hướng Audiobook trên UI và Phím tắt
- **Quyết định:**
  - Trên `AudioPlayerBar` (cả bản mini và bản đầy đủ) và `FullPlayerSheet`:
    - Nút Previous Track $\rightarrow$ `skipToPrevChapter()`.
    - Nút Next Track $\rightarrow$ `skipToNextChapter()`.
    - Thay `replay_10`/`forward_10` bằng **Lùi 15s** / **Tới 30s** (dùng `Icons.replay_*`/`forward_*` phù hợp hoặc badge "15"/"30").
  - Phím tắt Desktop (`DesktopShortcutsWrapper`):
    - `Phím Trái / Phải`: Tua lùi 15s / Tua tới 30s (thay 10s).
    - `Ctrl + Trái / Ctrl + Phải` (hoặc `Cmd`): Chương trước / Chương sau.
    - `[` / `]`: hiện là **giảm/tăng tốc độ** trong code, trong khi spec `desktop-playback-shortcuts` lại ghi là **chương trước/sau**. Change này phải reconcile: giữ `[`/`]` = tốc độ và **sửa spec** cho khớp code (vì đã có Ctrl+Trái/Phải cho chương), hoặc đổi code. Đề xuất: sửa spec.
  - Bỏ hardcode `±10` tại `home_screen.dart` (`_handleSkipRelative(-10)`, `(10)`) — dùng một hằng số chung.

### Dependency Note: thứ tự triển khai và giá trị quan sát được
Hiện **chưa có nơi nào tiêu thụ** `player.currentIndex` (không `audio_service`, không SMTC, `updateMetadata` là stub). Vì vậy:

```
 Giai đoạn 1 (change này)          Giai đoạn 2 (change sau)
 -------------------------------   ---------------------------------
 ✓ hết file tạm                    ✓ audio_service / BaseAudioHandler
 ✓ UI −15s/+30s                    ✓ SMTC / MPNowPlayingInfoCenter
 ✓ Web MediaSession + bridge       ✓ next/prev PHẦN CỨNG thật sự
 ✓ currentIndex == chapterIndex    ✓ MediaBrowserService / CarPlay
 ✗ KHÔNG có notification native
```
Nếu muốn ship giá trị sớm, có thể tách Giai đoạn 1 thành 2 change nhỏ (UI/±15-30 trước, playlist sau); xem `proposal.md`. Với phạm vi đã chốt, change này **không** tạo ra notification native nào — phải nói rõ trong PR/thông báo để tránh hiểu nhầm là bug.

## Risks / Trade-offs

- **[Risk] Xung đột cổng mạng Local Loopback trên Desktop**
  - *Mitigation*: Luôn gọi `HttpServer.bind(InternetAddress.loopbackIPv4, 0)` với cổng `0` để hệ điều hành tự cấp ephemeral port.
- **[Risk] Chặn cleartext trên Android/iOS (rủi ro CAO NHẤT, thực tế nhất)**
  - *Mitigation*: D9 — `network_security_config.xml` cho `127.0.0.1`, `NSAllowsLocalNetworking`. Không có bước này, toàn bộ D1/D2/D3 fail ở runtime dù code đúng.
- **[Risk] Windows Firewall popup** — *đã đính chính*: kết nối loopback `127.0.0.1` trong cùng tiến trình **không** kích hoạt firewall prompt. Đây không phải rủi ro. Rủi ro thật trên Windows là WinRT `MediaPlayer` với resource không xác định độ dài (D10 #3).
- **[Risk] Trình duyệt Web chặn thẻ `<audio>` tự phát (Autoplay Policy)**
  - *Mitigation*: `<audio>` bridge + `MediaStreamAudioDestinationNode` + `AudioContext.resume()` đều trong cùng gesture handler đầu tiên.
- **[Risk] Seek trong chương trở nên đắt hơn hiện tại**
  - *Mitigation*: nêu ở D6.2/D6.3 — rebuild playlist + synthesize lại khi chunk đích chưa cache. UI phải hiển thị vị trí thật (đầu chunk) thay vì mốc danh nghĩa.
- **[Risk] Test hiện có vỡ**
  - `test/unit/native_gapless_append_test.dart` và `test/unit/audio_stream_player_test.dart` (group `NativeAudioStreamPlayerAdapter`) assert `bufferedSeconds` sau 3 lần `appendPcm`. Refactor playlist sẽ làm chúng fail.
  - *Mitigation*: cập nhật/thay hai test này trong cùng change (task 7.1, 7.2); task 8.2 không thể pass nếu bỏ qua.
- **[Risk] `verify-browser-media-session.js` mâu thuẫn với D4**
  - Script đang assert `#background-audio-bridge` + `silence-10s.wav` (silent-loop bridge), trong khi D4 chọn **MediaStream bridge**. Script phải được viết lại, song song với việc ghi rõ nó supersede change `2026-10-18-pwa-background-audio-media-session`.

## Migration / Compatibility

- Không có migration dữ liệu. `AudioCacheRepository` giữ nguyên format và key.
- Thư mục tạm `%TEMP%\epub_to_audio_stream_<pid>` từ các phiên cũ sẽ không còn được tạo; code cũ trong `_getTempDir()`/`_cleanupTempFiles()` bị xoá hoàn toàn. Không cần dọn dẹp chủ động (OS tự dọn `%TEMP%`), nhưng nên giữ một lần xoá best-effort khi khởi động để giải phóng rác tồn đọng.
