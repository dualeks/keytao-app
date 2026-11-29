import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:keytao/src/platform/theme_background.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('background imports resize and deduplicate valid images and reject invalid data', () async {
    final root = await Directory.systemTemp.createTemp('keytao-theme-art-');
    addTearDown(() => root.delete(recursive: true));
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xff38566c), ui.BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(2400, 600);
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!
        .buffer
        .asUint8List();
    image.dispose();
    picture.dispose();
    final id = await importThemeBackground(root.path, bytes);
    expect(id, matches(RegExp(r'^custom-[0-9a-f]{64}$')));
    final target = File.fromUri(root.uri.resolve('theme-backgrounds/$id.png'));
    final buffer = await ui.ImmutableBuffer.fromFilePath(target.path);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    expect([descriptor.width, descriptor.height], [1600, 400]);
    descriptor.dispose();
    buffer.dispose();
    expect(await importThemeBackground(root.path, bytes), id);
    expect(await target.parent.list().length, 1);
    await expectLater(
      importThemeBackground(root.path, Uint8List.fromList([1, 2, 3])),
      throwsFormatException,
    );
    expect(await target.exists(), isTrue);
    if (!Platform.isWindows) {
      final otherRoot = await root.createTemp('linked-');
      await Link.fromUri(otherRoot.uri.resolve('theme-backgrounds'))
          .create(root.path);
      await expectLater(
        importThemeBackground(otherRoot.path, bytes),
        throwsA(isA<FileSystemException>()),
      );
      expect(await File.fromUri(root.uri.resolve('$id.png')).exists(), isFalse);
    }
  });
}
