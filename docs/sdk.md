# NekoBhod SDK — консоль тонкой настройки

> Кратко о программе — [README](../README.md). Полное руководство — [manual.md](manual.md).

**NekoBhod SDK** — маленькая консоль внутри NekoBход v2.8 для быстрых
точечных действий: напечатать текст, добавить или убрать домен, закрепить
быстрый IP, проверить сайт, посмотреть hosts и списки, собрать макрос или
скрипт. Команды короткие, в формате `команда{аргумент}`.

```text
  NekoBход v2.8 · NekoBhod SDK

  nekob@sdk> writehere{privet}
    privet
  nekob@sdk> del{vr}
    «vr» не найдено в hostlist-*.txt
  nekob@sdk> say + joy{AR1}
    Мяу! NekoBход на связи.
    (^_^) AR1
```

## Запуск

| Способ | Что происходит |
|--------|----------------|
| `NekoSDK.bat` | Авто-UAC, затем интерактивная SDK-консоль |
| пункт `[N]` в меню `nekobhod.bat` | SDK-консоль (меню уже запущено от администратора) |
| `nekobhod.bat --sdk` | То же, с авто-UAC; `--no-elevate` — без запроса прав |
| `NekoSDK.bat --no-elevate` | Интерактивно без прав администратора (просмотр, списки, макросы) |
| `NekoSDK.bat "команда"` | Выполнить одну строку команд и выйти (код 0 — успех, 1 — ошибка) |
| `NekoSDK.bat --no-elevate "команда"` | То же без запроса прав |
| `tools\sdk.ps1 -Exec "команда"` | Запуск из скриптов/планировщика без баннера |

SDK написан на PowerShell 5.1 (Windows 7 SP1–11, .NET Framework 4.x), не
требует сторонних модулей. Свой журнал — `logs\sdk.log`.

Права администратора нужны для `opt`, `pin`, `unpin`, `start/stop/restart`,
`autofix`, `lists` и записи в системный `hosts`; без них команды либо честно
предупреждают, либо работают только на чтение. Списки, макросы и `writehere`
доступны всегда.

## Грамматика

- Команда: `имя` или `имя{аргумент}`. Пробелы внутри `{ }` сохраняются:
  `writehere{Привет, мир!}`.
- Несколько команд в одной строке — через `+` или `;` **вне** фигурных скобок:
  `say + joy{AR1}` или `ver; status`.
- Комментарий — `#` вне фигурных скобок до конца строки.
- Аргументы-списки разделяются `|`: `add{example.com|example.org}`.
- Вложенные фигурные скобки допустимы — так работают макросы:
  `def{hi=writehere{Привет, $1!}}`.
- `?` — короткий синоним `help`.

### Макросы

```text
def{hi=writehere{Привет, $1!}}
hi{мир}                     → Привет, мир!
def{скажите=writehere{$*}}    → $* — все аргументы через | как есть
undef{hi}
defs
```

- `$1`…`$9` — аргументы, переданные через `|`; `$*` — все аргументы.
- Макросы хранятся в `config\sdk.macros` (перед изменением делается `.bak`).
- Имена встроенных команд занимать нельзя; `joy` можно переопределить своим
  макросом (по умолчанию печатает `(^_^) текст`).

### Скрипты `.nkb`

Файл со строками команд; пустые строки и `#`-комментарии пропускаются. Запуск:

```text
run{demo.nkb}
```

Поиск идёт по порядку: указанный путь, корень NekoBход, `config\`,
`config\sdk-scripts\` (и с расширением `.nkb`). Готовый пример —
`config\sdk-scripts\demo.nkb`. Вложенность `run` — до 5 уровней.

## Команды

### Печать и приветствие

| Команда | Что делает |
|---------|------------|
| `writehere{текст}` | Напечатать текст (синонимы: `say`, `echo`, `print`) |
| `say` | Приветствие: `Мяу! NekoBход на связи.` |
| `joy{текст}` | Радость `(^_^) текст`; встроенная команда, можно переопределить макросом |
| `clear` / `cls` | Очистить экран |
| `ver` | Версия SDK, папка, права, PowerShell (синонимы: `version`, `about`) |
| `exit` / `quit` / `q` | Выход из SDK (обход продолжает работать) |

### Справка

| Команда | Что делает |
|---------|------------|
| `help` или `?` | Список всех команд и примеры |
| `help{команда}` | Подробно о команде: `help{add}`, `help{opt}`, `help{def}` |

### Движок и проверка

| Команда | Что делает |
|---------|------------|
| `status` | Права, движок (PID), закреплённые IP, число списков и макросов |
| `start` / `stop` / `restart` | Вызвать `nekobhod.bat --start|--stop|--restart --no-elevate` |
| `ping{key}` | Пинг ключевых сайтов (`tools\latency.ps1 -Set key`) |
| `ping{games}` | Пинг игровых сервисов (Faceit, Radmin VPN, Minecraft и др.) |
| `ping{host[:port]}` | Замер хоста через `fastping.ps1 -Action bench -Set custom` |
| `test{url}` | HTTP-проверка через `curl.exe`: код, IP, DNS, TCP, TLS, TTFB |

### Оптимизация пинга и hosts

Наборы `fastping`: `all`, `discord`, `github`, `reddit`, `faceit`, `radmin`,
`minecraft`, `games` (`games = faceit + radmin + minecraft`). Для `host:port`
(например `play.cubecraft.net:25565`) делается чистый TCP-замер.

| Команда | Что делает |
|---------|------------|
| `opt{набор}` | Замерить кандидатов и закрепить лучший IP в hosts |
| `opt{host[:port]}` | То же для одного хоста (блок `# NekoBhod sdk pin <host>`) |
| `bench{набор\|host[:port]}` | Только замер, без записи |
| `pin{host[:port]}` | Закрепить один хост |
| `unpin{}` / `unpin{all}` | Снять все закрепления fast/sdk (автофикс не трогается) |
| `unpin{набор}` / `unpin{host}` | Снять закрепление набора или хоста |

Перед записью в системный hosts делается резервная копия `logs\hosts.bak`
(если её ещё нет). Закрепление в hosts требует администратора; код 3 от
`fastping` означает, что движок не запущен (сначала `start`).

### Списки доменов и исключения

Списки: `nekobhod` (по умолчанию), `games`, `cloud`, `youtube`, `ai`, `auto`.
Перед правкой файла создаётся `.bak`.

| Команда | Что делает |
|---------|------------|
| `add{домен}` | Добавить домен в `hostlist-nekobhod.txt` |
| `add{games:домен}` | Добавить в `hostlist-games.txt` (любой список из перечня) |
| `add{a\|b\|c}` | Добавить несколько доменов (с префиксом списка у каждого) |
| `del{домен}` | Удалить домен из ручных строк всех `hostlist-*.txt` |
| `del{метка}` | Удалить домены с такой меткой (например `del{vr}`) |
| `skip{домен}` | Исключить домен из desync (`lists\hostlist-exclude.txt`) |
| `unskip{домен}` | Вернуть домен в обход |
| `skipip{ip\|cidr}` | Исключить IP/подсеть из обхода (`lists\ipset-exclude.txt`) |
| `unskipip{ip\|cidr}` | Убрать IP/подсеть из исключений |
| `show{hosts}` | Блоки NekoBhod в системном hosts |
| `show{conf}` | `config\nekobhod.conf` |
| `show{lists}` | Сводка по спискам доменов и IP |
| `show{macros}` / `defs` | Пользовательские макросы |
| `show{log}` | Хвост `logs\sdk.log` |
| `show{exclude}` | `hostlist-exclude.txt` и `ipset-exclude.txt` |
| `show{games}` и др. | Содержимое конкретного списка (`games`, `cloud`, `youtube`, `ai`, `nekobhod`) |

Важно про авто-блоки: строки между `# >>> NekoBhod auto: ...` и
`# <<< NekoBhod auto: ...` принадлежат `tools\update-lists.ps1`. `del` их не
трогает (иначе `-Verify` покажет «изменён вручную»); если домен есть только в
авто-блоке, SDK так и скажет. Исключения из `autofix` (`# --- added by
autofix ---`) и ручные/SDK-исключения сохраняются при перезаписи файла.

### Автофикс и обновление списков

| Команда | Что делает |
|---------|------------|
| `autofix{all}` | Полный автофикс (`tools\autofix.ps1`) |
| `autofix{youtube}` | Только превью YouTube |
| `autofix{modrinth}` | Только Modrinth |
| `autofix{status}` | Показать статус автофикса |
| `autofix{log}` | Хвост `logs\autofix.log` |
| `autofix{reset}` | Сбросить правки автофикса |
| `lists{update}` | Обновить списки из источников (Cloudflare, Telegram, Google, CloudFront, Fastly, FlowSeal) |
| `lists{verify}` | Проверить хэши и допустимость строк |
| `lists{reset}` | Очистить выученный `hostlist-auto.txt` |

### Прочее

| Команда | Что делает |
|---------|------------|
| `run{файл}` | Выполнить скрипт `.nkb` |
| `def{имя=команды}` | Создать/обновить макрос |
| `undef{имя}` | Удалить макрос |

## Примеры

```text
# Приветствие и печать
writehere{privet}
say + joy{AR1}

# Посмотреть, что сейчас закреплено
status
show{hosts}

# Пинг и оптимизация
ping{games}
bench{reddit}
opt{games}
unpin{games}
pin{play.cubecraft.net:25565}

# Проверка сайта
test{https://github.com}

# Списки и исключения
add{example.com}
add{games:example.org}
del{vr}
skip{ads.example.com}
unskip{ads.example.com}
skipip{203.0.113.0/24}
unskipip{203.0.113.0/24}

# Макрос
def{hi=writehere{Привет, $1!}} + hi{мир}
defs
undef{hi}

# Скрипт
run{demo.nkb}
```

## Файлы SDK

```text
NekoSDK.bat                 запуск SDK из корня (авто-UAC или --no-elevate)
tools\sdk.ps1               сама консоль
config\sdk.macros           пользовательские макросы (создаётся при def)
config\sdk-scripts\*.nkb    скрипты, пример demo.nkb
logs\sdk.log                журнал команд и результатов
lists\*.bak                 резервные копии списков перед правкой
logs\hosts.bak              резервная копия hosts перед первой правкой
```

## Безопасность и откат

- Все правки списков и hosts обратимы: `del`, `unskip`, `unskipip`,
  `unpin` возвращают как было; рядом остаются `.bak`.
- `lists\hostlist-exclude.txt` и `lists\ipset-exclude.txt` можно вернуть через
  `unskip` / `unskipip`, либо очистить файл до исходного вида (автофикс
  допишет своё).
- `hosts` чистится через `unpin{}` (или `[G] → [6]`, `[D]` для Discord);
  автофиксные строки `# NekoBhod autofix` снимаются пунктом `[F] → [3]`.
- SDK не переписывает конфиг стратегий `config\nekobhod.conf` и не трогает
  авто-блоки списков.
- Не запускайте `opt`/`pin` одновременно с другими правками hosts.
