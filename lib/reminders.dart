import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import 'store.dart';

/// Кнопка «Принято» в уведомлении, когда приложение закрыто.
@pragma('vm:entry-point')
Future<void> onBackgroundAction(NotificationResponse r) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  final day = r.payload;
  if (r.actionId != Reminders.takeAction || day == null) return;
  final store = await Store.open();
  store.setTaken(day, true);
  await Reminders(store).reschedule();
}

/// Напоминания. На телефонах и маке их заранее получает сама система, поэтому
/// они приходят без интернета и при закрытом приложении. На Windows и Linux
/// показываются, пока приложение запущено.
class Reminders {
  Reminders(this.store);

  static const takeAction = 'take';
  static const _daysAhead = 30; // iOS хранит не больше 64 уведомлений
  static const _repeatAfter = Duration(hours: 1);

  final Store store;
  final _plugin = FlutterLocalNotificationsPlugin();
  Future<void> _queue = Future.value();
  DateTime _lastTick = DateTime.now();

  static bool get _systemScheduled => !Platform.isWindows && !Platform.isLinux;

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'pill',
      'Напоминание о таблетке',
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.reminder,
      icon: 'ic_pill',
      actions: [
        AndroidNotificationAction(
          takeAction,
          'Принято',
          cancelNotification: true,
        ),
      ],
    ),
    iOS: DarwinNotificationDetails(categoryIdentifier: 'pill'),
    macOS: DarwinNotificationDetails(categoryIdentifier: 'pill'),
    linux: LinuxNotificationDetails(
      actions: [LinuxNotificationAction(key: takeAction, label: 'Принято')],
    ),
    windows: WindowsNotificationDetails(),
  );

  Future<void> init() async {
    final darwin = DarwinInitializationSettings(
      notificationCategories: [
        DarwinNotificationCategory(
          'pill',
          actions: [DarwinNotificationAction.plain(takeAction, 'Принято')],
        ),
      ],
    );
    await _plugin.initialize(
      settings: InitializationSettings(
        android: const AndroidInitializationSettings('ic_pill'),
        iOS: darwin,
        macOS: darwin,
        linux: const LinuxInitializationSettings(defaultActionName: 'Открыть'),
        windows: const WindowsInitializationSettings(
          appName: 'Таблетка',
          appUserModelId: 'io.github.grokki91.reminder',
          guid: '6f0d1c1e-6a53-4f0b-9f43-0d0a5b7c2a91',
        ),
      ),
      onDidReceiveNotificationResponse: (r) {
        final day = r.payload;
        if (r.actionId == takeAction && day != null) store.setTaken(day, true);
      },
      onDidReceiveBackgroundNotificationResponse: onBackgroundAction,
    );
    await _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.requestNotificationsPermission();
  }

  /// Моменты напоминаний за день: основное и одно повторное через час.
  List<DateTime> _times(DateTime d) {
    final first = DateTime(d.year, d.month, d.day, 0, store.minutes);
    return [first, first.add(_repeatAfter)];
  }

  int _id(DateTime d, int n) =>
      DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/
          Duration.millisecondsPerDay *
          2 +
      n;

  String _body(int n) => n == 0 ? 'Пора принять' : 'Сегодня ещё не отмечена';

  Future<void> reschedule() => _queue = _queue
      .then((_) => _reschedule())
      .catchError((Object e) => debugPrint('Напоминания: $e'));

  Future<void> _reschedule() async {
    final now = DateTime.now();
    if (store.isTaken(now)) {
      for (var n = 0; n < 2; n++) {
        await _plugin.cancel(id: _id(now, n));
      }
    }
    if (!_systemScheduled) return;
    await _plugin.cancelAllPendingNotifications();
    if (!store.remind) return;
    // Со вчера: повтор позднего напоминания может прийтись на после полуночи.
    for (var i = -1; i < _daysAhead - 1; i++) {
      final d = DateTime(now.year, now.month, now.day + i);
      if (store.isTaken(d)) continue;
      final times = _times(d);
      for (var n = 0; n < times.length; n++) {
        if (!times[n].isAfter(now)) continue;
        await _plugin.zonedSchedule(
          id: _id(d, n),
          title: store.name,
          body: _body(n),
          payload: dayKey(d),
          scheduledDate: tz.TZDateTime.from(times[n], tz.UTC),
          notificationDetails: _details,
          androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        );
      }
    }
  }

  /// Вызывается по таймеру; нужен только там, где система сама не планирует.
  Future<void> tick() async {
    final from = _lastTick;
    final now = _lastTick = DateTime.now();
    if (_systemScheduled || !store.remind) return;
    for (final d in [DateTime(now.year, now.month, now.day - 1), now]) {
      if (store.isTaken(d)) continue;
      final times = _times(d);
      for (var n = 0; n < times.length; n++) {
        if (times[n].isAfter(from) && !times[n].isAfter(now)) {
          try {
            await _plugin.show(
              id: _id(d, n),
              title: store.name,
              body: _body(n),
              payload: dayKey(d),
              notificationDetails: _details,
            );
          } catch (e) {
            debugPrint('Напоминания: $e');
          }
        }
      }
    }
  }
}
