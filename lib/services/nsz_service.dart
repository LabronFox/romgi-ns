import 'dart:async';

import 'package:flutter/services.dart';

/// Result of a successful NSZ -> NSP conversion.
class NszConversion {
  final String output;
  final int size;

  const NszConversion({required this.output, required this.size});
}

/// Native NSZ decompression (bundled Rust `nsz-rs` decoder, libnszdec.so).
///
/// Only available on Android release builds; everywhere else every call
/// degrades to "unavailable" so tests and desktop runs keep working.
class NszService {
  static const MethodChannel _channel = MethodChannel('com.caprado.romgi/nsz');
  static const EventChannel _progressChannel = EventChannel(
    'com.caprado.romgi/nsz_progress',
  );

  Stream<int>? _progress;

  /// Progress of the running conversion, 0-100.
  Stream<int> get progress => _progress ??= _progressChannel
      .receiveBroadcastStream()
      .map((event) => (event as num).toInt());

  /// Whether this build can decompress NSZ files on the device.
  Future<bool> isAvailable() async {
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Decompress [input] (.nsz) into [output] (.nsp).
  Future<NszConversion> decompress(String input, String output) async {
    final result = await _channel.invokeMethod<Map>('decompress', {
      'input': input,
      'output': output,
    });
    return NszConversion(
      output: result?['output'] as String? ?? output,
      size: (result?['size'] as num?)?.toInt() ?? 0,
    );
  }

  /// Stop the running conversion (the .part file is discarded).
  Future<void> cancel() async {
    try {
      await _channel.invokeMethod('cancel');
    } catch (_) {
      // No native side (tests/desktop) — nothing to cancel.
    }
  }
}
