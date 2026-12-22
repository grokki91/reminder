import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:reminder/store.dart';
import 'package:reminder/sync.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('reminder'));
  tearDown(() => dir.deleteSync(recursive: true));
  Store device(String n) => Store(File('${dir.path}/$n/data.json'));

  test('обмен в обе стороны, побеждает последняя правка', () async {
    final phone = device('phone'), laptop = device('laptop');
    laptop.code = phone.code;
    phone
      ..setSettings(name: 'Витамин D', minutes: 600)
      ..setTaken('2026-01-01', true);
    laptop.setTaken('2026-01-02', true);

    final server = Sync(phone, port: 47400);
    await server.start();
    final client = Sync(laptop, port: 47400);
    expect(await client.run(hosts: ['127.0.0.1']), SyncResult.ok);
    for (final s in [phone, laptop]) {
      expect(s.name, 'Витамин D');
      expect(s.minutes, 600);
      expect(s.days['2026-01-01']?.taken, isNotNull);
      expect(s.days['2026-01-02']?.taken, isNotNull);
    }

    // Снятая отметка не воскресает.
    laptop.setTaken('2026-01-01', false);
    expect(await client.run(hosts: ['127.0.0.1']), SyncResult.ok);
    expect(phone.days['2026-01-01']?.taken, isNull);

    await server.stop();
    expect(await client.run(hosts: ['127.0.0.1']), SyncResult.notFound);
  });

  test('с чужим кодом данные не отдаются и не меняются', () async {
    final a = device('a'), b = device('b');
    a.setTaken('2026-01-01', true);
    b.setTaken('2026-01-02', true);
    final server = Sync(a, port: 47401);
    await server.start();
    expect(
      await Sync(b, port: 47401).run(hosts: ['127.0.0.1']),
      SyncResult.wrongCode,
    );
    expect(a.days.keys, ['2026-01-01']);
    expect(b.days.keys, ['2026-01-02']);
    await server.stop();
  });

  test('отметка из уведомления не теряется, данные переживают перезапуск', () {
    final open = device('x');
    device('x').setTaken('2026-01-05', true); // второй процесс
    open.setTaken('2026-01-06', true);
    expect(device('x').days.keys, containsAll(['2026-01-05', '2026-01-06']));
  });
}
