import 'package:flutter/material.dart';
import 'package:lucide_flutter/lucide_flutter.dart';

import '../../application/chat_v2_channels_controller.dart';
import '../theme/chat_v2_theme.dart';

/// Banner hiển thị trạng thái đồng bộ / ngoại tuyến dùng chung cho List & Detail.
class ChatV2SyncStatusBanner extends StatelessWidget {
  const ChatV2SyncStatusBanner({
    super.key,
    required this.status,
    required this.isDark,
    required this.onRetry,
    this.margin = const EdgeInsets.fromLTRB(16, 0, 16, 6),
  });

  final ChatV2SyncStatus status;
  final bool isDark;
  final VoidCallback onRetry;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: ChatV2Motion.normal,
      curve: ChatV2Motion.enter,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: ChatV2Motion.fast,
        switchInCurve: ChatV2Motion.enter,
        switchOutCurve: ChatV2Motion.exit,
        child: _buildContent(),
      ),
    );
  }

  Widget _buildContent() {
    if (status == ChatV2SyncStatus.synced) {
      return const SizedBox.shrink(key: ValueKey('sync_hidden'));
    }

    if (status == ChatV2SyncStatus.connecting) {
      return Container(
        key: const ValueKey('sync_connecting'),
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 36),
        margin: margin,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: ChatV2Colors.surfaceSubtle(isDark),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: ChatV2Colors.border(isDark),
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: ChatV2Colors.textMuted(isDark),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              'Đang đồng bộ...',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: ChatV2Colors.textMuted(isDark),
              ),
            ),
          ],
        ),
      );
    }

    final String bannerText;
    final IconData bannerIcon;
    switch (status) {
      case ChatV2SyncStatus.serverTimeout:
        bannerText = 'Máy chủ phản hồi chậm — Chạm để thử lại';
        bannerIcon = LucideIcons.clock;
        break;
      case ChatV2SyncStatus.serverError:
        bannerText = 'Máy chủ tạm gián đoạn — Chạm để thử lại';
        bannerIcon = LucideIcons.serverCrash;
        break;
      case ChatV2SyncStatus.offline:
      case ChatV2SyncStatus.connecting:
      case ChatV2SyncStatus.synced:
        bannerText = 'Đang ngoại tuyến — Chạm để thử lại';
        bannerIcon = LucideIcons.alertTriangle;
        break;
    }

    return Padding(
      key: ValueKey('sync_${status.name}'),
      padding: margin,
      child: Material(
        color: ChatV2Colors.warningBg(isDark),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onRetry,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: double.infinity,
            constraints: const BoxConstraints(
              minHeight: ChatV2Spacing.minTouchTarget,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: ChatV2Colors.warningBorder(isDark),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  bannerIcon,
                  size: 14,
                  color: ChatV2Colors.warningFg(isDark),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    bannerText,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: ChatV2Colors.warningFg(isDark),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
