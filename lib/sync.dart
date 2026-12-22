import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:cryptography/cryptography.dart';

import 'store.dart';

enum SyncResult { ok, notFound, wrongCode, noNetwork }

/// Синхронизация напрямую между устройствами в одной локальной сети.
///
/// Пока приложение открыто, оно слушает порт [port]. Кнопка обходит адреса
/// своей подсети и обменивается данными со всеми, у кого тот же код.
/// Всё зашифровано AES-GCM ключом, полученным из кода.
class Sync {
  Sync(this.store, {this.port = 47321});

  final Store store;
  final int port;
  ServerSocket? _server;
  bool _wanted = false;

  static final _aes = AesGcm.with256bits();
  static const _maxMessage = 4 * 1024 * 1024;

  String? _keyCode;
  Future<SecretKey>? _keyFuture;

  Future<SecretKey> _key() {
    if (_keyCode != store.code) {
      final code = _keyCode = store.code;
      _keyFuture = _derive(code);
    }
    return _keyFuture!;
  }

  static Future<SecretKey> _derive(String code) async => SecretKey(
    await Isolate.run(() async {
      final key =
          await Pbkdf2(
            macAlgorithm: Hmac.sha256(),
            iterations: 50000,
            bits: 256,
          ).deriveKeyFromPassword(
            password: code,
            nonce: utf8.encode('reminder-sync-v1'),
          );
      return key.extractBytes();
    }),
  );

  Future<void> start() async {
    _wanted = true;
    if (_server != null) return;
    try {
      final s = await ServerSocket.bind(InternetAddress.anyIPv4, port);
      if (!_wanted || _server != null) {
        await s.close();
        return;
      }
      _server = s;
      s.listen(_serve, onError: (_) {});
    } on SocketException {
      // Порт занят: принимать не сможем, но кнопка всё равно работает.
    }
  }

  Future<void> stop() async {
    _wanted = false;
    final s = _server;
    _server = null;
    await s?.close();
  }

  Future<void> _serve(Socket s) async {
    s.done.ignore();
    try {
      final box = base64.decode(await _readLine(s));
      try {
        store.mergeRemote(await _open(box, utf8.encode('request')));
      } on SecretBoxAuthenticationError {
        s.write('BAD\n');
        await s.flush();
        return;
      }
      // Ответ привязан к запросу, поэтому старый ответ не подсунуть.
      s.write('${base64.encode(await _seal(box.sublist(0, 12)))}\n');
      await s.flush();
    } catch (_) {
      // Чужое или оборванное соединение.
    } finally {
      s.destroy();
    }
  }

  /// [hosts] нужен только для проверки; обычно адреса берутся из подсети.
  Future<SyncResult> run({List<String>? hosts}) async {
    final targets = hosts ?? await _neighbours();
    if (targets.isEmpty) return SyncResult.noNetwork;
    await _key();

    final found = <String>[];
    var wrongCode = false;
    for (var i = 0; i < targets.length; i += 64) {
      await Future.wait(
        targets.skip(i).take(64).map((h) async {
          final ok = await _exchange(h);
          if (ok == true) found.add(h);
          if (ok == false) wrongCode = true;
        }),
      );
    }
    // Второй проход: первые устройства ещё не знают, что было у последних.
    if (found.length > 1) await Future.wait(found.map(_exchange));

    if (found.isNotEmpty) return SyncResult.ok;
    return wrongCode ? SyncResult.wrongCode : SyncResult.notFound;
  }

  /// true — обменялись, false — другой код, null — там никого нет.
  Future<bool?> _exchange(String host) async {
    Socket? s;
    try {
      s = await Socket.connect(
        host,
        port,
        timeout: const Duration(milliseconds: 900),
      );
      s.done.ignore();
      final box = await _seal(utf8.encode('request'));
      s.write('${base64.encode(box)}\n');
      final line = await _readLine(s);
      if (line == 'BAD') return false;
      store.mergeRemote(await _open(base64.decode(line), box.sublist(0, 12)));
      return true;
    } catch (_) {
      return null;
    } finally {
      s?.destroy();
    }
  }

  Future<List<int>> _seal(List<int> aad) async => (await _aes.encrypt(
    utf8.encode(jsonEncode(store.shared())),
    secretKey: await _key(),
    aad: aad,
  )).concatenation();

  Future<Map<String, dynamic>> _open(List<int> box, List<int> aad) async {
    final clear = await _aes.decrypt(
      SecretBox.fromConcatenation(box, nonceLength: 12, macLength: 16),
      secretKey: await _key(),
      aad: aad,
    );
    return jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
  }

  static Future<String> _readLine(Socket s) async {
    final bytes = <int>[];
    await for (final chunk in s.timeout(const Duration(seconds: 8))) {
      bytes.addAll(chunk);
      if (chunk.contains(10)) {
        return ascii.decode(bytes.sublist(0, bytes.indexOf(10)));
      }
      if (bytes.length > _maxMessage) break;
    }
    throw const FormatException('no message');
  }

  static Future<List<String>> _neighbours() async {
    final own = <String>{};
    final all = <String>{};
    for (final i in await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    )) {
      for (final a in i.addresses) {
        final b = a.rawAddress;
        final private =
            b[0] == 10 ||
            (b[0] == 172 && b[1] >= 16 && b[1] < 32) ||
            (b[0] == 192 && b[1] == 168);
        if (!private) continue;
        own.add(a.address);
        for (var n = 1; n < 255; n++) {
          all.add('${b[0]}.${b[1]}.${b[2]}.$n');
        }
      }
    }
    return all.difference(own).toList();
  }
}
