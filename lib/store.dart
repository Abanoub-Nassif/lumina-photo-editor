import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'models.dart';

class Store extends ChangeNotifier {
  final List<LibItem> items = [];
  late SharedPreferences _p;
  final List<Preset> userPresets = [];
  List<Preset> get allPresets => [...presets, ...userPresets];
  int quality = 92;
  void refresh() => notifyListeners();
  String? updateAvailable;

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    var libOk = true;
    final raw = _p.getString('lib');
    if (raw != null) {
      try {
        for (final j in jsonDecode(raw) as List) {
          try {
            items.add(LibItem.fromJson(Map<String, dynamic>.from(j)));
          } catch (_) {}
        }
      } catch (_) {
        libOk = false;
        await _p.setString('lib_bad', raw);
      }
    }
    if (raw == null || !libOk) {
      for (var i = 1; i <= 6; i++) {
        items.add(LibItem('s$i', 'asset:assets/s$i.jpg', Edit()));
      }
      await save();
    }
    quality = _p.getInt('quality') ?? 92;
    final up = _p.getString('upresets');
    if (up != null) {
      try {
        for (final j in jsonDecode(up) as List) {
          try {
            userPresets.add(Preset.fromStore(Map<String, dynamic>.from(j)));
          } catch (_) {}
        }
      } catch (_) {
        await _p.setString('upresets_bad', up); // keep the unreadable copy, never overwrite it
      }
    }
    notifyListeners();
  }

  Future<void> setQuality(int q) async {
    quality = q;
    await _p.setInt('quality', q);
    notifyListeners();
  }

  Future<void> _savePresets() async {
    await _p.setString('upresets', jsonEncode(userPresets.map((e) => e.toStore()).toList()));
    notifyListeners();
  }

  static const maxUserPresets = 150;
  bool get presetsFull => userPresets.length >= maxUserPresets;

  Future<Preset?> addPreset(String name, Map<String, double> v) async {
    if (presetsFull) return null;
    final p = Preset(name, Map.of(v), id: DateTime.now().microsecondsSinceEpoch.toString());
    userPresets.add(p);
    await _savePresets();
    return p;
  }

  Future<bool> addImported(Preset p) async {
    if (presetsFull) return false;
    userPresets.add(p);
    await _savePresets();
    return true;
  }

  Future<void> removePreset(Preset p) async {
    userPresets.removeWhere((e) => e.id == p.id);
    await _savePresets();
  }

  Future<void> renamePreset(Preset p, String name) async {
    final i = userPresets.indexWhere((e) => e.id == p.id);
    if (i >= 0) userPresets[i] = Preset(name, p.v, id: p.id);
    await _savePresets();
  }

  Future<void> save() async {
    await _p.setString('lib', jsonEncode(items.map((e) => e.toJson()).toList()));
    notifyListeners();
  }

  Future<void> addFile(String srcPath) async {
    String dest = srcPath;
    if (!kIsWeb) {
      final dir = await getApplicationDocumentsDirectory();
      final id = DateTime.now().microsecondsSinceEpoch.toString();
      final ext = safeExt(srcPath);
      dest = '${dir.path}/$id.$ext';
      await File(srcPath).copy(dest);
      items.insert(0, LibItem(id, 'file:$dest', Edit()));
    } else {
      items.insert(0, LibItem(DateTime.now().microsecondsSinceEpoch.toString(), 'file:$dest', Edit()));
    }
    await save();
  }

  Future<void> remove(LibItem it) async {
    items.remove(it);
    if (!it.isAsset && !kIsWeb) {
      try { await File(it.path).delete(); } catch (_) {}
    }
    await save();
  }
}

String safeExt(String path) {
  const ok = {'jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif'};
  final dot = path.lastIndexOf('.');
  final e = dot >= 0 ? path.substring(dot + 1).toLowerCase() : '';
  return ok.contains(e) ? e : 'jpg';
}
