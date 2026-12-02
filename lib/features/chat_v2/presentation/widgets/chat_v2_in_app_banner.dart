import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_flutter/lucide_flutter.dart';

import '../../../../core/router/app_router.dart';
import '../theme/chat_v2_theme.dart';

class InAppNotificationPayload {
  const InAppNotificationPayload({
    required this.id,
    required this.title,
    required this.body,
    required this.channelId,
    this.avatarUrl,
    this.isMention = false,
  });

  final String id;
  final String title;
  final String body;
  final String channelId;
  final String? avatarUrl;
  final bool isMention;
}

final inAppNotificationProvider =
    StateNotifierProvider<InAppNotificationNotifier, InAppNotificationPayload?>(
  (ref) => InAppNotificationNotifier(
    currentPathReader: () {
      try {
        return ref.read(routerProvider).routeInformationProvider.value.uri.path;
      } catch (_) {
        return null;
      }
    },
  ),
);

class InAppNotificationNotifier extends StateNotifier<InAppNotificationPayload?> {
  InAppNotificationNotifier({
    this.currentPathReader,
    DateTime Function()? nowReader,
  })  : _nowReader = nowReader ?? DateTime.now,
        super(null);

  final String? Function()? currentPathReader;
  final DateTime Function() _nowReader;
  final Map<String, DateTime> _recentKeys = {};
  Timer? _dismissTimer;

  void show({
    required String title,
    required String body,
    required String channelId,
    String? avatarUrl,
    bool isMention = false,
    String? messageId,
  }) {
    // 1. Active Room Guard: Ẩn banner khi người dùng đang mở đúng phòng chat đó
    if (channelId.isNotEmpty) {
      final currentPath = currentPathReader?.call();
      if (currentPath != null &&
          (currentPath == '/chat/$channelId' ||
              currentPath.startsWith('/chat/$channelId/'))) {
        return;
      }
    }

    // 2. Dual-Key 5-Second Dedup: Chống nổ đúp giữa FCM và WebSocket Bus
    final now = _nowReader();
    _recentKeys.removeWhere(
      (_, ts) => now.difference(ts) >= const Duration(seconds: 5),
    );
    final contentKey = 'ch:$channelId:${body.trim()}';
    final trimmedMsgId = messageId?.trim();
    final msgKey = (trimmedMsgId != null && trimmedMsgId.isNotEmpty)
        ? 'msg:$trimmedMsgId'
        : null;
    if (_recentKeys.containsKey(contentKey) ||
        (msgKey != null && _recentKeys.containsKey(msgKey))) {
      return;
    }
    _recentKeys[contentKey] = now;
    if (msgKey != null) {
      _recentKeys[msgKey] = now;
    }

    _dismissTimer?.cancel();
    state = InAppNotificationPayload(
      id: now.millisecondsSinceEpoch.toString(),
      title: title,
      body: body,
      channelId: channelId,
      avatarUrl: avatarUrl,
      isMention: isMention,
    );

    _dismissTimer = Timer(const Duration(seconds: 4), () {
      dismiss();
    });
  }

  void dismiss() {
    _dismissTimer?.cancel();
    state = null;
  }

  @override
  void dispose() {
    _dismissTimer?.cancel();
    super.dispose();
  }
}

/// Banner thông báo nổi trong ứng dụng (In-App Floating Banner - Apple HIG)
class InAppNotificationBanner extends ConsumerStatefulWidget {
  const InAppNotificationBanner({super.key});

  @override
  ConsumerState<InAppNotificationBanner> createState() =>
      _InAppNotificationBannerState();
}

class _InAppNotificationBannerState
    extends ConsumerState<InAppNotificationBanner> {
  double _dragOffset = 0.0;
  String? _lastPayloadId;

  @override
  Widget build(BuildContext context) {
    final payload = ref.watch(inAppNotificationProvider);
    if (payload == null) {
      _dragOffset = 0.0;
      _lastPayloadId = null;
      return const SizedBox.shrink();
    }

    if (_lastPayloadId != payload.id) {
      _lastPayloadId = payload.id;
      _dragOffset = 0.0;
    }

    final topPadding = MediaQuery.paddingOf(context).top + 12;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Positioned(
      top: topPadding,
      left: 16,
      right: 16,
      child: Material(
        color: Colors.transparent,
        child: TweenAnimationBuilder<double>(
          key: ValueKey(payload.id),
          tween: Tween<double>(begin: 0.0, end: 1.0),
          duration: ChatV2Motion.normal,
          curve: ChatV2Motion.enter,
          builder: (context, t, child) {
            return Transform.translate(
              offset: Offset(0, -16.0 * (1.0 - t) + _dragOffset),
              child: Opacity(
                opacity: (0.25 + 0.75 * t).clamp(0.0, 1.0),
                child: child,
              ),
            );
          },
          child: GestureDetector(
            onVerticalDragUpdate: (details) {
              final next = (_dragOffset + details.delta.dy).clamp(-96.0, 16.0);
              if (next != _dragOffset) {
                setState(() => _dragOffset = next);
              }
            },
            onVerticalDragEnd: (details) {
              final velocity = details.primaryVelocity ?? 0.0;
              if (_dragOffset < -24.0 || velocity < -150.0) {
                ref.read(inAppNotificationProvider.notifier).dismiss();
              } else if (_dragOffset != 0.0) {
                setState(() => _dragOffset = 0.0);
              }
            },
            onTap: () {
              ref.read(inAppNotificationProvider.notifier).dismiss();
              final uri = Uri(
                path: '/chat/${payload.channelId}',
                queryParameters: {'name': payload.title},
              );
              ref.read(routerProvider).go(uri.toString());
            },
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
              decoration: BoxDecoration(
                color: ChatV2Colors.surface(isDark).withValues(alpha: 0.98),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: payload.isMention
                      ? ChatV2Colors.danger.withValues(alpha: 0.55)
                      : ChatV2Colors.border(isDark),
                  width: payload.isMention ? 1.4 : 1,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.12),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: (payload.isMention
                              ? ChatV2Colors.danger
                              : ChatV2Colors.accent(isDark))
                          .withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      payload.isMention
                          ? LucideIcons.atSign
                          : LucideIcons.messageCircle,
                      color: payload.isMention
                          ? ChatV2Colors.danger
                          : ChatV2Colors.accent(isDark),
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (payload.isMention) ...[
                              Container(
                                margin: const EdgeInsets.only(right: 6),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: ChatV2Colors.danger,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: const Text(
                                  '@Nhắc tên',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                            Expanded(
                              child: Text(
                                payload.title,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: ChatV2Colors.textPrimary(isDark),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Text(
                              'Vừa xong',
                              style: TextStyle(
                                fontSize: 11,
                                color: ChatV2Colors.textMuted(isDark),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          payload.body,
                          style: TextStyle(
                            fontSize: 13,
                            color: ChatV2Colors.textSecondary(isDark),
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      ref.read(inAppNotificationProvider.notifier).dismiss();
                    },
                    child: SizedBox(
                      width: ChatV2Spacing.minTouchTarget,
                      height: ChatV2Spacing.minTouchTarget,
                      child: Center(
                        child: Icon(
                          LucideIcons.x,
                          size: 18,
                          color: ChatV2Colors.textMuted(isDark),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
