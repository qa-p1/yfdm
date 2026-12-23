import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'artwork.dart' show artworkImage;

/// The dominant, lively colour of an artwork, so each download carries its
/// own tint. Cached per URL; computed from a tiny decode.
class Tints {
  static final _cache = <String, Color?>{};
  static final _pending = <String, Future<Color?>>{};

  static Color? peek(String? url) => url == null ? null : _cache[url];

  static Future<Color?> of(String? url) {
    if (url == null || url.isEmpty) return Future.value(null);
    if (_cache.containsKey(url)) return Future.value(_cache[url]);
    return _pending[url] ??= _compute(url).then((c) {
      _cache[url] = c;
      _pending.remove(url);
      return c;
    });
  }

  static Future<Color?> _compute(String url) async {
    try {
      final provider = ResizeImage(
        artworkImage(url),
        width: 24,
        height: 24,
        policy: ResizeImagePolicy.fit,
      );
      final completer = Completer<ui.Image>();
      final stream = provider.resolve(ImageConfiguration.empty);
      late final ImageStreamListener l;
      l = ImageStreamListener(
        (info, _) {
          completer.complete(info.image.clone());
          stream.removeListener(l);
        },
        onError: (e, _) {
          completer.completeError(e);
          stream.removeListener(l);
        },
      );
      stream.addListener(l);
      final img = await completer.future.timeout(const Duration(seconds: 10));
      final data = await img.toByteData();
      img.dispose();
      if (data == null) return null;
      // Weight each pixel by its saturation so the vivid parts win.
      double r = 0, g = 0, b = 0, wsum = 0;
      for (var i = 0; i + 3 < data.lengthInBytes; i += 4) {
        final c = Color.fromARGB(
          255,
          data.getUint8(i),
          data.getUint8(i + 1),
          data.getUint8(i + 2),
        );
        final hsl = HSLColor.fromColor(c);
        final w =
            0.05 +
            hsl.saturation *
                (1 - (hsl.lightness - 0.5).abs() * 1.6).clamp(0.0, 1.0);
        r += c.r * w;
        g += c.g * w;
        b += c.b * w;
        wsum += w;
      }
      if (wsum == 0) return null;
      final avg = Color.from(
        alpha: 1,
        red: r / wsum,
        green: g / wsum,
        blue: b / wsum,
      );
      final hsl = HSLColor.fromColor(avg);
      // Keep it in a band that reads on both themes.
      return hsl
          .withSaturation((hsl.saturation * 1.25).clamp(0.35, 0.9))
          .withLightness(hsl.lightness.clamp(0.42, 0.6))
          .toColor();
    } catch (_) {
      return null;
    }
  }
}
