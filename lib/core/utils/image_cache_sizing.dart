import 'package:flutter/widgets.dart';

/// Computes a DPR-aware pixel decode target for `Image.memory` / `Image.network`
/// `cacheWidth` so decoded bitmaps stay crisp without blowing up GPU/RAM cache.
int decodePx(
  BuildContext context,
  double logicalPx, {
  int minPx = 1,
  int maxPx = 1440,
}) {
  final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
  final raw = (logicalPx * dpr).round();
  if (raw < minPx) return minPx;
  if (raw > maxPx) return maxPx;
  return raw;
}
