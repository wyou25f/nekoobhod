# Сторонние компоненты NekoBход

NekoBход — обёртка и набор конфигурации. Основную работу выполняют сторонние
компоненты, распространяемые на условиях своих лицензий.

| Компонент | Файлы | Лицензия | Источник |
|-----------|-------|----------|----------|
| zapret2 / zapret-win-bundle | `winws2.exe`, `lua\*.lua`, `files\fake\*`, `windivert.filter\*` | MIT | https://github.com/bol-van/zapret2 · https://github.com/bol-van/zapret-win-bundle |
| WinDivert | `WinDivert.dll`, `WinDivert64.sys` | GNU LGPL | https://reqrypt.org/windivert.html · https://github.com/basil00/Divert |
| Cygwin | `cygwin1.dll` | GNU GPL (с исключениями Cygwin) | https://cygwin.com · https://sourceware.org/cygwin |
| .NET Framework | `NekoBход.exe` (launcher), `NekoSDK.exe` (SDK), `tools\tray.exe` (трей), `tools\nkb.exe` (helper) | Microsoft .NET Framework license | https://dotnet.microsoft.com |
| TgWsProxy (tg-ws-proxy) | `tools\tgws\TgWsProxy_windows.exe` — скачивается при первом `[T]` → `[1]` | MIT | https://github.com/Flowseal/tg-ws-proxy |
| Wrangler | скачивается через `npx` при первом `[T]` → `[2]` | MIT OR Apache-2.0 | https://github.com/cloudflare/workers-sdk |
| Списки FlowSeal | блок `NekoBhod auto: flowseal-general` в `lists\hostlist-nekobhod.txt` | см. репозиторий | https://github.com/Flowseal/zapret-discord-youtube |

## zapret2

Текст лицензии MIT находится в файле `LICENSE-zapret.txt`.

## WinDivert

WinDivert распространяется по лицензии GNU Lesser General Public License 3.0.
Текст лицензии: `LICENSE-LGPL-3.0.txt`.
Исходный код: https://github.com/basil00/Divert

## Cygwin

`cygwin1.dll` входит в состав официальной сборки zapret-win-bundle и необходим
для запуска `winws2.exe`. Исходный код Cygwin доступен на https://cygwin.com.
Лицензия Cygwin — GNU GPL 2.0 с исключениями; текст GPL: `LICENSE-GPL-2.0.txt`.
Условия лицензирования Cygwin: https://cygwin.com/licensing.html

## TgWsProxy

TgWsProxy (tg-ws-proxy) — локальный MTProto-прокси от Flowseal, лицензия MIT.
В архив не входит: скачивается с GitHub при первом нажатии `[T]` в
`tools\tgws\`. Исходный код и лицензия:
https://github.com/Flowseal/tg-ws-proxy

Портативная сборка Telegram Desktop также не входит в архив и скачивается по
желанию пользователя с официального GitHub (`telegramdesktop/tdesktop`).

## Cloudflare Worker для Telegram Web

`tools\tgweb\worker.js` написан для NekoBход: он отдаёт клиент Telegram Web с
адреса `*.workers.dev` и туннелирует его MTProto-WebSocket через Cloudflare.
Код разворачивается в аккаунте пользователя, сторонних серверов не
используется; Worker ничего не логирует и не сохраняет.

Для деплоя используется Wrangler (`npx wrangler`), который скачивается при
первом `[T]` → `[2]` и в архив не входит. Wrangler распространяется по
лицензии MIT или Apache-2.0:
https://github.com/cloudflare/workers-sdk

## Списки доменов FlowSeal

Общий список доменов (`lists/list-general.txt`) берётся из открытого проекта
Flowseal/zapret-discord-youtube и попадает в `lists\hostlist-nekobhod.txt`
между маркерами `# >>> NekoBhod auto: flowseal-general` и
`# <<< NekoBhod auto: flowseal-general`. Условия использования списка —
лицензия указанного репозитория:
https://github.com/Flowseal/zapret-discord-youtube

## Иконка и обёртка

`nekobhod.ico`, `nekobhod-icon.png`, `nekobhod.bat`, `NekoBход.exe`,
`NekoSDK.exe`, `NekoSDK.bat`, `tools\nkb.cs`, `tools\nkb.exe`, `tools\nekosdk.cs`,
`tools\sdk.ps1`, `tools\tray.cs`, `tools\tray.exe`, `tools\coverage.ps1` и
`config\nekobhod.conf` созданы для NekoBход. Их можно свободно использовать и
изменять вместе с этим пакетом (лицензия MIT, см. `LICENSE`). Исходники
`tools\nkb.cs`, `tools\nekosdk.cs` и `tools\tray.cs` компилируются штатным
`csc.exe` из .NET Framework 4.x без дополнительных библиотек.
