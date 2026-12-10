#!/usr/bin/env bash
# Сообщение в Telegram о выкатке (deploy-prod.yml; для dev - тот же скрипт с DEV).
#
#   bash scripts/ci/notify-telegram.sh PROD success
#   bash scripts/ci/notify-telegram.sh DEV failure
#
# Данные - из переменных окружения:
#   BRANCH    - имя влитой ветки: из него ключ задачи (IHAMKOR-1814-fix).
#               Полного ключа нет - строки «Задача» нет.
#   COMMIT    - полный хеш выкаченного коммита (обязательно)
#   PR_NUMBER - номер PR, если выкатка после мёрджа PR (кнопкой - пусто)
#   ACTOR     - кто выкатил
#   NODEV     - yes: изменений не было на dev
#   REPO, RUN_URL, JIRA_URL, JIRA_PROJECT (по умолчанию IHAMKOR)
#   TELEGRAM_BOT_TOKEN, TELEGRAM_CHAT_ID - секреты; пусто - только печать в лог.
set -euo pipefail

ENV_NAME="${1:?PROD или DEV}"
STATUS="${2:?success или failure}"
JIRA_PROJECT="${JIRA_PROJECT:-IHAMKOR}"
COMMIT="${COMMIT:?COMMIT - хеш выкаченного коммита}"

esc() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' <<<"$1"; }

if [ "$STATUS" = "success" ]; then
  msg="🟢 <b>$ENV_NAME: выкачено успешно</b>"
else
  msg="🔴 <b>$ENV_NAME: ошибка</b>"
fi

if [ "${NODEV:-}" = "yes" ]; then
  msg+=$'\n'"⚠️ Этой задачи нет на dev"
fi

key=$(grep -oiE "$JIRA_PROJECT-[0-9]+" <<<"${BRANCH:-}" | head -1 | tr '[:lower:]' '[:upper:]' || true)
if [ -n "$key" ]; then
  if [ -n "${JIRA_URL:-}" ]; then
    msg+=$'\n'"Задача: <a href=\"${JIRA_URL%/}/jira/browse/$key\">$key</a>"
  else
    msg+=$'\n'"Задача: $key"
  fi
fi

# PR - если выкатка после мёрджа PR; коммит - всегда
if [ -n "${PR_NUMBER:-}" ]; then
  msg+=$'\n'"PR: <a href=\"https://github.com/$REPO/pull/$PR_NUMBER\">#$PR_NUMBER</a>"
fi
msg+=$'\n'"Коммит: <a href=\"https://github.com/$REPO/commit/$COMMIT\">${COMMIT:0:7}</a>"

msg+=$'\n'"Кто: $(esc "${ACTOR:-?}")"

if [ "$STATUS" != "success" ] && [ -n "${RUN_URL:-}" ]; then
  msg+=$'\n'"Лог: $RUN_URL"
fi

echo "$msg"

if [ -z "${TELEGRAM_BOT_TOKEN:-}" ] || [ -z "${TELEGRAM_CHAT_ID:-}" ]; then
  echo "TELEGRAM_BOT_TOKEN / TELEGRAM_CHAT_ID не заданы - сообщение не отправлено."
  exit 0
fi

# Токен - в URL запроса, поэтому вывод curl не печатаем
curl -sS -o /dev/null --fail-with-body \
  "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
  --data-urlencode "chat_id=${TELEGRAM_CHAT_ID}" \
  --data-urlencode "text=${msg}" \
  --data-urlencode "parse_mode=HTML" \
  --data-urlencode "disable_web_page_preview=true" \
  || echo "::warning::Не удалось отправить сообщение в Telegram"
