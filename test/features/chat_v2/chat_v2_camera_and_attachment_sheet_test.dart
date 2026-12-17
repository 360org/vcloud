import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_flutter/lucide_flutter.dart';

import 'package:vcloud/features/chat_v2/presentation/screens/chat_v2_camera_screen.dart';
import 'package:vcloud/features/chat_v2/presentation/widgets/chat_v2_input_bar.dart';

void main() {
  group('ChatV2CameraScreen Helpers & Fallback State', () {
    test('formatDuration formats mm:ss accurately and clamps negative values', () {
      expect(ChatV2CameraScreen.formatDuration(Duration.zero), '00:00');
      expect(ChatV2CameraScreen.formatDuration(const Duration(seconds: 9)), '00:09');
      expect(ChatV2CameraScreen.formatDuration(const Duration(seconds: 60)), '01:00');
      expect(ChatV2CameraScreen.formatDuration(const Duration(seconds: 125)), '02:05');
      expect(ChatV2CameraScreen.formatDuration(const Duration(seconds: -5)), '00:00');
    });

    test('computeProgress computes clamped [0..1] progress safely', () {
      expect(
        ChatV2CameraScreen.computeProgress(
          Duration.zero,
          const Duration(seconds: 60),
        ),
        0.0,
      );
      expect(
        ChatV2CameraScreen.computeProgress(
          const Duration(seconds: 30),
          const Duration(seconds: 60),
        ),
        0.5,
      );
      expect(
        ChatV2CameraScreen.computeProgress(
          const Duration(seconds: 90),
          const Duration(seconds: 60),
        ),
        1.0,
      );
      expect(
        ChatV2CameraScreen.computeProgress(
          const Duration(seconds: 10),
          Duration.zero,
        ),
        0.0,
      );
    });

    testWidgets('shows friendly error state when no cameras are available', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: ChatV2CameraScreen(
            camerasLoader: () async => const [],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Không tìm thấy máy ảnh khả dụng trên thiết bị này.'),
        findsOneWidget,
      );
      expect(find.text('Đóng'), findsOneWidget);
      expect(find.text('Thử lại'), findsOneWidget);
    });
  });

  group('ChatV2InputBar Unified 3x2 Attachment Sheet', () {
    testWidgets('renders 6 unified actions (no separate Video tile)', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ChatV2InputBar(
                onSend: (_, {mentionedPartners, partnerIds}) async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open attachment bottom sheet via paperclip button
      final paperclip = find.byIcon(LucideIcons.paperclip);
      expect(paperclip, findsOneWidget);
      await tester.tap(paperclip);
      await tester.pumpAndSettle();

      // Group headers
      expect(find.text('Phương tiện & tệp'), findsOneWidget);
      expect(find.text('Tiện ích'), findsOneWidget);

      // Exact 6 unified items (3 + 3)
      expect(find.text('Thư viện'), findsOneWidget);
      expect(find.text('Máy ảnh'), findsOneWidget);
      expect(find.text('Tài liệu'), findsOneWidget);
      expect(find.text('Bình chọn'), findsOneWidget);
      expect(find.text('Vị trí'), findsOneWidget);
      expect(find.text('Tạo Ticket'), findsOneWidget);

      // Separate Video button must be gone
      expect(find.text('Video'), findsNothing);
    });
  });
}
