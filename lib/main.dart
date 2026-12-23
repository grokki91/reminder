import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'reminders.dart';
import 'store.dart';
import 'sync.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(App(await Store.open()));
}

const _months = [
  'января', 'февраля', 'марта', 'апреля', 'мая', 'июня', 'июля', //
  'августа', 'сентября', 'октября', 'ноября', 'декабря',
];
const _weekdays = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];

String _two(int n) => '$n'.padLeft(2, '0');
String _hhmm(int minutes) => '${_two(minutes ~/ 60)}:${_two(minutes % 60)}';
String _date(DateTime d) => '${d.day} ${_months[d.month - 1]}';

class App extends StatelessWidget {
  const App(this.store, {super.key});
  final Store store;

  ThemeData _theme(Brightness b) => ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xFF3E8E7E),
      brightness: b,
    ),
  );

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Таблетка',
    debugShowCheckedModeBanner: false,
    theme: _theme(Brightness.light),
    darkTheme: _theme(Brightness.dark),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
      child: child!,
    ),
    home: Home(store),
  );
}

class Home extends StatefulWidget {
  const Home(this.store, {super.key});
  final Store store;

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  late final store = widget.store;
  late final reminders = Reminders(store);
  late final sync = Sync(store);
  late final Timer _timer;
  bool _syncing = false;
  bool _active = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    store.addListener(_changed);
    _timer = Timer.periodic(const Duration(seconds: 15), (_) {
      reminders.tick();
      store.reload(); // заодно экран сам перейдёт на новый день
    });
    _applyNetwork();
    reminders
        .init()
        .catchError((Object e) => debugPrint('Напоминания: $e'))
        .then((_) => reminders.reschedule());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    store.removeListener(_changed);
    _timer.cancel();
    sync.stop();
    super.dispose();
  }

  String? _scheduledFor;

  void _changed() {
    if (!mounted) return;
    setState(() {});
    // Пересчитываем напоминания, только если изменилось что-то важное для них.
    final now = DateTime.now();
    final key = [
      store.name,
      store.minutes,
      store.remind,
      for (var i = -1; i < 2; i++)
        store.isTaken(DateTime(now.year, now.month, now.day + i)),
      dayKey(now),
    ].join('|');
    if (key == _scheduledFor) return;
    _scheduledFor = key;
    reminders.reschedule();
  }

  void _applyNetwork() => store.network && _active ? sync.start() : sync.stop();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _active = true;
      store.reload();
      reminders.reschedule();
      _applyNetwork();
    } else if (state == AppLifecycleState.paused &&
        (Platform.isAndroid || Platform.isIOS)) {
      _active = false;
      _applyNetwork();
    }
  }

  void _say(String text, {SnackBarAction? action}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          action: action,
          persist: false,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  void _tapToday() {
    final key = dayKey(DateTime.now());
    if (store.days[key]?.taken == null) {
      HapticFeedback.mediumImpact();
      store.setTaken(key, true);
    } else {
      // Случайное второе нажатие не должно снимать отметку.
      _say(
        'Сегодня уже принята',
        action: SnackBarAction(
          label: 'Снять отметку',
          onPressed: () => store.setTaken(key, false),
        ),
      );
    }
  }

  void _tapDay(DateTime d) {
    final taken = store.isTaken(d);
    _say(
      '${_date(d)}: ${taken ? 'принята' : 'не отмечена'}',
      action: SnackBarAction(
        label: taken ? 'Снять отметку' : 'Отметить',
        onPressed: () => store.setTaken(dayKey(d), !taken),
      ),
    );
  }

  Future<void> _sync() async {
    if (!store.paired) {
      final go = await _sheet<bool>(PairSheet(store));
      if (go != true) return;
    }
    if (!mounted || _syncing) return;
    setState(() => _syncing = true);
    final result = await sync.run();
    if (!mounted) return;
    setState(() => _syncing = false);
    _say(switch (result) {
      SyncResult.ok => 'Готово, всё синхронизировано',
      SyncResult.notFound => 'Никого не видно. Откройте приложение на другом устройстве в той же сети Wi‑Fi',
      SyncResult.wrongCode =>
        'Рядом есть устройство с другим кодом. Код можно сменить в настройках',
      SyncResult.noNetwork => 'Нет подключения к Wi‑Fi',
    });
  }

  Future<T?> _sheet<T>(Widget child) => showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => child,
  );

  Future<void> _settings() async {
    final change = await _sheet<bool>(SettingsSheet(store, _applyNetwork));
    if (change == true && mounted) {
      final go = await _sheet<bool>(PairSheet(store));
      if (go == true) await _sync();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final now = DateTime.now();
    final at = store.days[dayKey(now)]?.taken;
    final taken = at != null;
    final time = taken ? DateTime.fromMillisecondsSinceEpoch(at) : now;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              child: Column(
                children: [
                  Row(
                    children: [
                      const SizedBox(width: 48),
                      Expanded(
                        child: Text(
                          _date(now),
                          textAlign: TextAlign.center,
                          style: t.titleMedium?.copyWith(
                            color: c.onSurfaceVariant,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Настройки',
                        onPressed: _settings,
                        icon: const Icon(Icons.tune),
                      ),
                    ],
                  ),
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: _button(c, t, taken, time),
                    ),
                  ),
                  _week(c, t, now),
                  const SizedBox(height: 24),
                  SizedBox(
                    height: 48,
                    child: store.network
                        ? TextButton.icon(
                            onPressed: _syncing ? null : _sync,
                            icon: _syncing
                                ? const SizedBox.square(
                                    dimension: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.sync),
                            label: Text(
                              _syncing ? 'Ищу устройства…' : 'Синхронизировать',
                            ),
                          )
                        : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _button(ColorScheme c, TextTheme t, bool taken, DateTime time) {
    final fg = taken ? c.onPrimary : c.primary;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Semantics(
        button: true,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
          width: 264,
          height: 264,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: taken
                ? c.primary
                : c.primaryContainer.withValues(alpha: .35),
            border: Border.all(color: c.primary, width: 3),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: _tapToday,
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      taken ? Icons.check_rounded : Icons.medication_outlined,
                      size: 72,
                      color: fg,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      store.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: t.titleLarge?.copyWith(color: fg),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      taken
                          ? 'Принята в ${_hhmm(time.hour * 60 + time.minute)}'
                          : 'Ещё не принята',
                      style: t.bodyLarge?.copyWith(color: fg),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _week(ColorScheme c, TextTheme t, DateTime now) => Row(
    children: [
      for (var i = 6; i >= 0; i--)
        Expanded(
          child: () {
            final d = DateTime(now.year, now.month, now.day - i);
            final taken = store.isTaken(d);
            return Semantics(
              label: '${_date(d)}, ${taken ? 'принята' : 'не отмечена'}',
              button: true,
              excludeSemantics: true,
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => i == 0 ? _tapToday() : _tapDay(d),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    children: [
                      Text(
                        _weekdays[d.weekday - 1],
                        style: t.labelMedium?.copyWith(
                          color: i == 0 ? c.primary : c.onSurfaceVariant,
                          fontWeight: i == 0 ? FontWeight.bold : null,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: taken ? c.primary : null,
                          border: Border.all(
                            color: taken || i == 0
                                ? c.primary
                                : c.outlineVariant,
                            width: 2,
                          ),
                        ),
                        child: taken
                            ? Icon(Icons.check, size: 16, color: c.onPrimary)
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
            );
          }(),
        ),
    ],
  );
}

class SettingsSheet extends StatefulWidget {
  const SettingsSheet(this.store, this.onNetwork, {super.key});
  final Store store;
  final VoidCallback onNetwork;

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  late final store = widget.store;
  late final _name = TextEditingController(text: store.name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickTime() async {
    final v = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: store.minutes ~/ 60,
        minute: store.minutes % 60,
      ),
      helpText: 'Когда напоминать',
      cancelText: 'Отмена',
      confirmText: 'Готово',
      hourLabelText: 'Часы',
      minuteLabelText: 'Минуты',
    );
    if (v != null) store.setSettings(minutes: v.hour * 60 + v.minute);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) => _SheetBody(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(
            controller: _name,
            maxLength: 40,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Название',
              border: OutlineInputBorder(),
              counterText: '',
            ),
            onChanged: (v) {
              if (v.trim().isNotEmpty) store.setSettings(name: v.trim());
            },
          ),
        ),
        SwitchListTile(
          title: const Text('Напоминать каждый день'),
          subtitle: const Text('И ещё раз через час, если не отмечено'),
          value: store.remind,
          onChanged: (v) => store.setSettings(remind: v),
        ),
        ListTile(
          enabled: store.remind,
          title: const Text('Время'),
          trailing: Text(
            _hhmm(store.minutes),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          onTap: _pickTime,
        ),
        const Divider(),
        SwitchListTile(
          title: const Text('Синхронизация по Wi‑Fi'),
          subtitle: const Text(
            'Только между вашими устройствами. Если выключить, приложение не пользуется сетью',
          ),
          value: store.network,
          onChanged: (v) {
            store.network = v;
            store.save();
            widget.onNetwork();
          },
        ),
        if (store.network)
          ListTile(
            title: const Text('Подключить устройство'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.pop(context, true),
          ),
      ],
    ),
  );
}

/// Один раз связывает устройства общим кодом.
class PairSheet extends StatefulWidget {
  const PairSheet(this.store, {super.key});
  final Store store;

  @override
  State<PairSheet> createState() => _PairSheetState();
}

class _PairSheetState extends State<PairSheet> {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  String get _typed =>
      _code.text.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
  bool get _valid =>
      _typed.length == 8 && _typed.split('').every(Store.alphabet.contains);

  void _go() {
    if (!_valid) return;
    widget.store.code = _typed;
    widget.store.paired = true;
    widget.store.save();
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final code = widget.store.code;
    return _SheetBody(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Подключить устройство', style: t.titleLarge),
              const SizedBox(height: 8),
              const Text(
                'Это нужно один раз. Откройте приложение на обоих устройствах '
                'в одной сети Wi‑Fi и введите на одном из них код другого.',
              ),
              const SizedBox(height: 20),
              Text('Код этого устройства', style: t.labelLarge),
              const SizedBox(height: 4),
              SelectableText(
                '${code.substring(0, 4)}-${code.substring(4)}',
                style: t.headlineMedium?.copyWith(letterSpacing: 3),
              ),
              const SizedBox(height: 20),
              TextField(
                controller: _code,
                autocorrect: false,
                enableSuggestions: false,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: 'Код другого устройства',
                  border: const OutlineInputBorder(),
                  errorText: _typed.length >= 8 && !_valid
                      ? 'Проверьте код: 8 латинских букв и цифр'
                      : null,
                ),
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _go(),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _valid ? _go : null,
                child: const Text('Подключить'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SheetBody extends StatelessWidget {
  const _SheetBody({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    // Отступ снаружи прокрутки: содержимое не заходит ни под системные
    // кнопки, ни под клавиатуру.
    padding: EdgeInsets.only(
      bottom:
          MediaQuery.paddingOf(context).bottom +
          MediaQuery.viewInsetsOf(context).bottom,
    ),
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
      child: Column(mainAxisSize: MainAxisSize.min, children: children),
    ),
  );
}
