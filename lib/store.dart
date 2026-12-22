import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Отметка за один день. [taken] — когда принята (мс), null — отметка снята.
class Day {
  const Day(this.taken, this.at);
  final int? taken;

  /// Время последней правки: при слиянии побеждает более поздняя.
  final int at;
}

String dayKey(DateTime d) =>
    '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

/// Все данные приложения: один JSON-файл на устройстве.
class Store extends ChangeNotifier {
  Store(this.file) {
    reload();
    if (code.isEmpty) {
      code = _newCode();
      save();
    }
  }

  static Future<Store> open() async {
    final dir = await getApplicationSupportDirectory();
    return Store(File('${dir.path}/data.json'));
  }

  final File file;

  // Общее для всех устройств.
  String name = 'Таблетка';
  int minutes = 9 * 60;
  bool remind = true;
  int _settingsAt = 0;
  Map<String, Day> days = {};

  // Только для этого устройства.
  bool network = true;
  bool paired = false;
  int? lastSync;
  String code = '';

  bool isTaken(DateTime d) => days[dayKey(d)]?.taken != null;

  void setTaken(String key, bool taken) {
    final old = days[key];
    if ((old?.taken != null) == taken) return;
    days[key] = Day(
      taken ? DateTime.now().millisecondsSinceEpoch : null,
      _stamp(old?.at ?? 0),
    );
    save();
  }

  void setSettings({String? name, int? minutes, bool? remind}) {
    this.name = name ?? this.name;
    this.minutes = minutes ?? this.minutes;
    this.remind = remind ?? this.remind;
    _settingsAt = _stamp(_settingsAt);
    save();
  }

  /// Новая правка всегда новее той, что видна, даже если часы отстают.
  int _stamp(int previous) =>
      max(DateTime.now().millisecondsSinceEpoch, previous + 1);

  Map<String, dynamic> shared() => {
    'name': name,
    'minutes': minutes,
    'remind': remind,
    'settingsAt': _settingsAt,
    'days': {
      for (final e in days.entries) e.key: [e.value.taken, e.value.at],
    },
  };

  void _merge(Map<String, dynamic> j) {
    // Сначала разбираем целиком, чтобы битые данные не применились наполовину.
    final incoming = (j['days'] as Map).map(
      (k, v) => MapEntry(k as String, Day(v[0] as int?, v[1] as int)),
    );
    final n = j['name'] as String;
    final m = j['minutes'] as int;
    final r = j['remind'] as bool;
    final at = j['settingsAt'] as int;

    if (at > _settingsAt) {
      name = n;
      minutes = m;
      remind = r;
      _settingsAt = at;
    }
    incoming.forEach((k, v) {
      if (v.at > (days[k]?.at ?? -1)) days[k] = v;
    });
  }

  void mergeRemote(Map<String, dynamic> j) {
    _merge(j);
    paired = true;
    lastSync = DateTime.now().millisecondsSinceEpoch;
    save();
  }

  Map<String, dynamic>? _read() {
    if (!file.existsSync()) return null;
    try {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    } on FormatException {
      file.copySync('${file.path}.bad');
      return null;
    }
  }

  /// Подхватывает то, что записала кнопка «Принято» в уведомлении.
  void reload() {
    final j = _read();
    if (j == null) return;
    _merge(j);
    network = j['network'] as bool;
    paired = j['paired'] as bool;
    lastSync = j['lastSync'] as int?;
    code = j['code'] as String;
    notifyListeners();
  }

  void save() {
    final onDisk = _read();
    if (onDisk != null) _merge(onDisk);
    final tmp = File('${file.path}.$pid.tmp');
    tmp.parent.createSync(recursive: true);
    tmp.writeAsStringSync(
      jsonEncode({
        ...shared(),
        'network': network,
        'paired': paired,
        'lastSync': lastSync,
        'code': code,
      }),
      flush: true,
    );
    tmp.renameSync(file.path);
    notifyListeners();
  }

  // Без похожих символов: 0/O, 1/I/L.
  static const alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

  static String _newCode() {
    final r = Random.secure();
    return List.generate(8, (_) => alphabet[r.nextInt(alphabet.length)]).join();
  }
}
