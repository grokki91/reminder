#!/usr/bin/env bash
# Проверяет до сборки, что секреты подписи подходят друг к другу.
# Содержимое секретов не печатает: только контрольную сумму файла ключа.
set -euo pipefail
store=$1

echo "SHA-256 файла ключа: $(sha256sum "$store" | cut -d' ' -f1)"
echo "Сравните с выводом «sha256sum release.jks» у себя."

if keytool -list -keystore "$store" -alias reminder \
  -storepass:env ANDROID_KEYSTORE_PASSWORD >/dev/null 2>&1; then
  echo "Ключ и пароль подходят"
  exit
fi

password=${ANDROID_KEYSTORE_PASSWORD:-}
if [ -z "$password" ]; then
  why="ANDROID_KEYSTORE_PASSWORD пуст"
elif [ ${#password} -gt 200 ]; then
  why="в ANDROID_KEYSTORE_PASSWORD, похоже, вставлен сам ключ, а не пароль"
elif [[ $password =~ [[:space:]] ]]; then
  why="в ANDROID_KEYSTORE_PASSWORD есть пробел или перенос строки"
elif [ "$(head -c 1 "$store")" != 0 ]; then # PKCS12 начинается с байта 0x30
  why="ANDROID_KEYSTORE_BASE64 — не файл ключа"
else
  why="пароль не от этого файла ключа, или в нём нет ключа reminder"
fi
echo "::error::Подпись Android: $why"
exit 1
