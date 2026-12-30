import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('P2 removed BackdropFilter from app_scaffold and Chat V1 frosted widgets', () {
    for (final rel in [
      'lib/shared/widgets/app_scaffold.dart',
      'lib/features/chat/presentation/widgets/chat_composer.dart',
      'lib/features/chat/presentation/widgets/chat_header.dart',
      'lib/features/chat/presentation/widgets/chat_wallpaper.dart',
    ]) {
      final src = File(rel).readAsStringSync();
      expect(src.contains('BackdropFilter('), isFalse, reason: '$rel still uses BackdropFilter');
      expect(src.contains('ImageFilter.blur'), isFalse, reason: '$rel still uses ImageFilter.blur');
    }
  });

  test('P3 removed all *Sync file I/O calls from targeted lib files', () {
    final syncPattern = RegExp(
      r'\b(existsSync|listSync|statSync|deleteSync|createSync|writeAsBytesSync|readAsBytesSync)\s*\(',
    );
    for (final rel in [
      'lib/core/utils/local_attachment_cache.dart',
      'lib/features/chat_v2/application/chat_v2_messages_controller.dart',
      'lib/features/chat_v2/application/video_player_provider.dart',
      'lib/features/chat_v2/presentation/widgets/chat_v2_attachment_viewer.dart',
    ]) {
      final src = File(rel).readAsStringSync();
      final matches = syncPattern.allMatches(src).map((m) => m.group(0)).toList();
      expect(matches, isEmpty, reason: '$rel still calls sync I/O: $matches');
    }
  });

  test('U3 removed raw emojis and exclamation marks in targeted UI strings', () {
    final errorDialog = File('lib/shared/widgets/copyable_error_dialog.dart').readAsStringSync();
    expect(errorDialog.contains('📋'), isFalse);
    expect(errorDialog.contains('vào Bộ nhớ tạm!'), isFalse);

    final attendanceHistory =
        File('lib/features/attendance/presentation/attendance_history_screen.dart').readAsStringSync();
    expect(attendanceHistory.contains('🎉'), isFalse);

    final chatSheets =
        File('lib/features/chat/presentation/widgets/chat_sheets.dart').readAsStringSync();
    expect(chatSheets.contains('thành công!'), isFalse);

    final editProfile =
        File('lib/features/profile/presentation/edit_profile_screen.dart').readAsStringSync();
    expect(editProfile.contains('thành công!'), isFalse);
  });
}
