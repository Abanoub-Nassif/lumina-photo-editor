import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:lumina/models.dart';
import 'package:lumina/update.dart';

void main() {
  test('preset round trip', () {
    const p = Preset('My look', {'contrast': 20, 'temp': -5, 'hsl2s': 30});
    final back = Preset.parseShared(jsonEncode(p.toJson()), 'x');
    expect(back, isNotNull);
    expect(back!.name, 'My look');
    expect(back.v['contrast'], 20);
    expect(back.v['hsl2s'], 30);
  });
  test('preset import rejects junk and strips unsafe keys', () {
    expect(Preset.parseShared('not json', 'x'), isNull);
    expect(Preset.parseShared('{"a":1}', 'x'), isNull);
    expect(Preset.parseShared('{"lumina_preset":1,"name":"n","v":{}}', 'x'), isNull);
    final p = Preset.parseShared('{"lumina_preset":1,"name":"n","v":{"contrast":9999,"cropL":0.5,"rot":1,"evil":3,"exposure":"x"}}', 'x')!;
    expect(p.v.keys.toList(), ['contrast']);
    expect(p.v['contrast'], 100);
  });
  test('version compare', () {
    expect(isNewer('1.1.0', '1.0.0'), true);
    expect(isNewer('1.0.0', '1.0.0'), false);
    expect(isNewer('1.0.10', '1.0.9'), true);
    expect(isNewer('0.9.9', '1.0.0'), false);
  });
}
