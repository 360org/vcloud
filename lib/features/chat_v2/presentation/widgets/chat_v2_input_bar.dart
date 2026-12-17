import 'dart:async';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:geolocator/geolocator.dart';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../../../core/api/odoo_api_client.dart';
import '../../application/chat_v2_channels_controller.dart';
import '../../data/models/chat_v2_channel.dart';
import '../theme/chat_v2_theme.dart';
import 'chat_v2_create_poll_sheet.dart';

String _removeVietnameseDiacritics(String str) {
  var result = str;
  result = result.replaceAll(RegExp(r'[àáạảãâầấậẩẫăằắặẳẵ]'), 'a');
  result = result.replaceAll(RegExp(r'[ÀÁẠẢÃÂẦẤẬẨẪĂẰẮẶẲẴ]'), 'A');
  result = result.replaceAll(RegExp(r'[èéẹẻẽêềếệểễ]'), 'e');
  result = result.replaceAll(RegExp(r'[ÈÉẸẺẼÊỀẾỆỂỄ]'), 'E');
  result = result.replaceAll(RegExp(r'[ìíịỉĩ]'), 'i');
  result = result.replaceAll(RegExp(r'[ÌÍỊỈĨ]'), 'I');
  result = result.replaceAll(RegExp(r'[òóọỏõôồốộổỗơờớợởỡ]'), 'o');
  result = result.replaceAll(RegExp(r'[ÒÓỌỎÕÔỒỐỘỔỖƠỜỚỢỞỠ]'), 'O');
  result = result.replaceAll(RegExp(r'[ùúụủũưừứựửữ]'), 'u');
  result = result.replaceAll(RegExp(r'[ÙÚỤỦŨƯỪỨỰỬỮ]'), 'U');
  result = result.replaceAll(RegExp(r'[ỳýỵỷỹ]'), 'y');
  result = result.replaceAll(RegExp(r'[ỲÝỴỶỸ]'), 'Y');
  result = result.replaceAll(RegExp(r'[đ]'), 'd');
  result = result.replaceAll(RegExp(r'[Đ]'), 'D');
  return result;
}

class ChatV2InputBar extends StatefulWidget {
  const ChatV2InputBar({
    super.key,
    required this.onSend,
    this.onCreateTicket,
    this.onSendImage,
    this.onSendBatchImages,
    this.onSendFile,
    this.onTyping,
    this.onCreatePoll,
    this.channelId,
    this.channelMembers = const [],
    this.isSending = false,
    this.isGroup = false,
    this.controller,
    this.focusNode,
  });

  final String? channelId;
  final List<ChatV2Member> channelMembers;
  final VoidCallback? onCreatePoll;
  final Future<void> Function(
    String text, {
    List<int>? partnerIds,
    List<Map<String, dynamic>>? mentionedPartners,
  }) onSend;
  final Future<Map<String, dynamic>> Function(String title)? onCreateTicket;
  final Future<void> Function({
    required Uint8List bytes,
    required String filename,
    String? filePath,
    int? fileSize,
    String? mimetype,
    String? caption,
  })? onSendImage;
  final Future<void> Function({
    required List<({String filename, Uint8List bytes, String? mimetype})> files,
    String? caption,
  })? onSendBatchImages;
  final Future<void> Function({
    required Uint8List bytes,
    required String filename,
    String? filePath,
    int? fileSize,
    String? mimetype,
    String? caption,
  })? onSendFile;
  final void Function(bool isTyping)? onTyping;
  final bool isGroup;
  final bool isSending;
  final TextEditingController? controller;
  final FocusNode? focusNode;

  @override
  State<ChatV2InputBar> createState() => _ChatV2InputBarState();
}

class _ChatV2InputBarState extends State<ChatV2InputBar> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  final FocusNode _keyboardListenerFocusNode = FocusNode(skipTraversal: true);
  final ImagePicker _picker = ImagePicker();
  bool _hasText = false;
  bool _isUploading = false;
  bool _isFocused = false;

  Uint8List? _selectedBytes;
  String? _selectedFilePath;
  int? _selectedFileSize;
  String? _selectedFilename;
  String? _selectedMimetype;
  bool _isSelectedImage = false;
  bool _isSelectedVideo = false;
  Timer? _typingDebounce;
  bool _isTyping = false;

  bool get _hasSelectedAttachment =>
      _selectedBytes != null ||
      (_selectedFilePath != null && _selectedFilePath!.isNotEmpty);

  // Tracked mentions
  final Map<String, ChatV2Member> _trackedMentions = {};
  List<ChatV2Member> _mentionSuggestions = [];
  int _mentionQueryStartIndex = -1;
  int _selectedMentionIndex = 0;
  final ScrollController _mentionScrollController = ScrollController();

  // Channel mentions (#channel)
  List<ChatV2Channel> _channelSuggestions = [];
  int _channelQueryStartIndex = -1;
  int _selectedChannelIndex = 0;

  // Slash command (/ticket)
  bool _showTicketSlashSuggestion = false;

  // Voice recording state
  final AudioRecorder _audioRecorder = AudioRecorder();
  bool _isRecording = false;
  bool _isRecordCancelled = false;
  Duration _recordDuration = Duration.zero;
  Timer? _recordTimer;
  AudioEncoder _currentEncoder = AudioEncoder.aacLc;
  bool _isHandlingSend = false;

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? TextEditingController();
    _focusNode = widget.focusNode ?? FocusNode();
    _controller.addListener(_onTextChanged);
    _focusNode.addListener(_onFocusChanged);
  }

  void _onFocusChanged() {
    if (mounted && _isFocused != _focusNode.hasFocus) {
      setState(() => _isFocused = _focusNode.hasFocus);
    }
  }

  void _onTextChanged() {
    final rawText = _controller.text;
    final hasContent = rawText.trim().isNotEmpty;
    if (_hasText != hasContent) {
      setState(() => _hasText = hasContent);
    }
    if (widget.onTyping != null) {
      if (!_isTyping) {
        _isTyping = true;
        widget.onTyping!(true);
      }
      _typingDebounce?.cancel();
      _typingDebounce = Timer(const Duration(seconds: 2), () {
        _isTyping = false;
        widget.onTyping!(false);
      });
    }

    _checkMentionTrigger(rawText);
  }

  void _checkMentionTrigger(String text) {
    final cursor = _controller.selection.baseOffset;
    if (cursor < 0) return;
    if (cursor > text.length) {
      if (_mentionSuggestions.isNotEmpty ||
          _channelSuggestions.isNotEmpty ||
          _showTicketSlashSuggestion) {
        setState(() {
          _mentionSuggestions = [];
          _mentionQueryStartIndex = -1;
          _channelSuggestions = [];
          _channelQueryStartIndex = -1;
          _showTicketSlashSuggestion = false;
        });
      }
      return;
    }

    final textBeforeCursor = text.substring(0, cursor);

    // 1. Kiểm tra trigger @ (thuần tag thành viên theo chuẩn Odoo Discuss)
    final lastAtIndex = textBeforeCursor.lastIndexOf('@');
    if (lastAtIndex != -1) {
      final isStart = lastAtIndex == 0 ||
          textBeforeCursor[lastAtIndex - 1] == ' ' ||
          textBeforeCursor[lastAtIndex - 1] == '\n';
      final query = textBeforeCursor.substring(lastAtIndex + 1);

      if (isStart && !query.contains('\n') && query.length <= 30) {
        final qLower = query.toLowerCase().trim();
        final qNormalized = _removeVietnameseDiacritics(qLower);

        final scored = <({ChatV2Member member, int score})>[];
        for (final m in widget.channelMembers) {
          if (m.isMe) continue;
          if (qLower.isEmpty) {
            scored.add((member: m, score: 0));
            continue;
          }

          final nLower = m.name.toLowerCase();
          final nNormalized = _removeVietnameseDiacritics(nLower);

          // Tách email chỉ lấy phần username trước ký tự '@' (VD: 'anhndq' từ 'anhndq@vuahethong.net')
          // TUYỆT ĐỐI không kiểm tra domain phía sau như 'vuahethong.net' làm gõ '@t' bị match nhầm toàn bộ công ty!
          final emailRaw = m.email ?? '';
          final emailUser = emailRaw.contains('@')
              ? emailRaw.split('@').first.toLowerCase()
              : emailRaw.toLowerCase();

          int score = 0;
          // 1. Tên bắt đầu bằng từ khóa (Ưu tiên cao nhất: 100 điểm)
          if (nLower.startsWith(qLower) || nNormalized.startsWith(qNormalized)) {
            score = 100;
          } else {
            // 2. Bất kỳ từ nào trong họ tên bắt đầu bằng từ khóa (80 điểm, VD: 'Tân' trong 'Ma Nguyễn Nhật Tân' khi gõ 't')
            final wordsLower = nLower.split(RegExp(r'\s+'));
            final wordsNormalized = nNormalized.split(RegExp(r'\s+'));
            final hasWordStart = wordsLower.any((w) => w.startsWith(qLower)) ||
                wordsNormalized.any((w) => w.startsWith(qNormalized));
            if (hasWordStart) {
              score = 80;
            } else if (nLower.contains(qLower) || nNormalized.contains(qNormalized)) {
              // 3. Tên chứa từ khóa ở bất kỳ vị trí nào (60 điểm)
              score = 60;
            } else if (emailUser.isNotEmpty && emailUser.startsWith(qLower)) {
              // 4. Email username bắt đầu bằng từ khóa (40 điểm)
              score = 40;
            } else if (emailUser.isNotEmpty && emailUser.contains(qLower)) {
              // 5. Email username chứa từ khóa (20 điểm)
              score = 20;
            } else if (qLower.contains('@') && emailRaw.toLowerCase().contains(qLower)) {
              // 6. Tìm kiếm đích danh có chứa ký tự '@' theo địa chỉ email đầy đủ (10 điểm)
              score = 10;
            }
          }

          if (score > 0) {
            scored.add((member: m, score: score));
          }
        }

        if (qLower.isNotEmpty) {
          scored.sort((a, b) => b.score.compareTo(a.score));
        }

        final matches = scored.map((e) => e.member).toList();

        if (matches.isNotEmpty) {
          setState(() {
            _mentionSuggestions = matches;
            _mentionQueryStartIndex = lastAtIndex;
            _selectedMentionIndex = 0;
            _channelSuggestions = [];
            _channelQueryStartIndex = -1;
            _showTicketSlashSuggestion = false;
          });
          return;
        }
      }
    }

    // 2. Kiểm tra trigger # (kênh trò chuyện)
    final lastHashIndex = textBeforeCursor.lastIndexOf('#');
    if (lastHashIndex != -1) {
      final isStart = lastHashIndex == 0 ||
          textBeforeCursor[lastHashIndex - 1] == ' ' ||
          textBeforeCursor[lastHashIndex - 1] == '\n';
      final query = textBeforeCursor.substring(lastHashIndex + 1);

      if (isStart && !query.contains('\n') && query.length <= 30) {
        final qLower = query.toLowerCase().trim();
        final qNormalized = _removeVietnameseDiacritics(qLower);
        final allChannels = ChatV2ChannelLocalCache.cached;
        final scoredChannels = <({ChatV2Channel channel, int score})>[];
        for (final c in allChannels) {
          if (c.id == widget.channelId) continue;
          if (qLower.isEmpty) {
            scoredChannels.add((channel: c, score: 0));
            continue;
          }
          final cLower = c.displayName.toLowerCase();
          final cNormalized = _removeVietnameseDiacritics(cLower);

          int score = 0;
          if (cLower.startsWith(qLower) || cNormalized.startsWith(qNormalized)) {
            score = 100;
          } else {
            final wordsLower = cLower.split(RegExp(r'\s+'));
            final wordsNormalized = cNormalized.split(RegExp(r'\s+'));
            final hasWordStart = wordsLower.any((w) => w.startsWith(qLower)) ||
                wordsNormalized.any((w) => w.startsWith(qNormalized));
            if (hasWordStart) {
              score = 80;
            } else if (cLower.contains(qLower) || cNormalized.contains(qNormalized)) {
              score = 60;
            }
          }
          if (score > 0) {
            scoredChannels.add((channel: c, score: score));
          }
        }

        if (qLower.isNotEmpty) {
          scoredChannels.sort((a, b) => b.score.compareTo(a.score));
        }

        final channelMatches = scoredChannels.map((e) => e.channel).toList();

        if (channelMatches.isNotEmpty) {
          setState(() {
            _channelSuggestions = channelMatches;
            _channelQueryStartIndex = lastHashIndex;
            _selectedChannelIndex = 0;
            _mentionSuggestions = [];
            _mentionQueryStartIndex = -1;
            _showTicketSlashSuggestion = false;
          });
          return;
        }
      }
    }

    // 3. Kiểm tra trigger / (Odoo Discuss Slash Command: /ticket)
    if (textBeforeCursor.startsWith('/') &&
        !textBeforeCursor.contains(' ') &&
        !textBeforeCursor.contains('\n') &&
        textBeforeCursor.length <= 20) {
      final slashQuery = _removeVietnameseDiacritics(
        textBeforeCursor.substring(1).toLowerCase().trim(),
      );
      final matchesSlashTicket = slashQuery.isEmpty ||
          'ticket'.startsWith(slashQuery) ||
          'phieu'.startsWith(slashQuery) ||
          'hotro'.startsWith(slashQuery);
      if (matchesSlashTicket) {
        setState(() {
          _showTicketSlashSuggestion = true;
          _mentionSuggestions = [];
          _mentionQueryStartIndex = -1;
          _channelSuggestions = [];
          _channelQueryStartIndex = -1;
        });
        return;
      }
    }

    if (_mentionSuggestions.isNotEmpty ||
        _channelSuggestions.isNotEmpty ||
        _showTicketSlashSuggestion) {
      setState(() {
        _mentionSuggestions = [];
        _mentionQueryStartIndex = -1;
        _selectedMentionIndex = 0;
        _channelSuggestions = [];
        _channelQueryStartIndex = -1;
        _selectedChannelIndex = 0;
        _showTicketSlashSuggestion = false;
      });
    }
  }

  void _selectSlashTicketCommand() {
    _controller.clear();
    setState(() {
      _hasText = false;
      _showTicketSlashSuggestion = false;
      _mentionSuggestions = [];
      _mentionQueryStartIndex = -1;
      _channelSuggestions = [];
      _channelQueryStartIndex = -1;
    });
    _handleCreateTicketAction();
  }

  void _selectMention(ChatV2Member member) {
    if (_mentionQueryStartIndex < 0) return;

    final text = _controller.text;
    final cursor = _controller.selection.baseOffset;
    int endIdx = cursor;
    if (endIdx < _mentionQueryStartIndex || endIdx > text.length) {
      final spaceIdx = text.indexOf(' ', _mentionQueryStartIndex);
      endIdx = spaceIdx != -1 ? spaceIdx : text.length;
    }
    final prefix = text.substring(0, _mentionQueryStartIndex);
    final suffix = text.substring(endIdx);

    final insertText = '@${member.name} ';
    final newText = '$prefix$insertText$suffix';
    _trackedMentions[member.name] = member;

    _controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: prefix.length + insertText.length),
    );

    setState(() {
      _mentionSuggestions = [];
      _mentionQueryStartIndex = -1;
      _selectedMentionIndex = 0;
    });
    _focusNode.requestFocus();
  }

  void _selectChannelMention(ChatV2Channel channel) {
    if (_channelQueryStartIndex < 0) return;
    final text = _controller.text;
    final cursor = _controller.selection.baseOffset;
    int endIdx = cursor;
    if (endIdx < _channelQueryStartIndex || endIdx > text.length) {
      final spaceIdx = text.indexOf(' ', _channelQueryStartIndex);
      endIdx = spaceIdx != -1 ? spaceIdx : text.length;
    }
    final prefix = text.substring(0, _channelQueryStartIndex);
    final suffix = text.substring(endIdx);

    final insertText = '#${channel.displayName} ';
    final newText = '$prefix$insertText$suffix';

    _controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: prefix.length + insertText.length),
    );

    setState(() {
      _channelSuggestions = [];
      _channelQueryStartIndex = -1;
      _selectedChannelIndex = 0;
    });
    _focusNode.requestFocus();
  }

  @override
  void dispose() {
    _typingDebounce?.cancel();
    _recordTimer?.cancel();
    _audioRecorder.dispose();
    _mentionScrollController.dispose();
    _controller.removeListener(_onTextChanged);
    _focusNode.removeListener(_onFocusChanged);
    if (widget.controller == null) _controller.dispose();
    if (widget.focusNode == null) _focusNode.dispose();
    _keyboardListenerFocusNode.dispose();
    super.dispose();
  }

  Future<void> _startRecording() async {
    if (_isRecording) return;
    try {
      final hasPerm = await _audioRecorder.hasPermission();
      if (!hasPerm) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Vui lòng cấp quyền Micro trên trình duyệt/thiết bị để ghi âm'),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        return;
      }

      String? savePath;
      if (!kIsWeb) {
        final dir = await getTemporaryDirectory();
        savePath = '${dir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
      }

      // Tự động nhận diện encoder tương thích với platform
      AudioEncoder encoder = AudioEncoder.aacLc;
      if (kIsWeb) {
        if (await _audioRecorder.isEncoderSupported(AudioEncoder.opus)) {
          encoder = AudioEncoder.opus;
        } else if (await _audioRecorder.isEncoderSupported(AudioEncoder.wav)) {
          encoder = AudioEncoder.wav;
        }
      } else {
        if (!await _audioRecorder.isEncoderSupported(AudioEncoder.aacLc)) {
          if (await _audioRecorder.isEncoderSupported(AudioEncoder.opus)) {
            encoder = AudioEncoder.opus;
          }
        }
      }
      _currentEncoder = encoder;

      HapticFeedback.lightImpact();

      await _audioRecorder.start(
        RecordConfig(encoder: encoder),
        path: savePath ?? '',
      );

      setState(() {
        _isRecording = true;
        _isRecordCancelled = false;
        _recordDuration = Duration.zero;
      });

      _recordTimer?.cancel();
      _recordTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (mounted) {
          setState(() => _recordDuration += const Duration(seconds: 1));
        }
      });
    } catch (e) {
      debugPrint('Error starting record: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Không thể bắt đầu ghi âm: $e'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _cancelRecording() async {
    if (!_isRecording) return;
    _recordTimer?.cancel();
    try {
      final path = await _audioRecorder.stop();
      if (!kIsWeb && path != null) {
        final file = File(path);
        if (await file.exists()) await file.delete();
      }
    } catch (e) {
      debugPrint('Error cancelling record: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isRecording = false;
          _isRecordCancelled = false;
          _recordDuration = Duration.zero;
        });
      }
    }
  }

  Future<void> _stopRecordingAndSend() async {
    if (!_isRecording) return;
    final recordedDuration = _recordDuration;
    final wasCancelled = _isRecordCancelled;
    _recordTimer?.cancel();

    try {
      final path = await _audioRecorder.stop();

      setState(() {
        _isRecording = false;
        _isRecordCancelled = false;
        _recordDuration = Duration.zero;
      });

      if (wasCancelled || path == null || path.isEmpty || (recordedDuration.inSeconds == 0 && recordedDuration.inMilliseconds < 400)) {
        if (!kIsWeb && path != null && path.isNotEmpty) {
          final file = File(path);
          if (await file.exists()) await file.delete();
        }
        return;
      }

      Uint8List? bytes;
      String ext = 'm4a';
      String mime = 'audio/m4a';

      if (_currentEncoder == AudioEncoder.opus) {
        ext = kIsWeb ? 'webm' : 'opus';
        mime = kIsWeb ? 'audio/webm' : 'audio/opus';
      } else if (_currentEncoder == AudioEncoder.wav) {
        ext = 'wav';
        mime = 'audio/wav';
      } else if (_currentEncoder == AudioEncoder.aacLc) {
        ext = 'm4a';
        mime = 'audio/m4a';
      }

      final filename = 'voice_${DateTime.now().millisecondsSinceEpoch}.$ext';

      if (kIsWeb) {
        final res = await http.get(Uri.parse(path));
        bytes = res.bodyBytes;
      } else {
        final file = File(path);
        if (await file.exists()) {
          bytes = await file.readAsBytes();
          await file.delete();
        }
      }

      if (bytes != null && bytes.length >= 200 && widget.onSendFile != null) {
        setState(() => _isUploading = true);
        await widget.onSendFile!(
          bytes: bytes,
          filename: filename,
          mimetype: mime,
        );
        setState(() => _isUploading = false);
      }
    } catch (e) {
      debugPrint('Error stopping record: $e');
      if (mounted) {
        setState(() {
          _isRecording = false;
          _isUploading = false;
        });
      }
    }
  }

  Future<void> _handleSend() async {
    if (widget.isSending || _isUploading || _isHandlingSend) return;
    _isHandlingSend = true;
    try {
      final text = _controller.text.trim();

      // Nếu có tệp/ảnh/video đang được chọn -> gửi tệp kèm caption
      if (_hasSelectedAttachment) {
        final bytes = _selectedBytes ?? Uint8List(0);
        final filePath = _selectedFilePath;
        final fileSize = _selectedFileSize ?? _selectedBytes?.length;
        final filename = _selectedFilename ??
            (_isSelectedImage
                ? 'image_${DateTime.now().millisecondsSinceEpoch}.jpg'
                : (_isSelectedVideo
                    ? 'video_${DateTime.now().millisecondsSinceEpoch}.mp4'
                    : 'file_${DateTime.now().millisecondsSinceEpoch}'));
        final mime = _selectedMimetype ??
            (_isSelectedImage
                ? 'image/jpeg'
                : (_isSelectedVideo ? 'video/mp4' : 'application/octet-stream'));
        final isImage = _isSelectedImage;
        final caption = text.isNotEmpty ? text : null;

        setState(() {
          _selectedBytes = null;
          _selectedFilePath = null;
          _selectedFileSize = null;
          _selectedFilename = null;
          _selectedMimetype = null;
          _isSelectedImage = false;
          _isSelectedVideo = false;
          _isUploading = true;
        });

        _controller.clear();
        setState(() {
          _hasText = false;
          _isUploading = false;
        });

        try {
          if (isImage && widget.onSendImage != null) {
            await widget.onSendImage!(
              bytes: bytes,
              filename: filename,
              filePath: filePath,
              fileSize: fileSize,
              mimetype: mime,
              caption: caption,
            );
          } else if (widget.onSendFile != null) {
            await widget.onSendFile!(
              bytes: bytes,
              filename: filename,
              filePath: filePath,
              fileSize: fileSize,
              mimetype: mime,
              caption: caption,
            );
          } else if (widget.onSendImage != null) {
            await widget.onSendImage!(
              bytes: bytes,
              filename: filename,
              filePath: filePath,
              fileSize: fileSize,
              mimetype: mime,
              caption: caption,
            );
          }
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Lỗi gửi đính kèm: $e')),
            );
          }
        }
        return;
      }

      // Nếu chỉ có văn bản
      if (text.isEmpty) return;

      // Chặn lệnh /ticket [tiêu đề] theo chuẩn Odoo Discuss (không gửi qua /messages như text thường)
      final slashTicketMatch = RegExp(
        r'^/ticket(?:\s+(.*))?$',
        caseSensitive: false,
        dotAll: true,
      ).firstMatch(text);
      if (slashTicketMatch != null) {
        final ticketTitle = (slashTicketMatch.group(1) ?? '').trim();
        _controller.clear();
        setState(() {
          _hasText = false;
          _showTicketSlashSuggestion = false;
          _mentionSuggestions = [];
          _mentionQueryStartIndex = -1;
          _selectedMentionIndex = 0;
        });
        if (ticketTitle.isEmpty) {
          _handleCreateTicketAction();
          return;
        }
        await _submitCreateTicket(ticketTitle);
        return;
      }

      final validPartnerIds = <int>[];
      final validMentionedPartners = <Map<String, dynamic>>[];

      for (final entry in _trackedMentions.entries) {
        final name = entry.key;
        final member = entry.value;
        if (text.contains('@$name')) {
          final pid = int.tryParse(member.id);
          if (pid != null && !validPartnerIds.contains(pid)) {
            validPartnerIds.add(pid);
            validMentionedPartners.add({
              'id': pid,
              'name': member.name,
            });
          }
        }
      }

      _trackedMentions.clear();
      _controller.clear();
      setState(() {
        _hasText = false;
        _mentionSuggestions = [];
        _mentionQueryStartIndex = -1;
        _selectedMentionIndex = 0;
      });

      await widget.onSend(
        text,
        partnerIds: validPartnerIds.isNotEmpty ? validPartnerIds : null,
        mentionedPartners: validMentionedPartners.isNotEmpty ? validMentionedPartners : null,
      );
    } finally {
      _isHandlingSend = false;
    }
  }

  static const int maxDocumentSizeBytes = OdooApiClient.defaultMaxUploadBytes; // 128 MB
  static const int maxImageSizeBytes = 25 * 1024 * 1024; // 25 MB

  int get _maxDocumentSizeBytes =>
      odooApiClient.maxUploadBytes > 0 ? odooApiClient.maxUploadBytes : maxDocumentSizeBytes;

  void _showFileSizeExceededDialog({
    required BuildContext context,
    required String filename,
    required int fileSizeBytes,
    required int maxSizeBytes,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sizeFormatted = (fileSizeBytes / (1024 * 1024)).toStringAsFixed(1);
    final maxFormatted = (maxSizeBytes / (1024 * 1024)).toInt();

    showDialog<void>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFFEF4444).withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  LucideIcons.alertTriangle,
                  color: Color(0xFFEF4444),
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Dung lượng tệp quá lớn',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Tệp "$filename" ($sizeFormatted MB) đã vượt quá giới hạn dung lượng tối đa ($maxFormatted MB) của hệ thống.',
                style: TextStyle(
                  fontSize: 14,
                  height: 1.45,
                  color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155),
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF0F172A)
                      : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isDark ? Colors.white10 : const Color(0xFFE2E8F0),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(
                      LucideIcons.lightbulb,
                      size: 16,
                      color: Color(0xFFF59E0B),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Gợi ý: Vui lòng nén tệp hoặc chọn tệp có dung lượng dưới $maxFormatted MB để gửi trực tiếp trong cuộc trò chuyện.',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: isDark ? Colors.white70 : const Color(0xFF64748B),
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              style: TextButton.styleFrom(
                backgroundColor: const Color(0xFF2563EB),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              ),
              child: const Text(
                'Đã hiểu',
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<Uint8List> _compressImageBytes(Uint8List bytes) async {
    try {
      final compressed = await FlutterImageCompress.compressWithList(
        bytes,
        minWidth: 1600,
        minHeight: 1600,
        quality: 80,
        format: CompressFormat.jpeg,
      );
      if (compressed.isNotEmpty) {
        return compressed;
      }
    } catch (_) {}
    return bytes;
  }

  Future<void> _handlePickImage(ImageSource source) async {
    if (widget.isSending || _isUploading) return;

    try {
      if (source == ImageSource.gallery) {
        List<XFile> rawFiles = [];
        try {
          // Tier 1: Thử pickMultipleMedia (Photo Picker chuẩn)
          rawFiles = await _picker.pickMultipleMedia(
            maxWidth: 1600,
            maxHeight: 1600,
            imageQuality: 80,
          );
        } on PlatformException catch (e1) {
          debugPrint('[ChatInputBar] pickMultipleMedia fallback: ${e1.code} - ${e1.message}');
          // Tier 2: Thử pickMultiImage (Gallery đa ảnh chuẩn)
          try {
            rawFiles = await _picker.pickMultiImage(
              maxWidth: 1600,
              maxHeight: 1600,
              imageQuality: 80,
            );
          } on PlatformException catch (e2) {
            debugPrint('[ChatInputBar] pickMultiImage fallback: ${e2.code} - ${e2.message}');
            // Tier 3: Thử pickImage gallery (đơn ảnh)
            try {
              final single = await _picker.pickImage(
                source: ImageSource.gallery,
                maxWidth: 1600,
                maxHeight: 1600,
                imageQuality: 80,
              );
              if (single != null) rawFiles = [single];
            } on PlatformException catch (e3) {
              debugPrint('[ChatInputBar] pickImage gallery fallback: ${e3.code} - ${e3.message}');
              // Tier 4: Fallback về FilePicker (SAF DocumentsUI - luôn luôn có sẵn trên Waydroid/Android giả lập)
              try {
                final filePickerRes = await FilePicker.platform.pickFiles(
                  type: FileType.image,
                  allowMultiple: true,
                  withData: kIsWeb,
                );
                if (filePickerRes != null && filePickerRes.files.isNotEmpty) {
                  rawFiles = filePickerRes.files.map((f) {
                    if (f.path != null && f.path!.isNotEmpty) {
                      return XFile(f.path!, name: f.name);
                    } else if (f.bytes != null) {
                      return XFile.fromData(f.bytes!, name: f.name);
                    }
                    return null;
                  }).whereType<XFile>().toList();
                }
              } catch (e4) {
                debugPrint('[ChatInputBar] FilePicker image fallback error: $e4');
                rethrow;
              }
            }
          }
        }

        if (rawFiles.isEmpty) return;

        // Giới hạn chọn tối đa 9 tệp để bảo vệ RAM và chống nghẽn server
        List<XFile> files = rawFiles;
        if (files.length > 9) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Chỉ được gửi tối đa 9 tệp mỗi lần. Đã chọn 9 tệp đầu tiên.'),
                backgroundColor: Color(0xFF00C83A),
                duration: Duration(seconds: 3),
              ),
            );
          }
          files = files.take(9).toList();
        }

        bool isVideoFile(XFile f) {
          final m = (f.mimeType ?? '').toLowerCase();
          final n = f.name.toLowerCase();
          return m.startsWith('video/') ||
              n.endsWith('.mp4') ||
              n.endsWith('.mov') ||
              n.endsWith('.avi') ||
              n.endsWith('.mkv') ||
              n.endsWith('.webm');
        }

        if (files.length == 1) {
          final file = files.first;
          final isVideo = isVideoFile(file);
          final maxLimit = isVideo ? _maxDocumentSizeBytes : maxImageSizeBytes;

          final sizeInBytes = await file.length();
          if (sizeInBytes > maxLimit) {
            if (mounted) {
              _showFileSizeExceededDialog(
                context: context,
                filename: file.name.isNotEmpty ? file.name : (isVideo ? 'video.mp4' : 'image.jpg'),
                fileSizeBytes: sizeInBytes,
                maxSizeBytes: maxLimit,
              );
            }
            return;
          }

          final canStreamFromDisk = isVideo && !kIsWeb && file.path.isNotEmpty;
          final Uint8List? bytes = canStreamFromDisk
              ? null
              : (isVideo
                  ? await file.readAsBytes()
                  : await _compressImageBytes(await file.readAsBytes()));
          final filename = file.name.isNotEmpty
              ? (isVideo
                  ? file.name
                  : (file.name.toLowerCase().endsWith('.jpg') || file.name.toLowerCase().endsWith('.jpeg')
                      ? file.name
                      : '${file.name}.jpg'))
              : (isVideo
                  ? 'video_${DateTime.now().millisecondsSinceEpoch}.mp4'
                  : 'image_${DateTime.now().millisecondsSinceEpoch}.jpg');
          final mime = file.mimeType ?? (isVideo ? 'video/mp4' : 'image/jpeg');

          if (mounted) {
            setState(() {
              _selectedBytes = bytes;
              _selectedFilePath = canStreamFromDisk ? file.path : null;
              _selectedFileSize = canStreamFromDisk ? sizeInBytes : bytes?.length;
              _selectedFilename = filename;
              _selectedMimetype = mime;
              _isSelectedImage = !isVideo;
              _isSelectedVideo = isVideo;
            });
          }
          return;
        }

        // Chọn nhiều tệp (> 1): Phân loại ảnh & video
        final text = _controller.text.trim();
        final initialCaption = text.isNotEmpty ? text : null;
        if (initialCaption != null) {
          _controller.clear();
        }

        final batchFiles = <({String filename, Uint8List bytes, String? mimetype})>[];
        final videoFiles = <({
          String filename,
          Uint8List bytes,
          String? filePath,
          int? fileSize,
          String? mimetype,
        })>[];

        for (var i = 0; i < files.length; i++) {
          final file = files[i];
          final isVideo = isVideoFile(file);
          final maxLimit = isVideo ? _maxDocumentSizeBytes : maxImageSizeBytes;
          final sizeInBytes = await file.length();
          if (sizeInBytes > maxLimit) {
            continue;
          }

          if (isVideo) {
            final canStream = !kIsWeb && file.path.isNotEmpty;
            final rawBytes = canStream ? Uint8List(0) : await file.readAsBytes();
            final filename = file.name.isNotEmpty
                ? file.name
                : 'video_${DateTime.now().millisecondsSinceEpoch}_$i.mp4';
            videoFiles.add((
              filename: filename,
              bytes: rawBytes,
              filePath: canStream ? file.path : null,
              fileSize: sizeInBytes,
              mimetype: file.mimeType ?? 'video/mp4',
            ));
          } else {
            final rawBytes = await file.readAsBytes();
            final compressedBytes = await _compressImageBytes(rawBytes);
            final filename = file.name.isNotEmpty
                ? file.name
                : 'image_${DateTime.now().millisecondsSinceEpoch}_$i.jpg';
            batchFiles.add((
              filename: filename,
              bytes: compressedBytes,
              mimetype: 'image/jpeg',
            ));
          }
        }

        if (batchFiles.isEmpty && videoFiles.isEmpty) return;

        // Tự do mở khóa UI ngay lập tức — không chặn người dùng
        setState(() {
          _hasText = false;
          _selectedBytes = null;
          _selectedFilePath = null;
          _selectedFileSize = null;
          _selectedFilename = null;
          _selectedMimetype = null;
          _isSelectedImage = false;
          _isSelectedVideo = false;
          _isUploading = false;
        });

        // Gửi batch ảnh nếu có
        if (batchFiles.isNotEmpty) {
          if (widget.onSendBatchImages != null) {
            unawaited(
              widget.onSendBatchImages!(
                files: batchFiles,
                caption: initialCaption,
              ).catchError((e, st) {
                debugPrint('❌ [CHAT INPUT BAR] onSendBatchImages background error: $e');
              }),
            );
          } else {
            final sendCallback = widget.onSendImage ?? widget.onSendFile;
            if (sendCallback != null) {
              for (var i = 0; i < batchFiles.length; i++) {
                final item = batchFiles[i];
                try {
                  await sendCallback(
                    bytes: item.bytes,
                    filename: item.filename,
                    fileSize: item.bytes.length,
                    mimetype: item.mimetype,
                    caption: (i == 0) ? initialCaption : null,
                  );
                } catch (e) {
                  debugPrint('❌ [CHAT INPUT BAR] sendCallback error: $e');
                }
              }
            }
          }
        }

        // Gửi video files nếu có
        if (videoFiles.isNotEmpty && widget.onSendFile != null) {
          for (final v in videoFiles) {
            try {
              await widget.onSendFile!(
                bytes: v.bytes,
                filename: v.filename,
                filePath: v.filePath,
                fileSize: v.fileSize,
                mimetype: v.mimetype,
              );
            } catch (e) {
              debugPrint('❌ [CHAT INPUT BAR] onSendFile error: $e');
            }
          }
        }
        return;
      }

      // Nguồn Máy ảnh (Camera): Giữ nguyên chọn 1 ảnh với try-catch chuyên biệt
      XFile? file;
      try {
        file = await _picker.pickImage(
          source: source,
          maxWidth: 1600,
          maxHeight: 1600,
          imageQuality: 80,
        );
      } on PlatformException catch (e) {
        debugPrint('[ChatInputBar] Camera pickImage error: ${e.code} - ${e.message}');
        if (mounted) {
          final isNoActivity = e.code.toLowerCase().contains('activity') ||
              (e.message?.toLowerCase().contains('activity') ?? false) ||
              e.code == 'no_available_camera';
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isNoActivity
                    ? 'Không tìm thấy ứng dụng Máy ảnh trên thiết bị này'
                    : 'Không thể mở máy ảnh: ${e.message ?? e.code}',
              ),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        return;
      }

      if (file == null) return;

      final sizeInBytes = await file.length();
      if (sizeInBytes > maxImageSizeBytes) {
        if (mounted) {
          _showFileSizeExceededDialog(
            context: context,
            filename: file.name.isNotEmpty ? file.name : 'image.jpg',
            fileSizeBytes: sizeInBytes,
            maxSizeBytes: maxImageSizeBytes,
          );
        }
        return;
      }

      final bytes = await file.readAsBytes();
      final filename = file.name.isNotEmpty
          ? file.name
          : 'image_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final mime = file.mimeType ?? 'image/jpeg';

      if (mounted) {
        setState(() {
          _selectedBytes = bytes;
          _selectedFilename = filename;
          _selectedMimetype = mime;
          _isSelectedImage = true;
          _isSelectedVideo = false;
        });
      }
    } on PlatformException catch (e, stack) {
      debugPrint('[ChatInputBar] _handlePickImage PlatformException: ${e.code} - ${e.message}\n$stack');
      if (mounted) {
        final isActivityNotFound = e.code.toLowerCase().contains('activity') ||
            (e.message?.toLowerCase().contains('activity') ?? false) ||
            e.code == 'photo_access_denied';
        final msg = isActivityNotFound
            ? 'Không tìm thấy ứng dụng Thư viện ảnh phù hợp trên thiết bị'
            : 'Lỗi truy cập hình ảnh: ${e.message ?? e.code}';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e, stack) {
      debugPrint('[ChatInputBar] _handlePickImage Exception: $e\n$stack');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Lỗi chọn ảnh: ${e.toString().replaceAll("Exception: ", "")}'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _handlePickFile() async {
    if (widget.isSending || _isUploading) return;

    try {
      FilePickerResult? result;
      try {
        // ponytail: trên mobile/desktop ưu tiên withData: false để stream trực tiếp từ file.path, không nạp tệp 128MB vào RAM
        result = await FilePicker.platform.pickFiles(
          allowMultiple: true,
          withData: kIsWeb,
        );
      } on PlatformException catch (pe) {
        debugPrint('[ChatInputBar] pickFiles primary failed: ${pe.code} - ${pe.message}');
        try {
          result = await FilePicker.platform.pickFiles(
            allowMultiple: false,
            withData: true,
          );
        } on PlatformException catch (pe2) {
          debugPrint('[ChatInputBar] pickFiles fallback failed: ${pe2.code} - ${pe2.message}');
          rethrow;
        }
      }

      if (result == null || result.files.isEmpty) return;

      final maxLimit = _maxDocumentSizeBytes;

      // Xử lý khi người dùng chọn nhiều tệp
      if (result.files.length > 1) {
        final rawFiles = result.files.take(9).toList();
        if (result.files.length > 9 && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Chỉ được chọn tối đa 9 tệp mỗi lần. Đã chọn 9 tệp đầu tiên.'),
              backgroundColor: Color(0xFF00C83A),
              duration: Duration(seconds: 3),
            ),
          );
        }

        final validFiles = <({
          String filename,
          Uint8List bytes,
          String? filePath,
          int? fileSize,
          String? mimetype,
        })>[];
        for (final file in rawFiles) {
          final sizeInBytes = file.size;
          if (sizeInBytes > maxLimit) {
            if (mounted) {
              _showFileSizeExceededDialog(
                context: context,
                filename: file.name,
                fileSizeBytes: sizeInBytes,
                maxSizeBytes: maxLimit,
              );
            }
            continue;
          }
          final hasDiskPath = !kIsWeb && file.path != null && file.path!.isNotEmpty;
          Uint8List? bytes = file.bytes;
          if (!hasDiskPath && bytes == null && file.path != null && file.path!.isNotEmpty) {
            try {
              bytes = await File(file.path!).readAsBytes();
            } catch (ioErr) {
              debugPrint('[ChatInputBar] readAsBytes multi-file failed: $ioErr');
            }
          }
          if (hasDiskPath || bytes != null) {
            final ext = file.extension?.toLowerCase();
            final mime = _guessMimeType(ext);
            validFiles.add((
              filename: file.name,
              bytes: bytes ?? Uint8List(0),
              filePath: hasDiskPath ? file.path : null,
              fileSize: sizeInBytes,
              mimetype: mime,
            ));
          }
        }

        if (validFiles.isEmpty) return;

        setState(() => _isUploading = true);
        try {
          final sendCallback = widget.onSendFile ?? widget.onSendImage;
          if (sendCallback != null) {
            for (final f in validFiles) {
              await sendCallback(
                bytes: f.bytes,
                filename: f.filename,
                filePath: f.filePath,
                fileSize: f.fileSize,
                mimetype: f.mimetype,
              );
            }
          }
        } finally {
          if (mounted) setState(() => _isUploading = false);
        }
        return;
      }

      final file = result.files.first;
      final sizeInBytes = file.size;

      if (sizeInBytes > maxLimit) {
        if (mounted) {
          _showFileSizeExceededDialog(
            context: context,
            filename: file.name,
            fileSizeBytes: sizeInBytes,
            maxSizeBytes: maxLimit,
          );
        }
        return;
      }

      final ext = file.extension?.toLowerCase();
      final isImg = ext == 'png' ||
          ext == 'jpg' ||
          ext == 'jpeg' ||
          ext == 'webp' ||
          ext == 'bmp' ||
          ext == 'ico' ||
          ext == 'heic' ||
          ext == 'heif';

      final hasDiskPath = !kIsWeb && file.path != null && file.path!.isNotEmpty;
      Uint8List? bytes = file.bytes;

      // Chỉ đọc vào RAM nếu là ảnh cần nén/preview hoặc khi không có đường dẫn đĩa (Web)
      if ((isImg || !hasDiskPath) &&
          bytes == null &&
          file.path != null &&
          file.path!.isNotEmpty &&
          !kIsWeb) {
        try {
          bytes = await File(file.path!).readAsBytes();
        } catch (ioErr) {
          debugPrint('[ChatInputBar] readAsBytes single file failed: $ioErr');
        }
      }

      if (bytes == null && !hasDiskPath) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Không thể đọc dữ liệu tệp')),
          );
        }
        return;
      }

      Uint8List? finalBytes = bytes;
      String? finalFilePath = hasDiskPath ? file.path : null;
      int finalFileSize = sizeInBytes > 0 ? sizeInBytes : (bytes?.length ?? 0);
      String finalFilename = file.name;
      String finalMime = _guessMimeType(ext);

      if (isImg && bytes != null) {
        try {
          final compressed = await FlutterImageCompress.compressWithList(
            bytes,
            minWidth: 1600,
            minHeight: 1600,
            quality: 85,
            format: CompressFormat.jpeg,
          );
          if (compressed.isNotEmpty) {
            finalBytes = compressed;
            finalFilePath = null;
            finalFileSize = compressed.length;
          }
        } catch (_) {
          // Fallback to original bytes if compression fails
        }

        // Chuẩn hóa tên file sang đuôi .jpg và MIME image/jpeg
        final dotIndex = finalFilename.lastIndexOf('.');
        final baseName = dotIndex != -1 ? finalFilename.substring(0, dotIndex) : finalFilename;
        finalFilename = '$baseName.jpg';
        finalMime = 'image/jpeg';
      }

      final isVideo = ext == 'mp4' ||
          ext == 'mov' ||
          ext == 'mkv' ||
          ext == 'avi' ||
          ext == 'webm' ||
          ext == '3gp';

      setState(() {
        _selectedBytes = finalBytes;
        _selectedFilePath = finalFilePath;
        _selectedFileSize = finalFileSize;
        _selectedFilename = finalFilename;
        _selectedMimetype = finalMime;
        _isSelectedImage = isImg;
        _isSelectedVideo = isVideo;
      });
    } catch (e) {
      if (mounted) {
        final errorMsg = e is PlatformException
            ? 'Không thể truy cập tệp đã chọn. Vui lòng thử chọn tệp từ bộ nhớ máy.'
            : 'Lỗi chọn tệp: ${e.toString().replaceAll("Exception: ", "")}';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(errorMsg),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _handlePickVideo(ImageSource source) async {
    try {
      Uint8List? bytes;
      String? filePath;
      int? fileSize;
      String? filename;
      String? mime;
      final maxLimit = _maxDocumentSizeBytes;

      if (source == ImageSource.gallery) {
        // ponytail: FilePicker an toàn hơn image_picker trên Android khi chọn video từ bộ nhớ
        FilePickerResult? res;
        try {
          res = await FilePicker.platform.pickFiles(
            type: FileType.video,
            allowMultiple: false,
            withData: kIsWeb,
          );
        } on PlatformException catch (pe) {
          debugPrint('[ChatInputBar] FilePicker pick video primary failed: $pe');
          try {
            res = await FilePicker.platform.pickFiles(
              type: FileType.video,
              allowMultiple: false,
              withData: true,
            );
          } catch (pe2) {
            debugPrint('[ChatInputBar] FilePicker pick video fallback failed: $pe2');
          }
        } catch (e) {
          debugPrint('[ChatInputBar] FilePicker pick video error: $e');
        }

        if (res == null || res.files.isEmpty) return;

        final f = res.files.single;
        if (f.size > maxLimit) {
          if (mounted) {
            _showFileSizeExceededDialog(
              context: context,
              filename: f.name,
              fileSizeBytes: f.size,
              maxSizeBytes: maxLimit,
            );
          }
          return;
        }

        final hasDiskPath = !kIsWeb && f.path != null && f.path!.isNotEmpty;
        bytes = f.bytes;
        if (hasDiskPath) {
          filePath = f.path;
          fileSize = f.size;
        } else if (bytes == null && f.path != null && f.path!.isNotEmpty && !kIsWeb) {
          try {
            bytes = await File(f.path!).readAsBytes();
          } catch (ioErr) {
            debugPrint('[ChatInputBar] readAsBytes video failed: $ioErr');
          }
        }

        if (hasDiskPath || bytes != null) {
          final ext = f.extension?.toLowerCase() ?? 'mp4';
          filename = f.name.isNotEmpty
              ? f.name
              : 'video_${DateTime.now().millisecondsSinceEpoch}.$ext';
          mime = _guessMimeType(ext);
          if (mime == 'application/octet-stream') {
            mime = ext == 'mov' ? 'video/quicktime' : 'video/mp4';
          }
          fileSize ??= bytes?.length;
        }
      } else {
        // source == ImageSource.camera: dùng máy ảnh quay video
        XFile? file;
        try {
          file = await _picker.pickVideo(
            source: ImageSource.camera,
            maxDuration: const Duration(minutes: 10),
          );
        } on PlatformException catch (e) {
          debugPrint('[ChatInputBar] pickVideo camera error: ${e.code} - ${e.message}');
          if (mounted) {
            final isNoActivity = e.code.toLowerCase().contains('activity') ||
                (e.message?.toLowerCase().contains('activity') ?? false) ||
                e.code == 'no_available_camera';
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  isNoActivity
                      ? 'Không tìm thấy ứng dụng Máy ảnh trên thiết bị này'
                      : 'Không thể mở trình quay video: ${e.message ?? e.code}',
                ),
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
          return;
        }

        if (file == null) return;

        final sizeInBytes = await file.length();
        if (sizeInBytes > maxLimit) {
          if (mounted) {
            _showFileSizeExceededDialog(
              context: context,
              filename: file.name.isNotEmpty ? file.name : 'video.mp4',
              fileSizeBytes: sizeInBytes,
              maxSizeBytes: maxLimit,
            );
          }
          return;
        }

        if (!kIsWeb && file.path.isNotEmpty) {
          filePath = file.path;
          fileSize = sizeInBytes;
        } else {
          bytes = await file.readAsBytes();
          fileSize = bytes.length;
        }
        final ext = file.name.contains('.') ? file.name.split('.').last.toLowerCase() : 'mp4';
        filename = file.name.isNotEmpty
            ? file.name
            : 'video_${DateTime.now().millisecondsSinceEpoch}.$ext';
        mime = file.mimeType ?? (ext == 'mov' ? 'video/quicktime' : 'video/mp4');
      }

      if ((bytes == null && filePath == null) || filename == null) return;

      if (mounted) {
        setState(() {
          _selectedBytes = bytes;
          _selectedFilePath = filePath;
          _selectedFileSize = fileSize;
          _selectedFilename = filename;
          _selectedMimetype = mime;
          _isSelectedImage = false;
          _isSelectedVideo = true;
        });
      }
    } catch (e, stack) {
      debugPrint('[ChatInputBar] _handlePickVideo error: $e\n$stack');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Lỗi chọn video: $e'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  void _showVideoSourcePickerSheet() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: ChatV2Colors.surface(isDark),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Gửi Video',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: ChatV2Colors.textPrimary(isDark),
                ),
              ),
              const SizedBox(height: 16),
              ListTile(
                leading: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: const Color(0xFF6366F1).withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: const Icon(LucideIcons.camera, color: Color(0xFF6366F1), size: 20),
                ),
                title: Text(
                  'Quay video mới',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A),
                  ),
                ),
                subtitle: Text(
                  'Sử dụng máy ảnh để quay video trực tiếp',
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _handlePickVideo(ImageSource.camera);
                },
              ),
              ListTile(
                leading: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: const Color(0xFF8B5CF6).withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: const Icon(LucideIcons.video, color: Color(0xFF8B5CF6), size: 20),
                ),
                title: Text(
                  'Chọn video từ thư viện',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A),
                  ),
                ),
                subtitle: Text(
                  'Tải lên video có sẵn trong bộ sưu tập',
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _handlePickVideo(ImageSource.gallery);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _guessMimeType(String? ext) {
    switch (ext) {
      case 'png':
        return 'image/png';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'gif':
        return 'image/gif';
      case 'webp':
        return 'image/webp';
      case 'svg':
        return 'image/svg+xml';
      case 'bmp':
        return 'image/bmp';
      case 'ico':
        return 'image/x-icon';
      case 'heic':
        return 'image/heic';
      case 'heif':
        return 'image/heif';
      case 'pdf':
        return 'application/pdf';
      case 'doc':
      case 'docx':
        return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      case 'xls':
      case 'xlsx':
        return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      case 'ppt':
      case 'pptx':
        return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
      case 'txt':
        return 'text/plain';
      case 'zip':
        return 'application/zip';
      case 'mp4':
        return 'video/mp4';
      case 'mov':
        return 'video/quicktime';
      case 'mkv':
        return 'video/x-matroska';
      case 'avi':
        return 'video/x-msvideo';
      case 'webm':
        return 'video/webm';
      case '3gp':
        return 'video/3gpp';
      default:
        return 'application/octet-stream';
    }
  }

  Future<void> _handleShareLocation() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final isServiceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!isServiceEnabled) {
        if (mounted) {
          messenger.showSnackBar(
            const SnackBar(
              content: Text('Vui lòng bật dịch vụ định vị (GPS) trên thiết bị của bạn.'),
              behavior: SnackBarBehavior.floating,
              duration: Duration(seconds: 3),
            ),
          );
        }
        return;
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          if (mounted) {
            messenger.showSnackBar(
              const SnackBar(
                content: Text('Quyền truy cập vị trí bị từ chối.'),
                behavior: SnackBarBehavior.floating,
                duration: Duration(seconds: 3),
              ),
            );
          }
          return;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        if (mounted) {
          showDialog<void>(
            context: context,
            builder: (dCtx) => AlertDialog(
              title: const Text('Quyền truy cập vị trí'),
              content: const Text(
                'Ứng dụng cần quyền vị trí để gửi tọa độ bản đồ trong chat. Vui lòng mở Cài đặt để cấp quyền.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dCtx),
                  child: const Text('Đóng'),
                ),
                TextButton(
                  onPressed: () {
                    Navigator.pop(dCtx);
                    Geolocator.openAppSettings();
                  },
                  child: const Text('Mở Cài đặt'),
                ),
              ],
            ),
          );
        }
        return;
      }

      if (mounted) {
        messenger.showSnackBar(
          const SnackBar(
            content: Row(
              children: [
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                  ),
                ),
                SizedBox(width: 12),
                Text('Đang lấy vị trí GPS hiện tại...'),
              ],
            ),
            duration: Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }

      final position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 10),
      );

      final lat = position.latitude;
      final lng = position.longitude;
      final locationMsg = '📍 Vị trí: https://maps.google.com/?q=$lat,$lng';

      await widget.onSend(locationMsg);
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text('Không thể lấy vị trí: $e'),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    }
  }

  Future<void> _submitCreateTicket(String title) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    if (widget.onCreateTicket != null) {
      try {
        await widget.onCreateTicket!(trimmed);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text('Đã tạo phiếu hỗ trợ thành công'),
              backgroundColor: ChatV2Colors.accent(
                Theme.of(context).brightness == Brightness.dark,
              ),
              duration: const Duration(seconds: 2),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Không thể tạo ticket: $e'),
              backgroundColor: ChatV2Colors.danger,
            ),
          );
        }
        rethrow;
      }
    } else {
      await widget.onSend('/ticket $trimmed');
    }
  }

  void _handleCreateTicketAction() {
    showDialog<void>(
      context: context,
      builder: (_) => _CreateTicketDialog(
        onSubmit: _submitCreateTicket,
      ),
    );
  }

  void _showAttachmentMenu() {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    ChatV2Motion.showChatV2ModalSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Drag handle pill
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: isDark ? Colors.white24 : const Color(0xFFCBD5E1),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 10),
                child: Text(
                  'Phương tiện & tệp',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ChatV2Colors.textMuted(isDark),
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _buildAttachmentActionButton(
                      icon: LucideIcons.image,
                      accentColor: ChatV2Colors.accent(isDark),
                      label: 'Thư viện',
                      onTap: () {
                        Navigator.pop(ctx);
                        _handlePickImage(ImageSource.gallery);
                      },
                      isDark: isDark,
                    ),
                  ),
                  Expanded(
                    child: _buildAttachmentActionButton(
                      icon: LucideIcons.camera,
                      accentColor: ChatV2Colors.info(isDark),
                      label: 'Máy ảnh',
                      onTap: () {
                        Navigator.pop(ctx);
                        _handlePickImage(ImageSource.camera);
                      },
                      isDark: isDark,
                    ),
                  ),
                  Expanded(
                    child: _buildAttachmentActionButton(
                      icon: LucideIcons.video,
                      accentColor: ChatV2Colors.info(isDark),
                      label: 'Video',
                      onTap: () {
                        Navigator.pop(ctx);
                        _showVideoSourcePickerSheet();
                      },
                      isDark: isDark,
                    ),
                  ),
                  Expanded(
                    child: _buildAttachmentActionButton(
                      icon: LucideIcons.fileText,
                      accentColor: ChatV2Colors.info(isDark),
                      label: 'Tài liệu',
                      onTap: () {
                        Navigator.pop(ctx);
                        _handlePickFile();
                      },
                      isDark: isDark,
                    ),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Divider(
                  height: 1,
                  thickness: 1,
                  color: ChatV2Colors.border(isDark),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 10),
                child: Text(
                  'Tiện ích',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: ChatV2Colors.textMuted(isDark),
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _buildAttachmentActionButton(
                      icon: LucideIcons.barChart2,
                      accentColor: ChatV2Colors.accent(isDark),
                      label: 'Bình chọn',
                      onTap: () {
                        Navigator.pop(ctx);
                        if (widget.onCreatePoll != null) {
                          widget.onCreatePoll!();
                        } else if (widget.channelId != null) {
                          ChatV2CreatePollSheet.show(context, widget.channelId!);
                        }
                      },
                      isDark: isDark,
                    ),
                  ),
                  Expanded(
                    child: _buildAttachmentActionButton(
                      icon: LucideIcons.mapPin,
                      accentColor: ChatV2Colors.warningAmber,
                      label: 'Vị trí',
                      onTap: () {
                        Navigator.pop(ctx);
                        _handleShareLocation();
                      },
                      isDark: isDark,
                    ),
                  ),
                  Expanded(
                    child: _buildAttachmentActionButton(
                      icon: LucideIcons.ticket,
                      accentColor: ChatV2Colors.info(isDark),
                      label: 'Tạo Ticket',
                      onTap: () {
                        Navigator.pop(ctx);
                        _handleCreateTicketAction();
                      },
                      isDark: isDark,
                    ),
                  ),
                  const Expanded(child: SizedBox.shrink()),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAttachmentActionButton({
    required IconData icon,
    required Color accentColor,
    required String label,
    required VoidCallback onTap,
    required bool isDark,
  }) {
    return InkWell(
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: isDark ? 0.16 : 0.10),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: accentColor.withValues(alpha: isDark ? 0.24 : 0.16),
                  width: 1,
                ),
              ),
              alignment: Alignment.center,
              child: Icon(icon, color: accentColor, size: 22),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: ChatV2Colors.textPrimary(isDark),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMentionSuggestionsBox(BuildContext context, bool isDark, [double maxHeight = 220]) {
    final accentColor = ChatV2Colors.accent(isDark);
    return Container(
      margin: const EdgeInsets.only(left: 4, right: 4, bottom: 8),
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: BoxDecoration(
        color: ChatV2Colors.surface(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: ChatV2Colors.border(isDark),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.08),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: ListView.separated(
          controller: _mentionScrollController,
          padding: const EdgeInsets.symmetric(vertical: 4),
          shrinkWrap: true,
          itemCount: _mentionSuggestions.length,
          separatorBuilder: (ctx, i) => Divider(
            height: 1,
            thickness: 0.5,
            color: ChatV2Colors.border(isDark).withValues(alpha: 0.5),
          ),
          itemBuilder: (ctx, index) {
            final member = _mentionSuggestions[index];
            final isSelected = index == _selectedMentionIndex;
            final initial = member.name.trim().isNotEmpty
                ? member.name.trim()[0].toUpperCase()
                : '?';
            final avatarUrl = member.avatarUrl;

            return Material(
              color: isSelected
                  ? accentColor.withValues(alpha: isDark ? 0.22 : 0.12)
                  : Colors.transparent,
              child: InkWell(
                onTap: () => _selectMention(member),
                hoverColor: accentColor.withValues(alpha: isDark ? 0.15 : 0.08),
                child: Padding(
                   padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                   child: Row(
                     children: [
                       Container(
                         width: 34,
                         height: 34,
                         decoration: BoxDecoration(
                           shape: BoxShape.circle,
                           color: accentColor.withValues(alpha: 0.15),
                         ),
                         clipBehavior: Clip.antiAlias,
                         alignment: Alignment.center,
                         child: (avatarUrl != null && avatarUrl.isNotEmpty
                             ? Image.network(
                                 avatarUrl,
                                 width: 34,
                                 height: 34,
                                 fit: BoxFit.cover,
                                 headers: odooApiClient.headersForUrl(avatarUrl),
                                 errorBuilder: (context, error, stackTrace) => Text(
                                   initial,
                                   style: TextStyle(
                                     fontSize: 14,
                                     fontWeight: FontWeight.w700,
                                     color: accentColor,
                                   ),
                                 ),
                               )
                             : Text(
                                 initial,
                                 style: TextStyle(
                                   fontSize: 14,
                                   fontWeight: FontWeight.w700,
                                   color: accentColor,
                                 ),
                               )),
                       ),
                       const SizedBox(width: 10),
                       Expanded(
                         child: Column(
                           crossAxisAlignment: CrossAxisAlignment.start,
                           mainAxisSize: MainAxisSize.min,
                           children: [
                             Text(
                               member.name,
                               style: TextStyle(
                                 fontSize: 14,
                                 fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                                 color: isSelected
                                     ? accentColor
                                     : ChatV2Colors.textPrimary(isDark),
                               ),
                               maxLines: 1,
                               overflow: TextOverflow.ellipsis,
                             ),
                             if (member.email != null && member.email!.isNotEmpty) ...[
                               const SizedBox(height: 1),
                               Text(
                                 member.email!,
                                 style: TextStyle(
                                   fontSize: 12,
                                   color: ChatV2Colors.textMuted(isDark),
                                 ),
                                 maxLines: 1,
                                 overflow: TextOverflow.ellipsis,
                               ),
                             ],
                           ],
                         ),
                       ),
                       Container(
                         padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                         decoration: BoxDecoration(
                           color: isSelected
                               ? accentColor
                               : accentColor.withValues(alpha: 0.1),
                           borderRadius: BorderRadius.circular(10),
                         ),
                         child: Text(
                           '@tag',
                           style: TextStyle(
                             fontSize: 11,
                             fontWeight: FontWeight.w600,
                             color: isSelected ? Colors.white : accentColor,
                           ),
                         ),
                       ),
                     ],
                   ),
                 ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// Tray gợi ý lệnh Slash Command chuẩn Odoo Discuss (`/ticket`)
  Widget _buildSlashCommandBox(BuildContext context, bool isDark) {
    final infoColor = ChatV2Colors.info(isDark);
    return Container(
      margin: const EdgeInsets.only(left: 4, right: 4, bottom: 8),
      decoration: BoxDecoration(
        color: ChatV2Colors.surface(isDark),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: ChatV2Colors.border(isDark),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.08),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Material(
          color: infoColor.withValues(alpha: isDark ? 0.16 : 0.08),
          child: InkWell(
            onTap: _selectSlashTicketCommand,
            hoverColor: infoColor.withValues(alpha: 0.14),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: ChatV2Spacing.md,
                vertical: 10,
              ),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: infoColor.withValues(alpha: 0.16),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      LucideIcons.ticket,
                      size: 17,
                      color: infoColor,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '/ticket (Tạo phiếu hỗ trợ)',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: infoColor,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 1),
                        Text(
                          'Chạm để mở hộp thoại tạo ticket hoặc gõ /ticket [tiêu đề]',
                          style: TextStyle(
                            fontSize: 12,
                            color: ChatV2Colors.textMuted(isDark),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: infoColor,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Text(
                      'LỆNH',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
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

  Widget _buildChannelSuggestionsBox(BuildContext context, bool isDark, [double maxHeight = 220]) {
    return Container(
      margin: const EdgeInsets.only(left: 4, right: 4, bottom: 8),
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? Colors.white12 : const Color(0xFFE2E8F0),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.08),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: ListView.separated(
          padding: const EdgeInsets.symmetric(vertical: 4),
          shrinkWrap: true,
          itemCount: _channelSuggestions.length,
          separatorBuilder: (ctx, i) => Divider(
            height: 1,
            thickness: 0.5,
            color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
          ),
          itemBuilder: (ctx, index) {
            final channel = _channelSuggestions[index];
            final isSelected = index == _selectedChannelIndex;
            return Material(
              color: isSelected
                  ? (isDark
                      ? const Color(0xFF2563EB).withValues(alpha: 0.22)
                      : const Color(0xFF2563EB).withValues(alpha: 0.12))
                  : Colors.transparent,
              child: InkWell(
                onTap: () => _selectChannelMention(channel),
                hoverColor: isDark
                    ? const Color(0xFF2563EB).withValues(alpha: 0.15)
                    : const Color(0xFF2563EB).withValues(alpha: 0.08),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  child: Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0xFF2563EB).withValues(alpha: 0.15),
                        ),
                        alignment: Alignment.center,
                        child: const Icon(
                          LucideIcons.hash,
                          size: 16,
                          color: Color(0xFF2563EB),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              channel.displayName,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                                color: isSelected
                                    ? const Color(0xFF2563EB)
                                    : (isDark ? Colors.white : const Color(0xFF0F172A)),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 1),
                            Text(
                              channel.isGroup ? 'Kênh nhóm' : 'Kênh trực tiếp',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: isDark ? Colors.white60 : const Color(0xFF64748B),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? const Color(0xFF2563EB)
                              : const Color(0xFF2563EB).withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '#kênh',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: isSelected ? Colors.white : const Color(0xFF2563EB),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isBusy = widget.isSending || _isUploading;
    final canSend = (_hasText || _hasSelectedAttachment) && !isBusy;
    final selectedDisplaySize = _selectedFileSize ?? _selectedBytes?.length ?? 0;
    final mediaQuery = MediaQuery.of(context);
    final viewInsetsBottom = mediaQuery.viewInsets.bottom;
    final viewPaddingBottom = mediaQuery.padding.bottom;
    final bottomInset = viewInsetsBottom > 0
        ? 8.0
        : (viewPaddingBottom > 0 ? viewPaddingBottom + 4 : 12.0);

    // ponytail: tính toán dynamicMaxHeight cho mention/channel suggestions box khi bàn phím mở
    // Đảm bảo không bao giờ làm tràn (overflow) layout màn hình khi không gian dọc bị thu hẹp
    final screenHeight = mediaQuery.size.height;
    final topInset = mediaQuery.padding.top;
    final availableHeight = screenHeight - viewInsetsBottom - topInset - kToolbarHeight;
    final controlsHeight = 56.0 + bottomInset + 12.0 + (_hasSelectedAttachment ? 70.0 : 0.0);
    final dynamicMaxHeight = viewInsetsBottom > 0
        ? (availableHeight - controlsHeight - 48.0).clamp(70.0, 155.0)
        : 220.0;

    return Container(
      width: double.infinity,
      color: Colors.transparent,
      child: SafeArea(
        top: false,
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Padding(
              padding: EdgeInsets.fromLTRB(8, 6, 8, bottomInset),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Danh sách gợi ý thành viên khi gõ @ Mention
                  if (_mentionSuggestions.isNotEmpty)
                    TweenAnimationBuilder<double>(
                      key: const ValueKey('mention_tray'),
                      tween: Tween<double>(begin: 0.0, end: 1.0),
                      duration: ChatV2Motion.fast,
                      curve: ChatV2Motion.enter,
                      builder: (context, t, child) => Transform.translate(
                        offset: Offset(0, 8.0 * (1.0 - t)),
                        child: Opacity(
                          opacity: (0.2 + 0.8 * t).clamp(0.0, 1.0),
                          child: child,
                        ),
                      ),
                      child: _buildMentionSuggestionsBox(
                        context,
                        isDark,
                        dynamicMaxHeight,
                      ),
                    )
                  else if (_channelSuggestions.isNotEmpty)
                    TweenAnimationBuilder<double>(
                      key: const ValueKey('channel_tray'),
                      tween: Tween<double>(begin: 0.0, end: 1.0),
                      duration: ChatV2Motion.fast,
                      curve: ChatV2Motion.enter,
                      builder: (context, t, child) => Transform.translate(
                        offset: Offset(0, 8.0 * (1.0 - t)),
                        child: Opacity(
                          opacity: (0.2 + 0.8 * t).clamp(0.0, 1.0),
                          child: child,
                        ),
                      ),
                      child: _buildChannelSuggestionsBox(
                        context,
                        isDark,
                        dynamicMaxHeight,
                      ),
                    )
                  else if (_showTicketSlashSuggestion)
                    TweenAnimationBuilder<double>(
                      key: const ValueKey('slash_command_tray'),
                      tween: Tween<double>(begin: 0.0, end: 1.0),
                      duration: ChatV2Motion.fast,
                      curve: ChatV2Motion.enter,
                      builder: (context, t, child) => Transform.translate(
                        offset: Offset(0, 8.0 * (1.0 - t)),
                        child: Opacity(
                          opacity: (0.2 + 0.8 * t).clamp(0.0, 1.0),
                          child: child,
                        ),
                      ),
                      child: _buildSlashCommandBox(context, isDark),
                    ),
                  // Preview tệp/ảnh trước khi gửi nếu có tệp được chọn
                  if (_hasSelectedAttachment) ...[
                    Container(
                      margin: const EdgeInsets.only(left: 4, right: 4, bottom: 8),
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: ChatV2Colors.surface(isDark),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: ChatV2Colors.border(isDark),
                          width: 0.8,
                        ),
                      ),
                      child: Row(
                        children: [
                          if (_isSelectedImage && _selectedBytes != null && _selectedBytes!.isNotEmpty)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Image.memory(
                                _selectedBytes!,
                                width: 46,
                                height: 46,
                                fit: BoxFit.cover,
                              ),
                            )
                          else if (_isSelectedImage && _selectedFilePath != null && !kIsWeb)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Image.file(
                                File(_selectedFilePath!),
                                width: 46,
                                height: 46,
                                fit: BoxFit.cover,
                              ),
                            )
                          else if (_isSelectedVideo)
                            Container(
                              width: 46,
                              height: 46,
                              decoration: BoxDecoration(
                                color: const Color(0xFF6366F1).withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: const Color(0xFF6366F1).withValues(alpha: 0.4),
                                  width: 1,
                                ),
                              ),
                              alignment: Alignment.center,
                              child: const Stack(
                                alignment: Alignment.center,
                                children: [
                                  Icon(
                                    LucideIcons.video,
                                    color: Color(0xFF6366F1),
                                    size: 24,
                                  ),
                                  Positioned(
                                    bottom: 0,
                                    right: 0,
                                    child: Icon(
                                      LucideIcons.playCircle,
                                      color: Color(0xFF4F46E5),
                                      size: 14,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          else
                            Container(
                              width: 46,
                              height: 46,
                              decoration: BoxDecoration(
                                color: Colors.orange.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              alignment: Alignment.center,
                              child: const Icon(
                                LucideIcons.fileText,
                                color: Colors.orange,
                                size: 24,
                              ),
                            ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _selectedFilename ??
                                      (_isSelectedVideo
                                          ? 'Video'
                                          : (_isSelectedImage ? 'Hình ảnh' : 'Tệp tin')),
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  selectedDisplaySize >= 1024 * 1024
                                      ? '${(selectedDisplaySize / (1024 * 1024)).toStringAsFixed(1)} MB'
                                      : '${(selectedDisplaySize / 1024).toStringAsFixed(1)} KB',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                    color: isDark ? Colors.white60 : const Color(0xFF64748B),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          Material(
                            color: Colors.transparent,
                            shape: const CircleBorder(),
                            child: IconButton(
                              constraints: const BoxConstraints(
                                minWidth: ChatV2Spacing.minTouchTarget,
                                minHeight: ChatV2Spacing.minTouchTarget,
                              ),
                              padding: EdgeInsets.zero,
                              tooltip: 'Xóa tệp đã chọn',
                              onPressed: () {
                                setState(() {
                                  _selectedBytes = null;
                                  _selectedFilePath = null;
                                  _selectedFileSize = null;
                                  _selectedFilename = null;
                                  _selectedMimetype = null;
                                  _isSelectedImage = false;
                                  _isSelectedVideo = false;
                                });
                              },
                              icon: Container(
                                width: 28,
                                height: 28,
                                decoration: BoxDecoration(
                                  color: isDark ? Colors.white12 : ChatV2Colors.borderLight,
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  LucideIcons.x,
                                  size: 16,
                                  color: ChatV2Colors.textMuted(isDark),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      // 1. Khung soạn thảo VCloud Input Pill (Chứa Kẹp giấy + TextField)
                      Expanded(
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 46, maxHeight: 120),
                          decoration: BoxDecoration(
                            color: ChatV2Colors.surface(isDark),
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: ChatV2Colors.border(isDark),
                              width: 0.8,
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              // Nút Đính kèm bên trong khung
                              Padding(
                                padding: const EdgeInsets.only(left: 2),
                                child: IconButton(
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(
                                    minWidth: ChatV2Spacing.minTouchTarget,
                                    minHeight: ChatV2Spacing.minTouchTarget,
                                  ),
                                  icon: _isUploading
                                      ? SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: ChatV2Colors.accent(isDark),
                                          ),
                                        )
                                      : Icon(
                                          LucideIcons.paperclip,
                                          size: 21,
                                          color: ChatV2Colors.textMuted(isDark),
                                        ),
                                  onPressed: isBusy ? null : _showAttachmentMenu,
                                  tooltip: 'Đính kèm',
                                  splashRadius: 22,
                                ),
                              ),
                              // TextField or Recording UI
                              Expanded(
                                child: _isRecording
                                    ? Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                        child: Row(
                                          children: [
                                            // Nút Hủy thu âm
                                            IconButton(
                                              icon: const Icon(LucideIcons.trash2, color: Color(0xFFEF4444), size: 20),
                                              tooltip: 'Hủy ghi âm',
                                              onPressed: _cancelRecording,
                                            ),
                                            const SizedBox(width: 4),
                                            Container(
                                              width: 8,
                                              height: 8,
                                              decoration: const BoxDecoration(
                                                color: Color(0xFFEF4444),
                                                shape: BoxShape.circle,
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              '${_recordDuration.inMinutes.toString().padLeft(2, '0')}:${(_recordDuration.inSeconds % 60).toString().padLeft(2, '0')}',
                                              style: TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w600,
                                                fontFeatures: const [FontFeature.tabularFigures()],
                                                color: ChatV2Colors.textPrimary(isDark),
                                              ),
                                            ),
                                            const Spacer(),
                                            Text(
                                              _isRecordCancelled ? 'Thả tay để hủy' : 'Đang ghi âm...',
                                              style: TextStyle(
                                                fontSize: 13,
                                                color: _isRecordCancelled ? const Color(0xFFEF4444) : (isDark ? Colors.white54 : Colors.black54),
                                              ),
                                            ),
                                          ],
                                        ),
                                      )
                                    : Padding(
                                        padding: const EdgeInsets.only(left: 4, right: 14),
                                        child: KeyboardListener(
                                          focusNode: _keyboardListenerFocusNode,
                                          onKeyEvent: (event) {
                                            if (event is KeyDownEvent) {
                                              // Hỗ trợ phím điều hướng khi box gợi ý @mention đang mở
                                              if (_mentionSuggestions.isNotEmpty) {
                                                if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                                                  setState(() {
                                                    _selectedMentionIndex = (_selectedMentionIndex + 1) % _mentionSuggestions.length;
                                                  });
                                                  return;
                                                } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                                                  setState(() {
                                                    _selectedMentionIndex = (_selectedMentionIndex - 1 + _mentionSuggestions.length) % _mentionSuggestions.length;
                                                  });
                                                  return;
                                                } else if (event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.tab) {
                                                  if (_selectedMentionIndex >= 0 && _selectedMentionIndex < _mentionSuggestions.length) {
                                                    _selectMention(_mentionSuggestions[_selectedMentionIndex]);
                                                    return;
                                                  }
                                                } else if (event.logicalKey == LogicalKeyboardKey.escape) {
                                                  setState(() {
                                                    _mentionSuggestions = [];
                                                    _mentionQueryStartIndex = -1;
                                                    _selectedMentionIndex = 0;
                                                  });
                                                  return;
                                                }
                                              }

                                              if (_showTicketSlashSuggestion) {
                                                if (event.logicalKey == LogicalKeyboardKey.enter || event.logicalKey == LogicalKeyboardKey.tab) {
                                                  _selectSlashTicketCommand();
                                                  return;
                                                } else if (event.logicalKey == LogicalKeyboardKey.escape) {
                                                  setState(() => _showTicketSlashSuggestion = false);
                                                  return;
                                                }
                                              }

                                              // Gửi tin nhắn bằng Enter trên Web/Desktop (trừ khi nhấn Shift+Enter)
                                              if (kIsWeb &&
                                                  event.logicalKey == LogicalKeyboardKey.enter &&
                                                  !HardwareKeyboard.instance.isShiftPressed) {
                                                // Không gửi nhầm khi đang gõ bộ gõ IME tiếng Việt (chưa kết thúc từ)
                                                if (_controller.value.composing.isValid) {
                                                  return;
                                                }
                                                _handleSend();
                                              }
                                            }
                                          },
                                          child: TextField(
                                            controller: _controller,
                                            focusNode: _focusNode,
                                            keyboardType: TextInputType.multiline,
                                            textInputAction: TextInputAction.newline,
                                            textCapitalization: TextCapitalization.sentences,
                                            minLines: 1,
                                            maxLines: 5,
                                            textAlignVertical: TextAlignVertical.center,
                                            style: TextStyle(
                                              fontSize: 15,
                                              height: 1.35,
                                              color: ChatV2Colors.textPrimary(isDark),
                                            ),
                                            cursorColor: ChatV2Colors.accent(isDark),
                                            cursorWidth: 2.0,
                                            cursorRadius: const Radius.circular(2),
                                            decoration: InputDecoration(
                                              hintText: _selectedBytes != null
                                                  ? 'Thêm chú thích...'
                                                  : 'Nhập tin nhắn...',
                                              hintStyle: TextStyle(
                                                color: ChatV2Colors.textMuted(isDark),
                                                fontSize: 15,
                                                fontWeight: FontWeight.w400,
                                              ),
                                              border: InputBorder.none,
                                              enabledBorder: InputBorder.none,
                                              focusedBorder: InputBorder.none,
                                              disabledBorder: InputBorder.none,
                                              filled: false,
                                              isDense: true,
                                              contentPadding: const EdgeInsets.symmetric(
                                                vertical: 12,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      // 2. Nút Gửi hoặc Ghi âm
                      GestureDetector(
                        onTap: () {
                          if (canSend) {
                            _handleSend();
                          } else if (_isRecording) {
                            _stopRecordingAndSend();
                          } else {
                            _startRecording();
                          }
                        },
                        onLongPressStart: canSend ? null : (_) => _startRecording(),
                        onLongPressMoveUpdate: canSend ? null : (details) {
                          if (details.localOffsetFromOrigin.dx < -60) {
                            if (!_isRecordCancelled) {
                              setState(() => _isRecordCancelled = true);
                              HapticFeedback.lightImpact();
                            }
                          } else {
                            if (_isRecordCancelled) {
                              setState(() => _isRecordCancelled = false);
                            }
                          }
                        },
                        onLongPressEnd: canSend ? null : (_) => _stopRecordingAndSend(),
                        child: AnimatedContainer(
                          duration: ChatV2Motion.fast,
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            color: (canSend || _isRecording)
                                ? ChatV2Colors.accent(isDark)
                                : ChatV2Colors.surfaceSubtle(isDark),
                            shape: BoxShape.circle,
                            border: (canSend || _isRecording)
                                ? null
                                : Border.all(
                                    color: ChatV2Colors.border(isDark),
                                    width: 0.8,
                                  ),
                          ),
                          alignment: Alignment.center,
                          child: isBusy
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.2,
                                    color: Colors.white,
                                  ),
                                )
                              : AnimatedSwitcher(
                                  duration: ChatV2Motion.fast,
                                  transitionBuilder: (child, animation) => ScaleTransition(scale: animation, child: child),
                                  child: Icon(
                                    (_isRecording || canSend) ? LucideIcons.send : LucideIcons.mic,
                                    key: ValueKey('${_isRecording}_$canSend'),
                                    size: 20,
                                    color: (canSend || _isRecording)
                                        ? Colors.white
                                        : ChatV2Colors.textSecondary(isDark),
                                  ),
                                ),
                        ),
                      ),
                    ],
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

class _CreateTicketDialog extends StatefulWidget {
  const _CreateTicketDialog({required this.onSubmit});

  final Future<void> Function(String title) onSubmit;

  @override
  State<_CreateTicketDialog> createState() => _CreateTicketDialogState();
}

class _CreateTicketDialogState extends State<_CreateTicketDialog> {
  final TextEditingController _titleController = TextEditingController();
  bool _isSubmitting = false;
  bool _hasTitle = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _titleController.addListener(_onTitleChanged);
  }

  void _onTitleChanged() {
    final nextHasTitle = _titleController.text.trim().isNotEmpty;
    if (nextHasTitle != _hasTitle || _errorText != null) {
      setState(() {
        _hasTitle = nextHasTitle;
        if (nextHasTitle) _errorText = null;
      });
    }
  }

  @override
  void dispose() {
    _titleController.removeListener(_onTitleChanged);
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _handleSubmit() async {
    final text = _titleController.text.trim();
    if (text.isEmpty || _isSubmitting) return;
    setState(() {
      _isSubmitting = true;
      _errorText = null;
    });
    try {
      await widget.onSubmit(text);
      if (mounted) {
        Navigator.pop(context);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorText = 'Không thể tạo ticket. Vui lòng kiểm tra kết nối và thử lại.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final infoColor = ChatV2Colors.info(isDark);
    final canSubmit = _hasTitle && !_isSubmitting;

    return AlertDialog(
      backgroundColor: ChatV2Colors.surface(isDark),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(ChatV2Spacing.sm),
            decoration: BoxDecoration(
              color: infoColor.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(
              LucideIcons.ticket,
              color: infoColor,
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Tạo Ticket hỗ trợ',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: ChatV2Colors.textPrimary(isDark),
              ),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Nhập tiêu đề phiếu hỗ trợ cần tạo từ đoạn chat này:',
            style: TextStyle(
              fontSize: 13,
              color: ChatV2Colors.textMuted(isDark),
            ),
          ),
          const SizedBox(height: ChatV2Spacing.md),
          TextField(
            controller: _titleController,
            autofocus: true,
            enabled: !_isSubmitting,
            maxLines: 2,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _handleSubmit(),
            decoration: InputDecoration(
              hintText: 'VD: Lỗi đăng nhập, Cần hỗ trợ tài khoản...',
              hintStyle: TextStyle(
                fontSize: 13,
                color: ChatV2Colors.textMuted(isDark),
              ),
              filled: true,
              fillColor: ChatV2Colors.canvas(isDark),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide.none,
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: ChatV2Spacing.md,
                vertical: 10,
              ),
            ),
          ),
          if (_errorText != null) ...[
            const SizedBox(height: ChatV2Spacing.sm),
            Text(
              _errorText!,
              style: const TextStyle(
                fontSize: 12,
                color: ChatV2Colors.danger,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _isSubmitting ? null : () => Navigator.pop(context),
          child: Text(
            'Hủy',
            style: TextStyle(color: ChatV2Colors.textMuted(isDark)),
          ),
        ),
        ElevatedButton(
          onPressed: canSubmit ? _handleSubmit : null,
          style: ElevatedButton.styleFrom(
            backgroundColor: infoColor,
            foregroundColor: Colors.white,
            disabledBackgroundColor: infoColor.withValues(alpha: 0.35),
            disabledForegroundColor: Colors.white70,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          child: _isSubmitting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text('Tạo ngay'),
        ),
      ],
    );
  }
}
