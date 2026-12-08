@Tags(['integration'])
library;

import 'dart:typed_data';
import 'package:epub_to_audio/infrastructure/audio/native_audio_player_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('NativeAudioStreamPlayerAdapter appends 3 consecutive PCM buffers gaplessly',
      () async {
    final player = NativeAudioStreamPlayerAdapter();

    // 1 second of 24kHz 16-bit Mono = 48,000 bytes
    final pcmChunk1 = Uint8List(48000);
    final pcmChunk2 = Uint8List(48000);
    final pcmChunk3 = Uint8List(48000);

    await player.appendPcm(pcmChunk1, sampleRate: 24000);
    expect(player.bufferedSeconds, closeTo(1.0, 0.01));

    await player.appendPcm(pcmChunk2, sampleRate: 24000);
    expect(player.bufferedSeconds, closeTo(2.0, 0.01));

    await player.appendPcm(pcmChunk3, sampleRate: 24000);
    expect(player.bufferedSeconds, closeTo(3.0, 0.01));
    expect(player.runwaySeconds, closeTo(3.0, 0.01));

    await player.clearAndReset();
    expect(player.bufferedSeconds, equals(0.0));
    expect(player.playedSeconds, equals(0.0));
    expect(player.runwaySeconds, equals(0.0));

    await player.dispose();
  });
}
