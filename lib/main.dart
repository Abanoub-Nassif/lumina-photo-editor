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

  @override
  void initState() {
    super.initState();
    _go();
  }

  Future<void> _go() async {
    final key = '${widget.item.id}@${widget.edge}';
    final c = _thumbs[key];
    if (c != null) {
      im = c;
      return;
    }
    try {
      final it = widget.item;
      final bytes = it.isAsset ? await loadAssetBytes(it.path) : await File(it.path).readAsBytes();
      final t = await decodeBytes(bytes, maxEdge: widget.edge);
      if (_thumbs.length > 80) _thumbs.clear();
      _thumbs[key] = t;
      if (mounted) setState(() => im = t);
    } catch (_) {
      if (mounted) setState(() => failed = true);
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
            if (tab == 0) IconButton(icon: const Icon(Icons.search), onPressed: () {}),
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
          destinations: const [
            NavigationDestination(icon: Icon(Icons.photo_library_outlined), selectedIcon: Icon(Icons.photo_library), label: 'Photos'),
            NavigationDestination(icon: Icon(Icons.collections_outlined), selectedIcon: Icon(Icons.collections), label: 'Albums'),
            NavigationDestination(icon: Icon(Icons.auto_awesome_outlined), selectedIcon: Icon(Icons.auto_awesome), label: 'Presets'),
            NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: 'Settings'),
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
    final albums = [
      ('All photos', store.items),
      ('Edited', edited),
      ('Recently added', store.items.take(4).toList()),
    ];
    return GridView.count(
      crossAxisCount: 2, padding: const EdgeInsets.all(16), mainAxisSpacing: 12, crossAxisSpacing: 12,
      childAspectRatio: 178 / (178 * 0.75 + 30),
      children: [
        for (final a in albums)
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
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
      ],
    );
  }

  Widget presetsTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Tap a preset, then pick a photo to apply it.', style: TextStyle(color: C.text2, fontSize: 13)),
        const SizedBox(height: 12),
        for (final p in presets.skip(1))
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(p.name),
            subtitle: Text('${p.v.length} adjustments', style: const TextStyle(fontSize: 11, color: C.text2)),
            trailing: const Icon(Icons.chevron_right, color: C.dis),
            onTap: () async {
              final it = await pickItem();
              if (it == null || !mounted) return;
              it.edit = Edit(Map.of(p.v));
              await store.save();
              if (!mounted) return;
              Navigator.push(context, MaterialPageRoute(builder: (_) => EditorPage(item: it)));
            },
          ),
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
    return ListView(children: const [
      ListTile(leading: Icon(Icons.high_quality_outlined), title: Text('Export quality'), subtitle: Text('JPEG 92, long edge up to 3000 px')),
      ListTile(leading: Icon(Icons.folder_outlined), title: Text('Export folder'), subtitle: Text('Pictures / Lumina')),
      ListTile(leading: Icon(Icons.info_outline), title: Text('About Lumina'), subtitle: Text('Version 0.1.0, original photo editor')),
    ]);
  }
}
