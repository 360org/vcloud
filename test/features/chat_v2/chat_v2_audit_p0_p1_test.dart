import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vcloud/core/api/odoo_session.dart';
import 'package:vcloud/core/utils/local_attachment_cache.dart';
import 'package:vcloud/features/chat_v2/application/chat_v2_channels_controller.dart';
import 'package:vcloud/features/chat_v2/application/chat_v2_messages_controller.dart';
import 'package:vcloud/features/chat_v2/application/chat_v2_read_state_controller.dart';
import 'package:vcloud/features/chat_v2/data/models/chat_v2_message.dart';
import 'package:vcloud/features/chat_v2/data/odoo_bus_service.dart';
import 'package:vcloud/features/chat_v2/presentation/widgets/chat_v2_message_item.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Chat V2 P0 Realtime/Unread & P1 Cache Optimization Tests', () {
    setUp(() {
      ChatV2ReadStateNotifier.clearMemoryCache();
      ChatV2ChannelLocalCache.clear();
      ChatV2MessageLocalCache.clear();
      ChatV2AttachmentImage.clearImageCache();
    });

    tearDown(() {
      ChatV2ReadStateNotifier.clearMemoryCache();
      ChatV2ChannelLocalCache.clear();
      ChatV2MessageLocalCache.clear();
      ChatV2AttachmentImage.clearImageCache();
    });

    test('P0-1: OdooBusService.buildWsUrl map cổng 1910 sang gevent 1912 và nhận diện Odoo 19.0-2', () {
      final session = OdooSession(
        accessToken: 'tok_1910',
        uid: 3514,
        db: 'vuahethong_1212',
        login: 'tanmnn@360.org.vn',
        expiresAt: DateTime.utc(2099, 1, 1),
        baseUrl: 'http://192.168.1.100:1910',
      );
      final url = OdooBusService.buildWsUrl(
        baseUrl: 'http://192.168.1.100:1910',
        session: session,
      );
      expect(url, contains('ws://192.168.1.100:1912/websocket'));
      expect(url, contains('db=vuahethong_1212'));
      expect(url, contains('version=19.0-2'));
    });

    test('P0-2: markChannelAsRead với lastMessageDate từ server miễn nhiễm lệch đồng hồ máy', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(chatV2ReadStateProvider.notifier);
      final seenServerTime = DateTime.utc(2026, 12, 28, 4, 0, 0);
      final nextServerMsg = DateTime.utc(2026, 12, 28, 4, 0, 1);

      // Giả lập user vừa mở xem tin lúc 04:00:00 giờ server
      notifier.markChannelAsRead('777', lastMessageDate: seenServerTime);
      expect(
        notifier.isChannelUnread(
          channelId: '777',
          serverUnreadCount: 0,
          lastMessageDate: seenServerTime,
        ),
        isFalse,
      );

      // Tin mới đến chỉ sau 1 giây (vẫn trước buffer 2s cũ!) phải được báo là CHƯA ĐỌC
      expect(
        notifier.isChannelUnread(
          channelId: '777',
          serverUnreadCount: 1,
          lastMessageDate: nextServerMsg,
        ),
        isTrue,
      );
    });

    test('P0-3: ChatV2ReadStateNotifier markChannelAsUnread khôi phục trạng thái chưa đọc kể cả khi thiếu lastMessageDate', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(chatV2ReadStateProvider.notifier);
      notifier.markChannelAsRead('888');
      notifier.markChannelAsUnread('888');

      expect(
        notifier.isChannelUnread(
          channelId: '888',
          serverUnreadCount: 2,
          lastMessageDate: null,
        ),
        isTrue,
      );
    });

    test('P1-1: ChatV2AttachmentImage.cacheBytes áp trần LRU tối đa 40 ảnh (chống OOM)', () {
      for (var i = 0; i < 55; i++) {
        ChatV2AttachmentImage.cacheBytes(
          'img_$i',
          Uint8List.fromList([i, i + 1, i + 2]),
        );
      }
      expect(ChatV2AttachmentImage.imageCache.length, 40);
      // 15 ảnh cũ nhất bị đẩy ra, ảnh mới nhất còn lại
      expect(ChatV2AttachmentImage.imageCache.containsKey('img_0'), isFalse);
      expect(ChatV2AttachmentImage.imageCache.containsKey('img_14'), isFalse);
      expect(ChatV2AttachmentImage.imageCache.containsKey('img_15'), isTrue);
      expect(ChatV2AttachmentImage.imageCache.containsKey('img_54'), isTrue);
    });

    test('P1-2: LocalAttachmentCache không lưu file > 8MB vào RAM cache và clearAllCache an toàn', () async {
      final huge = Uint8List(8 * 1024 * 1024 + 1);
      LocalAttachmentCache.save('huge_file.bin', huge);
      expect(LocalAttachmentCache.get('huge_file.bin'), isNull);

      final small = Uint8List.fromList([1, 2, 3, 4]);
      LocalAttachmentCache.save('att_9001', small);
      expect(LocalAttachmentCache.get('att_9001'), isNotNull);

      await LocalAttachmentCache.clearAllCache();
      expect(LocalAttachmentCache.get('att_9001'), isNull);
    });

    test('P1-3: ChatV2MessageLocalCache prepend/append áp trần 200 tin & getLatestMessage trả về tin mới nhất không cần sort', () {
      final base = DateTime.utc(2026, 12, 28, 1, 0, 0);
      for (var i = 0; i < 230; i++) {
        ChatV2MessageLocalCache.append(
          'cap_ch',
          ChatV2Message(
            id: '$i',
            channelId: 'cap_ch',
            content: 'msg $i',
            createdAt: base.add(Duration(seconds: i)),
          ),
          persist: false,
        );
      }
      final all = ChatV2MessageLocalCache.get('cap_ch');
      expect(all, isNotNull);
      expect(all!.length, 200);
      final latest = ChatV2MessageLocalCache.getLatestMessage('cap_ch');
      expect(latest?.id, '229');

      ChatV2MessageLocalCache.prepend(
        'cap_ch',
        ChatV2Message(
          id: '999',
          channelId: 'cap_ch',
          content: 'newest',
          createdAt: base.add(const Duration(seconds: 999)),
        ),
        persist: false,
      );
      expect(ChatV2MessageLocalCache.get('cap_ch')!.length, 200);
      expect(ChatV2MessageLocalCache.getLatestMessage('cap_ch')?.id, '999');
    });
  });
}
