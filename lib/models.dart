import 'dart:convert';
import 'dart:ui';

class Param {
  final String key;
  final String label;
  final double min, max, def;
  final double step;
  const Param(this.key, this.label, this.min, this.max, this.def, [this.step = 1]);
  int get decimals => step >= 1 ? 0 : (step >= 0.1 ? 1 : 2);
}

const lightParams = [
  Param('exposure', 'Exposure', -5, 5, 0, 0.01),
  Param('contrast', 'Contrast', -100, 100, 0),
  Param('highlights', 'Highlights', -100, 100, 0),
  Param('shadows', 'Shadows', -100, 100, 0),
  Param('whites', 'Whites', -100, 100, 0),
  Param('blacks', 'Blacks', -100, 100, 0),
];
const colorParams = [
  Param('temp', 'Temp', -100, 100, 0),
  Param('tint', 'Tint', -100, 100, 0),
  Param('vibrance', 'Vibrance', -100, 100, 0),
  Param('saturation', 'Saturation', -100, 100, 0),
];
const effectsParams = [
  Param('texture', 'Texture', -100, 100, 0),
  Param('clarity', 'Clarity', -100, 100, 0),
  Param('dehaze', 'Dehaze', -100, 100, 0),
  Param('vigAmt', 'Vignette', -100, 100, 0),
  Param('vigMid', 'Midpoint', 0, 100, 50),
  Param('vigRound', 'Roundness', -100, 100, 0),
  Param('vigFeather', 'Feather', 0, 100, 50),
  Param('grain', 'Grain', 0, 100, 0),
  Param('grainSize', 'Size', 0, 100, 25),
];
const detailParams = [
  Param('sharp', 'Sharpening', 0, 150, 0),
  Param('nr', 'Noise Reduction', 0, 100, 0),
];
const opticsParams = [
  Param('distort', 'Distortion', -100, 100, 0),
  Param('lensVig', 'Lens Vignetting', 0, 100, 0),
];
const gradeParams = [
  Param('gradeSH', 'Shadows Hue', 0, 360, 0),
  Param('gradeSS', 'Shadows Sat', 0, 100, 0),
  Param('gradeSL', 'Shadows Lum', -100, 100, 0),
  Param('gradeMH', 'Midtones Hue', 0, 360, 0),
  Param('gradeMS', 'Midtones Sat', 0, 100, 0),
  Param('gradeML', 'Midtones Lum', -100, 100, 0),
  Param('gradeHH', 'Highlights Hue', 0, 360, 0),
  Param('gradeHS', 'Highlights Sat', 0, 100, 0),
  Param('gradeHL', 'Highlights Lum', -100, 100, 0),
  Param('blend', 'Blending', 0, 100, 50),
  Param('balance', 'Balance', -100, 100, 0),
];
const geoParams = [
  Param('straighten', 'Straighten', -45, 45, 0, 0.1),
  Param('zoom', 'Scale', 100, 200, 100),
];
const maskParams = [
  Param('maskX', 'Position X', 0, 100, 50),
  Param('maskY', 'Position Y', 0, 100, 50),
  Param('maskAngle', 'Angle', -180, 180, 90),
  Param('maskSize', 'Size', 5, 100, 35),
  Param('maskFeather', 'Feather', 2, 100, 40),
  Param('mExp', 'Exposure', -3, 3, 0, 0.01),
  Param('mContrast', 'Contrast', -100, 100, 0),
  Param('mHighlights', 'Highlights', -100, 100, 0),
  Param('mShadows', 'Shadows', -100, 100, 0),
  Param('mSat', 'Saturation', -100, 100, 0),
  Param('mTemp', 'Temp', -100, 100, 0),
];
const cropParams = [
  Param('cropL', 'Crop L', 0, 1, 0, 0.001),
  Param('cropT', 'Crop T', 0, 1, 0, 0.001),
  Param('cropR', 'Crop R', 0, 1, 1, 0.001),
  Param('cropB', 'Crop B', 0, 1, 1, 0.001),
];
const curveParams = [
  Param('curve0', 'Curve 0', 0, 1, 0, 0.001),
  Param('curve1', 'Curve 1', 0, 1, 0.25, 0.001),
  Param('curve2', 'Curve 2', 0, 1, 0.5, 0.001),
  Param('curve3', 'Curve 3', 0, 1, 0.75, 0.001),
  Param('curve4', 'Curve 4', 0, 1, 1, 0.001),
];
const healParams = [Param('spotSize', 'Size', 2, 15, 6)];

const hslBands = ['Red', 'Orange', 'Yellow', 'Green', 'Aqua', 'Blue', 'Purple', 'Magenta'];
const hslColors = [
  Color(0xFFE5484D), Color(0xFFF08C3A), Color(0xFFF2D040), Color(0xFF46B450),
  Color(0xFF3CC8C8), Color(0xFF3D82F0), Color(0xFF8E5CE6), Color(0xFFE05CC0),
];

List<Param> get allParams => [
      ...lightParams, ...colorParams, ...effectsParams, ...detailParams,
      ...opticsParams, ...gradeParams, ...geoParams, ...maskParams, ...healParams,
      ...cropParams, ...curveParams,
    ];

class Edit {
  Map<String, double> v;
  List<Offset> spots;
  Edit([Map<String, double>? values, List<Offset>? spots])
      : v = values ?? {},
        spots = spots ?? [];

  static final Map<String, Param> _defs = {for (final p in allParams) p.key: p};

  double get(String k) {
    if (v.containsKey(k)) return v[k]!;
    if (k.startsWith('hsl')) return 0;
    switch (k) {
      case 'rot': case 'flipH': case 'bw': case 'maskType': case 'maskInvert': case 'aspect':
        return 0;
    }
    return _defs[k]?.def ?? 0;
  }

  void set(String k, double val) {
    final d = _defs[k]?.def ?? 0;
    if ((val - d).abs() < 1e-9 && !k.startsWith('hsl')) {
      v.remove(k);
    } else if (k.startsWith('hsl') && val == 0) {
      v.remove(k);
    } else {
      v[k] = val;
    }
  }

  bool get isEmpty => v.isEmpty && spots.isEmpty;

  static bool isPresetKey(String k) {
    if (geoPresetKeys.contains(k)) return false;
    if (_defs.containsKey(k)) return true;
    if (k == 'bw' || k == 'maskType' || k == 'maskInvert') return true;
    return RegExp(r'^hsl[0-7][hsl]$').hasMatch(k);
  }

  static double clampKey(String k, double x) {
    final d = _defs[k];
    if (d != null) return x.clamp(d.min, d.max).toDouble();
    if (k.startsWith('hsl')) return x.clamp(-100, 100).toDouble();
    return x.clamp(0, 1).toDouble();
  }

  Edit copy() => Edit(Map.of(v), List.of(spots));

  Map<String, dynamic> toJson() => {
        'v': v,
        's': [for (final o in spots) [o.dx, o.dy]],
      };

  factory Edit.fromJson(Map<String, dynamic> j) => Edit(
        (j['v'] as Map? ?? {}).map((k, e) => MapEntry(k as String, (e as num).toDouble())),
        [for (final s in (j['s'] as List? ?? [])) Offset((s[0] as num).toDouble(), (s[1] as num).toDouble())],
      );

  String encode() => jsonEncode(toJson());
}

class Preset {
  final String name;
  final Map<String, double> v;
  final String? id; // non-null for presets the user made or imported
  const Preset(this.name, this.v, {this.id});
  bool get isUser => id != null;

  Map<String, dynamic> toJson() => {'lumina_preset': 1, 'name': name, 'v': v};
  Map<String, dynamic> toStore() => {'id': id, 'name': name, 'v': v};

  static Preset fromStore(Map<String, dynamic> j) =>
      Preset(j['name'] as String, {for (final e in (j['v'] as Map).entries) e.key as String: (e.value as num).toDouble()}, id: j['id'] as String);

  /// Parse a shared preset file. Untrusted input: only known keys, numbers clamped to their range,
  /// geometry (crop/rotate) never comes from a preset. Returns null if it is not a Lumina preset.
  static Preset? parseShared(String text, String id) {
    try {
      if (text.length > 100000) return null;
      final j = jsonDecode(text);
      if (j is! Map || j['lumina_preset'] != 1 || j['v'] is! Map) return null;
      var name = (j['name'] is String ? j['name'] as String : 'Imported').trim();
      if (name.isEmpty) name = 'Imported';
      if (name.length > 40) name = name.substring(0, 40);
      final out = <String, double>{};
      for (final e in (j['v'] as Map).entries) {
        final k = e.key;
        final val = e.value;
        if (k is! String || val is! num || !val.isFinite) continue;
        if (!Edit.isPresetKey(k)) continue;
        out[k] = Edit.clampKey(k, val.toDouble());
        if (out.length >= 120) break;
      }
      if (out.isEmpty) return null;
      return Preset(name, out, id: id);
    } catch (_) {
      return null;
    }
  }
}

const geoPresetKeys = {'rot', 'flipH', 'aspect', 'straighten', 'zoom', 'distort', 'lensVig', 'cropL', 'cropT', 'cropR', 'cropB'};

const presets = <Preset>[
  Preset('Original', {}),
  Preset('Vivid', {'contrast': 18, 'vibrance': 35, 'saturation': 14, 'clarity': 12}),
  Preset('Cinematic', {'contrast': 22, 'shadows': 12, 'temp': -8, 'saturation': -10, 'gradeSH': 205, 'gradeSS': 35, 'gradeHH': 35, 'gradeHS': 30, 'vigAmt': -22}),
  Preset('Warm Sun', {'temp': 28, 'exposure': 0.15, 'highlights': -18, 'vibrance': 20, 'tint': 4}),
  Preset('Cool Mist', {'temp': -26, 'contrast': -8, 'saturation': -8, 'shadows': 10}),
  Preset('Faded', {'contrast': -22, 'blacks': 35, 'saturation': -18, 'exposure': 0.1}),
  Preset('Moody', {'exposure': -0.35, 'contrast': 28, 'shadows': -15, 'saturation': -12, 'vigAmt': -32, 'temp': -6}),
  Preset('Teal Orange', {'contrast': 14, 'gradeSH': 190, 'gradeSS': 48, 'gradeHH': 30, 'gradeHS': 52, 'vibrance': 12}),
  Preset('Soft Portrait', {'exposure': 0.2, 'contrast': -12, 'clarity': -14, 'highlights': -20, 'temp': 8, 'vibrance': 8}),
  Preset('Matte', {'contrast': -14, 'blacks': 28, 'highlights': -12, 'saturation': -8}),
  Preset('Noir B&W', {'bw': 1, 'contrast': 34, 'clarity': 20, 'grain': 22, 'vigAmt': -20}),
  Preset('Silver B&W', {'bw': 1, 'contrast': 10, 'blacks': 12, 'highlights': -10}),
  Preset('Vintage', {'temp': 16, 'tint': 8, 'contrast': -10, 'blacks': 24, 'saturation': -14, 'grain': 28, 'vigAmt': -18}),
];

class LibItem {
  final String id;
  final String src; // 'asset:assets/s1.jpg' or 'file:/path'
  Edit edit;
  LibItem(this.id, this.src, this.edit);

  bool get isAsset => src.startsWith('asset:');
  String get path => src.substring(src.indexOf(':') + 1);

  Map<String, dynamic> toJson() => {'id': id, 'src': src, 'edit': edit.toJson()};
  factory LibItem.fromJson(Map<String, dynamic> j) =>
      LibItem(j['id'], j['src'], Edit.fromJson(Map<String, dynamic>.from(j['edit'] ?? {})));
}
