#!/usr/bin/env bash
# Отчёт «что уедет в прод» для PR в main (воркфлоу prod-pr-guard.yml).
# Можно запустить и локально: bash scripts/ci/prod-pr-contents.sh origin/main HEAD
#
# Печатает в stdout markdown:
#  - задачи (ключи IHAMKOR-XXXX) из сообщений всех коммитов PR;
#  - другие ветки, коммиты которых входят в PR (ветку Б создали от ветки А -
#    при мёрдже Б в прод уедет и А).
set -euo pipefail
export LC_ALL=C.UTF-8 # обрезка описаний по символам, а не по байтам

BASE="${1:?base ref, например origin/main}"
HEAD="${2:?head ref, например HEAD}"
HEAD_BRANCH="${3:-}"

commits=$(git rev-list "$HEAD" "^$BASE")
total=$(printf '%s\n' "$commits" | grep -c . || true)

echo "## Что уедет в прод"
echo
echo "Коммитов в PR: **$total**."
echo

echo "### Задачи"
echo
tasks=$(git log --format='%B' "$HEAD" "^$BASE" | grep -oE 'IHAMKOR-[0-9]+' | sort -u -t- -k2,2n || true)
if [ -z "$tasks" ]; then
  echo "_В сообщениях коммитов нет ключей задач IHAMKOR-XXXX._"
else
  messages=$(git log --format='%s%n%b' "$HEAD" "^$BASE")
  for key in $tasks; do
    # Описание - самая первая содержательная строка с этим ключом: без ключей
    # и номеров в начале, не короче двух слов (пропускаем «IHAMKOR-1 fix»)
    line=$(printf '%s\n' "$messages" | grep -E "$key\b" \
      | sed -E 's/^[-* ]*((IHAMKOR-)?[0-9]+[,:; ]*)+[-: ]*//' \
      | grep -m1 -E '\S+\s+\S+' || true)
    line="${line:0:100}"
    echo "- **$key** - ${line:-без описания}"
  done
fi
echo

echo "### Другие ветки внутри этого PR"
echo
found=0
tmp=$(mktemp)
printf '%s\n' "$commits" | sort > "$tmp"
while read -r ref; do
  name="${ref#origin/}"
  case "$name" in
    main | dev | HEAD | origin | deploy_* | dev-patch-index) continue ;;
  esac
  [ -n "$HEAD_BRANCH" ] && [ "$name" = "$HEAD_BRANCH" ] && continue
  theirs=$(git rev-list "$ref" "^$BASE" | sort)
  [ -z "$theirs" ] && continue
  common=$(comm -12 "$tmp" <(printf '%s\n' "$theirs") | grep -c . || true)
  [ "$common" -eq 0 ] && continue
  all=$(printf '%s\n' "$theirs" | grep -c .)
  if [ "$common" -eq "$all" ]; then
    echo "- \`$name\` - целиком ($all коммитов)"
  else
    echo "- \`$name\` - $common из $all коммитов"
  fi
  found=1
done < <(git for-each-ref --format='%(refname:short)' refs/remotes/origin | head -500)
rm -f "$tmp"

if [ "$found" -eq 0 ]; then
  echo "_Чужих неслитых веток в PR нет._"
else
  echo
  echo "> [!WARNING]"
  echo "> Эти ветки ещё не в main, но их коммиты входят в PR: после мёрджа они тоже уедут в прод."
  echo "> Если это не задумано - пересоберите ветку от main без них."
fi
