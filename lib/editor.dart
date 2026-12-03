import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'main.dart' show store;
import 'store.dart' show Store;
import 'models.dart';
import 'render.dart';
import 'theme.dart';

class Tool {
  final String id, label;
  final IconData icon;
  const Tool(this.id, this.label, this.icon);
}

const tools = [
  Tool('presets', 'Presets', Icons.auto_awesome_outlined),
  Tool('crop', 'Crop', Icons.crop_rotate),
  Tool('light', 'Light', Icons.wb_sunny_outlined),
  Tool('curve', 'Curve', Icons.show_chart),
  Tool('color', 'Color', Icons.palette_outlined),
  Tool('effects', 'Effects', Icons.blur_on),
  Tool('detail', 'Detail', Icons.change_history),
  Tool('optics', 'Optics', Icons.camera_outlined),
  Tool('geometry', 'Geometry', Icons.architecture),
  Tool('healing', 'Healing', Icons.healing_outlined),
  Tool('masking', 'Masking', Icons.gradient),
];

class EditorPage extends StatefulWidget {
  final LibItem item;
  final String? demoTool, demoPreset;
  final bool scratch; // used to build a new preset: nothing is saved to the photo
  const EditorPage({super.key, required this.item, this.demoTool, this.demoPreset, this.scratch = false});
  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> {
  late Edit edit = widget.item.edit.copy();
  final List<Edit> undo = [], redo = [];
  ui.Image? src, srcLow, processed, small;
  bool interactive = false, failed = false;
  String errMsg = '';
  bool busy = false, dirty = false, compare = false, panelOpen = true, exporting = false;
  int toolIdx = 2;
  int band = 0, hslMode = 1;
  List<ui.Image?> presetThumbs = [];
  List<List<int>>? hist; // r,g,b,lum bins

  Tool get tool => tools[toolIdx];

  @override
  void initState() {
    super.initState();
    if (widget.demoTool != null) {
      final i = tools.indexWhere((t) => t.id == widget.demoTool);
      if (i >= 0) toolIdx = i;
      final pn = widget.demoPreset;
      if (pn != null) {
        final p = presets.firstWhere((e) => e.name == pn, orElse: () => presets[0]);
        edit = Edit(Map.of(p.v));
      }
      if (widget.demoTool == 'healing') edit.spots = [const Offset(0.3, 0.6), const Offset(0.7, 0.45)];
      if (widget.demoTool == 'masking') {
        edit.v.addAll({'maskType': 1, 'mExp': 0.6, 'mSat': 20, 'maskAngle': 90, 'maskY': 45});
      }
      if (widget.demoTool == 'crop') edit.v.addAll({'aspect': 4, 'straighten': 4, 'cropL': 0.08, 'cropT': 0.16, 'cropR': 0.92, 'cropB': 0.84});
      if (widget.demoTool == 'curve') edit.v.addAll({'curve1': 0.18, 'curve3': 0.84});
    }
    _load();
  }

  Future<void> _load() async {
    try {
      final it = widget.item;
      final bytes = it.isAsset ? await loadAssetBytes(it.path) : await File(it.path).readAsBytes();
      final im = await decodeBytes(bytes, maxEdge: 1400);
      if (im.width < 1 || im.height < 1) throw Exception('empty image');
      Future<ui.Image> scaled(int edge) async {
        final rec = ui.PictureRecorder();
        final c = ui.Canvas(rec);
        final k = edge / math.max(im.width, im.height);
        final sw = math.max(1, (im.width * k).round()), sh = math.max(1, (im.height * k).round());
        c.drawImageRect(im, ui.Rect.fromLTWH(0, 0, im.width.toDouble(), im.height.toDouble()),
            ui.Rect.fromLTWH(0, 0, sw.toDouble(), sh.toDouble()), ui.Paint()..filterQuality = ui.FilterQuality.medium);
        final pic = rec.endRecording();
        final out = await pic.toImage(sw, sh);
        pic.dispose();
        return out;
      }

      small = await scaled(160);
      srcLow = math.max(im.width, im.height) > 1000 ? await scaled(1000) : null;
      if (!mounted) return;
      src = im;
      setState(() {});
      _render();
    } catch (e) {
      if (mounted) setState(() { failed = true; errMsg = e.toString(); });
    }
  }

  Future<void> _render() async {
    if (src == null) return;
    if (busy) {
      dirty = true;
      return;
    }
    busy = true;
    try {
      do {
        dirty = false;
        final input = (interactive && srcLow != null) ? srcLow! : src!;
        final out = await renderEdit(input, edit);
        if (!mounted) {
          out.dispose();
          return;
        }
        final old = processed;
        setState(() => processed = out);
        if (old != null) WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
        if (panelOpen && (tool.id == 'light' || tool.id == 'color')) await _updateHist();
      } while (dirty);
    } catch (e) {
      _snack('Preview error: ${e.toString().split('\n').first}');
    } finally {
      busy = false;
    }
  }

  Future<void> _updateHist() async {
    if (small == null) return;
    final t = await renderEdit(small!, edit);
    final bd = await t.toByteData(format: ui.ImageByteFormat.rawRgba);
    t.dispose();
    if (bd == null || !mounted) return;
    final b = bd.buffer.asUint8List();
    final h = List.generate(4, (_) => List.filled(64, 0));
    for (var i = 0; i < b.length; i += 4) {
      h[0][b[i] >> 2]++;
      h[1][b[i + 1] >> 2]++;
      h[2][b[i + 2] >> 2]++;
      h[3][((b[i] * 54 + b[i + 1] * 183 + b[i + 2] * 19) >> 8) >> 2]++;
    }
    setState(() => hist = h);
  }

  void _persist() {
    if (widget.scratch) return;
    widget.item.edit = edit.copy();
    store.save();
  }

  void _begin() {
    interactive = true;
    undo.add(edit.copy());
    redo.clear();
    if (undo.length > 60) undo.removeAt(0);
  }

  void _end() {
    final wasInteractive = interactive;
    interactive = false;
    if (wasInteractive) _render();
    if (undo.isNotEmpty && undo.last.encode() == edit.encode()) undo.removeLast();
    setState(() {});
    _persist();
  }

  void _set(String k, double v) {
    edit.set(k, v);
    setState(() {});
    _render();
  }

  void _doUndo() {
    if (undo.isEmpty) return;
    redo.add(edit.copy());
    edit = undo.removeLast();
    setState(() {});
    _render();
    _persist();
  }

  void _doRedo() {
    if (redo.isEmpty) return;
    undo.add(edit.copy());
    edit = redo.removeLast();
    setState(() {});
    _render();
    _persist();
  }

  Future<void> _export() async {
    if (exporting) return;
    setState(() => exporting = true);
    ui.Image? full, out;
    try {
      try {
        if (!await Gal.hasAccess()) {
          if (!await Gal.requestAccess()) {
            _snack('Allow photo access in Settings to save edited photos');
            return;
          }
        }
      } catch (_) {}
      final it = widget.item;
      final bytes = it.isAsset ? await loadAssetBytes(it.path) : await File(it.path).readAsBytes();
      full = await decodeBytes(bytes, maxEdge: 2560);
      out = await renderEdit(full, edit);
      final jpg = await exportJpeg(out, edit, quality: store.quality);
      await Gal.putImageBytes(jpg, name: 'Lumina_${DateTime.now().millisecondsSinceEpoch}', album: 'Lumina');
      _snack('Saved to Pictures/Lumina');
    } catch (e) {
      _snack('Export failed: ${e.toString().split('\n').first}');
    } finally {
      full?.dispose();
      out?.dispose();
      if (mounted) setState(() => exporting = false);
    }
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m), backgroundColor: C.panel, duration: const Duration(seconds: 2)));
  }

  @override
  void dispose() {
    _persist();
    src?.dispose();
    srcLow?.dispose();
    small?.dispose();
    processed?.dispose();
    for (final t in presetThumbs) {
      t?.dispose();
    }
    super.dispose();
  }

  // ---------- build ----------
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: C.bg,
      body: SafeArea(
        bottom: false,
        child: Column(children: [
          topBar(),
          Expanded(child: photoArea()),
          if (panelOpen) panel(),
          toolStrip(),
          Container(height: MediaQuery.of(context).padding.bottom, color: C.surface),
        ]),
      ),
    );
  }

  Widget topBar() {
    return Container(
      height: 56,
      color: C.surface,
      child: Row(children: [
        IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.maybePop(context)),
        IconButton(icon: Icon(Icons.undo, color: undo.isEmpty ? C.dis : C.text), onPressed: undo.isEmpty ? null : _doUndo),
        IconButton(icon: Icon(Icons.redo, color: redo.isEmpty ? C.dis : C.text), onPressed: redo.isEmpty ? null : _doRedo),
        const Spacer(),
        GestureDetector(
          onTapDown: (_) => setState(() => compare = true),
          onTapUp: (_) => setState(() => compare = false),
          onTapCancel: () => setState(() => compare = false),
          child: Container(
            width: 48, height: 48, color: Colors.transparent,
            child: Icon(Icons.compare, color: compare ? C.accent : C.text),
          ),
        ),
        exporting
            ? const SizedBox(width: 48, child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))))
            : IconButton(icon: const Icon(Icons.ios_share), onPressed: _export),
        PopupMenuButton<String>(
          color: C.panel,
          icon: const Icon(Icons.more_vert),
          onSelected: (v) {
            if (v == 'reset') {
              _begin();
              edit = Edit();
              _end();
              _render();
            } else if (v == 'preset') {
              _saveAsPreset();
            } else if (v == 'copy') {
              _snack('Settings copied');
              clipboard = edit.copy();
            } else if (v == 'paste' && clipboard != null) {
              _begin();
              edit = clipboard!.copy();
              _end();
              _render();
            }
          },
          itemBuilder: (c) => const [
            PopupMenuItem(value: 'copy', child: Text('Copy edit settings')),
            PopupMenuItem(value: 'paste', child: Text('Paste edit settings')),
            PopupMenuItem(value: 'preset', child: Text('Save as preset')),
            PopupMenuItem(value: 'reset', child: Text('Reset all edits')),
          ],
        ),
      ]),
    );
  }

  static Edit? clipboard;

  int _cropMode = 0;
  Offset _dragFrom = Offset.zero;
  Rect _cropRect0 = Rect.zero;
  double _pw = 1, _ph = 1;

  Rect get cropRect => Rect.fromLTRB(edit.get('cropL'), edit.get('cropT'), edit.get('cropR'), edit.get('cropB'));

  Size _rotDims() {
    final w = src!.width.toDouble(), h = src!.height.toDouble();
    return edit.get('rot').toInt().isOdd ? Size(h, w) : Size(w, h);
  }

  void _setCrop(Rect r) {
    edit.set('cropL', r.left);
    edit.set('cropT', r.top);
    edit.set('cropR', r.right);
    edit.set('cropB', r.bottom);
    setState(() {});
  }

  void _resetCropRect() {
    for (final k in ['cropL', 'cropT', 'cropR', 'cropB', 'aspect']) {
      edit.v.remove(k);
    }
  }

  int _hit(Offset p) {
    final r = cropRect;
    final l = r.left * _pw, t = r.top * _ph, rr = r.right * _pw, b = r.bottom * _ph;
    const ct = 40.0, et = 28.0;
    final nl = (p.dx - l).abs() < ct, nr = (p.dx - rr).abs() < ct;
    final nt = (p.dy - t).abs() < ct, nb = (p.dy - b).abs() < ct;
    if (nl && nt) return 2;
    if (nr && nt) return 3;
    if (nl && nb) return 4;
    if (nr && nb) return 5;
    final inX = p.dx > l && p.dx < rr, inY = p.dy > t && p.dy < b;
    if (inY && (p.dx - l).abs() < et) return 6;
    if (inX && (p.dy - t).abs() < et) return 7;
    if (inY && (p.dx - rr).abs() < et) return 8;
    if (inX && (p.dy - b).abs() < et) return 9;
    if (inX && inY) return 1;
    return 0;
  }

  void _dragCrop(Offset p) {
    if (_cropMode == 0 || src == null) return;
    final r0 = _cropRect0;
    final dx = (p.dx - _dragFrom.dx) / _pw, dy = (p.dy - _dragFrom.dy) / _ph;
    const mn = 0.08;
    double l = r0.left, t = r0.top, r = r0.right, b = r0.bottom;
    final rd = _rotDims();
    final ai = edit.get('aspect').toInt();
    final lock = aspectRatioFor(ai, rd.width, rd.height);
    if (_cropMode == 1) {
      final w = r - l, h = b - t;
      l = (l + dx).clamp(0.0, 1 - w);
      t = (t + dy).clamp(0.0, 1 - h);
      r = l + w;
      b = t + h;
    } else if (_cropMode >= 6) {
      if (_cropMode == 6) l = (l + dx).clamp(0.0, r - mn);
      if (_cropMode == 7) t = (t + dy).clamp(0.0, b - mn);
      if (_cropMode == 8) r = (r + dx).clamp(l + mn, 1.0);
      if (_cropMode == 9) b = (b + dy).clamp(t + mn, 1.0);
      if (ai != 0) edit.set('aspect', 0);
    } else {
      final leftSide = _cropMode == 2 || _cropMode == 4, topSide = _cropMode == 2 || _cropMode == 3;
      if (leftSide) {
        l = (l + dx).clamp(0.0, r - mn);
      } else {
        r = (r + dx).clamp(l + mn, 1.0);
      }
      if (topSide) {
        t = (t + dy).clamp(0.0, b - mn);
      } else {
        b = (b + dy).clamp(t + mn, 1.0);
      }
      if (lock != null) {
        final wpx = (r - l) * rd.width;
        var nh = wpx / lock / rd.height;
        if (topSide) {
          t = b - nh;
          if (t < 0) {
            t = 0;
            nh = b;
          }
        } else {
          b = t + nh;
          if (b > 1) {
            b = 1;
            nh = 1 - t;
          }
        }
        final nw = nh * rd.height * lock / rd.width;
        if (leftSide) {
          l = r - nw;
        } else {
          r = l + nw;
        }
      }
    }
    _setCrop(Rect.fromLTRB(l, t, r, b));
  }

  void _applyAspect(int i) {
    _begin();
    final rd = _rotDims();
    final ratio = aspectRatioFor(i, rd.width, rd.height);
    if (ratio == null) {
      edit.set('aspect', 0);
    } else {
      double w, h;
      if (rd.width / rd.height > ratio) {
        h = 1;
        w = rd.height * ratio / rd.width;
      } else {
        w = 1;
        h = rd.width / ratio / rd.height;
      }
      edit.set('aspect', i.toDouble());
      edit.set('cropL', (1 - w) / 2);
      edit.set('cropR', (1 + w) / 2);
      edit.set('cropT', (1 - h) / 2);
      edit.set('cropB', (1 + h) / 2);
    }
    _end();
  }

  bool get ignoreGeo => tool.id == 'healing' || tool.id == 'masking';

  Widget photoArea() {
    if (failed) {
      return ColoredBox(color: C.canvas, child: Center(child: Text('Could not open this photo \n$errMsg', style: TextStyle(color: C.text2))));
    }
    if (processed == null || src == null) {
      return const ColoredBox(color: C.canvas, child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
    }
    final geo = ignoreGeo ? Geo(0, false, 0, 1) : (tool.id == 'crop' ? Geo.of(edit).uncropped() : Geo.of(edit));
    final cropping = tool.id == 'crop';
    final show = compare ? src! : processed!;
    final o = geo.outSize(src!.width.toDouble(), src!.height.toDouble());
    return Container(
      color: C.canvas,
      child: LayoutBuilder(builder: (context, cons) {
        final k = math.min(cons.maxWidth / o.width, cons.maxHeight / o.height) * 0.98;
        final w = o.width * k, h = o.height * k;
        _pw = w;
        _ph = h;
        return Center(
          child: InteractiveViewer(
            minScale: 1, maxScale: 8, clipBehavior: Clip.none,
            panEnabled: !cropping, scaleEnabled: !cropping,
            child: SizedBox(
              width: w, height: h,
              child: GestureDetector(
                onPanStart: cropping ? (d) { _cropMode = _hit(d.localPosition); _dragFrom = d.localPosition; _cropRect0 = cropRect; if (_cropMode != 0) _begin(); } : null,
                onPanUpdate: cropping ? (d) { if (_cropMode != 0) _dragCrop(d.localPosition); } : null,
                onPanEnd: cropping ? (_) { if (_cropMode != 0) _end(); _cropMode = 0; } : null,
                onTapUp: tool.id == 'healing'
                    ? (d) {
                        if (edit.spots.length >= 6) {
                          _snack('Up to 6 spots');
                          return;
                        }
                        _begin();
                        edit.spots.add(Offset(d.localPosition.dx / w, d.localPosition.dy / h));
                        _end();
                        _render();
                      }
                    : null,
                child: CustomPaint(
                  painter: PhotoPainter(show, geo, tool.id, edit),
                ),
              ),
            ),
          ),
        );
      }),
    );
  }

  Widget toolStrip() {
    return Container(
      height: 72,
      color: C.surface,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        itemCount: tools.length,
        itemBuilder: (c, i) {
          final t = tools[i];
          final sel = i == toolIdx;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              setState(() {
                if (sel) {
                  panelOpen = !panelOpen;
                } else {
                  toolIdx = i;
                  panelOpen = true;
                }
              });
              if (t.id == 'presets') _loadPresetThumbs();
            },
            child: SizedBox(
              width: 64,
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                const SizedBox(height: 4),
                Icon(t.icon, size: 24, color: sel ? C.accent : C.text2),
                const SizedBox(height: 4),
                Text(t.label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: sel ? C.accent : C.text2)),
                const SizedBox(height: 4),
                Container(width: 24, height: 2, color: sel ? C.accent : Colors.transparent),
              ]),
            ),
          );
        },
      ),
    );
  }

  Widget panel() {
    return Container(
      height: 272,
      color: C.panel,
      child: Column(children: [
        SizedBox(
          height: 48,
          child: Row(children: [
            const SizedBox(width: 16),
            Text(tool.label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
            const Spacer(),
            if (!['presets', 'healing'].contains(tool.id))
              TextButton(
                onPressed: _resetPanel,
                child: const Text('Reset', style: TextStyle(fontSize: 13, color: C.text2)),
              ),
            IconButton(icon: const Icon(Icons.keyboard_arrow_down, color: C.text2), onPressed: () => setState(() => panelOpen = false)),
          ]),
        ),
        const Divider(height: 1, color: C.stroke),
        Expanded(child: panelBody()),
      ]),
    );
  }

  List<Param> panelParams() {
    switch (tool.id) {
      case 'light': return lightParams;
      case 'curve': return curveParams;
      case 'color': return colorParams;
      case 'effects': return effectsParams;
      case 'detail': return detailParams;
      case 'optics': return opticsParams.where((p) => p.key == 'lensVig').toList();
      case 'geometry': return [opticsParams.firstWhere((p) => p.key == 'distort'), geoParams.firstWhere((p) => p.key == 'zoom')];
      case 'masking': return maskParams;
    }
    return const [];
  }

  void _resetPanel() {
    _begin();
    if (tool.id == 'crop') {
      for (final k in ['rot', 'flipH', 'aspect', 'straighten', 'zoom', 'cropL', 'cropT', 'cropR', 'cropB']) {
        edit.v.remove(k);
      }
    } else if (tool.id == 'masking') {
      for (final p in maskParams) {
        edit.v.remove(p.key);
      }
      edit.v.remove('maskType');
      edit.v.remove('maskInvert');
    } else {
      for (final p in panelParams()) {
        edit.v.remove(p.key);
      }
      if (tool.id == 'color') {
        for (final p in gradeParams) {
          edit.v.remove(p.key);
        }
        edit.v.removeWhere((k, _) => k.startsWith('hsl'));
        edit.v.remove('bw');
      }
    }
    _end();
    _render();
  }

  Widget histogram() {
    if (hist == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _updateHist());
      return const SizedBox(height: 64);
    }
    return Container(
      height: 64, margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      decoration: BoxDecoration(color: C.surface, borderRadius: BorderRadius.circular(6)),
      child: CustomPaint(painter: HistPainter(hist!), size: Size.infinite),
    );
  }

  Widget sliderFor(Param p) => SliderRow(
        param: p,
        value: edit.get(p.key),
        onStart: _begin,
        onChanged: (v) => _set(p.key, v),
        onEnd: _end,
      );

  Widget panelBody() {
    switch (tool.id) {
      case 'presets': return presetsPanel();
      case 'crop': return cropPanel();
      case 'curve': return curvePanel();
      case 'color': return colorPanel();
      case 'healing': return healPanel();
      case 'masking': return maskPanel();
    }
    final ps = panelParams();
    return ListView(padding: EdgeInsets.zero, children: [
      if (tool.id == 'light') histogram(),
      for (final p in ps) sliderFor(p),
    ]);
  }

  // presets
  List<Preset> get _plist => store.allPresets;

  Future<void> _loadPresetThumbs({bool force = false}) async {
    if (small == null) return;
    if (!force && presetThumbs.length == _plist.length && presetThumbs.isNotEmpty) return;
    final list = _plist;
    final old = presetThumbs;
    presetThumbs = List.filled(list.length, null);
    for (final t in old) {
      t?.dispose();
    }
    for (var i = 0; i < list.length; i++) {
      try {
        final t = await renderEdit(small!, Edit(Map.of(list[i].v)));
        if (!mounted) {
          t.dispose();
          return;
        }
        if (i < presetThumbs.length) setState(() => presetThumbs[i] = t);
      } catch (_) {}
    }
  }

  static const geoKeys = ['rot', 'flipH', 'aspect', 'straighten', 'zoom', 'distort', 'lensVig', 'cropL', 'cropT', 'cropR', 'cropB'];

  Map<String, double> _lookValues() => {
        for (final e in edit.v.entries)
          if (Edit.isPresetKey(e.key)) e.key: e.value,
      };

  Future<String?> _askName(String title, {String initial = ''}) {
    final c = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: C.panel,
        title: Text(title),
        content: TextField(
          controller: c, autofocus: true, maxLength: 40,
          decoration: const InputDecoration(hintText: 'Name'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('Save')),
        ],
      ),
    );
  }

  Future<void> _saveAsPreset() async {
    final look = _lookValues();
    if (look.isEmpty) {
      _snack('Make some adjustments first, then save them as a preset');
      return;
    }
    if (store.presetsFull) {
      _snack('Preset limit reached (${Store.maxUserPresets}). Delete some first.');
      return;
    }
    final name = await _askName('What do you want to name it?');
    if (name == null || name.isEmpty || !mounted) return;
    final saved = await store.addPreset(name, look);
    if (saved == null || !mounted) return;
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: C.panel,
        icon: const Icon(Icons.check_circle, color: C.accent, size: 44),
        title: const Text('Preset saved'),
        content: Text('"$name" is saved in your presets.', textAlign: TextAlign.center),
        actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('OK'))],
      ),
    );
    if (widget.scratch) {
      if (mounted) Navigator.pop(context);
      return;
    }
    presetThumbs = [];
    setState(() {});
    _loadPresetThumbs(force: true);
  }

  Future<void> _deletePreset(Preset p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: C.panel,
        title: Text('Delete "${p.name}"?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete', style: TextStyle(color: C.danger))),
        ],
      ),
    );
    if (ok != true) return;
    await store.removePreset(p);
    presetThumbs = [];
    if (mounted) setState(() {});
    _loadPresetThumbs(force: true);
  }

  Widget presetsPanel() {
    final list = _plist;
    if (presetThumbs.length != list.length) WidgetsBinding.instance.addPostFrameCallback((_) => _loadPresetThumbs());
    return ListView.builder(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.all(12),
      itemCount: list.length + 1,
      itemBuilder: (c, idx) {
        if (idx == 0) {
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _saveAsPreset,
            child: Container(
              width: 92, margin: const EdgeInsets.only(right: 10),
              child: Column(children: [
                Container(
                  width: 92, height: 92,
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), border: Border.all(color: C.track)),
                  child: const Icon(Icons.add, color: C.accent, size: 30),
                ),
                const SizedBox(height: 8),
                const Text('Save look', maxLines: 1, style: TextStyle(fontSize: 12, color: C.accent)),
              ]),
            ),
          );
        }
        final i = idx - 1;
        final p = list[i];
        final th = i < presetThumbs.length ? presetThumbs[i] : null;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            _begin();
            final keep = {for (final k in geoKeys) if (edit.v.containsKey(k)) k: edit.v[k]!};
            edit = Edit({...p.v, ...keep}, edit.spots);
            _end();
            _render();
          },
          onLongPress: p.isUser ? () => _deletePreset(p) : null,
          child: Container(
            width: 92, margin: const EdgeInsets.only(right: 10),
            child: Column(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: SizedBox(
                  width: 92, height: 92,
                  child: th == null ? const ColoredBox(color: C.track) : FittedBox(fit: BoxFit.cover, clipBehavior: Clip.hardEdge, child: SizedBox(width: th.width.toDouble(), height: th.height.toDouble(), child: RawImage(image: th))),
                ),
              ),
              const SizedBox(height: 8),
              Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: C.text)),
            ]),
          ),
        );
      },
    );
  }

  // curve
  int _cPick = -1;
  DateTime _cLast = DateTime(2000);

  static const double _cPad = 22;
  double _cGrab = 0;
  int _cPtr = -1;
  Offset _cLastPos = Offset.zero;
  Widget curvePanel() {
    final ys = [for (var i = 0; i < 5; i++) edit.get('curve$i')];
    return Center(
      child: LayoutBuilder(builder: (context, cons) {
        final sz = math.min(math.min(cons.maxWidth, cons.maxHeight) - 2 * _cPad, 320.0);
        if (!sz.isFinite || sz < 40) return const SizedBox.shrink();
        int pointFor(Offset p) {
          var best = 0;
          var bd = 1e9;
          for (var i = 0; i < 5; i++) {
            final c = Offset(sz * i / 4, sz * (1 - ys[i]));
            final d = (c - p).distance;
            if (d < bd) {
              bd = d;
              best = i;
            }
          }
          return best;
        }

        // Raw pointer events plus an eager recognizer: the curve keeps the drag even when the
        // panel or the page around it could scroll.
        return RawGestureDetector(
          gestures: {
            EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
              () => EagerGestureRecognizer(), (_) {}),
          },
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) {
              if (_cPtr != -1) return;
              final now = DateTime.now();
              if (now.difference(_cLast).inMilliseconds < 320 && (e.localPosition - _cLastPos).distance < 36) {
                _begin();
                for (var i = 0; i < 5; i++) {
                  edit.v.remove('curve$i');
                }
                _end();
                _render();
                _cLast = DateTime(2000);
                return;
              }
              _cLast = now;
              _cLastPos = e.localPosition;
              _cPtr = e.pointer;
              _cPick = pointFor(e.localPosition - const Offset(_cPad, _cPad));
              _cGrab = sz * (1 - ys[_cPick]) - (e.localPosition.dy - _cPad);
              _begin();
            },
            onPointerMove: (e) {
              if (e.pointer != _cPtr || _cPick < 0) return;
              _set('curve$_cPick', (1 - (e.localPosition.dy - _cPad + _cGrab) / sz).clamp(0.0, 1.0));
            },
            onPointerUp: (e) {
              if (e.pointer != _cPtr) return;
              _cPtr = -1;
              if (_cPick < 0) return;
              _cPick = -1;
              _end();
            },
            onPointerCancel: (e) {
              if (e.pointer != _cPtr) return;
              _cPtr = -1;
              if (_cPick < 0) return;
              _cPick = -1;
              _end();
            },
            child: Padding(
              padding: const EdgeInsets.all(_cPad),
              child: SizedBox(width: sz, height: sz, child: CustomPaint(painter: CurvePainter(ys), size: Size.square(sz))),
            ),
          ),
        );
      }),
    );
  }

  // crop
  Widget cropPanel() {
    final ai = edit.get('aspect').toInt();
    return ListView(padding: EdgeInsets.zero, children: [
      SizedBox(
        height: 56,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          children: [
            for (var i = 0; i < aspectLabels.length; i++)
              Padding(
                padding: const EdgeInsets.only(right: 8, top: 12, bottom: 12),
                child: ChoiceChip(
                  label: Text(aspectLabels[i], style: const TextStyle(fontSize: 13)),
                  selected: ai == i,
                  onSelected: (_) => _applyAspect(i),
                  backgroundColor: C.surface, selectedColor: const Color(0x553D8BFF),
                  side: const BorderSide(color: C.stroke), visualDensity: VisualDensity.compact,
                ),
              ),
          ],
        ),
      ),
      Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        _iconBtn(Icons.rotate_90_degrees_ccw, 'Rotate', () {
          _begin();
          edit.set('rot', (edit.get('rot') + 3) % 4);
          _resetCropRect();
          _end();
        }),
        _iconBtn(Icons.flip, 'Flip', () {
          _begin();
          edit.set('flipH', edit.get('flipH') > 0.5 ? 0 : 1);
          _resetCropRect();
          _end();
        }),
      ]),
      sliderFor(geoParams.firstWhere((p) => p.key == 'straighten')),
    ]);
  }

  Widget _iconBtn(IconData i, String l, VoidCallback? f) => TextButton.icon(
        onPressed: f, icon: Icon(i, color: f == null ? C.dis : C.text), label: Text(l, style: TextStyle(color: f == null ? C.dis : C.text, fontSize: 13)),
      );

  // color
  Widget colorPanel() {
    final h = 'hsl$band';
    final modeKeys = ['h', 's', 'l'];
    final modeNames = ['Hue', 'Saturation', 'Luminance'];
    final key = '$h${modeKeys[hslMode]}';
    return ListView(padding: EdgeInsets.zero, children: [
      histogram(),
      for (final p in colorParams) sliderFor(p),
      SwitchListTile(
        dense: true, title: const Text('Black & White', style: TextStyle(fontSize: 13)),
        value: edit.get('bw') > 0.5,
        onChanged: (v) {
          _begin();
          edit.set('bw', v ? 1 : 0);
          _end();
          _render();
        },
      ),
      const Padding(padding: EdgeInsets.fromLTRB(16, 12, 16, 4), child: Text('Mix (HSL)', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500))),
      SizedBox(
        height: 48,
        child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
          for (var i = 0; i < 8; i++)
            GestureDetector(
              onTap: () => setState(() => band = i),
              child: Container(
                width: 32, height: 32, margin: const EdgeInsets.fromLTRB(4, 8, 4, 8),
                decoration: BoxDecoration(
                  color: hslColors[i], shape: BoxShape.circle,
                  border: Border.all(color: band == i ? Colors.white : Colors.transparent, width: 2),
                ),
              ),
            ),
        ]),
      ),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        for (var i = 0; i < 3; i++)
          TextButton(
            onPressed: () => setState(() => hslMode = i),
            child: Text(modeNames[i], style: TextStyle(fontSize: 13, color: hslMode == i ? C.accent : C.text2)),
          ),
      ]),
      SliderRow(
        param: Param(key, '${hslBands[band]} ${modeNames[hslMode]}', -100, 100, 0),
        value: edit.get(key),
        onStart: _begin, onChanged: (v) => _set(key, v), onEnd: _end,
      ),
      const Padding(padding: EdgeInsets.fromLTRB(16, 12, 16, 4), child: Text('Color Grading', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500))),
      for (final p in gradeParams) sliderFor(p),
    ]);
  }

  // healing
  Widget healPanel() {
    return ListView(padding: EdgeInsets.zero, children: [
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Text('Tap a blemish on the photo to heal it. The spot is blended with the nearby area.', style: TextStyle(fontSize: 13, color: C.text2)),
      ),
      sliderFor(healParams[0]),
      Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        _iconBtn(Icons.undo, 'Remove last', edit.spots.isEmpty ? null : () {
          _begin();
          edit.spots.removeLast();
          _end();
          _render();
        }),
        _iconBtn(Icons.delete_outline, 'Clear all', edit.spots.isEmpty ? null : () {
          _begin();
          edit.spots.clear();
          _end();
          _render();
        }),
      ]),
      Center(child: Text('${edit.spots.length} / 6 spots', style: const TextStyle(fontSize: 12, color: C.text2))),
    ]);
  }

  // masking
  Widget maskPanel() {
    final type = edit.get('maskType').toInt();
    return ListView(padding: EdgeInsets.zero, children: [
      SizedBox(
        height: 56,
        child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
          for (final e in [(0, 'None'), (1, 'Linear gradient'), (2, 'Radial gradient')])
            Padding(
              padding: const EdgeInsets.only(right: 8, top: 12, bottom: 12),
              child: ChoiceChip(
                label: Text(e.$2, style: const TextStyle(fontSize: 13)),
                selected: type == e.$1,
                onSelected: (_) {
                  _begin();
                  edit.set('maskType', e.$1.toDouble());
                  _end();
                  _render();
                },
                backgroundColor: C.surface, selectedColor: const Color(0x553D8BFF),
                side: const BorderSide(color: C.stroke), visualDensity: VisualDensity.compact,
              ),
            ),
          if (type > 0)
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 12),
              child: FilterChip(
                label: const Text('Invert', style: TextStyle(fontSize: 13)),
                selected: edit.get('maskInvert') > 0.5,
                onSelected: (v) {
                  _begin();
                  edit.set('maskInvert', v ? 1 : 0);
                  _end();
                  _render();
                },
                backgroundColor: C.surface, selectedColor: const Color(0x553D8BFF),
                side: const BorderSide(color: C.stroke), visualDensity: VisualDensity.compact,
              ),
            ),
        ]),
      ),
      if (type == 0)
        const Padding(padding: EdgeInsets.all(16), child: Text('Choose a gradient to adjust part of the photo.', style: TextStyle(fontSize: 13, color: C.text2))),
      if (type > 0)
        for (final p in maskParams)
          if (!(type == 1 && p.key == 'maskSize')) sliderFor(p),
    ]);
  }
}

class PhotoPainter extends CustomPainter {
  final ui.Image im;
  final Geo geo;
  final String tool;
  final Edit edit;
  PhotoPainter(this.im, this.geo, this.tool, this.edit);

  @override
  void paint(Canvas canvas, Size size) {
    paintGeo(canvas, im, geo, size);
    final line = Paint()
      ..color = Colors.white.withOpacity(0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    if (tool == 'crop') {
      final cr = Rect.fromLTRB(edit.get('cropL') * size.width, edit.get('cropT') * size.height,
          edit.get('cropR') * size.width, edit.get('cropB') * size.height);
      final dim = Paint()..color = Colors.black.withOpacity(0.62);
      canvas.drawRect(Rect.fromLTRB(0, 0, size.width, cr.top), dim);
      canvas.drawRect(Rect.fromLTRB(0, cr.bottom, size.width, size.height), dim);
      canvas.drawRect(Rect.fromLTRB(0, cr.top, cr.left, cr.bottom), dim);
      canvas.drawRect(Rect.fromLTRB(cr.right, cr.top, size.width, cr.bottom), dim);
      for (var i = 1; i < 3; i++) {
        canvas.drawLine(Offset(cr.left + cr.width * i / 3, cr.top), Offset(cr.left + cr.width * i / 3, cr.bottom), line);
        canvas.drawLine(Offset(cr.left, cr.top + cr.height * i / 3), Offset(cr.right, cr.top + cr.height * i / 3), line);
      }
      canvas.drawRect(cr, Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 1.5);
      final hp = Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 4..strokeCap = StrokeCap.square;
      const a = 18.0;
      for (final c in [cr.topLeft, cr.topRight, cr.bottomLeft, cr.bottomRight]) {
        final sx = c.dx == cr.left ? 1.0 : -1.0, sy = c.dy == cr.top ? 1.0 : -1.0;
        canvas.drawLine(c, c + Offset(a * sx, 0), hp);
        canvas.drawLine(c, c + Offset(0, a * sy), hp);
      }
    }
    if (tool == 'healing') {
      final r = edit.get('spotSize') / 100 * size.height;
      final ring = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5;
      for (final s in edit.spots) {
        canvas.drawCircle(Offset(s.dx * size.width, s.dy * size.height), r, ring);
      }
    }
    if (tool == 'masking' && edit.get('maskType') > 0.5) {
      final p = Offset(edit.get('maskX') / 100 * size.width, edit.get('maskY') / 100 * size.height);
      final a = edit.get('maskAngle') * math.pi / 180;
      final col = Paint()
        ..color = const Color(0xFFFFD84D)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5;
      if (edit.get('maskType') < 1.5) {
        final d = Offset(math.cos(a), math.sin(a));
        final t = Offset(-d.dy, d.dx);
        canvas.drawLine(p - t * size.width, p + t * size.width, col);
        canvas.drawCircle(p, 8, col);
      } else {
        canvas.save();
        canvas.translate(p.dx, p.dy);
        canvas.rotate(a);
        final rad = edit.get('maskSize') / 100 * size.height;
        canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: rad * 2.6, height: rad * 2), col);
        canvas.restore();
        canvas.drawCircle(p, 8, col);
      }
    }
  }

  @override
  bool shouldRepaint(PhotoPainter o) => true;
}

class SliderRow extends StatelessWidget {
  final Param param;
  final double value;
  final VoidCallback onStart, onEnd;
  final ValueChanged<double> onChanged;
  const SliderRow({super.key, required this.param, required this.value, required this.onStart, required this.onChanged, required this.onEnd});

  String fmt(double v) {
    final s = v.toStringAsFixed(param.decimals);
    if (param.min < 0 && v > 0) return '+$s';
    return s;
  }

  @override
  Widget build(BuildContext context) {
    final changed = (value - param.def).abs() > 1e-6;
    return SizedBox(
      height: 56,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Row(children: [
            GestureDetector(
              onDoubleTap: () {
                onStart();
                onChanged(param.def);
                onEnd();
              },
              child: Text(param.label, style: TextStyle(fontSize: 13, color: changed ? C.text : C.text2)),
            ),
            const Spacer(),
            SizedBox(
              width: 52,
              child: Text(fmt(value), textAlign: TextAlign.right,
                  style: TextStyle(fontSize: 13, color: changed ? C.accent : C.text2, fontFeatures: const [FontFeature.tabularFigures()])),
            ),
          ]),
          SizedBox(
            height: 28,
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 2,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8, elevation: 0, pressedElevation: 0),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 22),
                thumbColor: Colors.white,
                overlayColor: const Color(0x223D8BFF),
                trackShape: CenteredTrack(param.min, param.max, param.def),
              ),
              child: Slider(
                min: param.min, max: param.max,
                value: value.clamp(param.min, param.max),
                onChangeStart: (_) => onStart(),
                onChanged: (v) {
                  final st = param.step;
                  onChanged((v / st).round() * st);
                },
                onChangeEnd: (_) => onEnd(),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class CenteredTrack extends SliderTrackShape with BaseSliderTrackShape {
  final double min, max, def;
  CenteredTrack(this.min, this.max, this.def);

  @override
  void paint(PaintingContext context, Offset offset,
      {required RenderBox parentBox, required SliderThemeData sliderTheme,
      required Animation<double> enableAnimation, required Offset thumbCenter,
      Offset? secondaryOffset, bool isEnabled = false, bool isDiscrete = false,
      required TextDirection textDirection, double additionalActiveTrackHeight = 2}) {
    final rect = getPreferredRect(parentBox: parentBox, offset: offset, sliderTheme: sliderTheme, isEnabled: isEnabled, isDiscrete: isDiscrete);
    final canvas = context.canvas;
    final r = Radius.circular(rect.height / 2);
    canvas.drawRRect(RRect.fromRectAndRadius(rect, r), Paint()..color = C.track);
    final defX = rect.left + rect.width * ((def - min) / (max - min));
    final a = math.min(defX, thumbCenter.dx), b = math.max(defX, thumbCenter.dx);
    canvas.drawRect(Rect.fromLTRB(a, rect.top, b, rect.bottom), Paint()..color = C.accent);
    if (min < 0) {
      canvas.drawRect(Rect.fromCenter(center: Offset(defX, rect.center.dy), width: 1, height: 8), Paint()..color = C.text2);
    }
  }
}

class HistPainter extends CustomPainter {
  final List<List<int>> h;
  HistPainter(this.h);
  @override
  void paint(Canvas canvas, Size size) {
    var mx = 1;
    for (final ch in h) {
      for (var i = 1; i < 63; i++) {
        mx = math.max(mx, ch[i]);
      }
    }
    final cols = [const Color(0x99FF5C5C), const Color(0x9946B450), const Color(0x993D8BFF), const Color(0x55FFFFFF)];
    for (var c = 0; c < 4; c++) {
      final path = Path()..moveTo(0, size.height);
      for (var i = 0; i < 64; i++) {
        final v = math.min(1.0, h[c][i] / mx);
        path.lineTo(size.width * i / 63, size.height - v * (size.height - 4));
      }
      path.lineTo(size.width, size.height);
      path.close();
      canvas.drawPath(path, Paint()..color = cols[c]..blendMode = c == 3 ? BlendMode.srcOver : BlendMode.plus);
    }
  }

  @override
  bool shouldRepaint(HistPainter o) => true;
}

class CurvePainter extends CustomPainter {
  final List<double> ys;
  CurvePainter(this.ys);
  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()..color = C.surface;
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(6)), bg);
    final grid = Paint()..color = C.stroke..strokeWidth = 1;
    for (var i = 1; i < 4; i++) {
      canvas.drawLine(Offset(size.width * i / 4, 0), Offset(size.width * i / 4, size.height), grid);
      canvas.drawLine(Offset(0, size.height * i / 4), Offset(size.width, size.height * i / 4), grid);
    }
    canvas.drawLine(Offset(0, size.height), Offset(size.width, 0), Paint()..color = C.track..strokeWidth = 1);
    final lut = curveLut(ys);
    final path = Path();
    for (var k = 0; k < 256; k++) {
      final x = size.width * k / 255, y = size.height * (1 - lut[k]);
      if (k == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 2);
    for (var i = 0; i < 5; i++) {
      final c = Offset(size.width * i / 4, size.height * (1 - ys[i]));
      canvas.drawCircle(c, 8, Paint()..color = C.accent);
      canvas.drawCircle(c, 8, Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 1.5);
    }
  }

  @override
  bool shouldRepaint(CurvePainter o) => true;
}
