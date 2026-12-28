import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/api/mobile_attachment_repository.dart';
import '../../../../core/api/odoo_api_client.dart';
import '../../../../core/utils/local_attachment_cache.dart';
import '../../../../core/utils/vietnamese_text.dart';
import '../../data/models/chat_v2_channel.dart';
import '../../data/models/chat_v2_message.dart';
import '../screens/chat_v2_image_viewer_screen.dart';
import '../theme/chat_v2_theme.dart';
import 'chat_v2_attachment_viewer.dart';
import 'chat_v2_location_card.dart';
import 'chat_v2_poll_card.dart';
import 'chat_v2_video_bubble.dart';
import 'chat_v2_voice_message_player.dart';
import 'link_preview_card.dart';

final RegExp _attachmentIdPattern = RegExp(
  r'/(?:attachments|image|content)/(\d+)',
);

class ChatV2MessageItem extends StatelessWidget {
  const ChatV2MessageItem({
    super.key,
    required this.message,
    this.showSenderName = false,
    this.showAvatar = false,
    this.isGroup = false,
    this.onLongPress,
    this.onReplyTap,
    this.onReactionBadgeTap,
    this.onRetry,
    this.onDelete,
    this.onCancelUpload,
    this.onMentionTap,
    this.onImageTap,
    this.onAvatarTap,
    this.isHighlighted = false,
    this.isCskhPortal = false,
    this.searchQuery,
    this.isSearchActiveMatch = false,
  });

  final ChatV2Message message;
  final bool showSenderName;
  final bool showAvatar;
  final bool isGroup;
  final VoidCallback? onLongPress;
  final ValueChanged<String?>? onReplyTap;
  final VoidCallback? onReactionBadgeTap;
  final VoidCallback? onRetry;
  final VoidCallback? onDelete;
  final VoidCallback? onCancelUpload;
  final ValueChanged<String>? onMentionTap;
  final Function? onImageTap;
  final VoidCallback? onAvatarTap;
  final bool isHighlighted;
  final bool isCskhPortal;
  final String? searchQuery;
  final bool isSearchActiveMatch;

  static final DateFormat _timeFormatter = DateFormat('HH:mm');

  static const _authorColors = [
    Color(0xFF0284C7), // Sky blue
    Color(0xFF7C3AED), // Violet
    Color(0xFF059669), // Emerald
    Color(0xFFD97706), // Amber
    Color(0xFFDC2626), // Rose
    Color(0xFF0891B2), // Cyan
    Color(0xFFEA580C), // Orange
    Color(0xFF4F46E5), // Indigo
    Color(0xFFDB2777), // Pink
    Color(0xFF0D9488), // Teal
  ];

  static Color getAuthorColor(String name) {
    if (name.isEmpty) return _authorColors[0];
    final hash = name.codeUnits.fold(0, (acc, c) => acc + c);
    return _authorColors[hash % _authorColors.length];
  }

  String get _displayAuthorName {
    if (isCskhPortal || (isCskhPortal && ChatV2Channel.isAdminName(message.authorName))) {
      return 'Chuyên viên tư vấn';
    }
    return message.authorName;
  }

  @override
  Widget build(BuildContext context) {
    final isMine = message.isMine;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final authorColor = (isCskhPortal && !isMine)
        ? const Color(0xFF0077CD)
        : getAuthorColor(message.authorName);
    final avatarCacheSize = (28 * MediaQuery.devicePixelRatioOf(context))
        .round();
    final timeStr = message.createdAt != null
        ? _timeFormatter.format(message.createdAt!)
        : '';

    final imageAttachments = message.attachments
        .where((a) => a.isImage)
        .toList();
    final videoAttachments = message.attachments
        .where((a) => a.isVideo)
        .toList();
    if (videoAttachments.isEmpty &&
        message.isVideoFilename &&
        message.content.isNotEmpty) {
      final name = message.content.trim();
      final cached = LocalAttachmentCache.get(null, altKey: name);
      final ext = name.contains('.') ? name.split('.').last.toLowerCase() : 'mp4';
      videoAttachments.add(
        ChatV2Attachment(
          id: message.attachments.isNotEmpty
              ? message.attachments.first.id
              : '',
          name: name,
          mimetype: ext == 'mov' ? 'video/quicktime' : 'video/mp4',
          bytes: cached,
        ),
      );
    }
    final audioAttachments = message.attachments
        .where((a) => a.isAudio)
        .toList();
    if (audioAttachments.isEmpty &&
        message.isVoiceFilename &&
        message.content.isNotEmpty) {
      final name = message.content.trim();
      final cached = LocalAttachmentCache.get(null, altKey: name);
      audioAttachments.add(
        ChatV2Attachment(
          id: message.attachments.isNotEmpty
              ? message.attachments.first.id
              : '',
          name: name,
          mimetype: name.toLowerCase().endsWith('.webm')
              ? 'audio/webm'
              : (name.toLowerCase().endsWith('.wav')
                    ? 'audio/wav'
                    : 'audio/m4a'),
          bytes: cached,
        ),
      );
    }
    final docAttachments = message.attachments
        .where((a) => !a.isImage && !a.isVideo && !a.isAudio)
        .toList();
    final hasImages = imageAttachments.isNotEmpty;
    final hasVideos = videoAttachments.isNotEmpty;
    final hasAudio = audioAttachments.isNotEmpty;
    final hasDocs = docAttachments.isNotEmpty;
    final isHistoricalImage = message.isImageFilename && !hasImages;
    final hasAnyImage = hasImages || isHistoricalImage;

    final effectiveText = () {
      final textFromContent = ChatV2Message.cleanHtml(message.content);
      if (textFromContent.isNotEmpty) return textFromContent;
      if (message.rawBody != null && message.rawBody!.trim().isNotEmpty) {
        final textFromRaw = ChatV2Message.cleanHtml(message.rawBody);
        if (textFromRaw.isNotEmpty) return textFromRaw;
      }
      return '';
    }();
    final cleanContent = effectiveText;
    final isFileNameContent =
        cleanContent.isEmpty ||
        cleanContent == 'Sent attachment' ||
        cleanContent == '[Hình ảnh]' ||
        cleanContent == '[Video]' ||
        cleanContent == '[Tập tin]' ||
        cleanContent == '[Tin nhắn thoại]' ||
        cleanContent == '[Ghi âm]' ||
        imageAttachments.any((a) => a.name.trim() == cleanContent) ||
        videoAttachments.any((a) => a.name.trim() == cleanContent) ||
        audioAttachments.any((a) => a.name.trim() == cleanContent);

    final hasRealCaption = hasAnyImage && !isFileNameContent;
    final isPureImage = hasAnyImage && !hasRealCaption && !hasDocs && !hasVideos;

    final cleanLower = cleanContent.toLowerCase();
    final isCallMessage =
        cleanContent.startsWith('📞') ||
        cleanContent.startsWith('❌') ||
        cleanContent.startsWith('🚫') ||
        cleanContent.startsWith('📵') ||
        cleanLower.contains('cuộc gọi kéo dài trong') ||
        cleanLower.contains('cuộc gọi kéo dài') ||
        cleanLower.contains('kéo dài trong') ||
        cleanLower.contains('call duration') ||
        cleanLower.contains('cuộc gọi thoại') ||
        cleanLower.contains('live conference') ||
        cleanLower.contains('hội nghị trực tiếp') ||
        (cleanLower.contains('cuộc gọi') &&
            (cleanLower.contains('nhỡ') ||
                cleanLower.contains('thoại') ||
                cleanLower.contains('từ chối') ||
                cleanLower.contains('hủy')));

    final isPureText =
        cleanContent.isNotEmpty &&
        (!message.isImageFilename || hasImages) &&
        !message.isDocumentFilename &&
        !isCallMessage &&
        !hasImages &&
        !hasVideos &&
        !hasDocs &&
        !hasAudio &&
        (message.parentBody == null || message.parentBody!.trim().isEmpty);

    final timeAndStatus = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          timeStr,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: ChatV2Colors.textMuted(isDark),
          ),
        ),
        if (isMine) ...[
          const SizedBox(width: 4),
          _buildStatusIcon(message.status),
        ],
      ],
    );

    final isEmptyMessage =
        cleanContent.isEmpty &&
        !hasAnyImage &&
        !hasVideos &&
        !hasAudio &&
        !hasDocs &&
        !message.isImageFilename &&
        !message.isVideoFilename &&
        !message.isDocumentFilename &&
        !isCallMessage &&
        (message.parentBody == null || message.parentBody!.trim().isEmpty);

    if (isEmptyMessage) {
      return const SizedBox.shrink();
    }

    return GestureDetector(
      onLongPress: onLongPress,
      child: AnimatedContainer(
        duration: ChatV2Motion.slow,
        curve: ChatV2Motion.enter,
        color: isHighlighted
            ? ChatV2Colors.accent(isDark).withValues(alpha: isDark ? 0.18 : 0.12)
            : Colors.transparent,
        padding: EdgeInsets.symmetric(
          horizontal: 14,
          vertical: showSenderName ? ChatV2Spacing.xs + 2 : 2,
        ),
        child: Row(
          mainAxisAlignment: isMine
              ? MainAxisAlignment.end
              : MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (!isMine && isGroup) ...[
              if (showAvatar)
                GestureDetector(
                  onTap: onAvatarTap,
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: authorColor,
                      shape: BoxShape.circle,
                    ),
                    clipBehavior: Clip.antiAlias,
                    alignment: Alignment.center,
                    child: ClipOval(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (isCskhPortal && !isMine)
                            Image.asset(
                              'branding/cskh_logo_360.png',
                              width: 28,
                              height: 28,
                              fit: BoxFit.cover,
                            )
                          else ...[
                            Center(
                              child: Text(
                                message.authorName.isNotEmpty
                                    ? message.authorName[0].toUpperCase()
                                    : 'U',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            if (message.authorAvatar != null ||
                                (message.authorId != null && message.authorId!.isNotEmpty))
                              Builder(
                                builder: (context) {
                                  var resolvedAuthorAvatar = odooApiClient
                                      .resolveAvatarUrl(message.authorAvatar);
                                  if (resolvedAuthorAvatar == null ||
                                      resolvedAuthorAvatar.isEmpty) {
                                    final authorPid = int.tryParse(
                                      (message.authorId ?? '').trim(),
                                    );
                                    if (authorPid != null && authorPid > 0) {
                                      resolvedAuthorAvatar =
                                          odooApiClient.resolveAvatarUrl(
                                        '/api/v1/mobile/avatar/res.partner/$authorPid?field=avatar_128',
                                      );
                                    }
                                  }
                                  if (resolvedAuthorAvatar == null ||
                                      resolvedAuthorAvatar.isEmpty) {
                                    return const SizedBox.shrink();
                                  }
                                  return Image.network(
                                    resolvedAuthorAvatar,
                                    width: 28,
                                    height: 28,
                                    fit: BoxFit.cover,
                                    cacheWidth: avatarCacheSize,
                                    cacheHeight: avatarCacheSize,
                                    gaplessPlayback: true,
                                    headers: odooApiClient
                                        .headersForUrl(resolvedAuthorAvatar),
                                    frameBuilder: (
                                      context,
                                      child,
                                      frame,
                                      wasSynchronouslyLoaded,
                                    ) {
                                      if (wasSynchronouslyLoaded ||
                                          frame != null) {
                                        return ColoredBox(
                                          color: isDark
                                              ? const Color(0xFF1E293B)
                                              : Colors.white,
                                          child: SizedBox.expand(child: child),
                                        );
                                      }
                                      return const SizedBox.shrink();
                                    },
                                    errorBuilder:
                                        (context, error, stackTrace) =>
                                            const SizedBox.shrink(),
                                  );
                                },
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                )
              else
                const SizedBox(width: 28),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Column(
                crossAxisAlignment: isMine
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  (message.isPollMessage && message.poll != null)
                      ? ChatV2PollCard(
                          message: message,
                          poll: message.poll!,
                          isMine: isMine,
                          timeStr: timeStr,
                        )
                      : (message.isLocationMessage &&
                            message.locationCoordinates != null)
                      ? Column(
                          crossAxisAlignment: isMine
                              ? CrossAxisAlignment.end
                              : CrossAxisAlignment.start,
                          children: [
                            if (!isMine && showSenderName) ...[
                              Text(
                                _displayAuthorName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: authorColor,
                                ),
                              ),
                              const SizedBox(height: 3),
                            ],
                            ChatV2LocationCard(
                              message: message,
                              isMine: isMine,
                            ),
                            const SizedBox(height: 2),
                            timeAndStatus,
                          ],
                        )
                      : isPureImage
                      ? _buildPureImageBubble(
                          context,
                          imageAttachments,
                          isMine,
                          timeStr,
                        )
                      : Container(
                          constraints: BoxConstraints(
                            maxWidth: math.min(
                              MediaQuery.of(context).size.width * 0.72,
                              480.0,
                            ),
                          ),
                          decoration: BoxDecoration(
                            color: isMine
                                ? ChatV2Colors.outgoingBubble(isDark)
                                : ChatV2Colors.incomingBubble(isDark),
                            border: isMine || isDark || hasAnyImage || hasVideos
                                ? null
                                : Border.all(
                                    color: ChatV2Colors.border(isDark),
                                    width: 0.8,
                                  ),
                            borderRadius: BorderRadius.only(
                              topLeft: const Radius.circular(16),
                              topRight: const Radius.circular(16),
                              bottomLeft: Radius.circular(isMine ? 16 : 4),
                              bottomRight: Radius.circular(isMine ? 4 : 16),
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(
                                  alpha: isDark ? 0.2 : 0.04,
                                ),
                                blurRadius: 3,
                                offset: const Offset(0, 1),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.only(
                              topLeft: const Radius.circular(16),
                              topRight: const Radius.circular(16),
                              bottomLeft: Radius.circular(isMine ? 16 : 4),
                              bottomRight: Radius.circular(isMine ? 4 : 16),
                            ),
                            child: Padding(
                              padding: (hasAnyImage || hasVideos)
                                  ? EdgeInsets.zero
                                  : const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                              child: isPureText
                                  ? _buildPureTextContent(
                                      context: context,
                                      cleanContent: cleanContent,
                                      isMine: isMine,
                                      isDark: isDark,
                                      showSenderName: showSenderName,
                                      authorColor: authorColor,
                                      timeAndStatus: timeAndStatus,
                                    )
                                  : IntrinsicWidth(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (!isMine && showSenderName) ...[
                                            Padding(
                                              padding: (hasAnyImage || hasVideos)
                                                  ? const EdgeInsets.only(
                                                      left: 12,
                                                      top: 8,
                                                      right: 12,
                                                      bottom: 4,
                                                    )
                                                  : EdgeInsets.zero,
                                              child: Text(
                                                _displayAuthorName,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w700,
                                                  color: authorColor,
                                                ),
                                              ),
                                            ),
                                            if (!hasAnyImage && !hasVideos)
                                              const SizedBox(height: 3),
                                          ],
                                  // 0. Render Reply Quote Card if this message is a reply
                                  if (ChatV2Message.formatReplyPreviewBody(message.parentBody).isNotEmpty)
                                    _buildReplyQuoteCard(
                                      context,
                                      isMine,
                                      isDark,
                                    ),
                                  // 1. Render Audio Attachments
                                  if (hasAudio)
                                    for (final att in audioAttachments) ...[
                                      ChatV2VoiceMessagePlayer(
                                        attachment: att,
                                        isMine: isMine,
                                      ),
                                      if (audioAttachments.length > 1 ||
                                          hasVideos ||
                                          hasImages ||
                                          hasDocs)
                                        const SizedBox(height: 2),
                                    ],

                                  // 1.5. Render Video Attachments
                                  if (hasVideos)
                                    for (final att in videoAttachments) ...[
                                      ChatV2VideoBubble(
                                        attachment: att,
                                        isMine: isMine,
                                      ),
                                      if (videoAttachments.length > 1 ||
                                          hasImages ||
                                          hasDocs)
                                        const SizedBox(height: 2),
                                    ],

                                  // 2. Render actual image attachments with caption
                                  if (hasImages) ...[
                                    for (int i = 0; i < imageAttachments.length; i++) ...[
                                      _buildImageAttachment(
                                        context,
                                        imageAttachments[i],
                                        isMine,
                                        allImages: imageAttachments,
                                        initialIndex: i,
                                      ),
                                      if (imageAttachments.length > 1)
                                        const SizedBox(height: 2),
                                    ],
                                  ] else if (message.isImageFilename) ...[
                                    // 2. Render image filename card for historical messages
                                    _buildImageFilenameCard(context, isMine),
                                  ],
                                  // 4. Render actual document attachments
                                  if (hasDocs) ...[
                                    Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        for (final att in docAttachments) ...[
                                          _buildDocumentAttachment(
                                            context,
                                            att,
                                            isMine,
                                          ),
                                          const SizedBox(height: 4),
                                        ],
                                      ],
                                    ),
                                  ] else if (message.isDocumentFilename) ...[
                                    // 4. Render document filename card
                                    _buildDocumentFilenameCard(context, isMine),
                                  ],
                                  // 5. Render message text & time
                                  if (isCallMessage) ...[
                                    _buildCallMessageCard(
                                      context,
                                      isMine,
                                      isDark,
                                      timeStr,
                                      timeAndStatus,
                                    ),
                                  ] else ...[
                                    if (cleanContent.isNotEmpty &&
                                        !message.isImageFilename &&
                                        !message.isDocumentFilename &&
                                        (!hasImages || !isFileNameContent) &&
                                        (!hasVideos || !isFileNameContent) &&
                                        (!hasAudio || !isFileNameContent))
                                      Padding(
                                        padding: (hasAnyImage || hasVideos || hasAudio)
                                            ? const EdgeInsets.only(
                                                top: 4,
                                                left: 12,
                                                right: 12,
                                                bottom: 4,
                                              )
                                            : EdgeInsets.zero,
                                        child: Column(
                                          crossAxisAlignment: isMine
                                              ? CrossAxisAlignment.end
                                              : CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            _buildParsedMessageText(
                                              context: context,
                                              rawText: cleanContent,
                                              isMine: isMine,
                                              isDark: isDark,
                                              textColor: ChatV2Colors.textPrimary(isDark),
                                            ),
                                            if (message.ticketLinkInfo != null) ...[
                                              const SizedBox(height: 4),
                                              _buildTicketBadgeCard(
                                                context,
                                                message.ticketLinkInfo!,
                                                isMine,
                                                isDark,
                                              ),
                                            ],
                                            if (extractFirstPreviewUrl(cleanContent) != null)
                                              LinkPreviewCard(
                                                url: extractFirstPreviewUrl(cleanContent)!,
                                                isMine: isMine,
                                              ),
                                          ],
                                        ),
                                      ),
                                    Align(
                                      alignment: Alignment.centerRight,
                                      child: Padding(
                                        padding: (hasAnyImage || hasVideos)
                                            ? const EdgeInsets.only(
                                                bottom: 6,
                                                right: 10,
                                                left: 10,
                                              )
                                            : const EdgeInsets.only(top: 3),
                                        child: timeAndStatus,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  if (message.reactions.isNotEmpty)
                    _buildReactionBadges(context, isMine),
                  if (message.status == 'error' && !isPureImage)
                    _buildErrorActions(context, isMine),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorActions(BuildContext context, bool isMine) {
    return Padding(
      padding: const EdgeInsets.only(top: 4, left: 4, right: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: isMine ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: [
          const Icon(LucideIcons.alertCircle, color: Colors.redAccent, size: 12),
          const SizedBox(width: 4),
          const Text(
            'Lỗi gửi',
            style: TextStyle(color: Colors.redAccent, fontSize: 11, fontWeight: FontWeight.w500),
          ),
          if (onRetry != null) ...[
            const SizedBox(width: 8),
            GestureDetector(
              onTap: onRetry,
              child: Text(
                'Thử lại',
                style: TextStyle(
                  color: ChatV2Colors.accent(Theme.of(context).brightness == Brightness.dark),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ],
          if (onDelete != null) ...[
            const SizedBox(width: 8),
            GestureDetector(
              onTap: onDelete,
              child: const Text(
                'Xóa',
                style: TextStyle(
                  color: Color(0xFFE11D48),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPureImageBubble(
    BuildContext context,
    List<ChatV2Attachment> imageAttachments,
    bool isMine,
    String timeStr,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final maxBubbleWidth = math.min(
      MediaQuery.of(context).size.width * 0.72,
      320.0,
    );

    return Container(
      constraints: BoxConstraints(
        minWidth: 140.0,
        maxWidth: maxBubbleWidth,
        maxHeight: 380.0,
      ),
      decoration: BoxDecoration(
        color: Colors.transparent,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(18),
          topRight: const Radius.circular(18),
          bottomLeft: Radius.circular(isMine ? 18 : 4),
          bottomRight: Radius.circular(isMine ? 4 : 18),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.08),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(18),
          topRight: const Radius.circular(18),
          bottomLeft: Radius.circular(isMine ? 18 : 4),
          bottomRight: Radius.circular(isMine ? 4 : 18),
        ),
        child: Stack(
          alignment: Alignment.bottomRight,
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (imageAttachments.isNotEmpty)
                  _buildImageGalleryGrid(
                    context,
                    imageAttachments,
                    isMine,
                    singleImageOverlay: imageAttachments.length == 1
                        ? Positioned(
                            right: 8,
                            bottom: 8,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7.5,
                                vertical: 3.5,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.6),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    timeStr,
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  ),
                                  if (isMine) ...[
                                    const SizedBox(width: 4),
                                    _buildStatusIcon(message.status, iconSize: 11),
                                  ],
                                ],
                              ),
                            ),
                          )
                        : null,
                    fallbackTimeRow: imageAttachments.length == 1
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                timeStr,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  color: ChatV2Colors.textMuted(isDark),
                                ),
                              ),
                              if (isMine) ...[
                                const SizedBox(width: 4),
                                _buildStatusIcon(message.status),
                              ],
                            ],
                          )
                        : null,
                  )
                else if (message.isImageFilename)
                  _buildImageFilenameCard(context, isMine),
              ],
            ),
            if (message.status == 'pending')
              Positioned.fill(
                child: Container(
                  color: Colors.black.withValues(alpha: 0.35),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.25),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                value: (message.uploadProgress != null &&
                                        message.uploadProgress! > 0)
                                    ? message.uploadProgress!.clamp(0.0, 1.0)
                                    : null,
                                strokeWidth: 2,
                                color: const Color(0xFF00C83A),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              (message.uploadProgress != null &&
                                      message.uploadProgress! > 0)
                                  ? 'Đang tải lên ${(message.uploadProgress! * 100).round()}%...'
                                  : 'Đang tải lên...',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (onCancelUpload != null) ...[
                              const SizedBox(width: 8),
                              InkWell(
                                onTap: onCancelUpload,
                                child: const Icon(
                                  LucideIcons.x,
                                  color: Colors.white70,
                                  size: 15,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (message.status == 'error')
              Positioned.fill(
                child: Container(
                  color: Colors.black.withValues(alpha: 0.65),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.redAccent.withValues(alpha: 0.85),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(LucideIcons.alertCircle, color: Colors.white, size: 14),
                                SizedBox(width: 4),
                                Text(
                                  'Lỗi gửi ảnh',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            alignment: WrapAlignment.center,
                            children: [
                              if (onRetry != null)
                                GestureDetector(
                                  onTap: onRetry,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF00C83A),
                                      borderRadius: BorderRadius.circular(16),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(alpha: 0.2),
                                          blurRadius: 4,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(LucideIcons.refreshCw, color: Colors.white, size: 12),
                                        SizedBox(width: 4),
                                        Text(
                                          'Thử lại',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              if (onDelete != null)
                                GestureDetector(
                                  onTap: onDelete,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFE11D48),
                                      borderRadius: BorderRadius.circular(16),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(alpha: 0.2),
                                          blurRadius: 4,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                                    ),
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(LucideIcons.trash2, color: Colors.white, size: 12),
                                        SizedBox(width: 4),
                                        Text(
                                          'Xóa',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (imageAttachments.length != 1)
              Positioned(
                right: 8,
                bottom: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7.5,
                    vertical: 3.5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        timeStr,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                      if (isMine) ...[
                        const SizedBox(width: 4),
                        _buildStatusIcon(message.status, iconSize: 11),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildCallMessageCard(
    BuildContext context,
    bool isMine,
    bool isDark,
    String timeStr,
    Widget timeAndStatus,
  ) {
    final raw = message.content.trim();
    final rawLower = raw.toLowerCase();
    final isMissed = rawLower.contains('nhỡ') || raw.startsWith('❌');
    final isConnected = (rawLower.contains('cuộc gọi thoại') ||
            raw.startsWith('📞') ||
            rawLower.contains('cuộc gọi kéo dài') ||
            rawLower.contains('kéo dài trong') ||
            rawLower.contains('call duration') ||
            rawLower.contains('live conference') ||
            rawLower.contains('hội nghị trực tiếp')) &&
        !isMissed;
    final isRejected = rawLower.contains('từ chối') || raw.startsWith('🚫');
    final isCancelled = rawLower.contains('hủy') || raw.startsWith('📵');
    final isAlertRed = !isMine && (isMissed || isRejected || isCancelled);

    String title = isMine ? 'Cuộc gọi đi' : 'Cuộc gọi đến';
    String subtitle = raw;
    IconData icon = isMine
        ? LucideIcons.phoneOutgoing
        : LucideIcons.phoneIncoming;
    Color iconColor = const Color(0xFF10B981);
    Color iconBg = const Color(0xFF10B981).withValues(alpha: 0.15);

    if (isMissed) {
      title = isMine ? 'Cuộc gọi nhỡ đi' : 'Cuộc gọi nhỡ';
      icon = isMine ? LucideIcons.phoneOutgoing : LucideIcons.phoneMissed;
      iconColor = isAlertRed
          ? const Color(0xFFEF4444)
          : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B));
      iconBg = isAlertRed
          ? const Color(0xFFEF4444).withValues(alpha: 0.15)
          : (isDark ? Colors.white10 : const Color(0xFFF1F5F9));
      subtitle = isMine
          ? 'Không có phản hồi'
          : (raw.replaceAll('❌', '').trim().isEmpty
                ? 'Cuộc gọi nhỡ'
                : raw.replaceAll('❌', '').trim());
    } else if (isConnected) {
      title = isMine ? 'Cuộc gọi đi' : 'Cuộc gọi đến';
      icon = isMine ? LucideIcons.phoneOutgoing : LucideIcons.phoneIncoming;
      iconColor = const Color(0xFF10B981);
      iconBg = const Color(0xFF10B981).withValues(alpha: 0.15);
      subtitle = raw.replaceAll('📞', '').trim();
    } else if (isRejected) {
      title = isMine ? 'Cuộc gọi bị từ chối' : 'Đã từ chối cuộc gọi';
      icon = LucideIcons.phoneOff;
      iconColor = isAlertRed
          ? const Color(0xFFEF4444)
          : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B));
      iconBg = isAlertRed
          ? const Color(0xFFEF4444).withValues(alpha: 0.15)
          : (isDark ? Colors.white10 : const Color(0xFFF1F5F9));
      subtitle = isMine ? 'Đối phương bận' : 'Bạn đã từ chối';
    } else if (isCancelled) {
      title = isMine ? 'Cuộc gọi đã hủy' : 'Cuộc gọi nhỡ';
      icon = isMine ? LucideIcons.phoneOff : LucideIcons.phoneMissed;
      iconColor = isAlertRed
          ? const Color(0xFFEF4444)
          : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B));
      iconBg = isAlertRed
          ? const Color(0xFFEF4444).withValues(alpha: 0.15)
          : (isDark ? Colors.white10 : const Color(0xFFF1F5F9));
      subtitle = isMine ? 'Đã hủy cuộc gọi' : 'Cuộc gọi nhỡ';
    }

    return Container(
      constraints: const BoxConstraints(minWidth: 200, maxWidth: 280),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: iconBg,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: iconColor, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: isAlertRed
                            ? const Color(0xFFEF4444)
                            : (isDark ? Colors.white : const Color(0xFF1E293B)),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: isAlertRed
                            ? FontWeight.w500
                            : FontWeight.w400,
                        color: isAlertRed
                            ? (isDark
                                  ? const Color(0xFFFCA5A5)
                                  : const Color(
                                      0xFFDC2626,
                                    ).withValues(alpha: 0.85))
                            : (isDark
                                  ? Colors.white60
                                  : const Color(0xFF64748B)),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Align(alignment: Alignment.centerRight, child: timeAndStatus),
        ],
      ),
    );
  }

  Widget _buildImageAttachment(
    BuildContext context,
    ChatV2Attachment att,
    bool isMine, {
    double? width,
    double? height,
    BoxFit fit = BoxFit.contain,
    List<ChatV2Attachment>? allImages,
    int initialIndex = 0,
    Widget? imageOverlay,
    Widget? fallbackTimeRow,
  }) {
    final fullUrl = att.resolveFullUrl(odooApiClient.absoluteUrl(''));
    final cleanText = ChatV2Message.cleanHtml(message.content).trim();
    final rawText = message.rawBody != null ? ChatV2Message.cleanHtml(message.rawBody!).trim() : '';
    final hasCaption = cleanText.isNotEmpty || rawText.isNotEmpty;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fallbackCard = _buildSimpleFilenameCard(context, isMine, att.name, attachment: att);
    final Widget resolvedFallback = hasCaption
        ? fallbackCard
        : Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            decoration: BoxDecoration(
              color: isMine
                  ? ChatV2Colors.outgoingBubble(isDark)
                  : ChatV2Colors.incomingBubble(isDark),
              borderRadius: BorderRadius.circular(14),
              border: isMine
                  ? null
                  : Border.all(color: ChatV2Colors.border(isDark)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                fallbackCard,
                if (fallbackTimeRow != null) ...[
                  const SizedBox(height: 4),
                  fallbackTimeRow,
                ],
              ],
            ),
          );
    final uniqueAttKey = att.id.isNotEmpty
        ? att.id
        : (att.url?.isNotEmpty == true ? att.url! : 'idx_$initialIndex');
    final heroTag = 'chat_v2_img_${message.id}_$uniqueAttKey';

    final imageWidget = ChatV2AttachmentImage(
      attachment: att,
      heroTag: heroTag,
      fallback: resolvedFallback,
      width: width,
      height: height,
      fit: fit,
      imageOverlay: imageOverlay,
      onTap: () {
        if (onImageTap != null) {
          final cb = onImageTap!;
          if (cb is void Function(ChatV2Attachment, String, int, List<ChatV2Attachment>?, String?)) {
            cb(att, heroTag, initialIndex, allImages, message.id);
          } else if (cb is void Function(ChatV2Attachment, String)) {
            cb(att, heroTag);
          } else {
            try {
              (cb as dynamic)(
                att,
                heroTag,
                initialIndex,
                allImages,
                message.id,
              );
            } catch (_) {
              (cb as dynamic)(att, heroTag);
            }
          }
          return;
        }
        Navigator.of(context).push(
          ChatV2ImageViewerScreen.route(
            images: allImages,
            initialIndex: initialIndex,
            imageUrl: fullUrl,
            title: '',
            bytes: att.bytes,
            attachmentId: att.id,
            heroTag: heroTag,
          ),
        );
      },
    );

    if (hasCaption) {
      return Container(
        constraints: const BoxConstraints(
          maxHeight: 240,
          maxWidth: 280,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: imageWidget,
        ),
      );
    }

    return imageWidget;
  }

  Widget _buildImageGalleryGrid(
    BuildContext context,
    List<ChatV2Attachment> attachments,
    bool isMine, {
    Widget? singleImageOverlay,
    Widget? fallbackTimeRow,
  }) {
    if (attachments.isEmpty) return const SizedBox.shrink();
    if (attachments.length == 1) {
      return _buildImageAttachment(
        context,
        attachments.first,
        isMine,
        fit: BoxFit.contain,
        allImages: attachments,
        initialIndex: 0,
        imageOverlay: singleImageOverlay,
        fallbackTimeRow: fallbackTimeRow,
      );
    }

    final total = attachments.length;
    if (total == 2) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildImageAttachment(context, attachments[0], isMine, width: 142, height: 142, fit: BoxFit.cover, allImages: attachments, initialIndex: 0),
          const SizedBox(width: 2),
          _buildImageAttachment(context, attachments[1], isMine, width: 142, height: 142, fit: BoxFit.cover, allImages: attachments, initialIndex: 1),
        ],
      );
    }

    if (total == 3) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildImageAttachment(context, attachments[0], isMine, width: 286, height: 140, fit: BoxFit.cover, allImages: attachments, initialIndex: 0),
          const SizedBox(height: 2),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildImageAttachment(context, attachments[1], isMine, width: 142, height: 110, fit: BoxFit.cover, allImages: attachments, initialIndex: 1),
              const SizedBox(width: 2),
              _buildImageAttachment(context, attachments[2], isMine, width: 142, height: 110, fit: BoxFit.cover, allImages: attachments, initialIndex: 2),
            ],
          ),
        ],
      );
    }

    if (total == 4) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildImageAttachment(context, attachments[0], isMine, width: 142, height: 142, fit: BoxFit.cover, allImages: attachments, initialIndex: 0),
              const SizedBox(width: 2),
              _buildImageAttachment(context, attachments[1], isMine, width: 142, height: 142, fit: BoxFit.cover, allImages: attachments, initialIndex: 1),
            ],
          ),
          const SizedBox(height: 2),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildImageAttachment(context, attachments[2], isMine, width: 142, height: 142, fit: BoxFit.cover, allImages: attachments, initialIndex: 2),
              const SizedBox(width: 2),
              _buildImageAttachment(context, attachments[3], isMine, width: 142, height: 142, fit: BoxFit.cover, allImages: attachments, initialIndex: 3),
            ],
          ),
        ],
      );
    }

    // 5 đến 9 ảnh: Wrap 3 cột
    return SizedBox(
      width: 286,
      child: Wrap(
        spacing: 2,
        runSpacing: 2,
        children: [
          for (int i = 0; i < attachments.length; i++)
            _buildImageAttachment(
              context,
              attachments[i],
              isMine,
              width: 93,
              height: 93,
              fit: BoxFit.cover,
              allImages: attachments,
              initialIndex: i,
            ),
        ],
      ),
    );
  }

  Widget _buildSimpleFilenameCard(
    BuildContext context,
    bool isMine,
    String fileName, {
    ChatV2Attachment? attachment,
  }) {
    return _buildFileAttachmentCard(
      context: context,
      isMine: isMine,
      filename: fileName,
      fileSize: attachment?.fileSize,
      downloadUrl: attachment?.downloadUrl ?? attachment?.url,
      directBytes: attachment?.bytes,
      attachmentId: attachment != null && attachment.id.isNotEmpty
          ? int.tryParse(attachment.id)
          : null,
      accessToken: attachment?.accessToken,
      attachment: attachment,
      isImage: true,
    );
  }

  Widget _buildReplyQuoteCard(BuildContext context, bool isMine, bool isDark) {
    final rawAuthor = message.parentAuthorName?.trim() ?? '';
    final isInvalidAuthor = rawAuthor.isEmpty ||
        rawAuthor == 'Tin nhắn' ||
        rawAuthor == 'Tin nhắn mới' ||
        rawAuthor == 'Message';
    final hasAuthor = !isInvalidAuthor;
    final author = hasAuthor ? rawAuthor : '';
    final rawBody = message.parentBody?.trim() ?? '';
    final body = ChatV2Message.formatReplyPreviewBody(rawBody);

    if (body.isEmpty || body == '...') {
      return const SizedBox.shrink();
    }

    final barColor = isMine
        ? (isDark ? const Color(0xFF00C83A) : const Color(0xFF00A82D))
        : (isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB));

    final bgColor = isDark
        ? Colors.black.withValues(alpha: 0.25)
        : Colors.black.withValues(alpha: 0.05);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        final pId = message.parentId;
        if (pId != null && pId.isNotEmpty && pId != 'quote') {
          if (onReplyTap != null) {
            onReplyTap!(pId);
          }
        } else {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Không tìm thấy thông tin tin nhắn gốc'),
              duration: Duration(seconds: 1),
            ),
          );
        }
      },
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(8),
          border: Border(left: BorderSide(color: barColor, width: 3.5)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasAuthor) ...[
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(LucideIcons.reply, size: 11, color: barColor),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      author,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: barColor,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
            ],
            Text(
              body,
              style: TextStyle(
                fontSize: 13,
                color: isDark
                    ? const Color(0xFFCBD5E1)
                    : const Color(0xFF475569),
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildImageFilenameCard(BuildContext context, bool isMine) {
    final cleanName = message.content.trim();
    final memoryBytes =
        ChatV2AttachmentImage.imageCache[cleanName] ??
        ChatV2AttachmentImage.imageCache[message.id] ??
        LocalAttachmentCache.get(null, altKey: cleanName);

    if (memoryBytes != null && memoryBytes.isNotEmpty) {
      return _buildImageAttachment(
        context,
        ChatV2Attachment(
          id: message.id,
          name: cleanName,
          bytes: memoryBytes,
          mimetype: 'image/jpeg',
        ),
        isMine,
      );
    }

    return _buildSimpleFilenameCard(context, isMine, cleanName);
  }

  Widget _buildDocumentAttachment(
    BuildContext context,
    ChatV2Attachment att,
    bool isMine,
  ) {
    return _buildFileAttachmentCard(
      context: context,
      isMine: isMine,
      filename: att.name,
      fileSize: att.fileSize,
      downloadUrl: att.downloadUrl ?? att.url,
      directBytes: att.bytes,
      attachmentId: att.id.isNotEmpty ? int.tryParse(att.id) : null,
      accessToken: att.accessToken,
      attachment: att,
      isImage: false,
    );
  }

  Widget _buildDocumentFilenameCard(BuildContext context, bool isMine) {
    final cleanName = message.content.trim();
    final matchedAtt = message.attachments.firstWhere(
      (a) => a.name.trim() == cleanName || a.id == cleanName,
      orElse: () => message.attachments.isNotEmpty
          ? message.attachments.first
          : const ChatV2Attachment(id: '', name: ''),
    );
    final fileSize = matchedAtt.fileSize;
    final downloadUrl = matchedAtt.downloadUrl ?? matchedAtt.url;
    final directBytes = matchedAtt.bytes;

    return _buildFileAttachmentCard(
      context: context,
      isMine: isMine,
      filename: cleanName,
      fileSize: fileSize,
      downloadUrl: downloadUrl,
      directBytes: directBytes,
      attachmentId: matchedAtt.id.isNotEmpty ? int.tryParse(matchedAtt.id) : null,
      accessToken: matchedAtt.accessToken,
      attachment: matchedAtt.id.isNotEmpty ? matchedAtt : null,
      isImage: false,
    );
  }

  /// Thẻ tệp tin chuẩn Zalo (Flat, Borderless, Folded Corner Page Icon)
  Widget _buildFileAttachmentCard({
    required BuildContext context,
    required bool isMine,
    required String filename,
    int? fileSize,
    String? downloadUrl,
    Uint8List? directBytes,
    int? attachmentId,
    String? accessToken,
    ChatV2Attachment? attachment,
    required bool isImage,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cleanName = filename.trim();
    final ext = cleanName.contains('.')
        ? cleanName.split('.').last.toUpperCase()
        : (isImage ? 'PNG' : 'FILE');

    final fileColor = _getFileAccentColor(ext);

    final cachedBytes =
        directBytes ??
        (isImage ? ChatV2AttachmentImage.imageCache[cleanName] : null) ??
        LocalAttachmentCache.get(null, altKey: cleanName);

    final resolvedSize = fileSize ?? cachedBytes?.lengthInBytes;
    final sizeStr = resolvedSize != null ? _formatFileSize(resolvedSize) : null;
    final isUploadingPending = message.status == 'pending';
    final progressPct = (message.uploadProgress != null && message.uploadProgress! > 0)
        ? (message.uploadProgress!.clamp(0.0, 1.0) * 100).round()
        : null;
    final metaText = isUploadingPending
        ? (progressPct != null
            ? '${sizeStr != null ? '$sizeStr • ' : ''}Đang tải lên $progressPct%...'
            : '${sizeStr != null ? '$sizeStr • ' : ''}Đang tải lên...')
        : (sizeStr != null
            ? '$sizeStr • Nhấn để xem trước'
            : (isImage ? 'Hình ảnh • $ext' : 'Tài liệu • $ext'));

    final titleColor = isDark
        ? const Color(0xFFE9EDEF)
        : const Color(0xFF111B21);
    final subtitleColor = isDark
        ? const Color(0xFF8696A0)
        : const Color(0xFF667781);

    return InkWell(
      onTap: () async {
        // Ưu tiên 1: Lấy attachmentId từ param hoặc object attachment được truyền vào trực tiếp
        int? resolvedAttachmentId = attachmentId ??
            (attachment != null && attachment.id.isNotEmpty ? int.tryParse(attachment.id) : null);

        // Ưu tiên 2: Khớp attachment tương ứng trong message.attachments theo tên
        if (resolvedAttachmentId == null || resolvedAttachmentId <= 0) {
          final matched = message.attachments.firstWhere(
            (a) => a.name.trim() == cleanName || a.id == cleanName,
            orElse: () => const ChatV2Attachment(id: '', name: ''),
          );
          if (matched.id.isNotEmpty) {
            resolvedAttachmentId = int.tryParse(matched.id);
          }
        }

        // Ưu tiên 3: Trích xuất id từ downloadUrl nếu có
        if (resolvedAttachmentId == null &&
            downloadUrl != null &&
            downloadUrl.isNotEmpty) {
          final match = RegExp(
            r'/(?:attachments|image|content)/(\d+)',
          ).firstMatch(downloadUrl);
          if (match != null) {
            resolvedAttachmentId = int.tryParse(match.group(1)!);
          }
        }

        // Fallback an toàn: Chỉ lấy first nếu danh sách CHỈ CÓ 1 phần tử
        if (resolvedAttachmentId == null && message.attachments.length == 1) {
          resolvedAttachmentId = int.tryParse(message.attachments.first.id);
        }

        // Chuẩn hóa downloadUrl hợp lệ
        String? resolvedDownloadUrl = downloadUrl ?? attachment?.downloadUrl ?? attachment?.url;
        if (resolvedDownloadUrl != null &&
            !resolvedDownloadUrl.startsWith('http://') &&
            !resolvedDownloadUrl.startsWith('https://') &&
            !resolvedDownloadUrl.startsWith('/')) {
          resolvedDownloadUrl = null;
        }

        if (resolvedDownloadUrl == null &&
            resolvedAttachmentId != null &&
            resolvedAttachmentId > 0) {
          resolvedDownloadUrl =
              '/api/v1/mobile/attachments/$resolvedAttachmentId/download';
        }

        // Lấy đúng access_token của attachment đó
        String? attToken = accessToken ?? attachment?.accessToken;
        if (attToken == null && resolvedAttachmentId != null) {
          final matched = message.attachments.firstWhere(
            (a) => int.tryParse(a.id) == resolvedAttachmentId,
            orElse: () => const ChatV2Attachment(id: '', name: ''),
          );
          if (matched.accessToken != null && matched.accessToken!.isNotEmpty) {
            attToken = matched.accessToken;
          }
        }
        if (attToken == null && message.attachments.length == 1) {
          attToken = message.attachments.first.accessToken;
        }

        final isZaloMsg = message.authorName.toLowerCase().contains('zalo') ||
            cleanName.toLowerCase().startsWith('pic ') ||
            cleanName.toLowerCase().startsWith('pic_') ||
            cleanName.toLowerCase().contains('zalo');

        await ChatV2AttachmentViewer.open(
          context: context,
          filename: cleanName,
          attachmentId: resolvedAttachmentId,
          downloadUrl: resolvedDownloadUrl,
          accessToken: attToken,
          directBytes: cachedBytes,
          isZalo: isZaloMsg,
        );
      },
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 255,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Icon tài liệu gấp góc Zalo sắc nét
            FoldedPageIcon(ext: ext, color: fileColor, width: 36, height: 44),
            const SizedBox(width: 10),

            // Tiêu đề tệp và Phụ đề dung lượng
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    cleanName,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: titleColor,
                      height: 1.25,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      const Icon(
                        LucideIcons.clock,
                        size: 12,
                        color: Color(0xFF2563EB),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          metaText,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w400,
                            color: subtitleColor,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),

            // Nút tải về hoặc nút hủy khi đang tải lên
            if (isUploadingPending)
              Tooltip(
                message: 'Hủy tải lên',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onCancelUpload,
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: const Color(0xFFEF4444).withValues(alpha: 0.45),
                        width: 1.0,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            value: (message.uploadProgress != null &&
                                    message.uploadProgress! > 0)
                                ? message.uploadProgress!.clamp(0.0, 1.0)
                                : null,
                            strokeWidth: 2,
                            color: const Color(0xFF00C83A),
                          ),
                        ),
                        if (onCancelUpload != null)
                          const Icon(
                            LucideIcons.x,
                            size: 12,
                            color: Color(0xFFEF4444),
                          ),
                      ],
                    ),
                  ),
                ),
              )
            else
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: isDark
                        ? Colors.white24
                        : const Color(0xFF64748B).withValues(alpha: 0.35),
                    width: 1.0,
                  ),
                ),
                alignment: Alignment.center,
                child: Icon(
                  LucideIcons.download,
                  size: 15,
                  color: isDark ? Colors.white70 : const Color(0xFF475569),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Color _getFileAccentColor(String ext) {
    switch (ext.toUpperCase()) {
      case 'PDF':
        return const Color(0xFFEF4444); // Đỏ Zalo
      case 'DOC':
      case 'DOCX':
        return const Color(0xFF2563EB); // Xanh Zalo
      case 'XLS':
      case 'XLSX':
      case 'CSV':
        return const Color(0xFF10B981); // Xanh lá Zalo
      case 'PPT':
      case 'PPTX':
        return const Color(0xFFF97316); // Cam Zalo
      case 'ZIP':
      case 'RAR':
      case '7Z':
      case 'TAR':
      case 'GZ':
        return const Color(0xFF8B5CF6); // Tím Zalo
      case 'PNG':
      case 'JPG':
      case 'JPEG':
      case 'WEBP':
      case 'GIF':
      case 'SVG':
        return const Color(0xFF059669); // Xanh mint
      case 'TXT':
      case 'LOG':
      case 'JSON':
      case 'XML':
      default:
        return const Color(0xFFF59E0B); // Vàng Zalo
    }
  }

  String _formatFileSize(int bytes) {
    if (bytes <= 0) return 'Tài liệu';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Widget _buildStatusIcon(String status, {double iconSize = 13}) {
    switch (status) {
      case 'pending':
        return SizedBox(
          width: iconSize,
          height: iconSize,
          child: const CircularProgressIndicator(
            strokeWidth: 1.5,
            color: Color(0xFF8696A0),
          ),
        );
      case 'read':
        return Icon(
          LucideIcons.checkCheck,
          size: iconSize,
          color: const Color(0xFF53BDEB),
        );
      case 'error':
        return Icon(
          LucideIcons.alertCircle,
          size: iconSize,
          color: Colors.redAccent,
        );
      case 'sent':
      default:
        return Icon(
          LucideIcons.check,
          size: iconSize,
          color: const Color(0xFF8696A0),
        );
    }
  }

  /// Trích xuất URL đầu tiên đủ điều kiện để hiển thị Rich Link Preview trong Chat V2.
  /// Bỏ qua các URL quá dài (>2000 ký tự) hoặc scheme không phải http/https.
  static String? extractFirstPreviewUrl(String rawText) {
    if (rawText.length > 2000) return null;
    final urlRegex = RegExp(
      r'(?:https?:\/\/|www\.)[^\s<]+|\b(?:[a-zA-Z0-9-]{1,63}\.)+(?:com|vn|org|net|edu|gov|io|ai|dev|co|info|biz|me|app)(?:\/[^\s<]*)?',
      caseSensitive: false,
    );
    for (final match in urlRegex.allMatches(rawText)) {
      if (match.start > 0 && rawText[match.start - 1] == '@') {
        // Đây là email address (VD: user@domain.com) -> bỏ qua
        continue;
      }
      var rawLink = rawText.substring(match.start, match.end);
      final punctRegex = RegExp(r'[.,!?:;)"\x27\]]+$');
      final punctMatch = punctRegex.firstMatch(rawLink);
      if (punctMatch != null) {
        rawLink = rawLink.substring(0, rawLink.length - punctMatch.group(0)!.length);
      }
      var targetUrl = rawLink.trim();
      if (!targetUrl.contains('://')) {
        targetUrl = 'https://$targetUrl';
      }

      final uri = Uri.tryParse(targetUrl);
      if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
        continue;
      }

      return targetUrl;
    }
    return null;
  }

  Widget _buildPureTextContent({
    required BuildContext context,
    required String cleanContent,
    required bool isMine,
    required bool isDark,
    required bool showSenderName,
    required Color authorColor,
    required Widget timeAndStatus,
  }) {
    final textWidget = _buildParsedMessageText(
      context: context,
      rawText: cleanContent,
      isMine: isMine,
      isDark: isDark,
      textColor: isDark ? const Color(0xFFE9EDEF) : const Color(0xFF111B21),
    );

    final textWrap = Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.end,
      spacing: 8,
      runSpacing: 2,
      children: [
        textWidget,
        Padding(
          padding: const EdgeInsets.only(bottom: 1),
          child: timeAndStatus,
        ),
      ],
    );

    final previewUrl = extractFirstPreviewUrl(cleanContent);
    final linkPreview = previewUrl != null
        ? LinkPreviewCard(url: previewUrl, isMine: isMine)
        : null;

    final ticketInfo = message.ticketLinkInfo;
    final ticketCard = ticketInfo != null
        ? _buildTicketBadgeCard(context, ticketInfo, isMine, isDark)
        : null;

    final contentColumn = Column(
      crossAxisAlignment:
          isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        textWrap,
        if (ticketCard != null) ...[
          const SizedBox(height: 4),
          ticketCard,
        ],
        ?linkPreview,
      ],
    );

    if (!isMine && showSenderName) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _displayAuthorName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: authorColor,
            ),
          ),
          const SizedBox(height: 3),
          contentColumn,
        ],
      );
    }
    return contentColumn;
  }

  /// Badge điều hướng nhanh tới Ticket/Task tương ứng được tạo từ Odoo Discuss
  Widget _buildTicketBadgeCard(
    BuildContext context,
    ChatV2TicketLinkInfo info,
    bool isMine,
    bool isDark,
  ) {
    final isTicket = info.model == 'helpdesk.ticket';
    final badgeAccent = isTicket
        ? ChatV2Colors.accent(isDark)
        : ChatV2Colors.info(isDark);
    final bgColor = isDark
        ? ChatV2Colors.canvasDark.withValues(alpha: 0.9)
        : ChatV2Colors.surfaceLight;
    final borderColor = isDark
        ? ChatV2Colors.borderDark
        : ChatV2Colors.borderLight;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          HapticFeedback.lightImpact();
          if (isTicket) {
            context.push('/tickets/${info.ticketId}');
            return;
          }
          final targetUrl =
              '/mail/view?model=${Uri.encodeQueryComponent(info.model)}&res_id=${info.ticketId}';
          final route = Uri(
            path: '/webview',
            queryParameters: {
              'url': targetUrl,
              'title': info.ticketName,
            },
          ).toString();
          context.push(route);
        },
        borderRadius: BorderRadius.circular(10),
        child: Container(
          margin: const EdgeInsets.only(top: ChatV2Spacing.xs, bottom: 2),
          padding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: ChatV2Spacing.sm,
          ),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: borderColor, width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: badgeAccent.withValues(alpha: isDark ? 0.2 : 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  isTicket ? LucideIcons.ticket : LucideIcons.checkSquare,
                  color: badgeAccent,
                  size: 16,
                ),
              ),
              const SizedBox(width: ChatV2Spacing.sm),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      info.ticketName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: ChatV2Colors.textPrimary(isDark),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          isTicket
                              ? 'Mở phiếu hỗ trợ #${info.ticketId}'
                              : 'Mở công việc #${info.ticketId}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: ChatV2Colors.textMuted(isDark),
                          ),
                        ),
                        const SizedBox(width: ChatV2Spacing.xs),
                        Icon(
                          LucideIcons.externalLink,
                          size: 11,
                          color: ChatV2Colors.textMuted(isDark),
                        ),
                      ],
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

  // Parse and build message text
  Widget _buildParsedMessageText({
    required BuildContext context,
    required String rawText,
    required bool isMine,
    required bool isDark,
    required Color textColor,
  }) {
    final linkColor = isDark
        ? const Color(0xFF60A5FA)
        : const Color(0xFF2563EB);
    final mentionColor = isDark
        ? const Color(0xFF38BDF8)
        : const Color(0xFF0284C7);

    // ponytail: length guard trước regex để tránh ReDoS (backtrack bậc n²)
    // khi nhận tin nhắn bất thường dài; upgrade: atomic-group nếu Dart hỗ trợ
    if (rawText.length > 2000) {
      return Text(
        rawText,
        style: TextStyle(fontSize: 15, height: 1.38, color: textColor),
        overflow: TextOverflow.visible,
      );
    }
    final urlRegex = RegExp(
      r'(?:(?:https?:\/\/|www\.)[^\s<]+)|(?:[a-zA-Z0-9-]{1,63}\.)+[a-zA-Z]{2,63}(?:\/[^\s<]*)?',
      caseSensitive: false,
    );

    final matches = urlRegex.allMatches(rawText);
    final hasSearch = searchQuery != null &&
        searchQuery!.trim().isNotEmpty &&
        containsVietnameseQuery(rawText, searchQuery!);

    if (matches.isEmpty && !rawText.contains('@')) {
      if (!hasSearch) {
        return Text(
          rawText,
          style: TextStyle(fontSize: 15, height: 1.38, color: textColor),
          overflow: TextOverflow.visible,
        );
      }
      final spans = <InlineSpan>[];
      _addTextWithSearchHighlight(
        spans,
        rawText,
        TextStyle(fontSize: 15, height: 1.38, color: textColor),
      );
      return Text.rich(TextSpan(children: spans), overflow: TextOverflow.visible);
    }

    final spans = <InlineSpan>[];
    int lastMatchEnd = 0;

    for (final match in matches) {
      if (match.start > lastMatchEnd) {
        _addTextWithMentions(
          spans,
          rawText.substring(lastMatchEnd, match.start),
          textColor,
          mentionColor,
        );
      }

      var rawLink = rawText.substring(match.start, match.end);
      String trailingPunctuation = '';
      final punctRegex = RegExp(r'[.,!?:;)"\x27\]]+$');
      final punctMatch = punctRegex.firstMatch(rawLink);
      if (punctMatch != null) {
        trailingPunctuation = punctMatch.group(0)!;
        rawLink = rawLink.substring(
          0,
          rawLink.length - trailingPunctuation.length,
        );
      }

      var targetUrl = rawLink.trim();
      if (!targetUrl.contains('://')) {
        targetUrl = 'https://$targetUrl';
      }

      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: GestureDetector(
            onTap: () => _handleLinkClick(context, targetUrl),
            child: Text(
              rawLink,
              style: TextStyle(
                color: linkColor,
                fontSize: 15,
                height: 1.38,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.underline,
                decorationColor: linkColor,
                decorationThickness: 1.2,
              ),
            ),
          ),
        ),
      );

      if (trailingPunctuation.isNotEmpty) {
        _addTextWithSearchHighlight(
          spans,
          trailingPunctuation,
          TextStyle(color: textColor, fontSize: 15, height: 1.38),
        );
      }

      lastMatchEnd = match.end;
    }

    if (lastMatchEnd < rawText.length) {
      _addTextWithMentions(
        spans,
        rawText.substring(lastMatchEnd),
        textColor,
        mentionColor,
      );
    }

    return Text.rich(TextSpan(children: spans), overflow: TextOverflow.visible);
  }

  void _addTextWithSearchHighlight(
    List<InlineSpan> spans,
    String text,
    TextStyle baseStyle,
  ) {
    final query = searchQuery?.trim();
    if (query == null || query.isEmpty) {
      spans.add(TextSpan(text: text, style: baseStyle));
      return;
    }

    final ranges = findVietnameseMatchRanges(text, query);
    if (ranges.isEmpty) {
      spans.add(TextSpan(text: text, style: baseStyle));
      return;
    }

    int start = 0;
    for (final range in ranges) {
      if (range.start > start) {
        spans.add(TextSpan(
          text: text.substring(start, range.start),
          style: baseStyle,
        ));
      }
      final matchedText = text.substring(range.start, range.end);
      spans.add(TextSpan(
        text: matchedText,
        style: baseStyle.copyWith(
          fontWeight: FontWeight.w800,
          backgroundColor: isSearchActiveMatch
              ? const Color(0xFFF97316)
              : const Color(0xFFFEF08A),
          color: isSearchActiveMatch
              ? Colors.white
              : const Color(0xFF0F172A),
        ),
      ));
      start = range.end;
    }

    if (start < text.length) {
      spans.add(TextSpan(
        text: text.substring(start),
        style: baseStyle,
      ));
    }
  }

  void _addTextWithMentions(
    List<InlineSpan> spans,
    String segment,
    Color textColor,
    Color mentionColor,
  ) {
    if (!segment.contains('@')) {
      _addTextWithSearchHighlight(
        spans,
        segment,
        TextStyle(color: textColor, fontSize: 15, height: 1.38),
      );
      return;
    }

    // 1. Trích xuất danh sách mention chính xác từ thẻ HTML Odoo Discuss (<a class="o_mail_redirect">@Name</a>)
    final explicitMentions = <String>[];
    final raw = message.rawBody ?? '';
    if (raw.contains('o_mail_redirect') || raw.contains('data-oe-model')) {
      final tagRegex = RegExp(
        r'<a[^>]+(?:class=[\x27"]o_mail_redirect[\x27"]|data-oe-model=[\x27"]res\.partner[\x27"])[^>]*>(@?[^<]+)<\/a>',
        caseSensitive: false,
      );
      for (final tm in tagRegex.allMatches(raw)) {
        final name = tm.group(1)?.trim();
        if (name != null && name.isNotEmpty) {
          final token = name.startsWith('@') ? name : '@$name';
          if (!explicitMentions.contains(token)) {
            explicitMentions.add(token);
          }
        }
      }
    }

    // Sắp xếp các mention dài trước để tránh match substring ngắn hơn
    explicitMentions.sort((a, b) => b.length.compareTo(a.length));

    // Xây dựng Regex an toàn: Ưu tiên explicit mentions từ HTML Odoo nếu có, fallback về regex match @Tên lên tới 4 từ
    final RegExp mentionRegex;
    if (explicitMentions.isNotEmpty) {
      final escaped = explicitMentions.map(RegExp.escape).join('|');
      mentionRegex = RegExp(
        '(?:^|(?<=[\\s\\n]))($escaped)(?=[\\s\\n,.:;!?()\\[\\]{}<>]|\$)',
        caseSensitive: false,
      );
    } else {
      mentionRegex = RegExp(
        r'(?:^|(?<=[\s\n]))(@[^\s@,.:;!?()[\]{}<>]+(?:\s+[^\s@,.:;!?()[\]{}<>]+){0,3})',
        caseSensitive: false,
      );
    }

    final mentionMatches = mentionRegex.allMatches(segment);
    if (mentionMatches.isEmpty) {
      _addTextWithSearchHighlight(
        spans,
        segment,
        TextStyle(color: textColor, fontSize: 15, height: 1.38),
      );
      return;
    }

    int lastIdx = 0;
    for (final m in mentionMatches) {
      if (m.start > lastIdx) {
        _addTextWithSearchHighlight(
          spans,
          segment.substring(lastIdx, m.start),
          TextStyle(color: textColor, fontSize: 15, height: 1.38),
        );
      }
      final mentionText = m.groupCount >= 1
          ? (m.group(1) ?? m.group(0) ?? '')
          : (m.group(0) ?? '');
      spans.add(
        TextSpan(
          text: mentionText,
          style: TextStyle(
            color: mentionColor,
            fontSize: 15,
            height: 1.38,
            fontWeight: FontWeight.w700,
          ),
          recognizer: TapGestureRecognizer()
            ..onTap = () {
              HapticFeedback.lightImpact();
              if (onMentionTap != null) {
                onMentionTap!(mentionText);
              }
            },
        ),
      );
      lastIdx = m.end;
    }
    if (lastIdx < segment.length) {
      _addTextWithSearchHighlight(
        spans,
        segment.substring(lastIdx),
        TextStyle(color: textColor, fontSize: 15, height: 1.38),
      );
    }
  }

  /// Phân giải đường dẫn điều hướng nội bộ trong ứng dụng cho link Odoo/VCloud:
  /// - `/odoo/helpdesk.ticket/<id>` -> `/tickets/<id>`
  /// - `/chat/<id>`, `/tickets/<id>`, `/web#id=...&model=helpdesk.ticket`, `/timesheet` -> route native tương ứng
  /// - Link cùng host tới `/odoo/<model>/<id>`, `/mail/view?...`, `/web#...` -> `/webview?url=...` (giữ SSO)
  /// Trả về `null` nếu là liên kết ngoài cần mở bằng trình duyệt.
  static String? resolveInternalAppRoute(
    String rawUrl, {
    String? baseUrl,
    String? currentChannelId,
  }) {
    final cleanUrl = rawUrl.trim();
    if (cleanUrl.isEmpty) return null;
    final isRelative = cleanUrl.startsWith('/');
    final uri = Uri.tryParse(
      (cleanUrl.contains('://') || isRelative) ? cleanUrl : 'https://$cleanUrl',
    );
    if (uri == null) return null;

    final effectiveBase = baseUrl ?? odooApiClient.baseUrl;
    final baseUri = Uri.tryParse(effectiveBase);
    final isSameHost = !uri.hasAuthority ||
        (baseUri != null &&
            baseUri.host.isNotEmpty &&
            uri.host.toLowerCase() == baseUri.host.toLowerCase() &&
            (!baseUri.hasPort || !uri.hasPort || uri.port == baseUri.port));

    // Chặn URL tuyệt đối từ domain bên ngoài mở nhầm màn hình Chat/Ticket/Timesheet nội bộ
    if (!isSameHost && uri.scheme != 'vcloud') {
      return null;
    }

    final pathSegments = uri.pathSegments;

    // 1. Kênh chat nội bộ: e.g. vuahethong.net/chat/4128, /chat/4128, vcloud://chat/4128
    if ((uri.scheme == 'vcloud' && uri.host == 'chat') ||
        uri.path.contains('/chat/')) {
      String? targetChannelId;
      if (uri.scheme == 'vcloud' && uri.host == 'chat') {
        targetChannelId = pathSegments.isNotEmpty ? pathSegments.first : null;
      } else {
        final chatIdx = pathSegments.indexOf('chat');
        if (chatIdx >= 0 && chatIdx + 1 < pathSegments.length) {
          targetChannelId = pathSegments[chatIdx + 1];
        }
      }

      if (targetChannelId != null && targetChannelId.isNotEmpty) {
        if (currentChannelId != null && targetChannelId == currentChannelId) {
          return '';
        }
        return '/chat/$targetChannelId';
      }
    }

    // 2. Phiếu hỗ trợ / Ticket nội bộ: /tickets/<id> hoặc Odoo 19 /odoo/helpdesk.ticket/<id>
    if (uri.path.contains('/tickets/')) {
      final ticketIdx = pathSegments.indexOf('tickets');
      if (ticketIdx >= 0 && ticketIdx + 1 < pathSegments.length) {
        final ticketId = pathSegments[ticketIdx + 1];
        if (ticketId.isNotEmpty) {
          return '/tickets/$ticketId';
        }
      }
    }
    if (pathSegments.length >= 3 &&
        pathSegments[0] == 'odoo' &&
        pathSegments[1] == 'helpdesk.ticket' &&
        int.tryParse(pathSegments[2]) != null) {
      return '/tickets/${pathSegments[2]}';
    }

    // 3. Odoo Web Fragment: /web#id=123&model=helpdesk.ticket (hoặc project.task)
    if (uri.fragment.contains('model=helpdesk.ticket') ||
        uri.fragment.contains('model=project.task')) {
      final idMatch = RegExp(r'[?&#]id=(\d+)').firstMatch(uri.fragment);
      if (idMatch != null) {
        final ticketId = idMatch.group(1);
        if (ticketId != null && ticketId.isNotEmpty) {
          return '/tickets/$ticketId';
        }
      }
    }

    // 4. Timesheets nội bộ
    if (uri.path == '/timesheet' || uri.path.startsWith('/timesheet')) {
      return '/timesheet';
    }

    // 5. Link Odoo cùng host (/odoo/<model>/<id>, /mail/view?..., /web#...) -> mở qua /webview có SSO
    if (isSameHost) {
      final isOdooRecord = pathSegments.length >= 3 &&
          pathSegments[0] == 'odoo' &&
          pathSegments[1].contains('.') &&
          int.tryParse(pathSegments[2]) != null;
      final isMailView = uri.path == '/mail/view' || uri.path.endsWith('/mail/view');
      final isOdooWebFragment =
          (uri.path == '/web' || uri.path == '/odoo') && uri.fragment.isNotEmpty;

      if (isOdooRecord || isMailView || isOdooWebFragment) {
        final pathWithQueryAndFrag = StringBuffer(uri.path.isEmpty ? '/web' : uri.path);
        if (uri.hasQuery) {
          pathWithQueryAndFrag.write('?${uri.query}');
        }
        if (uri.hasFragment) {
          pathWithQueryAndFrag.write('#${uri.fragment}');
        }
        return Uri(
          path: '/webview',
          queryParameters: {
            'url': pathWithQueryAndFrag.toString(),
            'title': 'Vcloud Web',
          },
        ).toString();
      }
    }

    return null;
  }

  void _handleLinkClick(BuildContext context, String targetUrl) async {
    HapticFeedback.lightImpact();
    final cleanUrl = targetUrl.trim();
    final internalRoute = resolveInternalAppRoute(
      cleanUrl,
      currentChannelId: message.channelId,
    );
    if (internalRoute != null) {
      if (internalRoute.isNotEmpty && context.mounted) {
        context.push(internalRoute);
      }
      return;
    }

    final uri = Uri.tryParse(
      cleanUrl.contains('://') ? cleanUrl : 'https://$cleanUrl',
    );
    if (uri == null) return;

    // 2. Mở liên kết Web bên ngoài an toàn với In-App Browser (có sẵn nút Xong/Done để đóng)
    final messenger = ScaffoldMessenger.of(context);
    try {
      final launched = await launchUrl(uri, mode: LaunchMode.inAppBrowserView);
      if (!launched) {
        final fallbackLaunched = await launchUrl(
          uri,
          mode: LaunchMode.platformDefault,
        );
        if (!fallbackLaunched) {
          await Clipboard.setData(ClipboardData(text: cleanUrl));
          messenger.showSnackBar(
            SnackBar(
              content: Text('Đã sao chép liên kết: $cleanUrl'),
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 2),
            ),
          );
        }
      }
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: cleanUrl));
      messenger.showSnackBar(
        SnackBar(
          content: Text('Đã sao chép liên kết: $cleanUrl'),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Widget _buildReactionBadges(BuildContext context, bool isMine) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: EdgeInsets.only(
        top: 2,
        left: isMine ? 0 : 4,
        right: isMine ? 4 : 0,
      ),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        alignment: isMine ? WrapAlignment.end : WrapAlignment.start,
        children: message.reactions.map((reaction) {
          return GestureDetector(
            onTap: onReactionBadgeTap,
            behavior: HitTestBehavior.opaque,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: reaction.hasMe
                    ? ChatV2Colors.outgoingBubble(isDark)
                    : ChatV2Colors.surfaceSubtle(isDark),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: reaction.hasMe
                      ? ChatV2Colors.accent(isDark).withValues(alpha: 0.35)
                      : ChatV2Colors.border(isDark),
                  width: 0.5,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(reaction.content, style: const TextStyle(fontSize: 12)),
                  if (reaction.count > 1) ...[
                    const SizedBox(width: 4),
                    Text(
                      '${reaction.count}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: reaction.hasMe
                            ? ChatV2Colors.textPrimary(isDark)
                            : ChatV2Colors.textMuted(isDark),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class ChatV2AttachmentImage extends StatefulWidget {
  const ChatV2AttachmentImage({
    super.key,
    required this.attachment,
    required this.fallback,
    required this.onTap,
    this.heroTag,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.imageOverlay,
  });

  final ChatV2Attachment attachment;
  final Widget fallback;
  final VoidCallback onTap;
  final String? heroTag;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Widget? imageOverlay;

  static final Map<String, Uint8List> imageCache = {};
  static int _imageCacheBytes = 0;
  static const int _maxImageCacheEntries = 40;
  static const int _maxImageCacheBytes = 24 * 1024 * 1024; // 24 MB RAM cap

  /// Xóa sạch cache ảnh đính kèm trong RAM khi logout / switch user.
  static void clearImageCache() {
    imageCache.clear();
    _imageCacheBytes = 0;
  }

  static void cacheBytes(String key, Uint8List bytes) {
    if (key.isEmpty ||
        bytes.isEmpty ||
        LocalAttachmentCache.isGenericKey(key) ||
        bytes.length > 6 * 1024 * 1024) {
      return;
    }
    final prev = imageCache.remove(key);
    if (prev != null) {
      _imageCacheBytes -= prev.length;
    }
    imageCache[key] = bytes;
    _imageCacheBytes += bytes.length;
    while (imageCache.length > _maxImageCacheEntries ||
        _imageCacheBytes > _maxImageCacheBytes) {
      if (imageCache.isEmpty) break;
      final oldestKey = imageCache.keys.first;
      final removed = imageCache.remove(oldestKey);
      if (removed != null) {
        _imageCacheBytes -= removed.length;
      }
    }
    if (_imageCacheBytes < 0) _imageCacheBytes = 0;
  }

  @override
  State<ChatV2AttachmentImage> createState() => _ChatV2AttachmentImageState();
}

class _ChatV2AttachmentImageState extends State<ChatV2AttachmentImage> {
  Uint8List? _bytes;
  bool _loading = true;

  String get _uniqueKey {
    if (widget.attachment.id.isNotEmpty && widget.attachment.id != '0') {
      return 'att_${widget.attachment.id}';
    }
    if (widget.attachment.url != null && widget.attachment.url!.isNotEmpty) {
      return 'url_${widget.attachment.url!}';
    }
    return 'att_hash_${widget.attachment.hashCode}';
  }

  @override
  void initState() {
    super.initState();
    _initBytesSync();
  }

  void _initBytesSync() {
    final key = _uniqueKey;

    // 1. Synchronously grab bytes if present on attachment
    if (widget.attachment.bytes != null &&
        widget.attachment.bytes!.isNotEmpty) {
      _bytes = widget.attachment.bytes;
      _loading = false;
      ChatV2AttachmentImage.cacheBytes(key, widget.attachment.bytes!);
      LocalAttachmentCache.save(key, widget.attachment.bytes!);
      return;
    }

    // 2. Synchronously check in-memory RAM cache with unique key (LRU touch)
    final inMemory = ChatV2AttachmentImage.imageCache.remove(key);
    if (inMemory != null && inMemory.isNotEmpty) {
      ChatV2AttachmentImage.imageCache[key] = inMemory;
      _bytes = inMemory;
      _loading = false;
      return;
    }

    // 3. Otherwise start async fetch
    _loadImage();
  }

  @override
  void didUpdateWidget(ChatV2AttachmentImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.attachment.id != oldWidget.attachment.id ||
        widget.attachment.url != oldWidget.attachment.url) {
      _initBytesSync();
    } else if (widget.attachment.bytes != null &&
        widget.attachment.bytes!.isNotEmpty) {
      if (_bytes != widget.attachment.bytes) {
        _bytes = widget.attachment.bytes;
        _loading = false;
      }
    }
  }

  Future<void> _loadImage() async {
    final key = _uniqueKey;

    // 1. Cache lookup from disk/storage using unique key, then fallback by id and url
    final cached =
        await LocalAttachmentCache.getAsync(key) ??
        ChatV2AttachmentImage.imageCache[key] ??
        (widget.attachment.id.isNotEmpty
            ? await LocalAttachmentCache.getAsync(widget.attachment.id)
            : null) ??
        (widget.attachment.id.isNotEmpty
            ? ChatV2AttachmentImage.imageCache[widget.attachment.id]
            : null) ??
        (widget.attachment.url != null && widget.attachment.url!.isNotEmpty
            ? await LocalAttachmentCache.getAsync(widget.attachment.url!)
            : null) ??
        (widget.attachment.url != null && widget.attachment.url!.isNotEmpty
            ? ChatV2AttachmentImage.imageCache[widget.attachment.url!]
            : null);

    if (cached != null && cached.isNotEmpty) {
      if (mounted) {
        setState(() {
          _bytes = cached;
          _loading = false;
        });
      }
      return;
    }

    // 2. Resolve attachment ID (either directly or extracted from URL)
    int? attId = int.tryParse(widget.attachment.id);
    if (attId == null && widget.attachment.url != null) {
      final match = _attachmentIdPattern.firstMatch(widget.attachment.url!);
      if (match != null) {
        attId = int.tryParse(match.group(1)!);
      }
    }

    if (attId != null) {
      try {
        final bytes = await MobileAttachmentRepository().fetchBytes(
          attId,
          accessToken: widget.attachment.accessToken,
        );
        if (bytes.isNotEmpty) {
          ChatV2AttachmentImage.cacheBytes(key, bytes);
          LocalAttachmentCache.save(key, bytes);
          if (mounted) {
            setState(() {
              _bytes = bytes;
              _loading = false;
            });
          }
          return;
        }
      } catch (_) {}
    } else if (widget.attachment.url != null &&
        widget.attachment.url!.isNotEmpty) {
      try {
        final bytes = await odooApiClient.fetchBytes(widget.attachment.url!);
        if (bytes.isNotEmpty) {
          ChatV2AttachmentImage.cacheBytes(key, bytes);
          LocalAttachmentCache.save(key, bytes);
          if (mounted) {
            setState(() {
              _bytes = bytes;
              _loading = false;
            });
          }
          return;
        }
      } catch (_) {}
    }

    if (mounted) {
      setState(() {
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasCustomDimension = widget.width != null || widget.height != null;

    if (_bytes != null && _bytes!.isNotEmpty) {
      Widget imageContent = Image.memory(
        _bytes!,
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        cacheWidth: 600,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => widget.fallback,
      );

      if (widget.heroTag != null && widget.heroTag!.isNotEmpty) {
        imageContent = Hero(
          tag: widget.heroTag!,
          child: imageContent,
        );
      }

      return GestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: widget.width,
          height: widget.height,
          constraints: hasCustomDimension
              ? null
              : BoxConstraints(
                  minWidth: 140.0,
                  minHeight: 120.0,
                  maxWidth: math.min(
                    MediaQuery.of(context).size.width * 0.72,
                    320.0,
                  ),
                  maxHeight: 380.0,
                ),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(hasCustomDimension ? 8 : 16),
          ),
          clipBehavior: Clip.antiAlias,
          child: widget.imageOverlay != null
              ? Stack(
                  alignment: Alignment.bottomRight,
                  children: [
                    imageContent,
                    widget.imageOverlay!,
                  ],
                )
              : imageContent,
        ),
      );
    }

    if (_loading) {
      final loadingBox = Container(
        height: widget.height ?? 160,
        width: widget.width ?? 220,
        decoration: BoxDecoration(
          color: const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(hasCustomDimension ? 8 : 14),
        ),
        alignment: Alignment.center,
        child: const SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: Color(0xFF00C83A),
          ),
        ),
      );
      if (widget.imageOverlay != null) {
        return Stack(
          alignment: Alignment.bottomRight,
          children: [
            loadingBox,
            widget.imageOverlay!,
          ],
        );
      }
      return loadingBox;
    }

    return widget.fallback;
  }
}

/// Icon tài liệu góc gấp phong cách Zalo
class FoldedPageIcon extends StatelessWidget {
  final String ext;
  final Color color;
  final double width;
  final double height;

  const FoldedPageIcon({
    super.key,
    required this.ext,
    required this.color,
    this.width = 36,
    this.height = 44,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size(width, height),
      painter: _FoldedPagePainter(color: color),
      child: SizedBox(
        width: width,
        height: height,
        child: Align(
          alignment: const Alignment(0, 0.35),
          child: Text(
            ext.length > 4 ? ext.substring(0, 4) : ext,
            style: const TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: Colors.white,
              letterSpacing: 0.2,
            ),
          ),
        ),
      ),
    );
  }
}

class _FoldedPagePainter extends CustomPainter {
  final Color color;
  const _FoldedPagePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final fold = size.width * 0.30;
    const r = 4.0;

    // Body with folded top-right corner
    final path = Path()
      ..moveTo(r, 0)
      ..lineTo(size.width - fold, 0)
      ..lineTo(size.width, fold)
      ..lineTo(size.width, size.height - r)
      ..quadraticBezierTo(size.width, size.height, size.width - r, size.height)
      ..lineTo(r, size.height)
      ..quadraticBezierTo(0, size.height, 0, size.height - r)
      ..lineTo(0, r)
      ..quadraticBezierTo(0, 0, r, 0)
      ..close();

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    canvas.drawPath(path, paint);

    // Fold flap (triangle on top-right)
    final foldPath = Path()
      ..moveTo(size.width - fold, 0)
      ..lineTo(size.width - fold, fold - 1.5)
      ..quadraticBezierTo(
        size.width - fold,
        fold,
        size.width - fold + 1.5,
        fold,
      )
      ..lineTo(size.width, fold)
      ..close();

    final foldPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.40)
      ..style = PaintingStyle.fill;
    canvas.drawPath(foldPath, foldPaint);
  }

  @override
  bool shouldRepaint(covariant _FoldedPagePainter oldDelegate) =>
      oldDelegate.color != color;
}
