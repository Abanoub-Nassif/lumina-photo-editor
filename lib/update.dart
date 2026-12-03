import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'theme.dart';

const _api = 'https://api.github.com/repos/Abanoub-Nassif/lumina-photo-editor/releases/latest';

class ReleaseInfo {
  final String tag, notes, url, sha256;
  final int size;
  ReleaseInfo(this.tag, this.notes, this.url, this.size, this.sha256);
  String get version => tag.startsWith('v') ? tag.substring(1) : tag;
}

List<int> _parse(String v) {
  final core = v.split('+').first.split('-').first;
  return [for (final p in core.split('.')) int.tryParse(p) ?? 0];
}

bool isNewer(String latest, String current) {
  final a = _parse(latest), b = _parse(current);
  for (var i = 0; i < 3; i++) {
    final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

Future<String> currentVersion() async => (await PackageInfo.fromPlatform()).version;

/// Latest published release with an APK, or null when there is none. Throws on network errors.
Future<ReleaseInfo?> fetchLatest() async {
  final r = await http.get(Uri.parse(_api), headers: {'Accept': 'application/vnd.github+json'}).timeout(const Duration(seconds: 15));
  if (r.statusCode == 404) return null;
  if (r.statusCode != 200) throw Exception('Update server answered ${r.statusCode}');
  final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
  final assets = (j['assets'] as List?) ?? [];
  for (final a in assets) {
    final name = (a['name'] ?? '') as String;
    final url = (a['browser_download_url'] ?? '') as String;
    if (name.endsWith('.apk') && url.startsWith('https://github.com/Abanoub-Nassif/lumina-photo-editor/')) {
      final digest = ((a['digest'] ?? '') as String).toLowerCase();
      final hash = digest.startsWith('sha256:') ? digest.substring(7) : '';
      return ReleaseInfo((j['tag_name'] ?? '') as String, (j['body'] ?? '') as String, url, (a['size'] ?? 0) as int, hash);
    }
  }
  return null;
}

/// Quiet check used at app start. Returns the new version string or null.
Future<String?> quietCheck() async {
  try {
    final cur = await currentVersion();
    final rel = await fetchLatest();
    if (rel != null && isNewer(rel.version, cur)) return rel.version;
  } catch (_) {}
  return null;
}

enum _St { checking, upToDate, available, downloading, ready, error }

class UpdatePage extends StatefulWidget {
  final String? fakeLatest; // web demo only
  const UpdatePage({super.key, this.fakeLatest});
  @override
  State<UpdatePage> createState() => _UpdatePageState();
}

class _UpdatePageState extends State<UpdatePage> {
  _St st = _St.checking;
  String cur = '';
  ReleaseInfo? rel;
  String err = '';
  double progress = 0;
  String? apkPath;
  http.Client? _client;
  bool _cancelled = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    _cancelled = true;
    _client?.close();
    super.dispose();
  }

  Future<File> _target(ReleaseInfo r) async {
    final dir = await getApplicationSupportDirectory();
    final keep = 'lumina-${r.version}.apk';
    try {
      await for (final e in dir.list()) {
        final name = e.path.split('/').last;
        if (e is File && name.startsWith('lumina-') && (name.endsWith('.apk') || name.endsWith('.part')) && name != keep) {
          await e.delete();
        }
      }
    } catch (_) {}
    return File('${dir.path}/$keep');
  }

  Future<bool> _verified(File f, ReleaseInfo r) async {
    if (r.sha256.length != 64 || r.size <= 0) return false;
    if (await f.length() != r.size) return false;
    final d = await sha256.bind(f.openRead()).first;
    return d.toString() == r.sha256;
  }

  Future<void> _check() async {
    setState(() => st = _St.checking);
    try {
      cur = await currentVersion();
      var r = await fetchLatest();
      if (widget.fakeLatest != null && kIsWeb) {
        r = ReleaseInfo('v${widget.fakeLatest}', 'Faster previews, new presets and fixes.', r?.url ?? '', 50171024, r?.sha256 ?? '');
      }
      if (!mounted) return;
      if (r == null || !isNewer(r.version, cur)) {
        setState(() {
          rel = r;
          st = _St.upToDate;
        });
        return;
      }
      rel = r;
      if (!kIsWeb) {
        final f = await _target(r);
        if (await f.exists() && await _verified(f, r)) {
          apkPath = f.path;
          if (mounted) setState(() => st = _St.ready);
          return;
        }
      }
      if (!kIsWeb && (r.sha256.length != 64 || r.size <= 0)) {
        if (mounted) {
          setState(() {
            err = 'This update cannot be verified, so it was not offered. Try again later.';
            st = _St.error;
          });
        }
        return;
      }
      if (mounted) setState(() => st = _St.available);
    } catch (e) {
      if (mounted) {
        setState(() {
          err = 'Could not check for updates. Check your internet connection and try again.';
          st = _St.error;
        });
      }
    }
  }

  Future<void> _download() async {
    final r = rel;
    if (r == null || kIsWeb) return;
    setState(() {
      st = _St.downloading;
      progress = 0;
    });
    final f = await _target(r);
    final part = File('${f.path}.part');
    _client = http.Client();
    try {
      final resp = await _client!.send(http.Request('GET', Uri.parse(r.url))).timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200) throw Exception('status ${resp.statusCode}');
      final total = resp.contentLength ?? r.size;
      var got = 0;
      final sink = part.openWrite();
      try {
        await for (final chunk in resp.stream.timeout(const Duration(seconds: 30))) {
          sink.add(chunk);
          got += chunk.length;
          if (got > r.size) throw Exception('too large');
          if (mounted && total > 0) setState(() => progress = got / total);
        }
      } finally {
        await sink.close();
      }
      if (got != r.size || !await _verified(part, r)) {
        await part.delete();
        throw Exception('verification failed');
      }
      if (await f.exists()) await f.delete();
      await part.rename(f.path);
      apkPath = f.path;
      if (mounted) setState(() => st = _St.ready);
    } catch (e) {
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      if (!_cancelled && mounted) {
        setState(() {
          err = 'The download did not finish. Check your internet connection and try again.';
          st = _St.error;
        });
      }
    } finally {
      _client?.close();
      _client = null;
    }
  }

  Future<void> _install() async {
    final p = apkPath;
    final r = rel;
    if (p == null || r == null) return;
    if (!await _verified(File(p), r)) {
      if (mounted) {
        setState(() {
          err = 'The downloaded file did not pass the safety check. Download it again.';
          st = _St.error;
        });
      }
      return;
    }
    final res = await OpenFilex.open(p, type: 'application/vnd.android.package-archive');
    if (!mounted) return;
    if (res.type != ResultType.done) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(res.type == ResultType.permissionDenied
            ? 'Allow Lumina to install apps in Settings, then tap Install again'
            : 'Could not open the installer: ${res.message}'),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('App update')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        Center(
          child: Container(
            width: 84, height: 84,
            decoration: BoxDecoration(color: C.panel, borderRadius: BorderRadius.circular(20)),
            child: const Icon(Icons.auto_awesome, size: 42, color: C.accent),
          ),
        ),
        const SizedBox(height: 16),
        const Center(child: Text('Lumina', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600))),
        const SizedBox(height: 4),
        Center(child: Text(cur.isEmpty ? '' : 'Installed version $cur', style: const TextStyle(color: C.text2))),
        const SizedBox(height: 28),
        ..._body(),
      ]),
    );
  }

  List<Widget> _body() {
    switch (st) {
      case _St.checking:
        return const [Center(child: CircularProgressIndicator()), SizedBox(height: 12), Center(child: Text('Checking for updates...', style: TextStyle(color: C.text2)))];
      case _St.upToDate:
        return [
          const Icon(Icons.check_circle_outline, size: 44, color: C.accent),
          const SizedBox(height: 10),
          const Center(child: Text('You have the latest version', style: TextStyle(fontSize: 16))),
          const SizedBox(height: 20),
          OutlinedButton(onPressed: _check, child: const Text('Check again')),
        ];
      case _St.available:
        return [..._info(), const SizedBox(height: 20), FilledButton(onPressed: kIsWeb ? null : _download, child: Text(kIsWeb ? 'Updates install on Android' : 'Download update'))];
      case _St.downloading:
        return [
          ..._info(),
          const SizedBox(height: 20),
          LinearProgressIndicator(value: progress > 0 ? progress : null, minHeight: 6, borderRadius: BorderRadius.circular(3)),
          const SizedBox(height: 8),
          Center(child: Text('Downloading ${(progress * 100).toStringAsFixed(0)}%', style: const TextStyle(color: C.text2))),
        ];
      case _St.ready:
        return [..._info(), const SizedBox(height: 20), FilledButton(onPressed: _install, child: const Text('Install now'))];
      case _St.error:
        return [
          const Icon(Icons.error_outline, size: 44, color: C.danger),
          const SizedBox(height: 10),
          Center(child: Text(err, textAlign: TextAlign.center, style: const TextStyle(color: C.text2))),
          const SizedBox(height: 20),
          OutlinedButton(onPressed: _check, child: const Text('Try again')),
        ];
    }
  }

  List<Widget> _info() {
    final r = rel!;
    return [
      Center(child: Text('Version ${r.version} is available', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500))),
      if (r.size > 0) Center(child: Text('${(r.size / 1048576).toStringAsFixed(1)} MB', style: const TextStyle(color: C.text2, fontSize: 12))),
      if (r.notes.trim().isNotEmpty) ...[
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: C.panel, borderRadius: BorderRadius.circular(8)),
          child: Text(r.notes.trim().length > 600 ? r.notes.trim().substring(0, 600) : r.notes.trim(), style: const TextStyle(fontSize: 13, color: C.text2)),
        ),
      ],
    ];
  }
}
