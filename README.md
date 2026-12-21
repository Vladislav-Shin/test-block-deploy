# test-block-deploy

Защита прода «сначала dev»: в `main` попадает только то, что проверено на `dev`.
Проверка не запрещает слияние, а сигналит: красный PR можно влить на свой риск,
тогда в PR и в Telegram уходит уведомление, кто влил мимо dev.

- Как устроено, что проверено, ограничения и перенос в боевой проект: [HANDOFF.md](HANDOFF.md)
- Проверка PR в прод: `.github/workflows/prod-pr-guard.yml`
- Индекс для поиска squash: `.github/workflows/dev-patch-index.yml`
- Выкатка и уведомления: `.github/workflows/deploy-prod.yml`, `scripts/ci/`
- Защита от ИИ-агента (хук и запреты): `.claude/`

Нужны переменные репозитория `JIRA_URL`, `JIRA_PROJECT`, `PROD_DEPLOYERS` и секреты
`TELEGRAM_BOT_TOKEN`, `TELEGRAM_CHAT_ID` (значения хранить только в настройках GitHub).
