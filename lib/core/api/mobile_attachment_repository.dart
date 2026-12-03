import 'dart:typed_data';

import '../error/failure.dart';
import 'odoo_api_client.dart';

class MobileAttachmentUpload {
  const MobileAttachmentUpload({
    required this.filename,
    required this.bytes,
    this.filePath,
    this.fileSize,
    this.resModel,
    this.resId,
    this.mimetype,
    this.onProgress,
    this.cancelToken,
  });

  final String filename;
  final Uint8List bytes;
  final String? filePath;
  final int? fileSize;
  final String? resModel;
  final int? resId;
  final String? mimetype;
  final void Function(int sentBytes, int totalBytes)? onProgress;
  final UploadCancelToken? cancelToken;
}

class MobileAttachment {
  const MobileAttachment({
    required this.id,
    required this.attachmentId,
    required this.name,
    this.mimetype,
    this.fileSize,
    this.url,
    this.downloadUrl,
    this.accessToken,
  });

  factory MobileAttachment.fromMap(Map<String, dynamic> map) {
    final id = _intOrNull(map['id'] ?? map['attachment_id']);
    final attachmentId = _intOrNull(map['attachment_id'] ?? map['id']);
    if (id == null || attachmentId == null) {
      throw Failure('Phản hồi attachment thiếu id.');
    }
    final rawName = (map['name'] ?? map['filename'] ?? map['title'] ?? map['datas_fname'] ?? '').toString().trim();
    final isInvalidName = rawName.isEmpty ||
        rawName.toLowerCase() == 'undefined' ||
        rawName.toLowerCase() == 'null' ||
        rawName.toLowerCase() == 'false' ||
        rawName.toLowerCase() == 'none';
    final name = isInvalidName ? 'Tệp đính kèm #$id' : rawName;
    return MobileAttachment(
      id: id,
      attachmentId: attachmentId,
      name: name,
      mimetype: _stringOrNull(map['mimetype']),
      fileSize: _intOrNull(map['file_size']),
      url: _stringOrNull(map['url']),
      downloadUrl: _stringOrNull(map['download_url']),
      accessToken: _stringOrNull(map['access_token']),
    );
  }

  final int id;
  final int attachmentId;
  final String name;
  final String? mimetype;
  final int? fileSize;
  final String? url;
  final String? downloadUrl;
  final String? accessToken;
}

class MobileAttachmentRepository {
  MobileAttachmentRepository({OdooApiClient? client})
    : _client = client ?? odooApiClient;

  static const int maxFileSizeBytes = OdooApiClient.defaultMaxUploadBytes; // 128 MB

  final OdooApiClient _client;

  int get effectiveMaxFileSizeBytes => _client.maxUploadBytes;

  Future<MobileAttachment> upload(MobileAttachmentUpload file) async {
    final limitBytes = effectiveMaxFileSizeBytes;
    final actualSize = file.fileSize ?? file.bytes.length;
    if (actualSize > limitBytes) {
      final sizeMb = (actualSize / (1024 * 1024)).toStringAsFixed(1);
      final maxMb = (limitBytes / (1024 * 1024)).round();
      throw Failure(
        'Dung lượng tệp ($sizeMb MB) vượt quá giới hạn tối đa cho phép ($maxMb MB). Vui lòng chọn tệp nhỏ hơn.',
      );
    }
    final res = await _client.uploadMultipart(
      '/api/v1/mobile/attachments/upload',
      files: <MultipartUploadFile>[
        MultipartUploadFile(
          field: 'file',
          filename: file.filename,
          filePath: file.filePath,
          bytes: file.bytes,
          mimetype: file.mimetype,
        ),
      ],
      fields: <String, String>{
        if (file.resModel != null && file.resModel!.isNotEmpty)
          'res_model': file.resModel!,
        if (file.resId != null) 'res_id': file.resId!.toString(),
      },
      onProgress: file.onProgress,
      cancelToken: file.cancelToken,
    );
    return MobileAttachment.fromMap(_responseMap(res));
  }

  Future<MobileAttachment> one(int id) async {
    final res = await _client.get('/api/v1/mobile/attachments/$id');
    return MobileAttachment.fromMap(_responseMap(res));
  }

  /// Downloads the raw bytes of an attachment via the dedicated Bearer-
  /// authenticated download endpoint. Falls back to Odoo standard
  /// /web/content/ route if the custom endpoint is not available.
  Future<Uint8List> fetchBytes(int attachmentId, {String? accessToken}) async {
    final token = accessToken?.trim();
    final query = (token != null && token.isNotEmpty) ? '?access_token=$token' : '';
    try {
      return await _client.fetchBytes('/api/v1/mobile/attachments/$attachmentId/download$query');
    } catch (primaryErr) {
      // Nếu endpoint API mobile đã xác nhận lỗi nghiệp vụ rõ ràng (403/410 hoặc 404 có thông điệp từ server),
      // không fallback sang /web/content/ hay /web/image/ để tránh sinh thêm HTTP 500 giả từ Odoo core.
      if (primaryErr is Failure &&
          (primaryErr.statusCode == 403 ||
              primaryErr.statusCode == 410 ||
              (primaryErr.statusCode == 404 &&
                  !primaryErr.message.contains('(404)')))) {
        rethrow;
      }
      try {
        return await _client.fetchBytes('/web/content/$attachmentId$query');
      } catch (_) {
        try {
          return await _client.fetchBytes('/web/image/$attachmentId$query');
        } catch (fallbackErr) {
          if (primaryErr is Failure &&
              (primaryErr.statusCode == 403 ||
                  primaryErr.statusCode == 404 ||
                  primaryErr.statusCode == 410)) {
            throw primaryErr;
          }
          if (fallbackErr is Failure) rethrow;
          throw Failure('Không thể tải tệp đính kèm.', cause: fallbackErr);
        }
      }
    }
  }

  Map<String, dynamic> _responseMap(Object? res) {
    if (res is! Map) {
      throw Failure('Phản hồi attachment không hợp lệ.');
    }
    final map = Map<String, dynamic>.from(res);
    final nested = map['attachment'] ?? map['data'] ?? map['result'];
    if (nested is Map) return Map<String, dynamic>.from(nested);
    return map;
  }
}

int? _intOrNull(Object? value) {
  if (value == null || value == false) return null;
  if (value is num) return value.toInt();
  return int.tryParse(value.toString());
}

String? _stringOrNull(Object? value) {
  if (value == null || value == false) return null;
  final text = value.toString();
  return text.isEmpty ? null : text;
}
