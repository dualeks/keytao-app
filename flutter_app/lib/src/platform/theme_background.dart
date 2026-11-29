import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';

const maxThemeBackgroundBytes = 24 * 1024 * 1024;

/// Store a bounded, portable PNG in the same data directory as the active theme.
Future<String> importThemeBackground(String userRoot, Uint8List bytes) async {
  if (userRoot.isEmpty) throw StateError('找不到主题目录');
  if (bytes.length > maxThemeBackgroundBytes) {
    throw const FormatException('请选择 24 MB 以内的图片');
  }
  bool matches(int offset, List<int> signature) =>
      offset + signature.length <= bytes.length &&
      signature.indexed.every((item) => bytes[offset + item.$1] == item.$2);
  if (!matches(0, [137, 80, 78, 71, 13, 10, 26, 10]) &&
      !matches(0, [255, 216, 255]) &&
      !(matches(0, 'RIFF'.codeUnits) && matches(8, 'WEBP'.codeUnits))) {
    throw const FormatException('请选择 PNG、JPEG 或 WebP 图片');
  }

  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  final Uint8List png;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    if (descriptor.width * descriptor.height > 64000000) {
      throw const FormatException('图片尺寸过大，请缩小后导入');
    }
    const longestEdge = 1600;
    final scale = math.min(
      1.0,
      longestEdge / math.max(descriptor.width, descriptor.height),
    );
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (descriptor.width * scale).round()),
      targetHeight: math.max(1, (descriptor.height * scale).round()),
    );
    image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw const FormatException('图片无法转换为 PNG');
    png = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
  final id = 'custom-${sha256.convert(png)}';
  final directory = Directory.fromUri(
    Directory(userRoot).uri.resolve('theme-backgrounds'),
  );
  await directory.create(recursive: true);
  if (await FileSystemEntity.type(directory.path, followLinks: false) !=
      FileSystemEntityType.directory) {
    throw FileSystemException('主题图片目录无效', directory.path);
  }
  final file = File.fromUri(directory.uri.resolve('$id.png'));
  final type = await FileSystemEntity.type(file.path, followLinks: false);
  if (type == FileSystemEntityType.file &&
      await file.length() == png.length &&
      'custom-${await sha256.bind(file.openRead()).first}' == id) {
    return id;
  }
  if (type != FileSystemEntityType.notFound &&
      type != FileSystemEntityType.file) {
    throw FileSystemException('主题图片路径无效', file.path);
  }
  final staging = await directory.createTemp('.import-');
  try {
    final temporary = File.fromUri(staging.uri.resolve('image.png'));
    await temporary.writeAsBytes(png, flush: true);
    await temporary.rename(file.path);
  } finally {
    await staging.delete(recursive: true);
  }
  return id;
}
