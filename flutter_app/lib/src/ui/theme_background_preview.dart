import 'dart:io';

import 'package:flutter/widgets.dart';

const themeBackgroundPresets = {
  'ink-mist': '雾山',
  'tidal-blue': '潮汐',
  'dune-light': '沙丘',
};

final _customBackgroundId = RegExp(r'^custom-[a-f0-9]{64}$');

Widget? themePreviewImage(String? root, Object? id, Color background) {
  if (root == null ||
      root.isEmpty ||
      id is! String ||
      !(themeBackgroundPresets.containsKey(id) ||
          _customBackgroundId.hasMatch(id))) {
    return null;
  }
  final file = File.fromUri(
    Directory(root).uri.resolve('theme-backgrounds/$id.png'),
  );
  Widget fallback() => ColoredBox(color: background);
  return Image.file(
    file,
    fit: BoxFit.cover,
    excludeFromSemantics: true,
    opacity: AlwaysStoppedAnimation(background.a),
    frameBuilder: (_, child, frame, _) => frame == null ? fallback() : child,
    errorBuilder: (_, _, _) => fallback(),
  );
}

extension ThemePreviewBackground on Widget {
  Widget withThemeBackground(Widget? image, {EdgeInsetsGeometry? padding}) {
    final content = padding == null
        ? this
        : Padding(padding: padding, child: this);
    return image == null
        ? content
        : Stack(
            children: [
              Positioned.fill(child: image),
              content,
            ],
          );
  }
}
