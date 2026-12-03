import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'editor.dart';
import 'models.dart';
import 'render.dart';
import 'store.dart';
import 'theme.dart';
import 'update.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

final store = Store();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent, statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: C.surface, systemNavigationBarIconBrightness: Brightness.light,
  ));
  await store.load();
  await loadProgram();
  runApp(const LuminaApp());
}

class LuminaApp extends StatelessWidget {
  const LuminaApp({super.key});
  @override
  Widget build(BuildContext context) {
    // demo hook for design screenshots (web only): ?demo=editor&tool=light&photo=0
    final q = kIsWeb ? Uri.base.queryParameters : <String, String>{};
    Widget home = const HomeShell();
    if (q['demo'] == 'editor') {
      final idx = int.tryParse(q['photo'] ?? '0') ?? 0;
      home = EditorPage(item: store.items[idx], demoTool: q['tool'], demoPreset: q['preset']);
    } else if (q['demo'] == 'update') {
      home = UpdatePage(fakeLatest: q['fake']);
    } else if (q['demo'] != null) {
      home = HomeShell(initialTab: int.tryParse(q['tab'] ?? '0') ?? 0);
    }
    return MaterialApp(
      title: 'Lumina',
      debugShowCheckedModeBanner: false,
      theme: luminaTheme(),
      home: home,
    );
  }
}

final Map<String, ui.Image> _thumbs = {};
final Map<String, int> _thumbUse = {};
int _thumbBusy = 0;
final List<Completer<void>> _thumbWait = [];

Future<void> _thumbAcquire() async {
  if (_thumbBusy < 2) {
    _thumbBusy++;
    return;
  }
  final c = Completer<void>();
  _thumbWait.add(c);
  await c.future;
}

void _thumbRelease() {
  if (_thumbWait.isNotEmpty) {
    _thumbWait.removeAt(0).complete();
  } else {
    _thumbBusy--;
  }
}

void _thumbEvict() {
  if (_thumbs.length <= 90) return;
  for (final k in _thumbs.keys.toList()) {
    if (_thumbs.length <= 60) break;
    if ((_thumbUse[k] ?? 0) > 0) continue;
    final im = _thumbs.remove(k);
    if (im != null) Future.delayed(const Duration(seconds: 2), im.dispose);
  }
}

/// Thumbnail with the edit applied (look, crop and rotation), so edited photos show as edited.
class Thumb extends StatefulWidget {
  final LibItem item;
  final int edge;
  const Thumb(this.item, {super.key, this.edge = 300});
  @override
  State<Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<Thumb> {
  ui.Image? im;
  bool failed = false;
  String? _key;

  String get _k => '${widget.item.id}@${widget.edge}@${widget.item.edit.encode()}';

  @override
  void initState() {
    super.initState();
    _go();
  }

  @override
  void didUpdateWidget(Thumb old) {
    super.didUpdateWidget(old);
    if (_k != _key) _go();
  }

  @override
  void dispose() {
    _unuse();
    super.dispose();
  }

  void _unuse() {
    final k = _key;
    if (k != null && im != null) {
      final n = (_thumbUse[k] ?? 1) - 1;
      if (n <= 0) {
        _thumbUse.remove(k);
      } else {
        _thumbUse[k] = n;
      }
    }
  }

  void _use(String k, ui.Image image) {
    _unuse();
    _key = k;
    im = image;
    _thumbUse[k] = (_thumbUse[k] ?? 0) + 1;
  }

  Future<void> _go() async {
    final key = _k;
    final c = _thumbs[key];
    if (c != null) {
      _use(key, c);
      failed = false;
      if (mounted && c != im) setState(() {});
      return;
    }
    _unuse();
    _key = key;
    im = null;
    await _thumbAcquire();
    ui.Image? result;
    try {
      if (!mounted || _key != key) return;
      final cached = _thumbs[key];
      if (cached != null) {
        result = cached;
      } else {
        final it = widget.item;
        final bytes = it.isAsset ? await loadAssetBytes(it.path) : await File(it.path).readAsBytes();
        final base = await decodeBytes(bytes, maxEdge: widget.edge);
        result = base;
        if (!it.edit.isEmpty) {
          final lit = await renderEdit(base, it.edit);
          final g = Geo.of(it.edit);
          if (g.identity) {
            result = lit;
          } else {
            final o = g.outSize(lit.width.toDouble(), lit.height.toDouble());
            final rec = ui.PictureRecorder();
            paintGeo(ui.Canvas(rec), lit, g, o);
            final pic = rec.endRecording();
            result = await pic.toImage(o.width.round(), o.height.round());
            pic.dispose();
            lit.dispose();
          }
          base.dispose();
        }
        _thumbs[key] = result;
        _thumbEvict();
      }
      if (mounted && _key == key) {
        setState(() {
          _use(key, result!);
          failed = false;
        });
      }
    } catch (_) {
      if (mounted && _key == key) setState(() => failed = true);
    } finally {
      _thumbRelease();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (failed) return const ColoredBox(color: C.panel, child: Center(child: Icon(Icons.broken_image_outlined, color: C.dis)));
    if (im == null) return const ColoredBox(color: C.panel);
    return FittedBox(
      fit: BoxFit.cover, clipBehavior: Clip.hardEdge,
      child: SizedBox(width: im!.width.toDouble(), height: im!.height.toDouble(), child: RawImage(image: im)),
    );
  }
}

class HomeShell extends StatefulWidget {
  final int initialTab;
  const HomeShell({super.key, this.initialTab = 0});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  late int tab = widget.initialTab;
  int cols = 3;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) {
      getTemporaryDirectory().then((d) async {
        try {
          await for (final e in d.list()) {
            if (e is File && e.path.endsWith('.lumina')) await e.delete();
          }
        } catch (_) {}
      });
      quietCheck().then((v) {
        if (v != null) {
          store.updateAvailable = v;
          store.refresh();
        }
      });
    }
  }

  Future<void> addPhotos() async {
    final picked = await ImagePicker().pickMultiImage();
    for (final x in picked) {
      await store.addFile(x.path);
    }
  }

  @override
  Widget build(BuildContext context) {
    final titles = ['Photos', 'Albums', 'Presets', 'Settings'];
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          title: Text(titles[tab]),
          actions: [
            if (tab == 0)
              IconButton(
                icon: const Icon(Icons.grid_view),
                onPressed: () => setState(() => cols = cols == 3 ? 4 : (cols == 4 ? 2 : 3)),
              ),
            if (tab == 0) IconButton(icon: const Icon(Icons.add_photo_alternate_outlined), onPressed: addPhotos),
          ],
        ),
        body: [photosTab(), albumsTab(), presetsTab(), settingsTab()][tab],
        floatingActionButton: tab == 0
            ? FloatingActionButton(
                backgroundColor: C.accent, foregroundColor: Colors.white,
                shape: const CircleBorder(), onPressed: addPhotos,
                child: const Icon(Icons.add_a_photo_outlined),
              )
            : null,
        bottomNavigationBar: NavigationBar(
          selectedIndex: tab,
          onDestinationSelected: (i) => setState(() => tab = i),
          destinations: [
            const NavigationDestination(icon: Icon(Icons.photo_library_outlined), selectedIcon: Icon(Icons.photo_library), label: 'Photos'),
            const NavigationDestination(icon: Icon(Icons.collections_outlined), selectedIcon: Icon(Icons.collections), label: 'Albums'),
            const NavigationDestination(icon: Icon(Icons.auto_awesome_outlined), selectedIcon: Icon(Icons.auto_awesome), label: 'Presets'),
            NavigationDestination(icon: Badge(isLabelVisible: store.updateAvailable != null, child: const Icon(Icons.settings_outlined)), selectedIcon: const Icon(Icons.settings), label: 'Settings'),
          ],
        ),
      ),
    );
  }

  Widget filterRow() {
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          for (final t in ['All photos', 'Edited', 'Unedited'])
            Padding(
              padding: const EdgeInsets.only(right: 8, top: 8, bottom: 8),
              child: ChoiceChip(
                label: Text(t, style: const TextStyle(fontSize: 13)),
                selected: t == filter,
                onSelected: (_) => setState(() => filter = t),
                visualDensity: VisualDensity.compact,
                backgroundColor: C.panel, selectedColor: const Color(0x553D8BFF),
                side: const BorderSide(color: C.stroke),
              ),
            ),
        ],
      ),
    );
  }

  String filter = 'All photos';

  List<LibItem> get filtered => store.items.where((i) {
        if (filter == 'Edited') return !i.edit.isEmpty;
        if (filter == 'Unedited') return i.edit.isEmpty;
        return true;
      }).toList();

  Widget photosTab() {
    final list = filtered;
    return Column(children: [
      filterRow(),
      Expanded(
        child: list.isEmpty
            ? const Center(child: Text('No photos here yet', style: TextStyle(color: C.text2)))
            : GridView.builder(
                padding: const EdgeInsets.only(bottom: 88),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols, mainAxisSpacing: 2, crossAxisSpacing: 2),
                itemCount: list.length,
                itemBuilder: (c, i) {
                  final it = list[i];
                  return GestureDetector(
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => EditorPage(item: it))),
                    onLongPress: () => confirmDelete(it),
                    child: Stack(fit: StackFit.expand, children: [
                      Thumb(it),
                      if (!it.edit.isEmpty)
                        const Positioned(
                          right: 6, bottom: 6,
                          child: Icon(Icons.tune, size: 16, color: Colors.white70),
                        ),
                    ]),
                  );
                },
              ),
      ),
    ]);
  }

  Future<void> confirmDelete(LibItem it) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: C.panel,
        title: const Text('Remove from Lumina?'),
        content: const Text('The original photo in your gallery is not touched.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Remove', style: TextStyle(color: C.danger))),
        ],
      ),
    );
    if (ok == true) await store.remove(it);
  }

  Widget albumsTab() {
    final edited = store.items.where((i) => !i.edit.isEmpty).toList();
    final albums = <(String, List<LibItem>)>[
      ('All photos', store.items),
      ('Edited', edited),
      ('Recently added', store.items.take(6).toList()),
    ];
    return GridView.count(
      crossAxisCount: 2, padding: const EdgeInsets.all(16), mainAxisSpacing: 12, crossAxisSpacing: 12,
      childAspectRatio: 178 / (178 * 0.75 + 30),
      children: [
        for (final a in albums)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => AlbumPage(a.$1, a.$1))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: a.$2.isEmpty
                      ? Container(color: C.panel, child: const Center(child: Icon(Icons.image_outlined, color: C.dis)))
                      : SizedBox.expand(child: Thumb(a.$2.first)),
                ),
              ),
              const SizedBox(height: 6),
              Text(a.$1, style: const TextStyle(fontSize: 14)),
              Text('${a.$2.length} photos', style: const TextStyle(fontSize: 11, color: C.text2)),
            ]),
          ),
      ],
    );
  }

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  Future<void> applyToPhoto(Preset p) async {
    if (store.items.isEmpty) {
      _snack('Add a photo first');
      return;
    }
    final it = await pickItem();
    if (it == null || !mounted) return;
    const geo = ['rot', 'flipH', 'aspect', 'straighten', 'zoom', 'distort', 'lensVig', 'cropL', 'cropT', 'cropR', 'cropB'];
    final keep = {for (final k in geo) if (it.edit.v.containsKey(k)) k: it.edit.v[k]!};
    it.edit = Edit({...p.v, ...keep}, List.of(it.edit.spots));
    await store.save();
    if (!mounted) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => EditorPage(item: it)));
  }

  Future<void> newPreset() async {
    if (store.items.isEmpty) {
      _snack('Add a photo first');
      return;
    }
    final it = await pickItem();
    if (it == null || !mounted) return;
    final scratch = LibItem('scratch', it.src, Edit());
    Navigator.push(context, MaterialPageRoute(builder: (_) => EditorPage(item: scratch, demoTool: null, scratch: true)));
  }

  Future<void> sharePreset(Preset p) async {
    try {
      final dir = await getTemporaryDirectory();
      final safe = p.name.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim();
      final f = File('${dir.path}/${safe.isEmpty ? 'preset' : safe}.lumina');
      await f.writeAsString(jsonEncode(p.toJson()));
      await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: 'application/octet-stream')], text: 'Lumina preset: ${p.name}'));
      Future.delayed(const Duration(minutes: 2), () {
        try {
          f.deleteSync();
        } catch (_) {}
      });
    } catch (e) {
      _snack('Could not share this preset');
    }
  }

  Future<void> importPresets() async {
    try {
      final files = await FilePicker.pickFiles();
      if (files.isEmpty) return;
      var ok = 0, bad = 0, full = false;
      for (final f in files) {
        try {
          final path = f.path;
          final name = (f.name).toLowerCase();
          if (path == null || !(name.endsWith('.lumina') || name.endsWith('.json'))) {
            bad++;
            continue;
          }
          if (await File(path).length() > 100000) {
            bad++;
            continue;
          }
          final p = Preset.parseShared(await File(path).readAsString(), '${DateTime.now().microsecondsSinceEpoch}$ok');
          if (p == null) {
            bad++;
          } else if (await store.addImported(p)) {
            ok++;
          } else {
            full = true;
            break;
          }
        } catch (_) {
          bad++;
        }
      }
      _snack(full
          ? 'Preset limit reached (${Store.maxUserPresets}). Delete some first.'
          : ok > 0
              ? 'Imported $ok preset${ok == 1 ? '' : 's'}${bad > 0 ? ', $bad not valid' : ''}'
              : 'That is not a Lumina preset file');
    } catch (e) {
      _snack('Could not import that file');
    }
  }

  Future<void> renamePreset(Preset p) async {
    final c = TextEditingController(text: p.name);
    final n = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: C.panel,
        title: const Text('Rename preset'),
        content: TextField(controller: c, autofocus: true, maxLength: 40),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (n != null && n.isNotEmpty) await store.renamePreset(p, n);
  }

  Future<void> deletePreset(Preset p) async {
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
    if (ok == true) await store.removePreset(p);
  }

  Widget presetRow(Preset p) {
    final sample = store.items.isNotEmpty ? store.items.first : null;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: 56, height: 56,
          child: sample == null
              ? const ColoredBox(color: C.panel)
              : Thumb(LibItem('pv-${sample.id}', sample.src, Edit(Map.of(p.v))), edge: 120),
        ),
      ),
      title: Text(p.name),
      subtitle: Text('${p.v.length} adjustments', style: const TextStyle(fontSize: 11, color: C.text2)),
      onTap: () => applyToPhoto(p),
      trailing: PopupMenuButton<String>(
        color: C.panel,
        icon: const Icon(Icons.more_vert, color: C.text2),
        onSelected: (v) {
          if (v == 'apply') applyToPhoto(p);
          if (v == 'share') sharePreset(p);
          if (v == 'rename') renamePreset(p);
          if (v == 'delete') deletePreset(p);
        },
        itemBuilder: (c) => [
          const PopupMenuItem(value: 'apply', child: Text('Apply to a photo')),
          const PopupMenuItem(value: 'share', child: Text('Share preset')),
          if (p.isUser) const PopupMenuItem(value: 'rename', child: Text('Rename')),
          if (p.isUser) const PopupMenuItem(value: 'delete', child: Text('Delete')),
        ],
      ),
    );
  }

  Widget presetsTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(children: [
          Expanded(child: FilledButton.icon(onPressed: newPreset, icon: const Icon(Icons.add), label: const Text('New preset'))),
          const SizedBox(width: 12),
          Expanded(child: OutlinedButton.icon(onPressed: importPresets, icon: const Icon(Icons.file_download_outlined), label: const Text('Import'))),
        ]),
        const SizedBox(height: 8),
        const Text('Tap a preset to apply it to a photo. You can also save any edit as a preset from the editor.', style: TextStyle(color: C.text2, fontSize: 12)),
        if (store.userPresets.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text('My presets', style: TextStyle(fontSize: 13, color: C.accent, fontWeight: FontWeight.w600)),
          for (final p in store.userPresets) presetRow(p),
        ],
        const SizedBox(height: 16),
        const Text('Lumina presets', style: TextStyle(fontSize: 13, color: C.accent, fontWeight: FontWeight.w600)),
        for (final p in presets.skip(1)) presetRow(p),
      ],
    );
  }

  Future<LibItem?> pickItem() {
    return showModalBottomSheet<LibItem>(
      context: context,
      backgroundColor: C.panel,
      builder: (c) => SizedBox(
        height: 300,
        child: GridView.builder(
          padding: const EdgeInsets.all(8),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 4, mainAxisSpacing: 4, crossAxisSpacing: 4),
          itemCount: store.items.length,
          itemBuilder: (c, i) => GestureDetector(
            onTap: () => Navigator.pop(c, store.items[i]),
            child: Thumb(store.items[i], edge: 200),
          ),
        ),
      ),
    );
  }

  Widget settingsTab() {
    return ListView(children: [
      ListTile(
        leading: Badge(isLabelVisible: store.updateAvailable != null, child: const Icon(Icons.system_update_outlined)),
        title: const Text('App update'),
        subtitle: Text(store.updateAvailable != null ? 'Version ${store.updateAvailable} is available' : 'Check for a new version'),
        trailing: const Icon(Icons.chevron_right, color: C.dis),
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const UpdatePage())),
      ),
      ListTile(
        leading: const Icon(Icons.high_quality_outlined),
        title: const Text('Export quality'),
        subtitle: Text('JPEG ${store.quality}, long edge up to 2560 px'),
        trailing: const Icon(Icons.chevron_right, color: C.dis),
        onTap: () async {
          final q = await showModalBottomSheet<int>(
            context: context,
            backgroundColor: C.panel,
            builder: (c) => SafeArea(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Padding(padding: EdgeInsets.all(16), child: Text('Export quality', style: TextStyle(fontSize: 16))),
                for (final (v, label) in [(80, 'Smaller file (80)'), (92, 'Balanced (92)'), (100, 'Best quality (100)')])
                  ListTile(
                    title: Text(label),
                    trailing: store.quality == v ? const Icon(Icons.check, color: C.accent) : null,
                    onTap: () => Navigator.pop(c, v),
                  ),
              ]),
            ),
          );
          if (q != null) await store.setQuality(q);
        },
      ),
      ListTile(
        leading: const Icon(Icons.folder_outlined),
        title: const Text('Export folder'),
        subtitle: const Text('Pictures / Lumina'),
        onTap: () => showDialog(
          context: context,
          builder: (d) => AlertDialog(
            backgroundColor: C.panel,
            title: const Text('Export folder'),
            content: const Text('Edited photos are saved to Pictures/Lumina in your gallery.'),
            actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('OK'))],
          ),
        ),
      ),
      ListTile(
        leading: const Icon(Icons.info_outline),
        title: const Text('About Lumina'),
        subtitle: const Text('Original photo editor'),
        onTap: () async {
          final v = await currentVersion();
          if (!mounted) return;
          showAboutDialog(context: context, applicationName: 'Lumina', applicationVersion: v, applicationLegalese: 'An original photo editor.');
        },
      ),
    ]);
  }
}

class AlbumPage extends StatelessWidget {
  final String title, kind;
  const AlbumPage(this.title, this.kind, {super.key});

  List<LibItem> get list {
    if (kind == 'Edited') return store.items.where((i) => !i.edit.isEmpty).toList();
    if (kind == 'Recently added') return store.items.take(6).toList();
    return List.of(store.items);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final l = list;
        return Scaffold(
          appBar: AppBar(title: Text(title)),
          body: l.isEmpty
              ? const Center(child: Text('No photos here yet', style: TextStyle(color: C.text2)))
              : GridView.builder(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 2, crossAxisSpacing: 2),
                  itemCount: l.length,
                  itemBuilder: (c, i) => GestureDetector(
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => EditorPage(item: l[i]))),
                    child: Thumb(l[i]),
                  ),
                ),
        );
      },
    );
  }
}
