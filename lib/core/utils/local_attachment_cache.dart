import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'magic_bytes_validator.dart';
import 'web_storage_helper.dart';

/// Zalo-style Local & Persistent Attachment Cache with Auto Platform Detection.
/// - Web (kIsWeb == true): RAM Cache + LocalStorage (Base64 via web_storage_helper).
/// - Mobile (kIsWeb == false): RAM Cache + physical disk file storage via path_provider.
class LocalAttachmentCache {
  LocalAttachmentCache._();

  static final Map<String, Uint8List> _memCache = <String, Uint8List>{};
  static int _memCacheBytes = 0;
  static const int _maxMemEntries = 60;
  static const int _maxMemBytes = 32 * 1024 * 1024; // 32 MB RAM cap
  static const int _maxDiskBytes = 150 * 1024 * 1024; // 150 MB disk cap
  static const Duration _diskMaxAge = Duration(days: 30);
  static bool _diskPruneScheduled = false;
  static String? _mobileDirPath;

  static void _putMemCache(String key, Uint8List bytes) {
    final prev = _memCache.remove(key);
    if (prev != null) {
      _memCacheBytes -= prev.length;
    }
    // Bỏ qua file quá lớn (> 8 MB) khỏi RAM cache để tránh OOM khi xem 1-2 file nặng
    if (bytes.length > 8 * 1024 * 1024) return;
    _memCache[key] = bytes;
    _memCacheBytes += bytes.length;
    while (_memCache.length > _maxMemEntries || _memCacheBytes > _maxMemBytes) {
      if (_memCache.isEmpty) break;
      final oldestKey = _memCache.keys.first;
      final removed = _memCache.remove(oldestKey);
      if (removed != null) {
        _memCacheBytes -= removed.length;
      }
    }
    if (_memCacheBytes < 0) _memCacheBytes = 0;
  }

  static Uint8List? _touchMemCache(String key) {
    final val = _memCache.remove(key);
    if (val != null) {
      _memCache[key] = val; // Move to MRU position
    }
    return val;
  }

  static void _scheduleDiskPrune() {
    if (kIsWeb || _diskPruneScheduled) return;
    _diskPruneScheduled = true;
    Future<void>.delayed(const Duration(seconds: 10), () async {
      try {
        final dirPath = await _getMobileDirPath();
        if (dirPath == null) return;
        final dir = Directory(dirPath);
        if (!await dir.exists()) return;
        final now = DateTime.now();
        final files = <({File file, int size, DateTime modified})>[];
        int totalBytes = 0;
        for (final entity in await dir.list().toList()) {
          if (entity is File && entity.path.endsWith('.bin')) {
            try {
              final stat = await entity.stat();
              if (now.difference(stat.modified) > _diskMaxAge) {
                await entity.delete();
              } else {
                files.add((file: entity, size: stat.size, modified: stat.modified));
                totalBytes += stat.size;
              }
            } catch (_) {}
          }
        }
        if (totalBytes > _maxDiskBytes) {
          files.sort((a, b) => a.modified.compareTo(b.modified));
          for (final entry in files) {
            if (totalBytes <= _maxDiskBytes) break;
            try {
              await entry.file.delete();
              totalBytes -= entry.size;
            } catch (_) {}
          }
        }
      } catch (e) {
        debugPrint('LocalAttachmentCache disk prune error: $e');
      } finally {
        _diskPruneScheduled = false;
      }
    });
  }

  /// Kiểm tra các tên file chung chung dễ gây xung đột giữa các kênh
  static bool isGenericKey(String key) {
    final lower = key.trim().toLowerCase();
    return lower == 'image.png' ||
        lower == 'image.jpg' ||
        lower == 'image.jpeg' ||
        lower == 'image.webp' ||
        lower == 'screenshot.png' ||
        lower == 'hình ảnh' ||
        lower == 'image' ||
        lower == 'file' ||
        lower == 'attachment' ||
        lower.startsWith('image_picker_') ||
        lower.startsWith('scaled_image_picker_');
  }

  /// Clean key name for safe storage lookup and file naming on iOS/Android.
  static String _cleanKey(String key) {
    final trimmed = key.trim();
    if (trimmed.isEmpty) return 'empty_key';
    // If it is a pure numeric ID like "1051"
    if (int.tryParse(trimmed) != null) {
      return 'att_$trimmed';
    }
    // Remove protocol and domain if full URL
    var name = trimmed;
    if (name.contains('://')) {
      final uri = Uri.tryParse(name);
      if (uri != null && uri.path.isNotEmpty) {
        name = uri.path;
      }
    }
    final basename = name.split('/').last.split('\\').last.split('?').first;
    final sanitized = basename.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return sanitized.isEmpty ? 'key_${trimmed.hashCode.abs()}' : sanitized;
  }

  /// Initialize and return the physical local directory for mobile attachment cache.
  static Future<String?> _getMobileDirPath() async {
    if (kIsWeb) return null;
    if (_mobileDirPath != null) return _mobileDirPath;
    try {
      final dir = await getApplicationDocumentsDirectory();
      final attDir = Directory('${dir.path}/attachments');
      if (!await attDir.exists()) {
        await attDir.create(recursive: true);
      }
      _mobileDirPath = attDir.path;
      return _mobileDirPath;
    } catch (e) {
      debugPrint('Mobile attachment directory error: $e');
      return null;
    }
  }

  /// Ensure mobile directory is initialized eagerly at app startup.
  static Future<void> ensureInitialized() async {
    if (!kIsWeb) {
      await _getMobileDirPath();
    }
  }

  /// Save raw file/image bytes into RAM and platform persistent storage.
  static void save(String key, Uint8List bytes) {
    if (key.trim().isEmpty || bytes.isEmpty) return;
    if (isGenericKey(key)) return; // Cấm lưu key chung chung để tránh tráo ảnh giữa các kênh

    // Cấm lưu nếu file tài liệu văn phòng (docx, xlsx, pdf...) bị nhận nhầm ảnh placeholder của Odoo
    if (MagicBytesValidator.isMistakenImagePayloadForDocument(key, bytes)) {
      return;
    }

    final clean = _cleanKey(key);
    _putMemCache(clean, bytes);

    if (kIsWeb) {
      saveToWebLocalStorage(clean, bytes);
    } else if (_mobileDirPath != null) {
      // Mobile Environment (iOS/Android): Save physical file under app documents directory.
      _saveMobileFile(clean, bytes);
      _scheduleDiskPrune();
    }
  }

  static Future<void> _saveMobileFile(String clean, Uint8List bytes) async {
    try {
      final dirPath = await _getMobileDirPath();
      if (dirPath == null) return;
      final file = File('$dirPath/$clean.bin');
      await file.writeAsBytes(bytes, flush: true);
    } catch (e) {
      debugPrint('Mobile file save error: $e');
    }
  }

  /// Retrieve cached local bytes from RAM, LocalStorage (Web), or Physical File (Mobile) immediately.
  static Uint8List? get(String? key, {String? altKey}) {
    final keysToTry = <String>[
      if (key != null && key.trim().isNotEmpty && !isGenericKey(key)) key.trim(),
      if (key != null && key.trim().isNotEmpty && !isGenericKey(key)) _cleanKey(key),
      if (altKey != null && altKey.trim().isNotEmpty && !isGenericKey(altKey)) altKey.trim(),
      if (altKey != null && altKey.trim().isNotEmpty && !isGenericKey(altKey)) _cleanKey(altKey),
    ];

    for (final k in keysToTry) {
      // 1. Check RAM memory cache first (LRU touch)
      final cached = _touchMemCache(k);
      if (cached != null) {
        final effectiveName = altKey ?? key ?? '';
        if (MagicBytesValidator.isMistakenImagePayloadForDocument(effectiveName, cached)) {
          _memCache.remove(k);
          _memCacheBytes = (_memCacheBytes - cached.length).clamp(0, 1 << 30);
        } else {
          return cached;
        }
      }

      // 2. Check platform persistent storage
      if (kIsWeb) {
        final bytes = getFromWebLocalStorage(k);
        if (bytes != null && bytes.isNotEmpty) {
          final effectiveName = altKey ?? key ?? '';
          if (MagicBytesValidator.isMistakenImagePayloadForDocument(effectiveName, bytes)) {
            removeFromWebLocalStorage(k);
          } else {
            _putMemCache(k, bytes); // Populate bounded LRU RAM cache
            return bytes;
          }
        }
      } else {
        // Mobile Environment: DO NOT check physical disk file synchronously here!
        // Synchronous file read (File.readAsBytesSync) on UI thread causes freezes.
        // Disk lookups must go through getAsync().
      }
    }

    return null;
  }

  /// Retrieve cached local bytes asynchronously (ensures mobile directory is initialized).
  static Future<Uint8List?> getAsync(String? key, {String? altKey}) async {
    final syncResult = get(key, altKey: altKey);
    if (syncResult != null) return syncResult;

    if (kIsWeb) return null;

    if (_mobileDirPath == null) {
      await _getMobileDirPath();
    }

    if (_mobileDirPath == null) return null;

    final keysToTry = <String>[
      if (key != null && key.trim().isNotEmpty && !isGenericKey(key)) key.trim(),
      if (key != null && key.trim().isNotEmpty && !isGenericKey(key)) _cleanKey(key),
      if (altKey != null && altKey.trim().isNotEmpty && !isGenericKey(altKey)) altKey.trim(),
      if (altKey != null && altKey.trim().isNotEmpty && !isGenericKey(altKey)) _cleanKey(altKey),
    ];

    for (final k in keysToTry) {
      try {
        final file = File('$_mobileDirPath/$k.bin');
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          final effectiveName = altKey ?? key ?? '';
          if (MagicBytesValidator.isMistakenImagePayloadForDocument(effectiveName, bytes)) {
            try {
              await file.delete();
            } catch (_) {}
          } else {
            _putMemCache(k, bytes); // Populate bounded LRU RAM cache
            return bytes;
          }
        }
      } catch (_) {}
    }

    return null;
  }

  /// Returns true if [key] exists in local cache.
  static bool has(String? key) {
    return get(key) != null;
  }

  /// Calculate current total cache size in Megabytes (MB).
  static Future<double> getCacheSizeInMB() async {
    int totalBytes = 0;

    if (kIsWeb) {
      totalBytes += getWebCacheSizeInBytes();
    } else {
      try {
        final dirPath = await _getMobileDirPath();
        if (dirPath != null) {
          final dir = Directory(dirPath);
          if (await dir.exists()) {
            final files = await dir.list().toList();
            for (final entity in files) {
              if (entity is File) {
                totalBytes += await entity.length();
              }
            }
          }
        }
      } catch (e) {
        debugPrint('Error getting Mobile cache size: $e');
      }
    }

    // Also account for in-memory RAM cache entries
    _memCache.forEach((_, bytes) {
      totalBytes += bytes.length;
    });

    return totalBytes / (1024 * 1024);
  }

  /// Clear all cached attachments in RAM memory and platform persistent storage.
  static Future<void> clearAllCache() async {
    _memCache.clear();
    _memCacheBytes = 0;

    if (kIsWeb) {
      clearWebLocalStorage();
    } else {
      try {
        final dirPath = await _getMobileDirPath();
        if (dirPath != null) {
          final dir = Directory(dirPath);
          if (await dir.exists()) {
            final files = await dir.list().toList();
            for (final entity in files) {
              if (entity is File) {
                await entity.delete();
              }
            }
          }
        }
      } catch (e) {
        debugPrint('Error clearing Mobile cache: $e');
      }
    }
  }
}
