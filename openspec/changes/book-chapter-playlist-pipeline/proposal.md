# Proposal: Book-Level Chapter Playlist & Unified Multiplatform Audiobook Pipeline

## Why

Hiện tại, `epub_to_audio` có các khoảng trống thực tế sau (đã đối chiếu với mã nguồn trên nhánh hiện tại):
1. **Rác đĩa do chunk-as-file:** `NativeAudioStreamPlayerAdapter` trên Native đang biểu diễn mỗi chunk câu (vài giây) thành một file `.wav` tạm trong `%TEMP%\epub_to_audio_stream_<pid>` và đưa vào `ConcatenatingAudioSource`. Hệ quả: hàng trăm file rác mỗi phiên đọc, và `just_audio.currentIndex` mang nghĩa "số thứ tự câu" chứ không phải Chapter.
2. **Thiếu chuẩn điều hướng Audiobook:** Các nút điều hướng cốt lõi của sách nói là **Lùi 15s** và **Tới 30s** chưa tồn tại. UI và phím tắt Desktop hiện dùng mốc **10s** (`replay_10`/`forward_10`, `_handleSkipRelative(-10)`/`(10)` trong `home_screen.dart`), và các spec `desktop-playback-shortcuts` / `mobile-responsive-ui` đang quy định 10s — cần chuẩn hóa thành −15s/+30s trên toàn bộ bề mặt điều khiển.
3. **Thiếu toàn bộ tầng OS Media Controls trên Native:** Không có `AudioService`/`BaseAudioHandler` nào trong `lib/`, `just_audio_windows_plus` chủ động *de-conflict* Windows SMTC, và `IAudioQueuePlayer.updateMetadata()` là **stub no-op** ở cả adapter Native lẫn Web. Vì vậy hiện tại **không tồn tại** metadata, notification hay phím media phần cứng trên Native. Đây là *xây mới*, không phải *sửa lỗi ánh xạ*.
4. **Web Platform đang thiếu hoàn toàn tầng MediaSession/background bridge:** `web/index.html` không có một dòng `navigator.mediaSession` nào, không có `MediaStreamAudioDestinationNode`, không có thẻ `<audio>` bridge. Các hook `onPlaybackStateChanged` / `onSeek` / `onChunkChange` trong `WebAudioEngine` là dead code chưa từng được gán từ Dart (bị mất trong đợt migrate Flutter). Đây cũng là *xây mới*.

Thay đổi này chuẩn hóa mô hình **1 Cuốn sách = 1 Playlist gồm các Chapter**, dọn sạch file tạm bằng streaming trong RAM, chuẩn hóa điều hướng Lùi 15s / Tới 30s, và tạo tiền đề cho việc tích hợp Android Auto / Apple CarPlay sau này.

> **Lưu ý phạm vi:** Vì hiện tại chưa có nơi nào tiêu thụ `player.currentIndex` (không có `audio_service`, không có SMTC), giá trị quan sát được của playlist refactor chỉ xuất hiện khi đi kèm change tích hợp `audio_service`. Xem `design.md` → *Dependency Note* để biết thứ tự triển khai đề xuất.

## What Changes

- **1 Cuốn sách = 1 Playlist các Chapter:**
  - Trên Native: Nạp toàn bộ $N$ Chapter của cuốn sách vào `just_audio.ConcatenatingAudioSource` một lần duy nhất khi mở sách. `player.currentIndex` luôn phản ánh đúng `chapterIndex`.
  - Trên Web: `PlaybackOrchestrator` và `WebAudioEngine` quản lý chuỗi Chapter liên tục, tự động chuyển tiếp liền mạch giữa các chương.
- **Loại bỏ hoàn toàn file tạm trên ổ cứng (In-Memory Streaming):**
  - Thay thế cơ chế tạo file `chunk_x.wav` trong `%TEMP%` bằng `LocalAudioStreamServer` — một `HttpServer` loopback nội bộ phục vụ WAV progressive (chunked) cho từng Chapter, nhận PCM trực tiếp từ RAM (xem design D1/D3).
- **Chuẩn hóa điều khiển Audiobook (Rewind 15s / Fast-Forward 30s):**
  - Bổ sung nút **Lùi 15s** và **Tới 30s** trên thanh điều khiển `AudioPlayerBar` (cả bản mini và bản đầy đủ) và `FullPlayerSheet`.
  - Bổ sung phím tắt Desktop (Left/Right = −15s/+30s; Ctrl/Cmd + Left/Right = chương trước/sau) và tích hợp vào MediaSession / OS controls.
- **Next Track / Previous Track nhảy Chương:**
  - Nút Next Track / Prev Track (UI, phím media phần cứng, màn hình khóa, notification) nhảy trực tiếp sang Chapter tiếp theo / Chapter trước đó.
- **Đồng bộ hóa Web Platform (xây mới):**
  - Xây mới HTML5 `<audio>` MediaStream bridge trong `web/index.html` (`AudioContext.gainNode` → `MediaStreamAudioDestinationNode` → `HTMLAudioElement.srcObject`) để giữ MediaSession sống khi tắt màn hình điện thoại (Mobile Safari / Chrome).
  - Đăng ký đầy đủ các handler của `navigator.mediaSession` (`nexttrack`, `previoustrack`, `seekbackward`, `seekforward`, `play`, `pause`, `seekto`) — lần đầu tiên trên codebase này.

## Capabilities

### Modified Capabilities
- `audio-streaming`: Bổ sung yêu cầu/kịch bản cho Book-Level Chapter Playlist, in-memory streaming không file tạm, điều hướng Lùi 15s / Tới 30s, ánh xạ Next/Prev Track thành Next/Prev Chapter, và MediaStream bridge cho Web Mobile background playback. Sửa lại requirement `Media Session API Integration for System Notification and Lock Screen Controls` để đồng bộ mốc 15s/30s và ánh xạ next/prev sang Chapter.
- `desktop-playback-shortcuts`: Đổi mốc Arrow Left/Right từ 10s thành −15s/+30s và thêm phím chuyển chương tường minh (Ctrl/Cmd + Left/Right).
- `mobile-responsive-ui`: Đổi Mini Player và Full Player Sheet từ rewind/forward 10s thành −15s/+30s.
- `clean-architecture`: Mở rộng port `IAudioQueuePlayer` (playlist chapter + `seekRelative`) và ghi nhận việc supersede quyết định D2 của change `continuous-playback-pipeline`.

## Impact

- **Affected Code:**
  - `lib/domain/ports/audio.dart`: Mở rộng `IAudioQueuePlayer` với playlist chapter và `seekRelative(double deltaSeconds)`.
  - `lib/infrastructure/audio/local_audio_stream_server.dart` (**mới**): `HttpServer` loopback phục vụ WAV chunked theo chương, không ghi đĩa.
  - `lib/infrastructure/audio/native_audio_player_io.dart`: Chuyển sang `ConcatenatingAudioSource` chứa các chapter stream từ `LocalAudioStreamServer`, loại bỏ toàn bộ ghi file `.wav` tạm; theo dõi `currentIndexStream` để phát sự kiện chuyển chương.
  - `lib/infrastructure/audio/web_audio_player_web.dart` & `web/index.html`: Xây mới MediaStream `<audio>` bridge + toàn bộ MediaSession action handlers + cầu nối callback sang Dart.
  - `lib/application/playback_orchestrator.dart`: Quản lý danh sách Chapter của cuốn sách, xử lý rollover gapless sang Chapter kế tiếp, `rewind()`, `fastForward()`, `skipToNextChapter()`, `skipToPrevChapter()`; điều chỉnh mô hình buffer theo D7.
  - `lib/presentation/widgets/audio_player_bar.dart`, `full_player_sheet.dart`: Nút −15s/+30s; Next/Prev map sang chuyển chương.
  - `lib/presentation/widgets/desktop_shortcuts_wrapper.dart`: Left/Right → −15s/+30s; Ctrl/Cmd + Left/Right → chương trước/sau.
  - `lib/presentation/screens/home_screen.dart`: Gỡ hardcode `±10` tại `_handleSkipRelative` call sites và wiring shortcuts.
  - `lib/domain/entities/audio.dart`: Bổ sung dữ liệu cấp chương nếu `PlaybackState` cần phản ánh playlist index.
  - **Cấu hình nền tảng (bắt buộc — xem D9):** `android/app/src/main/AndroidManifest.xml`, `android/app/src/main/res/xml/network_security_config.xml` (**mới**), `ios/Runner/Info.plist`.
  - **Test & script:** `test/unit/native_gapless_append_test.dart`, `test/unit/audio_stream_player_test.dart`, `test/widget/settings_and_shortcuts_test.dart`, `scripts/verify-browser-media-session.js`.
- **Dependencies:** Không thêm dependency bên ngoài mới (sử dụng sẵn các API của `just_audio`, `web`, `dart:io`). `audio_service` đã có trong `pubspec.yaml` nhưng **chưa được dùng** ở đâu; change này không kích hoạt nó (xem Non-Goals).
