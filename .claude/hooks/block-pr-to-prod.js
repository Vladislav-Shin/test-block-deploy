// Хук Claude Code (PreToolUse): ИИ не создаёт PR в main/master и не
// перенаправляет туда существующий PR. PR в прод открывает только человек.
// PR в dev и другие ветки - не трогаем, это решает разработчик.
// Заодно: агенту нельзя git push в любой форме (как deny в settings.json,
// но и `git -C . push`, `git.exe push`) и нельзя заводить алиасы gh.
//
// Ловит: gh pr create/new/edit (как бы ни был вызван gh: gh.exe, полный путь,
// переменная), все значения --base (последнее у gh побеждает), переменные в
// base, переносы строк, обёртки bash -c / pwsh -Command / cmd /c / eval / iex;
// gh api / curl / Invoke-RestMethod к pulls и GraphQL; MCP-инструменты GitHub.
// Не ловит: команду, спрятанную в файл скрипта (.sh/.ps1/.js) - это страховка,
// не замок. Замок - у агента нет токена с правом записи в GitHub.
//
// Два исхода:
//  - спросить человека (ASK): Claude Code показывает окно «Allow Claude to run
//    this command?» (в приложении и в терминале), решает человек: Allow once или
//    Deny. Так сделано для git push, PR в main/master, gh pr merge, gh workflow run.
//  - заблокировать (код 2): то, что не нужно никому (gh alias set, слишком
//    глубокая вложенность) и любая ошибка самого хука (лучше лишний отказ,
//    чем пропуск).

const PROD = new Set(['main', 'master']);
const LITERAL = /^[A-Za-z0-9._\/-]+$/;

const normBranch = (b) =>
  b.trim().toLowerCase().replace(/^refs\/heads\//, '').replace(/^origin\//, '');

// Снять кавычки и экранирование: ma"in" -> main, ma\in -> main
const unq = (t) =>
  t.replace(/"((?:[^"\\]|\\.)*)"|'([^']*)'/g, (_, a, b) => (a ?? b)).replace(/[\\`^](.)/g, '$1');

// Слова команды с учётом кавычек; разделители | || && ; & и перевод строки - отдельно
function tokenize(s) {
  const re = /(?:[^\s"'|;&]+|"(?:[^"\\]|\\.)*"|'[^']*')+|\|\||&&|[|;&\n]/g;
  const out = [];
  let m;
  while ((m = re.exec(s))) out.push(m[0]);
  return out;
}

const isBin = (x, name) => new RegExp(`(^|[\\\\/])${name}(\\.exe)?$`, 'i').test(x);

// Одна простая команда (уже без разделителей), слова без кавычек
function checkSimple(t) {
  for (let i = 0; i < t.length; i++) {
    // git [глобальные флаги] push
    if (isBin(t[i], 'git') && t.slice(i + 1).includes('push')) {
      return 'ASK:git push: пушит человек. Разрешить этот push?';
    }
    // gh alias set/import: алиас потом спрячет "pr create"
    if (t[i] === 'alias' && /^(set|import)$/.test(t[i + 1] || '') && t.slice(0, i).some((x) => isBin(x, 'gh'))) {
      return 'gh alias set/import агенту запрещён.';
    }
    // gh workflow run|enable|disable: запуск и переключение GitHub Actions (в т.ч. выкатка)
    if (t[i] === 'workflow' && /^(run|enable|disable)$/.test(t[i + 1] || '') && t.slice(0, i).some((x) => isBin(x, 'gh'))) {
      return `ASK:gh workflow ${t[i + 1]}: запуск или переключение GitHub Actions. Разрешить?`;
    }
    // gh pr merge: слияние PR (в main это выкатка в прод)
    if (t[i] === 'pr' && t[i + 1] === 'merge' && t.slice(0, i).some((x) => isBin(x, 'gh'))) {
      return 'ASK:gh pr merge: слияние PR (в main это выкатка в прод). Разрешить?';
    }
    // ... pr create|new|edit ... - как бы ни был вызван gh
    if (t[i] !== 'pr' || !/^(create|new|edit)$/.test(t[i + 1] || '')) continue;
    const action = t[i + 1];
    const bases = [];
    for (let j = i + 2; j < t.length; j++) {
      const x = t[j];
      if (x === '--base' || x === '-B') bases.push(t[j + 1] ?? '');
      else if (x.startsWith('--base=')) bases.push(x.slice(7));
      else if (/^-B./.test(x)) bases.push(x.slice(2).replace(/^=/, ''));
    }
    for (const b of bases) {
      if (!LITERAL.test(b)) return `ASK:значение --base не проверить (${b || 'пусто'}). Разрешить?`;
      if (PROD.has(normBranch(b))) return `ASK:PR в ${b} (gh pr ${action}): PR в прод открывает человек. Разрешить?`;
    }
    const help = t.includes('--help') || t.includes('-h');
    if (action !== 'edit' && bases.length === 0 && !help) {
      return 'ASK:gh pr create без --base: ветка берётся по умолчанию. Разрешить?';
    }
  }
  return null;
}

function checkCommand(cmd, depth = 0) {
  if (depth > 5) return 'слишком глубокая вложенность команд.';
  // Переносы строк: bash \  PowerShell `  cmd ^
  const s = cmd.replace(/\\\r?\n|`\r?\n|\^\r?\n/g, ' ');

  const cmds = [[]];
  for (const x of tokenize(s)) {
    if (/^(\|\||&&|[|;&\n])$/.test(x)) cmds.push([]);
    else cmds[cmds.length - 1].push(x);
  }
  for (const c of cmds) {
    const u = c.map(unq);
    const r = checkSimple(u);
    if (r) return r;
    // Обёртки: bash -c '...', pwsh -Command, cmd /c, eval, iex
    for (let k = 0; k < u.length - 1; k++) {
      if (/^(-c|\/c|-Command|eval|iex|Invoke-Expression)$/i.test(u[k])) {
        const r2 = checkCommand(u.slice(k + 1).join(' '), depth + 1);
        if (r2) return r2;
      }
    }
  }

  const flat = s.replace(/["'`^\\]/g, '');

  // Команду собирают строкой и отдают в shell: printf "gh pr create ..." | sh
  if (/\|\s*(sh|bash|zsh|pwsh|powershell|iex|Invoke-Expression)\b/i.test(flat) && /\bpr\s+(create|new|edit)\b/i.test(flat)) {
    return 'ASK:команда gh pr собирается строкой и отдаётся в shell - не проверить. Разрешить?';
  }
  // PowerShell: аргументы списком - gh @a, Start-Process gh -ArgumentList "pr","create",...
  if (/@\(|Start-Process|-ArgumentList/i.test(s)) {
    const r = checkSimple(tokenize(flat.replace(/[,()@=]/g, ' ')).map(unq));
    if (r) return r;
  }

  // API: смотрим всю команду целиком (тело запроса может быть в heredoc или после |)
  const ghApi = /(^|[\s\/\\])gh(\.exe)?\s.*\bapi\b/i.test(flat);
  const apiCtx = ghApi ||
    /\bcurl|\bwget\b|Invoke-(RestMethod|WebRequest)|\birm\b|\biwr\b|HttpClient|WebClient|fetch\(|requests\.|urllib|http\.request/i.test(flat);
  if (!apiCtx) return null;
  const mutating = /\s-X\s*(POST|PATCH|PUT)|--method[=\s]+(POST|PATCH|PUT)|\s-[fFd]\s|\s-[fFd]\S|--(field|raw-field|data\S*|input|post-data|post-file)\b|-Method\s+(Post|Patch|Put)|-Body\b|\bmutation\b|method\s*:\s*(POST|PATCH)|\.(post|patch)\(/i;
  if (!mutating.test(flat)) return null; // GET - только чтение
  if (/\/actions\/workflows\/[^\s]*\/(dispatches|enable|disable)|\/dispatches\b/i.test(flat)) {
    return 'ASK:запуск или переключение GitHub Actions через API. Разрешить?';
  }
  if (/pulls|graphql|pullrequest/i.test(flat)) {
    if (/\bbase(RefName)?\b\W{0,4}(refs\/heads\/)?(main|master)\b/i.test(flat)) return 'ASK:PR в main/master через API. Разрешить?';
    if (/--input\b|=@|\s-d\s*@|--data\S*[=\s]+@|--post-file|-InFile\b|-Body\s+\$|query=@/i.test(flat)) {
      return 'ASK:запрос к PR через API с телом из файла/переменной - не проверить. Разрешить?';
    }
    if (/(create|update)PullRequest/i.test(flat) && !/baseRefName\W{0,4}[A-Za-z0-9._\/-]+/i.test(flat)) {
      return 'ASK:GraphQL PR без явного baseRefName. Разрешить?';
    }
  } else if (ghApi && /\$/.test(flat)) {
    // gh api с изменением и переменной: путь к pulls мог быть спрятан
    return 'ASK:gh api с изменением и переменной в команде - не проверить. Разрешить?';
  }
  return null;
}

// MCP: ищем любой ключ *base* (base, baseRefName, ...) в аргументах
function findBase(obj, depth = 0) {
  if (!obj || typeof obj !== 'object' || depth > 5) return [];
  const out = [];
  for (const [k, v] of Object.entries(obj)) {
    if (/base/i.test(k) && typeof v === 'string') out.push(v);
    else if (typeof v === 'object') out.push(...findBase(v, depth + 1));
  }
  return out;
}

function checkMcp(tool, ti) {
  // Инструмент про PR - по имени или по аргументам (общий call_api с путём /pulls)
  if (!/pull|copilot/i.test(tool) && !/pulls|pullrequest/i.test(JSON.stringify(ti))) return null;
  const bases = findBase(ti);
  for (const b of bases) if (PROD.has(normBranch(b))) return `ASK:PR в ${b} через ${tool}. Разрешить?`;
  if (/create/i.test(tool) && bases.length === 0) return `ASK:${tool} без явной base-ветки. Разрешить?`;
  return null;
}

function block(reason) {
  process.stderr.write(
    `Заблокировано: ${reason}\n` +
    'PR в main/master создаёт только человек. PR в dev и другие ветки - можно.\n'
  );
  process.exit(2);
}

// Спросить человека: Claude Code покажет окно с командой и причиной
function ask(reason) {
  const out = JSON.stringify({
    hookSpecificOutput: {
      hookEventName: 'PreToolUse',
      permissionDecision: 'ask',
      permissionDecisionReason: reason,
    },
  });
  process.stdout.write(out, () => process.exit(0));
}

function decide(reason) {
  if (reason.startsWith('ASK:')) return ask(reason.slice(4));
  block(reason);
}

let raw = '';
process.stdin.on('data', (c) => (raw += c));
process.stdin.on('end', () => {
  try {
    const input = JSON.parse(raw.replace(/^﻿/, '')) ?? {};
    const tool = String(input.tool_name || '');
    const ti = input.tool_input && typeof input.tool_input === 'object' ? input.tool_input : {};
    let reason = null;
    if (tool === 'Bash' || tool === 'PowerShell') reason = checkCommand(String(ti.command ?? ''));
    else if (tool.startsWith('mcp__')) reason = checkMcp(tool, ti);
    if (reason) return decide(reason);
    process.exit(0);
  } catch (e) {
    block(`ошибка хука защиты (${e.message}) - команда не выполнена на всякий случай.`);
  }
});
