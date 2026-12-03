import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'models.dart';

ui.FragmentProgram? _program;

Future<ui.FragmentProgram> loadProgram() async =>
    _program ??= await ui.FragmentProgram.fromAsset('shaders/edit.frag');

Future<ui.Image> decodeBytes(Uint8List bytes, {int maxEdge = 1600}) async {
  final codec0 = await ui.instantiateImageCodec(bytes);
  final f0 = await codec0.getNextFrame();
  final w = f0.image.width, h = f0.image.height;
  if (math.max(w, h) <= maxEdge) return f0.image;
  f0.image.dispose();
  final codec = await ui.instantiateImageCodec(bytes,
      targetWidth: w >= h ? maxEdge : null, targetHeight: h > w ? maxEdge : null);
  return (await codec.getNextFrame()).image;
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
  return u;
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
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec);
  canvas.drawRect(ui.Rect.fromLTWH(0, 0, w, h), ui.Paint()..shader = shader);
  final pic = rec.endRecording();
  final out = await pic.toImage(w.toInt(), h.toInt());
  pic.dispose();
  shader.dispose();
  return out;
}

const aspectLabels = ['Original', '1:1', '4:5', '3:2', '16:9', '9:16'];
const aspectValues = <double?>[null, 1, 4 / 5, 3 / 2, 16 / 9, 9 / 16];

class Geo {
  final int rot; // quarter turns
  final bool flip;
  final double straighten; // degrees
  final double zoom;
  final double? aspect;
  Geo(this.rot, this.flip, this.straighten, this.zoom, this.aspect);
  factory Geo.of(Edit e) {
    final ai = e.get('aspect').toInt();
    return Geo(e.get('rot').toInt() % 4, e.get('flipH') > 0.5, e.get('straighten'),
        e.get('zoom') / 100, aspectValues[ai.clamp(0, aspectValues.length - 1)]);
  }
  bool get identity => rot == 0 && !flip && straighten == 0 && zoom == 1 && aspect == null;

  /// Output (crop) size for a source of [iw] x [ih].
  ui.Size outSize(double iw, double ih) {
    var w = (rot.isOdd ? ih : iw), h = (rot.isOdd ? iw : ih);
    if (aspect != null) {
      final a = aspect!;
      if (w / h > a) {
        w = h * a;
      } else {
        h = w / a;
      }
    }
    return ui.Size(w, h);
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
  final s0 = g.outSize(iw, ih);
  final k = out.width / s0.width;
  canvas.save();
  canvas.clipRect(ui.Rect.fromLTWH(0, 0, out.width, out.height));
  canvas.translate(out.width / 2, out.height / 2);
  canvas.scale(k, k);
  canvas.rotate(g.straighten * math.pi / 180);
  final sc = g.autoScale(s0);
  canvas.scale(sc * (g.flip ? -1 : 1), sc);
  canvas.rotate(g.rot * math.pi / 2);
  canvas.translate(-iw / 2, -ih / 2);
  canvas.drawImage(im, ui.Offset.zero, ui.Paint()..filterQuality = ui.FilterQuality.high);
  canvas.restore();
}

Future<Uint8List> exportJpeg(ui.Image processed, Edit e, {int quality = 92}) async {
  final g = Geo.of(e);
  final o = g.outSize(processed.width.toDouble(), processed.height.toDouble());
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec);
  paintGeo(canvas, processed, g, o);
  final pic = rec.endRecording();
  final fin = await pic.toImage(o.width.round(), o.height.round());
  final bd = await fin.toByteData(format: ui.ImageByteFormat.rawRgba);
  final w = fin.width, h = fin.height;
  final bytes = bd!.buffer.asUint8List();
  final im = img.Image.fromBytes(width: w, height: h, bytes: bytes.buffer, numChannels: 4);
  return Uint8List.fromList(img.encodeJpg(im, quality: quality));
}
