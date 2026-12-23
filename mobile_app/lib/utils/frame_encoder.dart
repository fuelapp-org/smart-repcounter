import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:image/image.dart' as img;

import 'constants.dart';

/// Dati copiabili in isolate per convertire un `CameraImage` in JPEG.
class RawFramePayload {
  const RawFramePayload({
    required this.width,
    required this.height,
    required this.formatGroup,
    required this.planes,
    required this.bytesPerRow,
    required this.bytesPerPixel,
    required this.maxWidth,
    required this.maxHeight,
    required this.jpegQuality,
  });

  final int width;
  final int height;
  final ImageFormatGroup formatGroup;
  final List<Uint8List> planes;
  final List<int> bytesPerRow;
  final List<int?> bytesPerPixel;
  final int maxWidth;
  final int maxHeight;
  final int jpegQuality;

  factory RawFramePayload.fromCameraImage(
    CameraImage image, {
    int maxWidth = AppConstants.maxFrameWidth,
    int maxHeight = AppConstants.maxFrameHeight,
    int jpegQuality = AppConstants.jpegQuality,
  }) {
    return RawFramePayload(
      width: image.width,
      height: image.height,
      formatGroup: image.format.group,
      planes: image.planes
          .map((plane) => Uint8List.fromList(plane.bytes))
          .toList(growable: false),
      bytesPerRow:
          image.planes.map((plane) => plane.bytesPerRow).toList(growable: false),
      bytesPerPixel: image.planes
          .map((plane) => plane.bytesPerPixel)
          .toList(growable: false),
      maxWidth: maxWidth,
      maxHeight: maxHeight,
      jpegQuality: jpegQuality,
    );
  }
}

/// Converte un `CameraImage` (YUV420 / NV21 / BGRA8888) in JPEG ridimensionato
/// entro `480x640` (o `640x480` se il sensore è landscape prima della rotazione)
/// eseguendo il lavoro pesante fuori dal main UI thread.
Future<Uint8List?> encodeCameraImageToJpeg(
  CameraImage image, {
  int maxWidth = AppConstants.maxFrameWidth,
  int maxHeight = AppConstants.maxFrameHeight,
  int jpegQuality = AppConstants.jpegQuality,
}) {
  final payload = RawFramePayload.fromCameraImage(
    image,
    maxWidth: maxWidth,
    maxHeight: maxHeight,
    jpegQuality: jpegQuality,
  );
  return Isolate.run(() => _encodePayloadSync(payload));
}

Uint8List? _encodePayloadSync(RawFramePayload payload) {
  final srcW = payload.width;
  final srcH = payload.height;
  if (srcW <= 0 || srcH <= 0 || payload.planes.isEmpty) return null;

  // Se il frame grezzo è landscape (es. 1280x720 prima di rotation_deg 90/270),
  // applica il limite ruotato (640x480) così dopo la rotazione server è <= 480x640.
  final isLandscape = srcW > srcH;
  final boundW = isLandscape ? math.max(payload.maxWidth, payload.maxHeight) : math.min(payload.maxWidth, payload.maxHeight);
  final boundH = isLandscape ? math.min(payload.maxWidth, payload.maxHeight) : math.max(payload.maxWidth, payload.maxHeight);

  final scale = math.min(1.0, math.min(boundW / srcW, boundH / srcH));
  final dstW = math.max(1, (srcW * scale).round());
  final dstH = math.max(1, (srcH * scale).round());

  final rgbImage = switch (payload.formatGroup) {
    ImageFormatGroup.bgra8888 => _convertBgra8888(payload, dstW, dstH),
    ImageFormatGroup.nv21 => _convertNv21(payload, dstW, dstH),
    ImageFormatGroup.yuv420 => _convertYuv420(payload, dstW, dstH),
    _ => null,
  };

  if (rgbImage == null) return null;
  return Uint8List.fromList(
    img.encodeJpg(rgbImage, quality: payload.jpegQuality),
  );
}

img.Image _convertBgra8888(RawFramePayload payload, int dstW, int dstH) {
  final out = img.Image(width: dstW, height: dstH);
  final bytes = payload.planes[0];
  final rowStride = payload.bytesPerRow[0];
  final srcW = payload.width;
  final srcH = payload.height;

  for (var y = 0; y < dstH; y++) {
    final sy = (y * srcH) ~/ dstH;
    final rowOffset = sy * rowStride;
    for (var x = 0; x < dstW; x++) {
      final sx = (x * srcW) ~/ dstW;
      final idx = rowOffset + sx * 4;
      final b = bytes[idx];
      final g = bytes[idx + 1];
      final r = bytes[idx + 2];
      out.setPixelRgb(x, y, r, g, b);
    }
  }
  return out;
}

img.Image? _convertNv21(RawFramePayload payload, int dstW, int dstH) {
  final out = img.Image(width: dstW, height: dstH);
  final srcW = payload.width;
  final srcH = payload.height;
  final yPlane = payload.planes[0];
  final yStride = payload.bytesPerRow[0];

  final hasSeparateUv = payload.planes.length >= 2;
  final uvPlane = hasSeparateUv ? payload.planes[1] : yPlane;
  final uvStride = hasSeparateUv ? payload.bytesPerRow[1] : srcW;
  final uvOffsetBase = hasSeparateUv ? 0 : yStride * srcH;

  for (var y = 0; y < dstH; y++) {
    final sy = (y * srcH) ~/ dstH;
    final uvRow = uvOffsetBase + (sy >> 1) * uvStride;
    final yRow = sy * yStride;

    for (var x = 0; x < dstW; x++) {
      final sx = (x * srcW) ~/ dstW;
      final yIdx = yRow + sx;
      final uvIdx = uvRow + (sx & ~1);
      if (yIdx >= yPlane.length || uvIdx + 1 >= uvPlane.length) {
        continue;
      }

      final yp = yPlane[yIdx];
      final vp = uvPlane[uvIdx] - 128;
      final up = uvPlane[uvIdx + 1] - 128;
      _writeYuvPixel(out, x, y, yp, up, vp);
    }
  }
  return out;
}

img.Image? _convertYuv420(RawFramePayload payload, int dstW, int dstH) {
  if (payload.planes.length < 3) {
    // Alcune implementazioni CameraX riportano 1-2 piani come NV21.
    return _convertNv21(payload, dstW, dstH);
  }

  final out = img.Image(width: dstW, height: dstH);
  final srcW = payload.width;
  final srcH = payload.height;
  final yPlane = payload.planes[0];
  final uPlane = payload.planes[1];
  final vPlane = payload.planes[2];
  final yStride = payload.bytesPerRow[0];
  final uStride = payload.bytesPerRow[1];
  final vStride = payload.bytesPerRow[2];
  final uPixelStride = payload.bytesPerPixel[1] ?? 1;
  final vPixelStride = payload.bytesPerPixel[2] ?? 1;

  for (var y = 0; y < dstH; y++) {
    final sy = (y * srcH) ~/ dstH;
    final yRow = sy * yStride;
    final uvRow = sy >> 1;

    for (var x = 0; x < dstW; x++) {
      final sx = (x * srcW) ~/ dstW;
      final uvCol = sx >> 1;
      final yIdx = yRow + sx;
      final uIdx = uvRow * uStride + uvCol * uPixelStride;
      final vIdx = uvRow * vStride + uvCol * vPixelStride;
      if (yIdx >= yPlane.length ||
          uIdx >= uPlane.length ||
          vIdx >= vPlane.length) {
        continue;
      }

      final yp = yPlane[yIdx];
      final up = uPlane[uIdx] - 128;
      final vp = vPlane[vIdx] - 128;
      _writeYuvPixel(out, x, y, yp, up, vp);
    }
  }
  return out;
}

void _writeYuvPixel(img.Image out, int x, int y, int yp, int up, int vp) {
  final r = (yp + 1.402 * vp).round().clamp(0, 255);
  final g = (yp - 0.344136 * up - 0.714136 * vp).round().clamp(0, 255);
  final b = (yp + 1.772 * up).round().clamp(0, 255);
  out.setPixelRgb(x, y, r, g, b);
}
