import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// Keyboard background texture tiles, ported verbatim from the tile contract
/// in docs/theme-spec.md (A.3, 纹理图块). Everything after `cell` is integer math.
const keyboardTexturePatterns = {'grain', 'dots', 'grid', 'scanlines'};

int _lowbias32(int x) {
  x &= 0xFFFFFFFF;
  x ^= x >> 16;
  x = (x * 0x7FEB352D) & 0xFFFFFFFF;
  x ^= x >> 15;
  x = (x * 0x846CA68B) & 0xFFFFFFFF;
  x ^= x >> 16;
  return x;
}

int _cellSize(double scale, double dpr) =>
    math.max(1, (scale * dpr + 0.5).floor());

int _tileSize(String pattern, int cell) => switch (pattern) {
  'grain' => math.min(64, 256 ~/ cell) * cell,
  'dots' => 8 * cell,
  'grid' => 16 * cell,
  _ => 3 * cell,
};

int _pixelAlpha(String pattern, int x, int y, int cell, int a) {
  switch (pattern) {
    case 'grain':
      final v =
          _lowbias32((((y ~/ cell) << 16) | (x ~/ cell)) ^ 0x9E3779B9) >> 24;
      return (a * v + 127) ~/ 255;
    case 'dots':
      final c = 32 * cell;
      final r2 = (12 * cell) * (12 * cell);
      var inside = 0;
      for (var j = 0; j < 4; j++) {
        final dy = 8 * y + 2 * j + 1 - c;
        for (var i = 0; i < 4; i++) {
          final dx = 8 * x + 2 * i + 1 - c;
          if (dx * dx + dy * dy <= r2) inside++;
        }
      }
      return (a * inside + 8) ~/ 16;
    case 'grid':
      return x < cell || y < cell ? a : 0;
    default:
      return y < cell ? a : 0;
  }
}

// ponytail: insertion-order cap without dispose; GC frees evicted tiles that
// another preview may still be painting.
final _tiles = <(String, double, double, Color), ui.Image>{};

/// The repeating tile in device pixels, premultiplied once by the canvas.
ui.Image keyboardTextureTile(
  String pattern,
  double scale,
  double dpr,
  Color color,
) {
  final key = (pattern, scale, dpr, color);
  final cached = _tiles.remove(key);
  if (cached != null) return _tiles[key] = cached;
  final cell = _cellSize(scale, dpr);
  final size = _tileSize(pattern, cell);
  final a = (color.a * 255).round();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final paint = Paint()..isAntiAlias = false;
  final row = List<int>.filled(size, 0);
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      row[x] = _pixelAlpha(pattern, x, y, cell, a);
    }
    for (var x = 0; x < size;) {
      var end = x + 1;
      while (end < size && row[end] == row[x]) {
        end++;
      }
      if (row[x] > 0) {
        paint.color = color.withAlpha(row[x]);
        canvas.drawRect(
          Rect.fromLTRB(x.toDouble(), y.toDouble(), end.toDouble(), y + 1.0),
          paint,
        );
      }
      x = end;
    }
  }
  final picture = recorder.endRecording();
  final tile = picture.toImageSync(size, size);
  picture.dispose();
  if (_tiles.length >= 16) _tiles.remove(_tiles.keys.first);
  return _tiles[key] = tile;
}

/// The theme's keyboard texture, or null when it has none. Re-clamps the
/// resolved fields because compiled themes are merged verbatim.
CustomPainter? keyboardTexturePainter(
  BuildContext context,
  Map<String, dynamic> keyboard,
) {
  final pattern = keyboard['backgroundTexture'];
  final rgba = keyboard['backgroundTextureColor'];
  if (pattern is! String ||
      !keyboardTexturePatterns.contains(pattern) ||
      rgba is! Map) {
    return null;
  }
  final channels = [
    for (final field in ['alpha', 'red', 'green', 'blue'])
      if (rgba[field] case final int value when value >= 0 && value <= 255)
        value,
  ];
  if (channels.length != 4 || channels[0] == 0) return null;
  final scale = keyboard['backgroundTextureScale'];
  final dpr = MediaQuery.devicePixelRatioOf(context);
  return _KeyboardTexturePainter(
    keyboardTextureTile(
      pattern,
      (scale is num ? scale.toDouble() : 1.0).clamp(0.5, 2.0),
      dpr,
      Color.fromARGB(
        math.min(channels[0], 0x80),
        channels[1],
        channels[2],
        channels[3],
      ),
    ),
    dpr,
  );
}

class _KeyboardTexturePainter extends CustomPainter {
  _KeyboardTexturePainter(this.tile, this.dpr);

  final ui.Image tile;
  final double dpr;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ImageShader(
          tile,
          TileMode.repeated,
          TileMode.repeated,
          Matrix4.diagonal3Values(1 / dpr, 1 / dpr, 1).storage,
          filterQuality: FilterQuality.none,
        ),
    );
  }

  @override
  bool shouldRepaint(_KeyboardTexturePainter oldDelegate) =>
      oldDelegate.tile != tile || oldDelegate.dpr != dpr;
}

extension KeyboardTexturePreview on Widget {
  /// Stacks [texture] under this content; unchanged without one.
  Widget withKeyboardTexture(CustomPainter? texture) => texture == null
      ? this
      : Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(child: CustomPaint(painter: texture)),
            this,
          ],
        );
}
