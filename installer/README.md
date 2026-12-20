# Установщик NekoBход

`NekoBhod-Setup.exe` — установщик со всеми компонентами и программой внутри
(движок zapret2, WinDivert, списки, конфигурация, NekoBход SDK с языком NekoScript,
документация, ярлыки и запись удаления). Интернет нужен только для установки
.NET Framework 4.8 на чистой Windows 7; все файлы программы уже внутри.

## Как устроен

1. **`launcher.c`** — нативный Win32-лаунчер (без CRT и UCRT, импортирует только
   системные DLL, доступные на Windows 7). Он проверяет
   `HKLM\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full\Release`.
2. Если .NET Framework 4.x нет, лаунчер предлагает скачать официальный
   `ndp48-web.exe` с `https://go.microsoft.com/fwlink/?LinkId=2085155`, запускает
   его от администратора (`/q /norestart` в тихом режиме) и ждёт завершения.
3. Затем лаунчер распаковывает встроенный `setup-core.exe` во временную папку,
   передаёт ему аргументы и код возврата и удаляет временные файлы.
4. **`Setup.cs`** — управляемый WinForms-мастер (C# 5, .NET Framework 4.x):
   распаковывает `payload.bin`, ставит WinDivert 2.2.0-C на Windows 7, создаёт
   ярлыки и запись удаления. В папку установки копируется сам `NekoBhod-Setup.exe`
   как `uninstall.exe` (через переменную `NEKOBHOD_SETUP_EXE` лаунчер сообщает
   управляемому ядру путь к настоящему exe).

## Возможности

- Установка в папку пользователя `%LOCALAPPDATA%\Programs\NekoBход` (права администратора
  обычно не нужны; они требуются только для установки .NET Framework 4.8 на Windows 7).
- Выбор папки, ярлыки на рабочем столе и в меню «Пуск» (NekoBход, NekoBход SDK, удаление).
- Запись в «Программы и компоненты» текущего пользователя (`HKCU\...\Uninstall\NekoBhod`).
- На Windows 7 автоматически устанавливает WinDivert 2.2.0-C из папки `win7\`.
- Удаление: через «Программы и компоненты», ярлык «Удалить NekoBход» или
  `uninstall.exe /uninstall`.
- Тихий режим: `NekoBhod-Setup.exe /S`, `/D=папка`, `/no-shortcuts`, `/no-win7`,
  `/no-launch`, `/uninstall`, `/help`. В тихом режиме отсутствующий .NET 4.8
  скачивается и ставится автоматически (нужны интернет и права администратора).

## Иконка

`nekobhod-setup.ico` и превью `nekobhod-setup-icon.png` — котик NekoBход
в жёлтой строительной каске с гаечным ключом. Генератор:
`tools\make-setup-icon.ps1` (PowerShell 5.1, System.Drawing). Он создаёт
многоразмерный ICO (16–256) и используется в лаунчере, мастере и на сайте
(`docs\assets\nekobhod-setup-icon.png`).

## Сборка

Исходники — `launcher.c`, `Setup.cs`, манифест `setup.manifest`, иконка
`nekobhod-setup.ico`. В установщик встраивается `payload.bin`: gzip-архив всех
файлов программы (кроме сайта, исходников установщика и самого
`NekoBhod-Setup.exe`), который собирается скриптом из `git ls-files`.

Нужны:
- `csc.exe` из .NET Framework 4.x (`C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe`);
- `gcc` и `windres` из MinGW-w64 в `PATH`.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File installer\build-setup.ps1
```

Скрипт собирает управляемое ядро `setup-core.exe`, ресурсы лаунчера (иконка,
манифест, версия, встроенное ядро) и компоновывает `NekoBhod-Setup.exe`.
Готовый файл — в корне репозитория.
