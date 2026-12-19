# Установщик NekoBход

`NekoBhod-Setup.exe` — графический установщик со всеми компонентами и программой внутри
(движок zapret2, WinDivert, списки, конфигурация, NekoBход SDK с языком NekoScript,
документация, ярлыки и запись удаления). Интернет при установке не нужен.

## Возможности

- Установка в папку пользователя `%LOCALAPPDATA%\Programs\NekoBход` (права администратора
  при установке не нужны; UAC запрашивает уже сама программа при запуске).
- Выбор папки, ярлыки на рабочем столе и в меню «Пуск» (NekoBход, NekoBход SDK, удаление).
- Запись в «Программы и компоненты» текущего пользователя (`HKCU\...\Uninstall\NekoBhod`).
- На Windows 7 автоматически устанавливает WinDivert 2.2.0-C из папки `win7\`.
- Удаление: через «Программы и компоненты», ярлык «Удалить NekoBход» или
  `uninstall.exe /uninstall`.
- Тихий режим: `NekoBhod-Setup.exe /S`, `/D=папка`, `/no-shortcuts`, `/no-win7`,
  `/no-launch`, `/uninstall`, `/help`.

## Сборка

Исходник — `Setup.cs` (C# 5, .NET Framework 4.x, WinForms), манифест — `setup.manifest`,
иконка — `nekobhod.ico` из корня репозитория. В установщик встраивается `payload.bin`:
gzip-архив всех файлов программы (кроме сайта, исходников установщика и самого
`NekoBhod-Setup.exe`), который собирается скриптом из `git ls-files`.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File installer\build-setup.ps1
```

Готовый файл — `NekoBhod-Setup.exe` в корне репозитория. Для сборки нужен только
`csc.exe` из .NET Framework 4.x.
