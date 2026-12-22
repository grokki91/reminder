#!/usr/bin/env bash
# Проверка на эмуляторе: напоминание приходит без сети при закрытом приложении,
# а кнопка «Принято» в уведомлении ставит отметку.
set -euo pipefail
app=io.github.grokki91.reminder
dir=/data/data/$app/files

adb root; sleep 3; adb wait-for-device
adb install -r "$1"
adb shell pm grant $app android.permission.POST_NOTIFICATIONS

now=$(adb shell date '+%H %M' | tr -d '\r'); read -r h m <<<"$now"
minutes=$(( (10#$h * 60 + 10#$m + 2) % 1440 ))
cat > data.json <<J
{"name":"TestPill","minutes":$minutes,"remind":true,"settingsAt":5,"days":{},"network":true,"paired":false,"lastSync":null,"code":"ABCDEFGH"}
J
owner=$(adb shell stat -c %u /data/data/$app | tr -d '\r')
adb shell mkdir -p $dir
adb push data.json $dir/data.json
adb shell "chown -R $owner:$owner $dir && restorecon -R $dir"

adb shell am start -W -n $app/.MainActivity
sleep 20
adb exec-out screencap -p > app.png
echo "Запланировано: $(adb shell dumpsys alarm | grep -c "$app.*ScheduledNotificationReceiver" || true)"
adb shell cmd connectivity airplane-mode enable
adb shell input keyevent HOME
sleep 3
adb shell am kill $app
sleep 1
if adb shell pidof $app; then echo "Приложение ещё в памяти"; exit 1; fi

for _ in $(seq 40); do
  adb shell dumpsys notification --noredact | grep -q TestPill && break
  sleep 5
done
adb shell dumpsys notification --noredact | grep -m1 TestPill
adb shell date

adb shell cmd statusbar expand-notifications
sleep 4
adb exec-out screencap -p > notification.png
adb shell uiautomator dump /sdcard/ui.xml
adb pull /sdcard/ui.xml ui.xml
read -r x y < <(python3 - <<'P'
import re
n = re.search(r'text="Принято"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', open('ui.xml', encoding='utf-8').read(), re.I)
a = list(map(int, n.groups()))
print((a[0] + a[2]) // 2, (a[1] + a[3]) // 2)
P
)
adb shell input tap "$x" "$y"
sleep 15
adb shell cat $dir/data.json | tee result.json
grep -Eq '"[0-9-]{10}":\[[0-9]+' result.json
echo "Напоминание и кнопка работают"
