import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vcloud/core/utils/image_cache_sizing.dart';

void main() {
  testWidgets('decodePx scales logical size by devicePixelRatio and clamps', (
    tester,
  ) async {
    Future<int> evalWithDpr(
      double dpr,
      double logicalPx, {
      int minPx = 1,
      int maxPx = 1440,
    }) async {
      late int result;
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(devicePixelRatio: dpr),
          child: Builder(
            builder: (context) {
              result = decodePx(
                context,
                logicalPx,
                minPx: minPx,
                maxPx: maxPx,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      return result;
    }

    expect(await evalWithDpr(1.0, 40), 40);
    expect(await evalWithDpr(2.0, 40), 80);
    expect(await evalWithDpr(3.0, 76), 228);
    expect(await evalWithDpr(3.0, 600, maxPx: 1080), 1080);
    expect(await evalWithDpr(1.0, 0, minPx: 16), 16);
  });

  testWidgets('decodePx falls back to View DPR when MediaQuery is absent', (
    tester,
  ) async {
    late int result;
    await tester.pumpWidget(
      Builder(
        builder: (context) {
          result = decodePx(context, 50);
          return const SizedBox.shrink();
        },
      ),
    );
    expect(result, (50 * tester.view.devicePixelRatio).round());
  });
}
