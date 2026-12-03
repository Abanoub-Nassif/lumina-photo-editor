import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'models.dart';

class Store extends ChangeNotifier {
  final List<LibItem> items = [];
  late SharedPreferences _p;

  Future<void> load() async {
    _p = await SharedPreferences.getInstance();
    final raw = _p.getString('lib');
    if (raw != null) {
      for (final j in jsonDecode(raw) as List) {
        items.add(LibItem.fromJson(Map<String, dynamic>.from(j)));
      }
    } else {
      for (var i = 1; i <= 6; i++) {
        items.add(LibItem('s$i', 'asset:assets/s$i.jpg', Edit()));
      }
      await save();
    }
    notifyListeners();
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
