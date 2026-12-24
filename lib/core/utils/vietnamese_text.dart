/// Tiện ích chuẩn hóa và tìm kiếm tiếng Việt (hỗ trợ cả có dấu & không dấu).
library;

const Map<String, String> _kVietnameseAccentMap = {
  'a': 'áàảãạăắằẳẵặâấầẩẫậ',
  'A': 'ÁÀẢÃẠĂẮẰẲẴẶÂẤẦẨẪẬ',
  'd': 'đ',
  'D': 'Đ',
  'e': 'éèẻẽẹêếềểễệ',
  'E': 'ÉÈẺẼẸÊẾỀỂỄỆ',
  'i': 'íìỉĩị',
  'I': 'ÍÌỈĨỊ',
  'o': 'óòỏõọôốồổỗộơớờởỡợ',
  'O': 'ÓÒỎÕỌÔỐỒỔỖỘƠỚỜỞỠỢ',
  'u': 'úùủũụưứừửữự',
  'U': 'ÚÙỦŨỤƯỨỪỬỮỰ',
  'y': 'ýỳỷỹỵ',
  'Y': 'ÝỲỶỸỴ',
};

final Map<int, int> _kAccentCodeUnitLookup = _buildAccentCodeUnitLookup();

Map<int, int> _buildAccentCodeUnitLookup() {
  final map = <int, int>{};
  _kVietnameseAccentMap.forEach((base, accents) {
    final baseCode = base.codeUnitAt(0);
    for (var i = 0; i < accents.length; i++) {
      map[accents.codeUnitAt(i)] = baseCode;
    }
  });
  return map;
}

/// Loại bỏ dấu tiếng Việt (giữ nguyên độ dài chuỗi với ký tự Unicode dựng sẵn NFC).
String stripVietnameseDiacritics(String input) {
  if (input.isEmpty) return input;
  final units = input.codeUnits;
  List<int>? replaced;
  for (var i = 0; i < units.length; i++) {
    final mapped = _kAccentCodeUnitLookup[units[i]];
    if (mapped != null) {
      replaced ??= List<int>.from(units);
      replaced[i] = mapped;
    }
  }
  return replaced == null ? input : String.fromCharCodes(replaced);
}

/// Chuẩn hóa chuỗi để so sánh tìm kiếm: bỏ dấu, viết thường, cắt khoảng trắng đầu/cuối.
String normalizeVietnameseSearch(String input) {
  return stripVietnameseDiacritics(input).toLowerCase().trim();
}

/// Kiểm tra [text] có chứa [query] hay không (không phân biệt hoa/thường và dấu tiếng Việt).
bool containsVietnameseQuery(String text, String query) {
  final q = query.trim();
  if (q.isEmpty) return true;
  if (text.isEmpty) return false;

  final qLower = q.toLowerCase();
  final tLower = text.toLowerCase();
  if (tLower.contains(qLower)) return true;

  final qNorm = stripVietnameseDiacritics(qLower);
  final tNorm = stripVietnameseDiacritics(tLower);
  return tNorm.contains(qNorm);
}

/// Khoảng vị trí khớp [start, end) trong chuỗi gốc dùng để highlight từ khóa.
class VietnameseMatchRange {
  const VietnameseMatchRange(this.start, this.end);

  final int start;
  final int end;
}

/// Tìm toàn bộ các khoảng [start, end) trong [text] khớp với [query]
/// (hỗ trợ khớp không dấu, ví dụ query "hop" khớp "họp" hoặc "HỌP").
List<VietnameseMatchRange> findVietnameseMatchRanges(
  String text,
  String query,
) {
  final q = query.trim();
  if (q.isEmpty || text.isEmpty) return const [];

  final tNorm = stripVietnameseDiacritics(text).toLowerCase();
  final qNorm = stripVietnameseDiacritics(q).toLowerCase();
  if (qNorm.isEmpty) return const [];

  // Chỉ áp dụng ánh xạ 1-1 khi độ dài khớp (luôn đúng với tiếng Việt NFC;
  // nếu gặp chuỗi đặc biệt thay đổi độ dài khi lowerCase thì fallback so sánh thường).
  if (tNorm.length != text.length) {
    final tLower = text.toLowerCase();
    final qLower = q.toLowerCase();
    final ranges = <VietnameseMatchRange>[];
    var start = 0;
    var idx = tLower.indexOf(qLower, start);
    while (idx != -1 && idx + qLower.length <= text.length) {
      ranges.add(VietnameseMatchRange(idx, idx + qLower.length));
      start = idx + qLower.length;
      idx = tLower.indexOf(qLower, start);
    }
    return ranges;
  }

  final ranges = <VietnameseMatchRange>[];
  var start = 0;
  var idx = tNorm.indexOf(qNorm, start);
  while (idx != -1 && idx + qNorm.length <= text.length) {
    ranges.add(VietnameseMatchRange(idx, idx + qNorm.length));
    start = idx + qNorm.length;
    idx = tNorm.indexOf(qNorm, start);
  }
  return ranges;
}
