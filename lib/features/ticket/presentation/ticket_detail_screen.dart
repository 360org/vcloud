import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_flutter/lucide_flutter.dart';

import '../../../core/api/mobile_attachment_repository.dart';
import '../../../core/api/odoo_api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/date_format.dart';
import '../../../core/utils/file_download.dart';
import '../../../core/utils/gallery_saver.dart';
import '../../../core/utils/html_text.dart';
import '../../../core/utils/image_cache_sizing.dart';
import '../../chat_v2/presentation/screens/chat_v2_image_viewer_screen.dart';
import '../../chat_v2/presentation/widgets/chat_v2_attachment_viewer.dart';
import '../../chat_v2/presentation/widgets/chat_v2_message_item.dart';
import '../../../shared/models/ticket.dart';
import '../../../shared/models/ticket_activity.dart';
import '../../../shared/models/ticket_comment.dart';
import '../../../shared/widgets/app_scaffold.dart';
import '../../../shared/widgets/app_toast.dart';
import '../../../shared/widgets/copyable_error_dialog.dart';
import '../../../shared/widgets/error_view.dart';
import '../../../shared/widgets/ui_kit.dart';
import '../../auth/application/auth_controller.dart';
import '../application/ticket_controller.dart';
import 'widgets/ticket_chatter.dart';

class TicketDetailScreen extends ConsumerStatefulWidget {
  const TicketDetailScreen({super.key, required this.ticketId});

  final String ticketId;

  @override
  ConsumerState<TicketDetailScreen> createState() => _TicketDetailScreenState();
}

class _TicketDetailScreenState extends ConsumerState<TicketDetailScreen> {
  Ticket? _ticket;
  Object? _error;
  String _myId = '';
  final _commentController = TextEditingController();
  final _scrollController = ScrollController();
  final _commentsKey = GlobalKey();
  final _optimisticComments = <TicketComment>[];
  final _commentAttachments = <_TicketCommentAttachmentDraft>[];
  int _visibleCommentCount = 3;
  bool _sendingComment = false;

  @override
  void initState() {
    super.initState();
    _myId = ref.read(authControllerProvider).value?.id ?? '';
    _load();
  }

  @override
  void dispose() {
    _commentController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final repo = ref.read(ticketRepositoryProvider);
      final ticket = await repo.one(widget.ticketId);
      if (mounted) setState(() => _ticket = ticket);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _addCommentAttachment() async {
    final source = await showModalBottomSheet<_CommentAttachmentSource>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => const _CommentAttachmentSourceSheet(),
    );
    if (source == null || !mounted) return;

    try {
      final maxBytes = odooApiClient.maxUploadBytes;
      final maxMb = (maxBytes / (1024 * 1024)).round();
      if (source == _CommentAttachmentSource.camera || source == _CommentAttachmentSource.photo) {
        final picker = ImagePicker();
        final image = await picker.pickImage(
          source: source == _CommentAttachmentSource.camera
              ? ImageSource.camera
              : ImageSource.gallery,
          imageQuality: 82,
          maxWidth: 2200,
        );
        if (image == null || !mounted) return;
        final bytes = await image.readAsBytes();
        if (bytes.length > maxBytes) {
          if (mounted) {
            AppToast.warning(
              context,
              title: 'Tệp quá dung lượng',
              message: 'Dung lượng tệp vượt quá mức cho phép ($maxMb MB). Vui lòng chọn tệp nhỏ hơn.',
            );
          }
          return;
        }
        setState(() {
          _commentAttachments.add(_TicketCommentAttachmentDraft(
            name: image.name,
            bytes: bytes,
            fileSize: bytes.length,
            mimetype: _commentMimetypeForName(image.name),
          ));
        });
      } else if (source == _CommentAttachmentSource.document) {
        final result = await FilePicker.platform.pickFiles(
          allowMultiple: false,
          withData: kIsWeb,
          type: FileType.custom,
          allowedExtensions: const <String>[
            'pdf',
            'doc',
            'docx',
            'xls',
            'xlsx',
            'ppt',
            'pptx',
            'txt',
            'png',
            'jpg',
            'jpeg',
          ],
        );
        final file = result?.files.single;
        if (file == null || !mounted) return;
        final hasDiskPath = !kIsWeb && file.path != null && file.path!.isNotEmpty;
        if (!hasDiskPath && file.bytes == null) return;
        if (file.size > maxBytes) {
          if (mounted) {
            AppToast.warning(
              context,
              title: 'Tệp quá dung lượng',
              message: 'Dung lượng tệp vượt quá mức cho phép ($maxMb MB). Vui lòng chọn tệp nhỏ hơn.',
            );
          }
          return;
        }
        setState(() {
          _commentAttachments.add(_TicketCommentAttachmentDraft(
            name: file.name,
            bytes: file.bytes ?? Uint8List(0),
            filePath: hasDiskPath ? file.path : null,
            fileSize: file.size,
            mimetype: _commentMimetypeForName(file.name),
          ));
        });
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(
          context,
          title: 'Không thể đính kèm tệp',
          message: '$e',
        );
      }
    }
  }

  Future<void> _pickImageComment() async {
    try {
      final maxBytes = odooApiClient.maxUploadBytes;
      final maxMb = (maxBytes / (1024 * 1024)).round();
      final picker = ImagePicker();
      final image = await picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 82,
        maxWidth: 2200,
      );
      if (image == null || !mounted) return;
      final bytes = await image.readAsBytes();
      if (bytes.length > maxBytes) {
        if (mounted) {
          AppToast.warning(
            context,
            title: 'Tệp quá dung lượng',
            message: 'Dung lượng tệp vượt quá mức cho phép ($maxMb MB). Vui lòng chọn tệp nhỏ hơn.',
          );
        }
        return;
      }
      setState(() {
        _commentAttachments.add(_TicketCommentAttachmentDraft(
          name: image.name,
          bytes: bytes,
          fileSize: bytes.length,
          mimetype: _commentMimetypeForName(image.name),
        ));
      });
    } catch (e) {
      if (mounted) {
        AppToast.error(
          context,
          title: 'Không thể chọn ảnh',
          message: '$e',
        );
      }
    }
  }

  Future<void> _sendComment() async {
    final text = _commentController.text.trim();
    if (text.isEmpty && _commentAttachments.isEmpty) return;

    final displayText = text.isNotEmpty
        ? text
        : (_commentAttachments.length == 1
            ? 'Đã gửi tệp đính kèm: ${_commentAttachments.first.name}'
            : 'Đã gửi ${_commentAttachments.length} tệp đính kèm');

    final draftsToSend = List<_TicketCommentAttachmentDraft>.from(_commentAttachments);

    final pendingAttachments = draftsToSend.map((d) {
      final key = 'att_pending_${DateTime.now().microsecondsSinceEpoch}';
      if (d.bytes.isNotEmpty) {
        ChatV2AttachmentImage.imageCache[key] = d.bytes;
        ChatV2AttachmentImage.imageCache[d.name] = d.bytes;
      }
      return MobileAttachment(
        id: DateTime.now().microsecondsSinceEpoch,
        attachmentId: 0,
        name: d.name,
        mimetype: d.mimetype,
        fileSize: d.fileSize ?? d.bytes.length,
      );
    }).toList();

    final pendingComment = TicketComment(
      id: 'pending-${DateTime.now().microsecondsSinceEpoch}',
      ticketId: widget.ticketId,
      authorId: _myId,
      content: displayText,
      createdAt: DateTime.now(),
      authorName: 'Bạn',
      attachments: pendingAttachments,
    );

    setState(() {
      _sendingComment = true;
      _optimisticComments.add(pendingComment);
      _commentController.value = TextEditingValue.empty;
      _commentAttachments.clear();
    });
    _scrollToComments();

    try {
      final uploadedIds = <int>[];
      final uploadedAttachments = <MobileAttachment>[];
      final targetResModel = _ticket?.resModel ?? 'helpdesk.ticket';
      for (final draft in draftsToSend) {
        try {
          final res = await MobileAttachmentRepository().upload(
            MobileAttachmentUpload(
              filename: draft.name,
              bytes: draft.bytes,
              filePath: draft.filePath,
              fileSize: draft.fileSize,
              mimetype: draft.mimetype,
              resModel: targetResModel,
              resId: int.tryParse(widget.ticketId),
            ),
          );
          uploadedIds.add(res.attachmentId);
          uploadedAttachments.add(res);
          // In-memory cache để hiển thị ảnh ngay tức thì
          if (draft.bytes.isNotEmpty) {
            ChatV2AttachmentImage.imageCache['att_${res.attachmentId}'] = draft.bytes;
            ChatV2AttachmentImage.imageCache[draft.name] = draft.bytes;
          }
        } catch (uploadErr) {
          debugPrint('[TicketDetail] Attachment upload warning: $uploadErr');
        }
      }

      var savedComment = await ref
          .read(ticketCommentActionsProvider)
          .add(
            widget.ticketId,
            displayText,
            attachmentIds: uploadedIds.isNotEmpty ? uploadedIds : null,
          );
      if (savedComment.attachments.isEmpty && uploadedAttachments.isNotEmpty) {
        savedComment = savedComment.copyWith(attachments: uploadedAttachments);
      }
      if (mounted) {
        setState(() {
          final index = _optimisticComments.indexWhere(
            (comment) => comment.id == pendingComment.id,
          );
          if (index >= 0) _optimisticComments[index] = savedComment;
        });
        _load();
      }
      _scrollToComments();
    } catch (e) {
      if (mounted) {
        setState(() {
          _optimisticComments.removeWhere(
            (comment) => comment.id == pendingComment.id,
          );
          _commentController.text = text;
          _commentAttachments.addAll(draftsToSend);
        });
      }
      if (mounted) {
        AppToast.error(
          context,
          title: 'Gửi bình luận thất bại',
          message: e.toString().replaceFirst('Failure: ', ''),
        );
      }
    } finally {
      if (mounted) setState(() => _sendingComment = false);
    }
  }

  void _scrollToComments() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _commentsKey.currentContext;
      if (context == null) return;
      Scrollable.ensureVisible(
        context,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        alignment: 0.04,
      );
    });
  }

  List<TicketComment> _mergeComments(List<TicketComment> serverComments) {
    final serverIds = serverComments.map((comment) => comment.id).toSet();
    final comments = <TicketComment>[
      ...serverComments,
      for (final comment in _optimisticComments)
        if (!serverIds.contains(comment.id)) comment,
    ];
    comments.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return comments;
  }

  bool _isTechnicianComment(
    TicketComment comment,
    Ticket? ticket,
    bool isPortal, {
    String? myPartnerId,
    String? myName,
  }) {
    if (ticket == null) return false;

    // 1. Tác giả là chính mình -> Tuyệt đối không gán nhãn chuyên viên
    final normMyName = myName?.trim().toLowerCase();
    final normAuthorName = comment.authorName?.trim().toLowerCase();
    final isMe = comment.authorId == _myId ||
        (myPartnerId != null && myPartnerId.isNotEmpty && comment.authorId == myPartnerId) ||
        (normMyName != null && normMyName.isNotEmpty && normAuthorName == normMyName);
    if (isMe) return false;

    // 2. Tác giả là người tạo ticket (khách hàng yêu cầu) -> Không phải chuyên viên
    if (ticket.createdBy.isNotEmpty && comment.authorId == ticket.createdBy) {
      return false;
    }
    if (myPartnerId != null && myPartnerId.isNotEmpty && ticket.createdBy == myPartnerId) {
      return false;
    }

    // 3. Backend đã gắn cờ xác định chuyên viên
    if (comment.isTechnician) {
      return true;
    }

    // 4. Khớp với nhân viên kỹ thuật được giao phụ trách ticket
    if (ticket.assignedTo.isNotEmpty && comment.authorId == ticket.assignedTo) {
      return true;
    }
    if (ticket.assignedUserName != null &&
        normAuthorName != null &&
        normAuthorName == ticket.assignedUserName!.trim().toLowerCase()) {
      return true;
    }

    return false;
  }

  Future<void> _confirmDeleteTicket(Ticket ticket) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Xóa ticket?'),
        content: Text(
          'Bạn có chắc muốn xóa ticket "${ticket.title}"? Hành động này không thể hoàn tác.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogCtx, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            child: const Text('Xóa'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(ticketActionsProvider).delete(ticket.id);
      if (!mounted) return;
      AppToast.success(context, title: 'Đã xóa ticket');
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/tickets');
      }
    } catch (e) {
      if (!mounted) return;
      AppToast.error(context, title: 'Không thể xóa ticket', message: '$e');
    }
  }

  Future<void> _showEditDialog(Ticket ticket) async {
    final titleCtrl = TextEditingController(text: ticket.title);
    final descCtrl = TextEditingController(text: ticket.description ?? '');
    var priority = ticket.priority;
    int? selectedTeamId = ticket.teamId ?? int.tryParse(ticket.category ?? '');
    var didSelectTeam = false;

    final updated = await showDialog<bool>(
      context: context,
      builder: (ctx) => Consumer(
        builder: (ctx, ref, _) => StatefulBuilder(
          builder: (ctx, setDialogState) {
            final isDark = Theme.of(ctx).brightness == Brightness.dark;
            final teamsAsync = ref.watch(ticketTeamsProvider);
            final loadedTeams = teamsAsync.valueOrNull;
            final effectiveTeamId = didSelectTeam
                ? selectedTeamId
                : (selectedTeamId ??
                    (loadedTeams != null && ticket.category != null
                        ? loadedTeams
                            .where(
                              (t) =>
                                  t.name.trim().toLowerCase() ==
                                  ticket.category!.trim().toLowerCase(),
                            )
                            .firstOrNull
                            ?.id
                        : null));
            return AlertDialog(
            backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Row(
              children: [
                Icon(LucideIcons.pencil, color: AppColors.ticket, size: 20),
                SizedBox(width: 8),
                Text('Chỉnh sửa Ticket', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: titleCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Tiêu đề *',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: descCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Mô tả',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text('Mức độ ưu tiên:', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: TicketPriority.values.map((p) {
                      final isSelected = priority == p;
                      return ChoiceChip(
                        label: Text(p.displayName),
                        selected: isSelected,
                        onSelected: (val) {
                          if (val) setDialogState(() => priority = p);
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  teamsAsync.when(
                    data: (teams) {
                      if (teams.isEmpty) return const SizedBox.shrink();
                      return DropdownButtonFormField<int>(
                        initialValue: teams.any((t) => t.id == effectiveTeamId)
                            ? effectiveTeamId
                            : null,
                        decoration: const InputDecoration(
                          labelText: 'Đội xử lý',
                          border: OutlineInputBorder(),
                        ),
                        items: teams.map((t) => DropdownMenuItem<int>(
                          value: t.id,
                          child: Text(t.name),
                        )).toList(),
                        onChanged: (val) => setDialogState(() {
                          didSelectTeam = true;
                          selectedTeamId = val;
                        }),
                      );
                    },
                    loading: () => const SizedBox.shrink(),
                    error: (_, _) => const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Hủy'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.ticket,
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  if (titleCtrl.text.trim().isEmpty) {
                    AppToast.error(ctx, title: 'Lỗi', message: 'Vui lòng nhập tiêu đề');
                    return;
                  }
                  try {
                    await ref.read(ticketActionsProvider).update(
                      ticket.id,
                      title: titleCtrl.text.trim(),
                      description: descCtrl.text.trim(),
                      priority: priority,
                      category: effectiveTeamId?.toString(),
                    );
                    if (ctx.mounted) Navigator.pop(ctx, true);
                  } catch (e) {
                    if (ctx.mounted) AppToast.error(ctx, title: 'Lỗi', message: '$e');
                  }
                },
                child: const Text('Lưu thay đổi'),
              ),
            ],
          );
        },
      ),
    ),
    );

    if (updated == true && mounted) {
      AppToast.success(context, title: 'Thành công', message: 'Đã cập nhật thông tin ticket.');
      _load();
    }
  }

  Future<void> _showReassignDialog(Ticket ticket) async {
    int? selectedId = ticket.assignedTo.isNotEmpty ? int.tryParse(ticket.assignedTo) : null;

    final updated = await showDialog<bool>(
      context: context,
      builder: (ctx) => Consumer(
        builder: (ctx, ref, _) => StatefulBuilder(
          builder: (ctx, setDialogState) {
            final isDark = Theme.of(ctx).brightness == Brightness.dark;
            final assigneesAsync = ref.watch(ticketAssigneesProvider);
            return AlertDialog(
              backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: const Row(
                children: [
                  Icon(LucideIcons.userCheck, color: AppColors.ticket, size: 20),
                  SizedBox(width: 8),
                  Text('Chuyển giao Ticket', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                ],
              ),
              content: SizedBox(
                width: double.maxFinite,
                child: assigneesAsync.when(
                  data: (users) {
                    if (users.isEmpty) {
                      return const Text('Không tìm thấy danh sách nhân viên.');
                    }
                    return ListView.separated(
                      shrinkWrap: true,
                      itemCount: users.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (ctx, i) {
                        final u = users[i];
                        final uid = (u['id'] as num).toInt();
                        final name = u['name']?.toString() ?? 'Nhân viên';
                        final email = u['email']?.toString() ?? '';
                        final isSelected = selectedId == uid;
                        final rawAvatar = (u['avatar_url'] != null && u['avatar_url'].toString().isNotEmpty)
                            ? u['avatar_url'].toString()
                            : (u['partner_id'] != null ? '/api/v1/mobile/avatar/res.partner/${u['partner_id']}' : null);

                        return ListTile(
                          leading: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              UserAvatar(
                                userId: uid.toString(),
                                displayName: name,
                                email: email,
                                avatarUrl: rawAvatar,
                                size: 38,
                              ),
                              if (isSelected)
                                Positioned(
                                  right: -2,
                                  bottom: -2,
                                  child: Container(
                                    padding: const EdgeInsets.all(2),
                                    decoration: const BoxDecoration(
                                      color: AppColors.ticket,
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      LucideIcons.check,
                                      size: 10,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          title: Text(name, style: TextStyle(fontWeight: isSelected ? FontWeight.bold : FontWeight.normal)),
                          subtitle: email.isNotEmpty ? Text(email, style: const TextStyle(fontSize: 12)) : null,
                          trailing: isSelected ? const Icon(LucideIcons.check, color: AppColors.ticket) : null,
                          selected: isSelected,
                          selectedTileColor: isDark ? AppColors.ticket.withValues(alpha: 0.15) : AppColors.ticket.withValues(alpha: 0.08),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          onTap: () => setDialogState(() => selectedId = uid),
                        );
                      },
                    );
                  },
                  loading: () => const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (e, _) => Text('Lỗi: $e'),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Hủy'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.ticket,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: selectedId == null
                      ? null
                      : () async {
                          try {
                            await ref.read(ticketActionsProvider).assignUser(ticket.id, selectedId!);
                            if (ctx.mounted) Navigator.pop(ctx, true);
                          } catch (e) {
                            if (ctx.mounted) AppToast.error(ctx, title: 'Lỗi', message: '$e');
                          }
                        },
                  child: const Text('Xác nhận'),
                ),
              ],
            );
          },
        ),
      ),
    );

    if (updated == true && mounted) {
      AppToast.success(context, title: 'Thành công', message: 'Đã chuyển giao ticket cho đồng nghiệp.');
      _load();
    }
  }

  Future<void> _showCreateActivityDialog(String ticketId) async {
    final summaryCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    DateTime deadline = DateTime.now().add(const Duration(days: 1));
    int? selectedTypeId;

    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => Consumer(
        builder: (ctx, ref, _) => StatefulBuilder(
          builder: (ctx, setDialogState) {
            final isDark = Theme.of(ctx).brightness == Brightness.dark;
            final typesAsync = ref.watch(ticketActivityTypesProvider);
            return AlertDialog(
            backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Row(
              children: [
                Icon(LucideIcons.calendarPlus, color: AppColors.ticket, size: 20),
                SizedBox(width: 8),
                Text('Thêm hoạt động', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  typesAsync.when(
                    data: (types) {
                      if (types.isEmpty) return const SizedBox.shrink();
                      if (selectedTypeId == null && types.isNotEmpty) {
                        selectedTypeId = types.first['id'] as int?;
                      }
                      return DropdownButtonFormField<int>(
                        initialValue: selectedTypeId,
                        decoration: const InputDecoration(
                          labelText: 'Loại hoạt động *',
                          border: OutlineInputBorder(),
                        ),
                        items: types.map((t) => DropdownMenuItem<int>(
                          value: t['id'] as int,
                          child: Text(t['name']?.toString() ?? ''),
                        )).toList(),
                        onChanged: (val) => setDialogState(() => selectedTypeId = val),
                      );
                    },
                    loading: () => const SizedBox.shrink(),
                    error: (_, _) => const SizedBox.shrink(),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: summaryCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Tóm tắt công việc *',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: noteCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Ghi chú chi tiết',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  InkWell(
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: deadline,
                        firstDate: DateTime.now().subtract(const Duration(days: 30)),
                        lastDate: DateTime.now().add(const Duration(days: 365)),
                      );
                      if (picked != null) {
                        setDialogState(() => deadline = picked);
                      }
                    },
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Hạn chót hoàn thành',
                        border: OutlineInputBorder(),
                        suffixIcon: Icon(LucideIcons.calendar),
                      ),
                      child: Text(Dates.dateVi(deadline)),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Hủy'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.ticket,
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  if (summaryCtrl.text.trim().isEmpty) {
                    AppToast.error(ctx, title: 'Lỗi', message: 'Vui lòng nhập tóm tắt hoạt động');
                    return;
                  }
                  try {
                    await ref.read(activityLogActionsProvider).log(
                      ticketId: ticketId,
                      action: summaryCtrl.text.trim(),
                      details: {
                        'note': noteCtrl.text.trim(),
                        'activity_type_id': ?selectedTypeId,
                        'date_deadline': deadline.toIso8601String().substring(0, 10),
                      },
                    );
                    if (ctx.mounted) Navigator.pop(ctx, true);
                  } catch (e) {
                    if (ctx.mounted) AppToast.error(ctx, title: 'Lỗi', message: '$e');
                  }
                },
                child: const Text('Tạo hoạt động'),
              ),
            ],
          );
        },
      ),
    ),
    );

    if (created == true && mounted) {
      AppToast.success(context, title: 'Thành công', message: 'Đã tạo hoạt động mới.');
      ref.invalidate(ticketActivitiesProvider(ticketId));
    }
  }

  Future<String?> _showCompleteTicketDialog(BuildContext context) async {
    final noteCtrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF2563EB).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(LucideIcons.checkCircle, color: Color(0xFF2563EB), size: 22),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  'Hoàn thành ticket',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Xác nhận hoàn thành xử lý ticket này? Bạn có thể nhập ghi chú kết quả bên dưới.',
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? Colors.white70 : AppColors.textMuted,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: noteCtrl,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: 'Ghi chú kết quả xử lý (tùy chọn)',
                    hintText: 'Nhập tóm tắt kết quả xử lý...',
                    border: const OutlineInputBorder(),
                    filled: true,
                    fillColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, null),
              child: const Text('Hủy'),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2563EB),
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, noteCtrl.text),
              icon: const Icon(LucideIcons.check, size: 16),
              label: const Text('Xác nhận'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Scaffold(
        backgroundColor: const Color(0xFFF7F8FC),
        body: SafeArea(child: ErrorView(error: _error!)),
      );
    }

    final ticket = _ticket;
    if (ticket != null) {
      ref.listen(ticketCommentsProvider(widget.ticketId), (previous, next) {
        final previousCount = previous?.valueOrNull?.length ?? 0;
        final nextCount = next.valueOrNull?.length ?? previousCount;
        final serverIds =
            next.valueOrNull?.map((comment) => comment.id).toSet() ??
            const <String>{};
        if (serverIds.isNotEmpty && _optimisticComments.isNotEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            setState(() {
              _optimisticComments.removeWhere(
                (comment) => serverIds.contains(comment.id),
              );
            });
          });
        }
        if (_sendingComment && nextCount > previousCount) _scrollToComments();
      });
    }

    final authUser = ref.watch(authControllerProvider).valueOrNull;
    final isPortal = authUser?.isPortal ?? false;
    final myPartnerId = authUser?.userMetadata['partner_id']?.toString();
    final myName = authUser?.userMetadata['name']?.toString();
    final comments = ticket != null ? ref.watch(ticketCommentsProvider(widget.ticketId)) : null;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/tickets');
        }
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        resizeToAvoidBottomInset: true,
        body: SafeArea(
          child: Column(
            children: [
            _TicketDetailHeader(
              ticket: ticket,
              onEdit: (ticket == null || isPortal) ? null : () => _showEditDialog(ticket),
              onReassign: (ticket == null || isPortal) ? null : () => _showReassignDialog(ticket),
              onDelete: (ticket == null || isPortal) ? null : () => _confirmDeleteTicket(ticket),
              isPortal: isPortal,
            ),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                switchInCurve: Curves.easeOut,
                switchOutCurve: Curves.easeIn,
                transitionBuilder: (child, animation) {
                  return FadeTransition(
                    opacity: animation,
                    child: child,
                  );
                },
                child: ticket == null
                    ? const _TicketDetailSkeleton(key: ValueKey('skeleton'))
                    : ListView(
                        key: const ValueKey('content'),
                        controller: _scrollController,
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                        children: [
                          _TicketInfoCard(
                            ticket: ticket,
                            onReassign: isPortal ? null : () => _showReassignDialog(ticket),
                            isPortal: isPortal,
                          ),
                          if (ticket.attachments.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            _TicketAttachmentsSection(attachments: ticket.attachments),
                          ],
                          if (!isPortal) ...[
                            const SizedBox(height: 16),
                            _TicketActivitiesSection(
                              ticketId: ticket.id,
                              onAddActivity: () => _showCreateActivityDialog(ticket.id),
                            ),
                          ],
                          const SizedBox(height: 16),
                          _SectionTitle(
                            key: _commentsKey,
                            icon: LucideIcons.messageSquare,
                            title: 'Bình luận',
                          ),
                          const SizedBox(height: 10),
                          if (comments != null)
                            comments.when(
                    data: (list) {
                      final mergedComments = _mergeComments(list);
                      if (mergedComments.isEmpty) {
                        return const _SoftEmpty(text: 'Chưa có bình luận nào');
                      }
                      final hiddenCount =
                          mergedComments.length > _visibleCommentCount
                          ? mergedComments.length - _visibleCommentCount
                          : 0;
                      final visibleComments = mergedComments
                          .take(_visibleCommentCount)
                          .toList();
                      return Column(
                        children: [
                          for (final comment in visibleComments)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _CommentCard(
                                comment: comment,
                                myId: _myId,
                                myPartnerId: myPartnerId,
                                myName: myName,
                                pending: comment.id.startsWith('pending-'),
                                isTechnician: _isTechnicianComment(
                                  comment,
                                  ticket,
                                  isPortal,
                                  myPartnerId: myPartnerId,
                                  myName: myName,
                                ),
                              ),
                            ),
                          if (hiddenCount > 0) ...[
                            _LoadMoreCommentsButton(
                              hiddenCount: hiddenCount,
                              onTap: () {
                                setState(() => _visibleCommentCount += 5);
                              },
                            ),
                          ],
                        ],
                      );
                    },
                    loading: () {
                      if (_optimisticComments.isNotEmpty) {
                        return Column(
                          children: [
                            for (final comment in _optimisticComments)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: _CommentCard(
                                  comment: comment,
                                  myId: _myId,
                                  myPartnerId: myPartnerId,
                                  myName: myName,
                                  pending: true,
                                  isTechnician: _isTechnicianComment(
                                    comment,
                                    ticket,
                                    isPortal,
                                    myPartnerId: myPartnerId,
                                    myName: myName,
                                  ),
                                ),
                              ),
                          ],
                        );
                      }
                      return const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    },
                    error: (e, _) => Padding(
                      padding: const EdgeInsets.all(16),
                      child: Center(
                        child: Text(
                          'Lỗi tải bình luận: $e',
                          style: const TextStyle(color: AppColors.danger),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 72),
                ],
              ),
            ),
          ),
          if (ticket != null) ...[
            if (!isPortal)
              _TicketActionBar(
                ticket: ticket,
                currentUserId: authUser?.id,
                currentUserName: myName,
                onTake: () async {
                  try {
                    await ref.read(ticketActionsProvider).updateStatus(widget.ticketId, TicketStatus.doing);
                    ref.invalidate(ticketCommentsProvider(widget.ticketId));
                    ref.invalidate(ticketsProvider);
                    if (!mounted || !context.mounted) return;
                    AppToast.success(
                      context,
                      title: 'Đã tiếp nhận ticket',
                      message: 'Bạn đã tiếp nhận xử lý ticket này thành công.',
                    );
                    await _load();
                  } catch (e, st) {
                    if (mounted && context.mounted) {
                      showCopyableErrorDialog(context, title: 'Lỗi Nhận Ticket', error: e, stackTrace: st);
                    }
                  }
                },
                onComplete: () async {
                  final resolutionNote = await _showCompleteTicketDialog(context);
                  if (resolutionNote == null) return;
                  try {
                    await ref.read(ticketActionsProvider).updateStatus(widget.ticketId, TicketStatus.done);
                    if (resolutionNote.trim().isNotEmpty) {
                      try {
                        await ref.read(ticketCommentRepositoryProvider).add(
                          widget.ticketId,
                          'Kết quả xử lý: ${resolutionNote.trim()}',
                        );
                      } catch (_) {}
                    }
                    ref.invalidate(ticketCommentsProvider(widget.ticketId));
                    ref.invalidate(ticketsProvider);
                    if (!mounted || !context.mounted) return;
                    AppToast.success(
                      context,
                      title: 'Hoàn thành ticket',
                      message: 'Trạng thái ticket đã được cập nhật thành hoàn thành.',
                    );
                    await _load();
                  } catch (e, st) {
                    if (mounted && context.mounted) {
                      showCopyableErrorDialog(context, title: 'Lỗi Hoàn Thành Ticket', error: e, stackTrace: st);
                    }
                  }
                },
                onReopen: () async {
                  try {
                    await ref.read(ticketActionsProvider).updateStatus(widget.ticketId, TicketStatus.doing);
                    ref.invalidate(ticketCommentsProvider(widget.ticketId));
                    ref.invalidate(ticketsProvider);
                    if (!mounted || !context.mounted) return;
                    AppToast.success(
                      context,
                      title: 'Đã mở lại ticket',
                      message: 'Ticket đã được chuyển về tab Đang xử lý thành công.',
                    );
                    await _load();
                  } catch (e, st) {
                    if (mounted && context.mounted) {
                      showCopyableErrorDialog(context, title: 'Lỗi Mở Lại Ticket', error: e, stackTrace: st);
                    }
                  }
                },
              ),
            if (isPortal && ticket.status == TicketStatus.done)
              _PortalTicketResolvedBanner(
                onReopen: () async {
                  try {
                    await ref.read(ticketActionsProvider).updateStatus(widget.ticketId, TicketStatus.doing);
                    ref.invalidate(ticketCommentsProvider(widget.ticketId));
                    ref.invalidate(ticketsProvider);
                    if (!mounted || !context.mounted) return;
                    AppToast.success(
                      context,
                      title: 'Đã yêu cầu mở lại ticket',
                      message: 'Ticket đã được chuyển về tab Đang xử lý thành công.',
                    );
                    await _load();
                  } catch (e, st) {
                    if (mounted && context.mounted) {
                      showCopyableErrorDialog(context, title: 'Lỗi Mở Lại Ticket', error: e, stackTrace: st);
                    }
                  }
                },
              ),
            if (_commentAttachments.isNotEmpty)
              Container(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                color: Theme.of(context).cardColor,
                child: SizedBox(
                  height: 44,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _commentAttachments.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final item = _commentAttachments[index];
                      return Chip(
                        avatar: const Icon(LucideIcons.paperclip, size: 14),
                        label: Text(
                          item.name,
                          style: const TextStyle(fontSize: 12),
                          overflow: TextOverflow.ellipsis,
                        ),
                        deleteIcon: const Icon(LucideIcons.x, size: 14),
                        onDeleted: () {
                          setState(() {
                            _commentAttachments.removeAt(index);
                          });
                        },
                      );
                    },
                  ),
                ),
              ),
            _CommentComposer(
              controller: _commentController,
              sending: _sendingComment,
              onSubmit: _sendComment,
              onAttach: _addCommentAttachment,
              onPickImage: _pickImageComment,
            ),
          ],
          ],
        ),
      ),
      ),
    );
  }
}

/// Kiểm tra xem ticket hiện tại có phải do chính người dùng đang đăng nhập nhận hay không.
bool isTicketTakenByCurrentUser({
  required Ticket ticket,
  String? currentUserId,
  String? currentUserName,
}) {
  final assigneeName = (ticket.assignedUserName ?? '').trim();
  final normUid = (currentUserId ?? '').trim();
  final normAssignedTo = ticket.assignedTo.trim();
  final normMyName = (currentUserName ?? '').trim().toLowerCase();
  final normAssigneeName = assigneeName.toLowerCase();

  return (normUid.isNotEmpty && normAssignedTo == normUid) ||
      (normMyName.isNotEmpty &&
          normAssigneeName.isNotEmpty &&
          normAssigneeName == normMyName);
}

/// Trả về nhãn nút khóa khi ticket đã có người nhận, phân biệt chính chủ và người khác.
String resolveTicketTakenLabel({
  required Ticket ticket,
  String? currentUserId,
  String? currentUserName,
}) {
  return isTicketTakenByCurrentUser(
    ticket: ticket,
    currentUserId: currentUserId,
    currentUserName: currentUserName,
  )
      ? 'Bạn đã nhận'
      : 'Đã có người nhận';
}

class _TicketActionBar extends StatefulWidget {
  const _TicketActionBar({
    required this.ticket,
    this.currentUserId,
    this.currentUserName,
    required this.onTake,
    required this.onComplete,
    required this.onReopen,
  });

  final Ticket ticket;
  final String? currentUserId;
  final String? currentUserName;
  final Future<void> Function() onTake;
  final Future<void> Function() onComplete;
  final Future<void> Function() onReopen;

  @override
  State<_TicketActionBar> createState() => _TicketActionBarState();
}

class _TicketActionBarState extends State<_TicketActionBar> {
  bool _loadingTake = false;
  bool _loadingComplete = false;
  bool _loadingReopen = false;

  @override
  Widget build(BuildContext context) {
    final status = widget.ticket.status;
    final isDone = status == TicketStatus.done;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // UX Refinement Master Directive:
    // Trên Tab/Trạng thái "Hoàn thành", ẩn 2 nút thừa ("Đã nhận", "Đã hoàn thành"),
    // thay bằng DUY NHẤT 1 NÚT: "Mở lại ticket" màu cam / xanh nổi bật.
    if (isDone) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E293B) : Colors.white,
          border: Border(
            top: BorderSide(
              color: isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFE2E8F0),
            ),
          ),
        ),
        child: SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFD97706), // Cam nổi bật
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              elevation: 2,
            ),
            onPressed: _loadingReopen
                ? null
                : () async {
                    setState(() => _loadingReopen = true);
                    try {
                      await widget.onReopen();
                    } finally {
                      if (mounted) setState(() => _loadingReopen = false);
                    }
                  },
            icon: _loadingReopen
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(LucideIcons.rotateCcw, size: 19),
            label: Text(
              _loadingReopen ? 'Đang mở lại ticket...' : 'Mở lại ticket',
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.2,
              ),
            ),
          ),
        ),
      );
    }

    final isOverdue = widget.ticket.isOverdue;
    final isTaken = status == TicketStatus.doing || widget.ticket.assignedTo.trim().isNotEmpty;

    String takeLabel = 'Nhận ticket';
    IconData takeIcon = LucideIcons.userCheck;
    if (_loadingTake) {
      takeLabel = 'Đang nhận...';
      takeIcon = LucideIcons.userCheck;
    } else if (isOverdue) {
      takeLabel = 'Nhận (Trễ SLA)';
      takeIcon = LucideIcons.alertTriangle;
    }

    // ==========================================
    // 🔴 NÚT 2: HOÀN THÀNH TICKET (RIGHT BUTTON)
    // ==========================================
    String completeLabel = 'Hoàn thành';
    IconData completeIcon = LucideIcons.check;
    Color completeBgColor = const Color(0xFF2563EB); // Xanh dương chủ đạo
    Color completeFgColor = Colors.white;
    bool enableComplete = true;

    if (_loadingComplete) {
      completeLabel = 'Đang xử lý...';
      completeIcon = LucideIcons.checkCircle;
      completeBgColor = const Color(0xFF2563EB);
      completeFgColor = Colors.white;
      enableComplete = false;
    } else if (isOverdue) {
      completeLabel = 'Hoàn thành (Trễ SLA)';
      completeIcon = LucideIcons.check;
      completeBgColor = const Color(0xFFEF4444); // Đỏ cảnh báo trễ SLA
      completeFgColor = Colors.white;
      enableComplete = true; // Cho phép hoàn thành kể cả khi quá hạn
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        border: Border(
          top: BorderSide(
            color: isDark ? Colors.white.withValues(alpha: 0.08) : const Color(0xFFE2E8F0),
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Builder(
              builder: (context) {
                final isTakenByMe = isTicketTakenByCurrentUser(
                  ticket: widget.ticket,
                  currentUserId: widget.currentUserId,
                  currentUserName: widget.currentUserName,
                );
                final assigneeName =
                    (widget.ticket.assignedUserName ?? '').trim();
                final showOtherAssigneeInfo = isTaken && !isTakenByMe;
                return ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    elevation: showOtherAssigneeInfo ? 0 : null,
                    backgroundColor: showOtherAssigneeInfo
                        ? const Color(0xFFE2E8F0)
                        : const Color(0xFF2563EB),
                    foregroundColor: showOtherAssigneeInfo
                        ? const Color(0xFF64748B)
                        : Colors.white,
                    disabledBackgroundColor: isTaken
                        ? const Color(0xFFE2E8F0)
                        : const Color(0xFF2563EB).withValues(alpha: 0.7),
                    disabledForegroundColor:
                        isTaken ? const Color(0xFF64748B) : Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: showOtherAssigneeInfo
                      ? () {
                          AppToast.info(
                            context,
                            title: 'Ticket đã có người nhận',
                            message: assigneeName.isNotEmpty
                                ? 'Đang được xử lý bởi $assigneeName.'
                                : null,
                          );
                        }
                      : ((isTaken || _loadingTake || _loadingComplete)
                          ? null
                          : () async {
                              setState(() => _loadingTake = true);
                              try {
                                await widget.onTake();
                              } finally {
                                if (mounted) {
                                  setState(() => _loadingTake = false);
                                }
                              }
                            }),
                  icon: isTaken
                      ? const Icon(LucideIcons.userCheck, size: 18)
                      : (_loadingTake
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white),
                            )
                          : Icon(takeIcon, size: 18)),
                  label: Text(
                    isTaken
                        ? resolveTicketTakenLabel(
                            ticket: widget.ticket,
                            currentUserId: widget.currentUserId,
                            currentUserName: widget.currentUserName,
                          )
                        : takeLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                );
              },
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: completeBgColor,
                foregroundColor: completeFgColor,
                disabledBackgroundColor: completeBgColor,
                disabledForegroundColor: completeFgColor,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: (!enableComplete || _loadingTake || _loadingComplete)
                  ? null
                  : () async {
                      setState(() => _loadingComplete = true);
                      try {
                        await widget.onComplete();
                      } finally {
                        if (mounted) setState(() => _loadingComplete = false);
                      }
                    },
              icon: _loadingComplete
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : Icon(completeIcon, size: 18, color: completeFgColor),
              label: Text(
                completeLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: completeFgColor,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TicketDetailHeader extends StatelessWidget {
  const _TicketDetailHeader({
    this.ticket,
    this.onEdit,
    this.onReassign,
    this.onDelete,
    this.isPortal = false,
  });

  final Ticket? ticket;
  final VoidCallback? onEdit;
  final VoidCallback? onReassign;
  final VoidCallback? onDelete;
  final bool isPortal;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      child: Row(
        children: [
          PressableScale(
            onTap: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/tickets');
              }
            },
            child: Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: _softHeaderColor(context),
                shape: BoxShape.circle,
              ),
              child: Icon(
                LucideIcons.chevronLeft,
                color: context.textColor,
                size: 24,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Container(
              height: 42,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _softHeaderColor(context),
                borderRadius: BorderRadius.circular(22),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x0A0F172A),
                    blurRadius: 12,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(LucideIcons.ticket, color: AppColors.ticket, size: 18),
                  const SizedBox(width: 8),
                  Text(
                    ticket != null ? '#${ticket!.id} · Ticket' : 'Ticket',
                    style: TextStyle(
                      color: context.textColor,
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  if (ticket != null) ...[
                    const SizedBox(width: 6),
                    PressableScale(
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: ticket!.id));
                        AppToast.success(
                          context,
                          title: 'Đã sao chép',
                          message: 'Đã sao chép mã vé #${ticket!.id}',
                        );
                      },
                      child: Tooltip(
                        message: 'Sao chép mã vé',
                        child: Icon(
                          LucideIcons.copy,
                          size: 14,
                          color: context.textColor.withValues(alpha: 0.6),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          if (ticket != null && !isPortal && (onReassign != null || onEdit != null || onDelete != null)) ...[
            if (onReassign != null)
              PressableScale(
                onTap: onReassign,
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: _softHeaderColor(context),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    LucideIcons.userCheck,
                    color: AppColors.ticket,
                    size: 18,
                  ),
                ),
              ),
            if (onReassign != null && (onEdit != null || onDelete != null))
              const SizedBox(width: 6),
            if (onEdit != null)
              PressableScale(
                onTap: onEdit,
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: _softHeaderColor(context),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    LucideIcons.pencil,
                    color: AppColors.ticket,
                    size: 17,
                  ),
                ),
              ),
            if (onEdit != null && onDelete != null) const SizedBox(width: 6),
            if (onDelete != null)
              PressableScale(
                onTap: onDelete,
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: _softHeaderColor(context),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    LucideIcons.trash2,
                    color: AppColors.danger,
                    size: 17,
                  ),
                ),
              ),
          ] else ...[
            const SizedBox(width: 40),
          ],
        ],
      ),
    );
  }
}

Color _softHeaderColor(BuildContext context) {
  return context.isDarkMode ? AppColors.darkSurface : Colors.white;
}

class _TicketInfoCard extends StatelessWidget {
  const _TicketInfoCard({
    required this.ticket,
    this.onReassign,
    this.isPortal = false,
  });

  final Ticket ticket;
  final VoidCallback? onReassign;
  final bool isPortal;

  @override
  Widget build(BuildContext context) {
    final detail = _TicketDetailViewData.fromTicket(ticket);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _cardDecoration(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _DetailField(
            label: 'Tiêu đề',
            icon: LucideIcons.type,
            child: Text(
              ticket.title,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurface,
                fontSize: 21,
                fontWeight: FontWeight.w900,
                height: 1.18,
              ),
            ),
          ),
          const SizedBox(height: 14),
          _DetailField(
            label: 'Mô tả vấn đề',
            icon: LucideIcons.fileText,
            child: Builder(
              builder: (context) {
                final cleaned = cleanHtmlText(detail.description);
                final text = cleaned.isEmpty ? 'Chưa có mô tả vấn đề.' : cleaned;
                return SelectableText(
                  text,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
                    fontSize: 15,
                    height: 1.42,
                    fontWeight: FontWeight.w600,
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 14),
          _DetailField(
            label: 'Trạng thái & SLA',
            icon: LucideIcons.shieldAlert,
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                _InfoChip(
                  icon: LucideIcons.activity,
                  label: 'Trạng thái: ${_statusText(ticket.status)}',
                  color: _statusColor(ticket.status),
                ),
                if (ticket.isOverdue && ticket.deadline != null)
                  _InfoChip(
                    icon: LucideIcons.alertTriangle,
                    label: 'SLA: ${Dates.slaLabelVi(ticket.deadline!)} (${Dates.dateVi(ticket.deadline!)})',
                    color: AppColors.danger,
                  )
                else if (ticket.deadline != null)
                  _InfoChip(
                    icon: LucideIcons.clock,
                    label: 'SLA: ${Dates.dateVi(ticket.deadline!)}',
                    color: AppColors.textSecondary,
                  )
                else
                  const _InfoChip(
                    icon: LucideIcons.clock,
                    label: 'SLA: Không giới hạn',
                    color: AppColors.textSecondary,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          _DetailField(
            label: 'Mức độ ưu tiên',
            icon: LucideIcons.star,
            child: Row(
              children: [
                for (var i = 1; i <= 4; i++) ...[
                  Icon(
                    LucideIcons.star,
                    color: i <= _priorityStars(ticket.priority)
                        ? AppColors.ticket
                        : AppColors.textMuted,
                    size: 22,
                  ),
                  const SizedBox(width: 5),
                ],
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${ticket.priority.label} · ${ticket.priority.displayName}',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurface,
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _InfoChip(
                icon: LucideIcons.calendar,
                label: 'Ngày gửi: ${Dates.dateVi(ticket.createdAt)} ${Dates.hm(ticket.createdAt)}',
                color: AppColors.ticket,
              ),
              if (ticket.partnerName != null && ticket.partnerName!.trim().isNotEmpty && !isPortal)
                _InfoChip(
                  icon: LucideIcons.building2,
                  label: 'Khách hàng: ${ticket.partnerName!.trim()}',
                  color: AppColors.primary,
                ),
              if (ticket.assignedUserName != null && ticket.assignedUserName!.trim().isNotEmpty)
                if (isPortal)
                  _InfoChip(
                    icon: LucideIcons.userCheck,
                    label: 'Chuyên viên hỗ trợ: ${ticket.assignedUserName!.trim()}',
                    color: AppColors.success,
                  )
                else
                  PressableScale(
                    onTap: onReassign,
                    child: _InfoChip(
                      icon: LucideIcons.user,
                      label: 'Phụ trách: ${ticket.assignedUserName!.trim()}',
                      color: AppColors.success,
                    ),
                  )
              else if (!isPortal && onReassign != null)
                PressableScale(
                  onTap: onReassign,
                  child: const _InfoChip(
                    icon: LucideIcons.userPlus,
                    label: 'Chưa giao · Phân công',
                    color: AppColors.warning,
                  ),
                )
              else if (isPortal)
                const _InfoChip(
                  icon: LucideIcons.clock,
                  label: 'Đang điều phối chuyên viên',
                  color: AppColors.warning,
                ),
              if (!isPortal) ...[
                _InfoChip(
                  icon: LucideIcons.tag,
                  label: detail.tags.isEmpty ? 'Không chọn tag' : detail.tags,
                  color: AppColors.primary,
                ),
                _InfoChip(
                  icon: LucideIcons.mail,
                  label: detail.ccEmail.isEmpty
                      ? 'Không CC email'
                      : detail.ccEmail,
                  color: AppColors.chat,
                ),
                _InfoChip(
                  icon: LucideIcons.users,
                  label: detail.team.isEmpty ? 'Hỗ trợ chung' : detail.team,
                  color: AppColors.ticket,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _TicketDetailViewData {
  const _TicketDetailViewData({
    required this.description,
    required this.ccEmail,
    required this.tags,
    required this.team,
  });

  final String description;
  final String ccEmail;
  final String tags;
  final String team;

  factory _TicketDetailViewData.fromTicket(Ticket ticket) {
    final rawDescription = ticket.description?.trim() ?? '';
    final lines = rawDescription
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    var ccEmail = '';
    final descriptionLines = <String>[];

    for (final line in lines) {
      if (line.toLowerCase().startsWith('cc email:')) {
        ccEmail = line.substring(line.indexOf(':') + 1).trim();
      } else if (!line.toLowerCase().startsWith('tài liệu:')) {
        descriptionLines.add(line);
      }
    }

    return _TicketDetailViewData(
      description: descriptionLines.join('\n'),
      ccEmail: ccEmail,
      tags: ticket.tagLabels.join(', '),
      team: ticket.category ?? '',
    );
  }
}

class _DetailField extends StatelessWidget {
  const _DetailField({
    required this.label,
    required this.icon,
    required this.child,
  });

  final String label;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFE),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isDark ? Colors.white.withValues(alpha: 0.06) : context.borderColor,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: AppColors.ticket, size: 17),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  color: isDark ? Colors.white70 : context.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? color.withValues(alpha: 0.15) : context.softColor(color),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: color.withValues(alpha: isDark ? 0.3 : 0.14),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: isDark ? color.withValues(alpha: 0.9) : color, size: 15),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 230),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: isDark ? Colors.white.withValues(alpha: 0.9) : color,
                fontSize: 12,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LoadMoreCommentsButton extends StatelessWidget {
  const _LoadMoreCommentsButton({
    required this.hiddenCount,
    required this.onTap,
  });

  final int hiddenCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return PressableScale(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: isDark
              ? const Color(0xFF2563EB).withValues(alpha: 0.15)
              : AppColors.soft(AppColors.primary),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: const Color(0xFF2563EB).withValues(alpha: isDark ? 0.3 : 0.12),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              LucideIcons.chevronsDown,
              color: Color(0xFF2563EB),
              size: 17,
            ),
            const SizedBox(width: 7),
            Text(
              'Xem thêm $hiddenCount bình luận cũ',
              style: TextStyle(
                color: isDark ? const Color(0xFF60A5FA) : AppColors.primary,
                fontSize: 13,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

typedef _CommentCard = TicketCommentCard;
typedef _CommentComposer = TicketCommentComposer;

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({super.key, required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      children: [
        Icon(icon, size: 18, color: isDark ? const Color(0xFF60A5FA) : AppColors.primary),
        const SizedBox(width: 8),
        Text(
          title,
          style: TextStyle(
            color: isDark ? Colors.white : AppColors.textPrimary,
            fontSize: 15,
            fontWeight: FontWeight.w900,
          ),
        ),
      ],
    );
  }
}

class _SoftEmpty extends StatelessWidget {
  const _SoftEmpty({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Center(
        child: Text(
          text,
          style: const TextStyle(
            color: AppColors.textMuted,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

BoxDecoration _cardDecoration(BuildContext context, {double radius = 22}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return BoxDecoration(
    color: isDark ? const Color(0xFF1E293B) : Colors.white,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(
      color: isDark ? Colors.white.withValues(alpha: 0.08) : AppColors.border.withValues(alpha: 0.7),
    ),
    boxShadow: [
      BoxShadow(
        color: isDark ? Colors.black.withValues(alpha: 0.25) : const Color(0x0A0F172A),
        blurRadius: 16,
        offset: const Offset(0, 8),
      ),
    ],
  );
}

int _priorityStars(TicketPriority priority) => switch (priority) {
  TicketPriority.p1 => 4,
  TicketPriority.p2 => 3,
  TicketPriority.p3 => 2,
  TicketPriority.p4 => 1,
};

Color _statusColor(TicketStatus status) => switch (status) {
  TicketStatus.todo => const Color(0xFF64748B),
  TicketStatus.doing => const Color(0xFFD97706),
  TicketStatus.done => const Color(0xFF10B981),
};

String _statusText(TicketStatus status) => switch (status) {
  TicketStatus.todo => 'Chờ xử lý',
  TicketStatus.doing => 'Đang xử lý',
  TicketStatus.done => 'Hoàn thành',
};

class _TicketAttachmentsSection extends StatelessWidget {
  const _TicketAttachmentsSection({required this.attachments});

  final List<MobileAttachment> attachments;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (attachments.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionTitle(
          icon: LucideIcons.paperclip,
          title: 'Tệp đính kèm (${attachments.length})',
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: _cardDecoration(context),
          child: Column(
            children: [
              for (var i = 0; i < attachments.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 16,
                    color: isDark ? Colors.white12 : AppColors.border,
                  ),
                _AttachmentTile(
                  attachment: attachments[i],
                  index: i + 1,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _AttachmentTile extends StatelessWidget {
  const _AttachmentTile({
    required this.attachment,
    this.index,
  });

  final MobileAttachment attachment;
  final int? index;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ext = attachment.name.contains('.')
        ? attachment.name.split('.').last.toLowerCase()
        : '';
    final isImage = switch (ext) {
      'jpg' || 'jpeg' || 'png' || 'gif' || 'webp' => true,
      _ => (attachment.mimetype?.startsWith('image/') ?? false),
    };
    final IconData icon = switch (ext) {
      'pdf' => LucideIcons.fileText,
      'jpg' || 'jpeg' || 'png' || 'gif' || 'webp' => LucideIcons.image,
      'xls' || 'xlsx' || 'csv' => LucideIcons.fileSpreadsheet,
      'doc' || 'docx' || 'txt' => LucideIcons.fileCode,
      _ => LucideIcons.paperclip,
    };

    final fileSizeText = _formatFileSize(attachment.fileSize);

    final rawName = attachment.name.trim();
    final lowerName = rawName.toLowerCase();
    final isInvalidName = rawName.isEmpty ||
        lowerName == 'undefined' ||
        lowerName == 'null' ||
        lowerName == 'false' ||
        lowerName == 'none';

    final isGenericClipboardImage = isImage &&
        RegExp(r'^(image|screenshot|clipboard|pasted_image|untitled)(\.[a-z0-9]+)?$')
            .hasMatch(lowerName);

    final String displayName;
    final String subtitleText;

    if (isInvalidName) {
      final label = index != null ? 'Tệp đính kèm #$index' : 'Tệp đính kèm #${attachment.id}';
      displayName = label;
      subtitleText = fileSizeText;
    } else if (isGenericClipboardImage) {
      final label = index != null ? 'Ảnh đính kèm #$index' : 'Ảnh đính kèm';
      displayName = label;
      subtitleText = fileSizeText.isNotEmpty ? '$rawName · $fileSizeText' : rawName;
    } else {
      displayName = rawName;
      subtitleText = fileSizeText;
    }

    Widget thumbnail;
    if (isImage) {
      final key = 'att_${attachment.id}';
      final memBytes = ChatV2AttachmentImage.imageCache[key] ??
          ChatV2AttachmentImage.imageCache[displayName];
      final fullUrl = odooApiClient.authenticatedUrl(
        attachment.downloadUrl ??
            '/api/v1/mobile/attachments/${attachment.id}/download',
        accessToken: attachment.accessToken,
      );

      thumbnail = ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 40,
          height: 40,
          child: memBytes != null && memBytes.isNotEmpty
              ? Image.memory(
                  memBytes,
                  cacheWidth: decodePx(context, 40),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                )
              : (fullUrl.isNotEmpty
                  ? Image.network(
                      fullUrl,
                      cacheWidth: decodePx(context, 40),
                      fit: BoxFit.cover,
                      headers: odooApiClient.authHeaders,
                      errorBuilder: (context, error, stackTrace) => _buildFallbackIcon(isDark, icon),
                      loadingBuilder: (context, child, progress) {
                        if (progress == null) return child;
                        return _buildFallbackIcon(isDark, icon);
                      },
                    )
                  : _buildFallbackIcon(isDark, icon)),
        ),
      );
    } else {
      thumbnail = _buildFallbackIcon(isDark, icon);
    }

    Future<void> openInApp() async {
      final effectiveUrl = odooApiClient.authenticatedUrl(
        attachment.downloadUrl ??
            '/api/v1/mobile/attachments/${attachment.id}/download',
        accessToken: attachment.accessToken,
      );

      if (isImage) {
        Navigator.of(context).push(
          ChatV2ImageViewerScreen.route(
            imageUrl: effectiveUrl,
            title: displayName,
            attachmentId: attachment.id.toString(),
          ),
        );
      } else {
        await ChatV2AttachmentViewer.open(
          context: context,
          filename: displayName,
          attachmentId: attachment.id,
          downloadUrl: effectiveUrl,
          accessToken: attachment.accessToken,
        );
      }
    }

    Future<void> saveToDevice() async {
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text('Đang tải tệp: $displayName...'),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
      try {
        final bytes = await MobileAttachmentRepository().fetchBytes(
          attachment.id,
          accessToken: attachment.accessToken,
        );
        if (isImage) {
          await GallerySaver.saveImage(
            bytes: bytes,
            fileName: displayName,
          );
        } else {
          await saveBytesToFile(bytes, displayName);
        }
        if (context.mounted) {
          messenger.hideCurrentSnackBar();
          messenger.showSnackBar(
            SnackBar(
              content: Text('Đã lưu tệp: $displayName'),
              duration: const Duration(seconds: 3),
              backgroundColor: const Color(0xFF00C83A),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      } catch (e) {
        if (context.mounted) {
          messenger.hideCurrentSnackBar();
          messenger.showSnackBar(
            SnackBar(
              content: Text('Lỗi tải tệp: $e'),
              duration: const Duration(seconds: 3),
              backgroundColor: const Color(0xFFE11D48),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
    }

    return PressableScale(
      onTap: openInApp,
      child: Row(
        children: [
          thumbnail,
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isDark ? Colors.white : Theme.of(context).colorScheme.onSurface,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (subtitleText.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitleText,
                    style: TextStyle(
                      color: isDark ? Colors.white60 : AppColors.textMuted,
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          PressableScale(
            onTap: saveToDevice,
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.06)
                    : Colors.black.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                LucideIcons.download,
                color: isDark ? Colors.white70 : AppColors.textMuted,
                size: 18,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFallbackIcon(bool isDark, IconData icon) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: isDark
            ? const Color(0xFF00C83A).withValues(alpha: 0.15)
            : AppColors.soft(AppColors.primary),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        icon,
        color: isDark ? const Color(0xFF00C83A) : AppColors.primary,
        size: 20,
      ),
    );
  }

  String _formatFileSize(int? bytes) {
    if (bytes == null || bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class _TicketActivitiesSection extends ConsumerWidget {
  const _TicketActivitiesSection({
    required this.ticketId,
    this.onAddActivity,
  });

  final String ticketId;
  final VoidCallback? onAddActivity;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activitiesAsync = ref.watch(ticketActivitiesProvider(ticketId));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const _SectionTitle(
              icon: LucideIcons.history,
              title: 'Hoạt động',
            ),
            if (onAddActivity != null)
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.ticket,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: onAddActivity,
                icon: const Icon(LucideIcons.plus, size: 15),
                label: const Text(
                  'Thêm',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        activitiesAsync.when(
          data: (activities) {
            if (activities.isEmpty) {
              return const _SoftEmpty(text: 'Chưa có hoạt động nào');
            }
            return Container(
              padding: const EdgeInsets.all(14),
              decoration: _cardDecoration(context),
              child: Column(
                children: [
                  for (var i = 0; i < activities.length; i++) ...[
                    if (i > 0)
                      Divider(
                        height: 18,
                        color: isDark ? Colors.white12 : AppColors.border,
                      ),
                    _ActivityItemTile(
                      activity: activities[i],
                      ticketId: ticketId,
                    ),
                  ],
                ],
              ),
            );
          },
          loading: () => const Padding(
            padding: EdgeInsets.all(12),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          ),
          error: (e, st) => Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: _cardDecoration(context),
            child: Row(
              children: [
                const Icon(LucideIcons.alertCircle, color: AppColors.danger, size: 18),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Không thể tải lịch sử hoạt động',
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => ref.invalidate(ticketActivitiesProvider(ticketId)),
                  child: const Text('Thử lại'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ActivityItemTile extends ConsumerWidget {
  const _ActivityItemTile({
    required this.activity,
    required this.ticketId,
  });

  final TicketActivity activity;
  final String ticketId;

  Future<void> _handleComplete(BuildContext context, WidgetRef ref) async {
    final feedbackCtrl = TextEditingController();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(LucideIcons.checkCircle2, color: AppColors.success, size: 20),
            SizedBox(width: 8),
            Text('Hoàn thành hoạt động', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Xác nhận hoàn thành "${activity.summary.isNotEmpty ? activity.summary : (activity.activityTypeName ?? 'hoạt động này')}"?',
              style: const TextStyle(fontSize: 14),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: feedbackCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Ghi chú phản hồi (tùy chọn)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.success,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hoàn tất'),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      try {
        await ref.read(activityLogActionsProvider).markDone(
          activity.id,
          ticketId: ticketId,
          feedback: feedbackCtrl.text.trim().isNotEmpty ? feedbackCtrl.text.trim() : null,
        );
        if (context.mounted) {
          AppToast.success(context, title: 'Thành công', message: 'Đã hoàn thành hoạt động.');
        }
      } catch (e) {
        if (context.mounted) {
          AppToast.error(context, title: 'Lỗi', message: '$e');
        }
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isDone = activity.isDone;
    final dateStr = activity.createDate != null
        ? '${Dates.dateVi(activity.createDate!)} ${Dates.hm(activity.createDate!)}'
        : (activity.dateDeadline != null ? Dates.dateVi(activity.dateDeadline!) : '');

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          margin: const EdgeInsets.only(top: 2),
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: isDone
                ? (isDark ? AppColors.success.withValues(alpha: 0.2) : AppColors.soft(AppColors.success))
                : (isDark ? AppColors.ticket.withValues(alpha: 0.15) : AppColors.soft(AppColors.ticket)),
            shape: BoxShape.circle,
          ),
          child: Icon(
            isDone ? LucideIcons.check : LucideIcons.clock,
            color: isDone ? AppColors.success : AppColors.ticket,
            size: 14,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      activity.userName?.isNotEmpty == true
                          ? activity.userName!
                          : 'Hệ thống',
                      style: TextStyle(
                        color: isDark ? Colors.white : Theme.of(context).colorScheme.onSurface,
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (dateStr.isNotEmpty)
                    Text(
                      dateStr,
                      style: TextStyle(
                        color: isDark ? Colors.white54 : AppColors.textMuted,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                activity.summary.isNotEmpty
                    ? activity.summary
                    : (activity.activityTypeName ?? 'Cập nhật hoạt động'),
                style: TextStyle(
                  color: isDark ? const Color(0xFFCBD5E1) : AppColors.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  decoration: isDone ? TextDecoration.lineThrough : null,
                ),
              ),
              if (activity.note.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  activity.note,
                  style: TextStyle(
                    color: isDark ? Colors.white54 : AppColors.textMuted,
                    fontSize: 12,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (!isDone) ...[
          const SizedBox(width: 8),
          IconButton(
            icon: const Icon(LucideIcons.checkCircle, color: AppColors.success, size: 20),
            tooltip: 'Hoàn thành hoạt động',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            onPressed: () => _handleComplete(context, ref),
          ),
        ],
      ],
    );
  }
}

class _TicketDetailSkeleton extends StatelessWidget {
  const _TicketDetailSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final skeletonBase = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final skeletonSub = isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: _cardDecoration(context),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 80,
                    height: 20,
                    decoration: BoxDecoration(
                      color: skeletonBase,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  const Spacer(),
                  Container(
                    width: 60,
                    height: 20,
                    decoration: BoxDecoration(
                      color: skeletonBase,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                height: 18,
                decoration: BoxDecoration(
                  color: skeletonSub,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(height: 8),
              Container(
                width: 220,
                height: 18,
                decoration: BoxDecoration(
                  color: skeletonSub,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    width: 90,
                    height: 28,
                    decoration: BoxDecoration(
                      color: skeletonBase,
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    width: 80,
                    height: 28,
                    decoration: BoxDecoration(
                      color: skeletonBase,
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Container(
          height: 110,
          decoration: _cardDecoration(context),
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 100,
                height: 16,
                decoration: BoxDecoration(
                  color: skeletonBase,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                height: 14,
                decoration: BoxDecoration(
                  color: skeletonSub,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(height: 8),
              Container(
                width: 180,
                height: 14,
                decoration: BoxDecoration(
                  color: skeletonSub,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PortalTicketResolvedBanner extends StatefulWidget {
  const _PortalTicketResolvedBanner({
    required this.onReopen,
  });

  final Future<void> Function() onReopen;

  @override
  State<_PortalTicketResolvedBanner> createState() => _PortalTicketResolvedBannerState();
}

class _PortalTicketResolvedBannerState extends State<_PortalTicketResolvedBanner> {
  bool _loading = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF0FDF4),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? AppColors.success.withValues(alpha: 0.3) : const Color(0xFFBBF7D0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(LucideIcons.checkCircle2, color: AppColors.success, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Yêu cầu đã hoàn thành',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: isDark ? Colors.white : const Color(0xFF166534),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Sự cố đã được chuyên viên hỗ trợ xử lý xong. Nếu bạn cần hỗ trợ thêm hoặc vấn đề vẫn tiếp diễn, bạn có thể yêu cầu mở lại hoặc gửi phản hồi bên dưới.',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.35,
              color: isDark ? Colors.white70 : const Color(0xFF15803D),
            ),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: isDark ? Colors.white : const Color(0xFF166534),
                side: BorderSide(
                  color: isDark ? Colors.white24 : const Color(0xFF86EFAC),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: _loading
                  ? null
                  : () async {
                      setState(() => _loading = true);
                      try {
                        await widget.onReopen();
                      } finally {
                        if (mounted) setState(() => _loading = false);
                      }
                    },
              icon: _loading
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(LucideIcons.rotateCcw, size: 15),
              label: Text(
                _loading ? 'Đang xử lý...' : 'Cần hỗ trợ thêm / Mở lại',
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TicketCommentAttachmentDraft {
  const _TicketCommentAttachmentDraft({
    required this.name,
    required this.bytes,
    this.filePath,
    this.fileSize,
    this.mimetype,
  });

  final String name;
  final Uint8List bytes;
  final String? filePath;
  final int? fileSize;
  final String? mimetype;
}

enum _CommentAttachmentSource { photo, camera, document }

class _CommentAttachmentSourceSheet extends StatelessWidget {
  const _CommentAttachmentSourceSheet();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : const Color(0xFFCBD5E1),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Đính kèm tệp / hình ảnh',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _CommentSourceTile(
                    icon: LucideIcons.image,
                    label: 'Thư viện',
                    color: const Color(0xFF0284C7),
                    onTap: () => Navigator.pop(context, _CommentAttachmentSource.photo),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _CommentSourceTile(
                    icon: LucideIcons.camera,
                    label: 'Máy ảnh',
                    color: const Color(0xFF16A34A),
                    onTap: () => Navigator.pop(context, _CommentAttachmentSource.camera),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _CommentSourceTile(
                    icon: LucideIcons.fileText,
                    label: 'Tài liệu',
                    color: const Color(0xFFD97706),
                    onTap: () => Navigator.pop(context, _CommentAttachmentSource.document),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CommentSourceTile extends StatelessWidget {
  const _CommentSourceTile({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return PressableScale(
      onTap: onTap,
      child: Container(
        height: 84,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: isDark ? 0.16 : 0.08),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color.withValues(alpha: 0.2)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: color, size: 24),
            const SizedBox(height: 6),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _commentMimetypeForName(String name) {
  final ext = name.split('.').last.toLowerCase();
  return switch (ext) {
    'png' => 'image/png',
    'jpg' || 'jpeg' => 'image/jpeg',
    'webp' => 'image/webp',
    'gif' => 'image/gif',
    'pdf' => 'application/pdf',
    'doc' => 'application/msword',
    'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls' => 'application/vnd.ms-excel',
    'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'txt' => 'text/plain',
    _ => 'application/octet-stream',
  };
}
