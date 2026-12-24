import 'package:flutter_test/flutter_test.dart';
import 'package:vcloud/core/utils/vietnamese_text.dart';

void main() {
  group('vietnamese_text utilities', () {
    test('stripVietnameseDiacritics removes all Vietnamese accents including đ/Đ', () {
      expect(
        stripVietnameseDiacritics('Nguyễn Văn Châu - Đường Độc Lập 123'),
        'Nguyen Van Chau - Duong Doc Lap 123',
      );
      expect(stripVietnameseDiacritics('hello world'), 'hello world');
      expect(stripVietnameseDiacritics(''), '');
    });

    test('containsVietnameseQuery matches accented text with unaccented query and vice versa', () {
      expect(containsVietnameseQuery('Họp triển khai dự án VCloud', 'hop trien khai'), isTrue);
      expect(containsVietnameseQuery('Nguyễn Thị Ánh', 'nguyen'), isTrue);
      expect(containsVietnameseQuery('Báo cáo tuần 42', 'BÁO CÁO'), isTrue);
      expect(containsVietnameseQuery('Nguyen Van An', 'Nguyễn'), isTrue);
      expect(containsVietnameseQuery('Đơn hàng #1234', 'don hang'), isTrue);
      expect(containsVietnameseQuery('Không liên quan', 'zalo'), isFalse);
      expect(containsVietnameseQuery('Bất kỳ chuỗi nào', '   '), isTrue);
    });

    test('findVietnameseMatchRanges locates exact character spans for highlighting', () {
      const text = 'Lịch họp sáng nay và họp chiều nay';
      final ranges = findVietnameseMatchRanges(text, 'hop');
      expect(ranges.length, 2);
      expect(text.substring(ranges[0].start, ranges[0].end), 'họp');
      expect(text.substring(ranges[1].start, ranges[1].end), 'họp');
    });

    test('findVietnameseMatchRanges preserves original casing and đ/Đ', () {
      const text = 'Đề xuất ĐẶC BIỆT cho đội ngũ';
      final ranges = findVietnameseMatchRanges(text, 'de xuat dac biet');
      expect(ranges.length, 1);
      expect(text.substring(ranges[0].start, ranges[0].end), 'Đề xuất ĐẶC BIỆT');
    });

    test('findVietnameseMatchRanges returns empty for empty query or no match', () {
      expect(findVietnameseMatchRanges('Xin chào', ''), isEmpty);
      expect(findVietnameseMatchRanges('Xin chào', '   '), isEmpty);
      expect(findVietnameseMatchRanges('', 'chao'), isEmpty);
      expect(findVietnameseMatchRanges('Xin chào', 'tạm biệt'), isEmpty);
    });
  });
}
