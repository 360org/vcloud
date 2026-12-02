import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/models/chat_v2_message.dart';
import '../theme/chat_v2_theme.dart';

/// Thẻ hiển thị tin nhắn vị trí (Location Card) trong phòng chat.
///
/// Thiết kế theo phong cách Apple HIG / Material 3 hiện đại, hiển thị
/// tọa độ GPS sắc nét và nút bấm 1 chạm mở trực tiếp Google Maps / Apple Maps.
class ChatV2LocationCard extends StatelessWidget {
  const ChatV2LocationCard({
    super.key,
    required this.message,
    required this.isMine,
  });

  final ChatV2Message message;
  final bool isMine;

  Future<void> _openMap(BuildContext context, String url) async {
    HapticFeedback.lightImpact();
    final uri = Uri.tryParse(url);
    if (uri == null) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        final inApp = await launchUrl(uri, mode: LaunchMode.inAppBrowserView);
        if (!inApp) {
          await Clipboard.setData(ClipboardData(text: url));
          messenger.showSnackBar(
            SnackBar(
              content: Text('Đã sao chép liên kết vị trí: $url'),
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 2),
            ),
          );
        }
      }
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: url));
      messenger.showSnackBar(
        SnackBar(
          content: Text('Đã sao chép liên kết vị trí: $url'),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final loc = message.locationCoordinates;
    final lat = loc?.lat ?? 0.0;
    final lng = loc?.lng ?? 0.0;
    final mapUrl = loc?.mapUrl ?? 'https://maps.google.com/?q=$lat,$lng';

    final cardBg = isDark
        ? ChatV2Colors.surfaceDark
        : (isMine ? ChatV2Colors.surfaceSubtleLight : ChatV2Colors.surfaceLight);
    final borderColor = ChatV2Colors.border(isDark);
    final titleColor = ChatV2Colors.textPrimary(isDark);
    final subColor = ChatV2Colors.textMuted(isDark);

    return Container(
      constraints: const BoxConstraints(maxWidth: 270),
      margin: const EdgeInsets.only(top: 4, bottom: 2),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _openMap(context, mapUrl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. Header vị trí
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: ChatV2Colors.warningAmber.withValues(alpha: isDark ? 0.18 : 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        LucideIcons.mapPin,
                        color: ChatV2Colors.warningAmber,
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Vị trí được chia sẻ',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: titleColor,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${lat.toStringAsFixed(6)}, ${lng.toStringAsFixed(6)}',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              fontFeatures: const [FontFeature.tabularFigures()],
                              color: subColor,
                              letterSpacing: 0.2,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // 2. Visual Map Container
              Container(
                height: 90,
                margin: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: ChatV2Colors.surfaceSubtle(isDark),
                  border: Border.all(
                    color: ChatV2Colors.border(isDark),
                    width: 0.8,
                  ),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // Grid lines pattern
                    CustomPaint(
                      size: const Size(double.infinity, 90),
                      painter: _MapGridPainter(isDark: isDark),
                    ),
                    // Center Pin (phẳng, sắc nét, không glow)
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: ChatV2Colors.danger,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white,
                          width: 2,
                        ),
                      ),
                      child: const Icon(
                        LucideIcons.mapPin,
                        color: Colors.white,
                        size: 14,
                      ),
                    ),
                  ],
                ),
              ),

              // 3. Action Footer
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        'Mở trên Google Maps',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      LucideIcons.externalLink,
                      size: 14,
                      color: isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MapGridPainter extends CustomPainter {
  const _MapGridPainter({required this.isDark});
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..color = (isDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.05))
      ..strokeWidth = 1;

    // Draw horizontal and vertical grid lines
    const step = 20.0;
    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), linePaint);
    }
    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _MapGridPainter oldDelegate) => oldDelegate.isDark != isDark;
}
