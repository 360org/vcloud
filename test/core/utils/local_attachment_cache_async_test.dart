import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vcloud/core/utils/local_attachment_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('vcloud_att_cache_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getApplicationDocumentsDirectory') {
        return tempDir.path;
      }
      return null;
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('LocalAttachmentCache async init, save, getAsync, size and clear', () async {
    await LocalAttachmentCache.ensureInitialized();

    final pngBytes = Uint8List.fromList([
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
      0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    ]);
    LocalAttachmentCache.save('998877', pngBytes);

    final loaded = await LocalAttachmentCache.getAsync('998877');
    expect(loaded, isNotNull);
    expect(loaded!.length, pngBytes.length);

    final sizeMb = await LocalAttachmentCache.getCacheSizeInMB();
    expect(sizeMb, greaterThanOrEqualTo(0));

    await LocalAttachmentCache.clearAllCache();
    expect(LocalAttachmentCache.get('998877'), isNull);
  });
}
