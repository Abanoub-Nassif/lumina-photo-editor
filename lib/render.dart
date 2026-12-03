import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'models.dart';

ui.FragmentProgram? _program;

Future<ui.FragmentProgram> loadProgram() async =>
    _program ??= await ui.FragmentProgram.fromAsset('shaders/edit.frag');

/// Reads the EXIF orientation (1..8) from JPEG bytes; 1 when absent.
int exifOrientation(Uint8List b) {
  try {
    if (b.length < 4 || b[0] != 0xFF || b[1] != 0xD8) return 1;
    var i = 2;
    while (i + 4 < b.length) {
      if (b[i] != 0xFF) return 1;
      final m = b[i + 1];
      if (m == 0xD9 || m == 0xDA) return 1;
      final len = (b[i + 2] << 8) | b[i + 3];
      if (m == 0xE1 && i + 10 < b.length &&
          b[i + 4] == 0x45 && b[i + 5] == 0x78 && b[i + 6] == 0x69 && b[i + 7] == 0x66) {
        final t = i + 10; // TIFF header
        final le = b[t] == 0x49;
        int u16(int o) => le ? (b[o] | (b[o + 1] << 8)) : ((b[o] << 8) | b[o + 1]);
        int u32(int o) => le
            ? (b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24))
            : ((b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3]);
        final ifd = t + u32(t + 4);
        final n = u16(ifd);
        for (var k = 0; k < n; k++) {
          final e = ifd + 2 + k * 12;
          if (e + 12 > b.length) return 1;
          if (u16(e) == 0x0112) {
            final v = u16(e + 8);
            return (v >= 1 && v <= 8) ? v : 1;
          }
        }
        return 1;
      }
      i += 2 + len;
    }
  } catch (_) {}
  return 1;
}

bool? _flutterExif;

/// Does this Flutter engine already apply EXIF orientation when decoding?
/// Checked once with a tiny bundled JPEG (stored 40x20, orientation 6).
Future<bool> flutterAppliesExif() async {
  if (_flutterExif != null) return _flutterExif!;
  try {
    final bytes = await loadAssetBytes('assets/exif6.jpg');
    final codec = await ui.instantiateImageCodec(bytes);
    final f = await codec.getNextFrame();
    _flutterExif = f.image.width < f.image.height;
    f.image.dispose();
    codec.dispose();
  } catch (_) {
    _flutterExif = true;
  }
  return _flutterExif!;
}

Future<ui.Image> applyOrientation(ui.Image im, int o) async {
  if (o <= 1 || o > 8) return im;
  final w = im.width.toDouble(), h = im.height.toDouble();
  final swap = o >= 5;
  List<double> m;
  switch (o) {
    case 2: m = [-1, 0, 1, 0, w, 0]; break;
    case 3: m = [-1, 0, 0, -1, w, h]; break;
    case 4: m = [1, 0, 0, -1, 0, h]; break;
    case 5: m = [0, 1, 1, 0, 0, 0]; break;
    case 6: m = [0, 1, -1, 0, h, 0]; break;
    case 7: m = [0, -1, -1, 0, h, w]; break;
    default: m = [0, -1, 1, 0, 0, w]; break;
  }
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  c.transform(Float64List.fromList([m[0], m[1], 0, 0, m[2], m[3], 0, 0, 0, 0, 1, 0, m[4], m[5], 0, 1]));
  c.drawImage(im, ui.Offset.zero, ui.Paint()..filterQuality = ui.FilterQuality.high);
  final pic = rec.endRecording();
  final out = await pic.toImage((swap ? h : w).round(), (swap ? w : h).round());
  pic.dispose();
  im.dispose();
  return out;
}

/// Decodes once at a reduced size (never at full resolution) and fixes EXIF rotation.
Future<ui.Image> decodeBytes(Uint8List bytes, {int maxEdge = 1600}) async {
  if (kIsWeb) {
    final c = await ui.instantiateImageCodec(bytes);
    final f = await c.getNextFrame();
    c.dispose();
    return f.image;
  }
  final buf = await ui.ImmutableBuffer.fromUint8List(bytes);
  final desc = await ui.ImageDescriptor.encoded(buf);
  final w = desc.width, h = desc.height;
  final big = math.max(w, h) > maxEdge;
  final codec = await desc.instantiateCodec(
      targetWidth: big && w >= h ? maxEdge : null, targetHeight: big && h > w ? maxEdge : null);
  final frame = await codec.getNextFrame();
  codec.dispose();
  desc.dispose();
  buf.dispose();
  var im = frame.image;
  final o = exifOrientation(bytes);
  if (o > 1 && !await flutterAppliesExif()) im = await applyOrientation(im, o);
  return im;
}

Future<Uint8List> loadAssetBytes(String path) async =>
    (await rootBundle.load(path)).buffer.asUint8List();

List<double> _vec3(Edit e, String h, String s, String l) => [e.get(h), e.get(s), e.get(l)];

List<double> uniformsFor(Edit e, double w, double h) {
  final u = <double>[
    w, h,
    e.get('exposure'), e.get('contrast'), e.get('highlights'), e.get('shadows'),
    e.get('whites'), e.get('blacks'), e.get('temp'), e.get('tint'),
    e.get('vibrance'), e.get('saturation'), e.get('texture'), e.get('clarity'),
    e.get('dehaze'), e.get('vigAmt'), e.get('vigMid'), e.get('vigRound'),
    e.get('vigFeather'), e.get('grain'), e.get('grainSize'), e.get('sharp'),
    e.get('nr'), e.get('distort'), e.get('lensVig'), e.get('bw'),
    ..._vec3(e, 'gradeSH', 'gradeSS', 'gradeSL'),
    ..._vec3(e, 'gradeMH', 'gradeMS', 'gradeML'),
    ..._vec3(e, 'gradeHH', 'gradeHS', 'gradeHL'),
    e.get('blend'), e.get('balance'),
  ];
  for (var i = 0; i < 8; i++) {
    u.addAll([e.get('hsl${i}h'), e.get('hsl${i}s'), e.get('hsl${i}l')]);
  }
  final type = e.get('maskType');
  u.addAll([
    type,
    e.get('maskX') / 100, e.get('maskY') / 100,
    e.get('maskAngle'), e.get('maskSize'), e.get('maskFeather'), e.get('maskInvert'),
    e.get('mExp'), e.get('mContrast'), e.get('mSat'), e.get('mTemp'),
    e.get('mShadows'), e.get('mHighlights'),
  ]);
  final n = math.min(6, e.spots.length);
  u.add(n.toDouble());
  final r = e.get('spotSize') / 100;
  for (var i = 0; i < 6; i++) {
    if (i < n) {
      u.addAll([e.spots[i].dx, e.spots[i].dy, r]);
    } else {
      u.addAll([0, 0, 0.01]);
    }
  }
  u.add(curveOn(e) ? 1 : 0);
  return u;
}

bool curveOn(Edit e) {
  const d = [0.0, 0.25, 0.5, 0.75, 1.0];
  for (var i = 0; i < 5; i++) {
    if ((e.get('curve$i') - d[i]).abs() > 0.002) return true;
  }
  return false;
}

/// Monotone cubic (Fritsch-Carlson) through 5 points at x = 0, .25, .5, .75, 1.
List<double> curveLut(List<double> y) {
  const n = 5;
  final h = 0.25;
  final d = List.generate(n - 1, (i) => (y[i + 1] - y[i]) / h);
  final m = List.filled(n, 0.0);
  m[0] = d[0];
  m[n - 1] = d[n - 2];
  for (var i = 1; i < n - 1; i++) {
    m[i] = (d[i - 1] * d[i] <= 0) ? 0 : (d[i - 1] + d[i]) / 2;
  }
  for (var i = 0; i < n - 1; i++) {
    if (d[i] == 0) {
      m[i] = 0;
      m[i + 1] = 0;
    } else {
      final a = m[i] / d[i], b = m[i + 1] / d[i];
      final s2 = a * a + b * b;
      if (s2 > 9) {
        final t = 3 / math.sqrt(s2);
        m[i] = t * a * d[i];
        m[i + 1] = t * b * d[i];
      }
    }
  }
  final out = <double>[];
  for (var k = 0; k < 256; k++) {
    final x = k / 255;
    var i = (x / h).floor();
    if (i > n - 2) i = n - 2;
    final t = (x - i * h) / h;
    final t2 = t * t, t3 = t2 * t;
    final v = (2 * t3 - 3 * t2 + 1) * y[i] + (t3 - 2 * t2 + t) * h * m[i] +
        (-2 * t3 + 3 * t2) * y[i + 1] + (t3 - t2) * h * m[i + 1];
    out.add(v.clamp(0.0, 1.0));
  }
  return out;
}

final Map<String, ui.Image> _lutCache = {};

Future<ui.Image> lutImage(Edit e) async {
  final on = curveOn(e);
  final ys = [for (var i = 0; i < 5; i++) e.get('curve$i')];
  final key = on ? ys.map((v) => v.toStringAsFixed(3)).join(',') : 'id';
  final c = _lutCache[key];
  if (c != null) return c;
  final lut = on ? curveLut(ys) : [for (var k = 0; k < 256; k++) k / 255];
  final b = Uint8List(256 * 4);
  for (var k = 0; k < 256; k++) {
    final v = (lut[k] * 255).round();
    b[k * 4] = v;
    b[k * 4 + 1] = v;
    b[k * 4 + 2] = v;
    b[k * 4 + 3] = 255;
  }
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(b, 256, 1, ui.PixelFormat.rgba8888, done.complete);
  final im = await done.future;
  if (_lutCache.length > 24) {
    for (final v in _lutCache.values) {
      v.dispose();
    }
    _lutCache.clear();
  }
  _lutCache[key] = im;
  return im;
}

/// Runs the edit shader over [src] and returns an image of the same size.
Future<ui.Image> renderEdit(ui.Image src, Edit e, {int? outW, int? outH}) async {
  final prog = await loadProgram();
  final shader = prog.fragmentShader();
  final w = (outW ?? src.width).toDouble(), h = (outH ?? src.height).toDouble();
  final u = uniformsFor(e, w, h);
  for (var i = 0; i < u.length; i++) {
    shader.setFloat(i, u[i]);
  }
  shader.setImageSampler(0, src);
  shader.setImageSampler(1, await lutImage(e));
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec);
  canvas.drawRect(ui.Rect.fromLTWH(0, 0, w, h), ui.Paint()..shader = shader);
  final pic = rec.endRecording();
  final out = await pic.toImage(w.toInt(), h.toInt());
  pic.dispose();
  shader.dispose();
  return out;
}

const aspectLabels = ['Free', 'Original', '1:1', '4:5', '3:2', '16:9', '9:16'];

/// Lock ratio for chip [i] given the rotated image size, or null for Free.
double? aspectRatioFor(int i, double w, double h) {
  switch (i) {
    case 1: return w / h;
    case 2: return 1;
    case 3: return 4 / 5;
    case 4: return 3 / 2;
    case 5: return 16 / 9;
    case 6: return 9 / 16;
  }
  return null;
}

class Geo {
  final int rot; // quarter turns
  final bool flip;
  final double straighten; // degrees
  final double zoom;
  final double cl, ct, cr, cb; // crop rect in rotated space, 0..1
  Geo(this.rot, this.flip, this.straighten, this.zoom, [this.cl = 0, this.ct = 0, this.cr = 1, this.cb = 1]);
  factory Geo.of(Edit e) => Geo(e.get('rot').toInt() % 4, e.get('flipH') > 0.5, e.get('straighten'),
      e.get('zoom') / 100, e.get('cropL'), e.get('cropT'), e.get('cropR'), e.get('cropB'));

  /// Same rotation and straighten but the whole frame (used while cropping).
  Geo uncropped() => Geo(rot, flip, 0, 1);

  bool get identity => rot == 0 && !flip && straighten == 0 && zoom == 1 && cl == 0 && ct == 0 && cr == 1 && cb == 1;

  ui.Size rotSize(double iw, double ih) => rot.isOdd ? ui.Size(ih, iw) : ui.Size(iw, ih);

  /// Output (crop) size for a source of [iw] x [ih].
  ui.Size outSize(double iw, double ih) {
    final r = rotSize(iw, ih);
    return ui.Size(math.max(4, (cr - cl) * r.width), math.max(4, (cb - ct) * r.height));
  }

  double autoScale(ui.Size o) {
    final t = straighten.abs() * math.pi / 180;
    final ar = math.max(o.width / o.height, o.height / o.width);
    return (math.cos(t) + math.sin(t) * ar) * zoom;
  }
}

/// Paints the processed image with geometry into [canvas] sized [out].
void paintGeo(ui.Canvas canvas, ui.Image im, Geo g, ui.Size out) {
  final iw = im.width.toDouble(), ih = im.height.toDouble();
  final r = g.rotSize(iw, ih);
  final s0 = g.outSize(iw, ih);
  final k = out.width / s0.width;
  canvas.save();
  canvas.clipRect(ui.Rect.fromLTWH(0, 0, out.width, out.height));
  canvas.translate(out.width / 2, out.height / 2);
  canvas.scale(k, k);
  canvas.rotate(g.straighten * math.pi / 180);
  final sc = g.autoScale(s0);
  canvas.scale(sc, sc);
  canvas.translate(-(g.cl + g.cr) / 2 * r.width, -(g.ct + g.cb) / 2 * r.height);
  canvas.translate(r.width / 2, r.height / 2);
  canvas.scale(g.flip ? -1 : 1, 1);
  canvas.rotate(g.rot * math.pi / 2);
  canvas.translate(-iw / 2, -ih / 2);
  canvas.drawImage(im, ui.Offset.zero, ui.Paint()..filterQuality = ui.FilterQuality.high);
  canvas.restore();
}

class _EncodeJob {
  final Uint8List rgba;
  final int w, h, quality;
  _EncodeJob(this.rgba, this.w, this.h, this.quality);
}

Uint8List _encodeJob(_EncodeJob j) {
  final im = img.Image.fromBytes(width: j.w, height: j.h, bytes: j.rgba.buffer, numChannels: 4);
  return Uint8List.fromList(img.encodeJpg(im, quality: j.quality));
}

Future<Uint8List> exportJpeg(ui.Image processed, Edit e, {int quality = 92}) async {
  final g = Geo.of(e);
  final o = g.outSize(processed.width.toDouble(), processed.height.toDouble());
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec);
  paintGeo(canvas, processed, g, o);
  final pic = rec.endRecording();
  final fin = await pic.toImage(o.width.round(), o.height.round());
  pic.dispose();
  final bd = await fin.toByteData(format: ui.ImageByteFormat.rawRgba);
  final w = fin.width, h = fin.height;
  fin.dispose();
  final bytes = Uint8List.fromList(bd!.buffer.asUint8List());
  return compute(_encodeJob, _EncodeJob(bytes, w, h, quality));
}
