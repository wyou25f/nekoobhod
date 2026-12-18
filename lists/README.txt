Списки NekoBход
================

hostlist-nekobhod.txt  — общие домены (Discord, Telegram, Cloudflare, X, Wikipedia, ...)
hostlist-youtube.txt   — домены YouTube и Google (отдельная стратегия; + FlowSeal Google)
hostlist-cloud.txt     — GitHub/GitLab, AWS, Azure, Google Cloud, хостинги, WordPress, PHP
hostlist-games.txt     — Steam, Epic Games, Minecraft, Modrinth, CurseForge, Forge/Fabric,
                         Faceit, Radmin VPN, популярные Minecraft-серверы
hostlist-ai.txt        — TikTok, DeepSeek, Qwen/Alibaba, Hugging Face
hostlist-auto.txt      — домены, которые движок выучил сам (--hostlist-auto)
hostlist-exclude.txt   — домены, исключённые из обхода (автофикс и SDK skip)
ipset-nekobhod.txt     — общие IP-подсети (Cloudflare, Google, Discord, Telegram)
ipset-telegram.txt     — IP-подсети Telegram (MTProto)
ipset-cloud.txt        — CloudFront (AWS), крупные блоки AWS/GCP, Akamai, Fastly, Microsoft Edge,
                         GitHub/GitHub Pages, Faceit
ipset-steam.txt        — Valve/Steam (только TCP, игровой UDP не затрагивается)
ipset-exclude.txt      — IP и подсети, исключённые из обхода (игры, служебные/частные диапазоны)

Правила:
  * одна запись на строку;
  * строки, начинающиеся с '#', игнорируются;
  * в hostlist поддомены включаются автоматически;
  * wildcard '*' не поддерживается;
  * '^domain' отключает автоподдомены для записи;
  * в ipset используется формат CIDR, IPv4 и IPv6.

Автообновление:
  Источники: Cloudflare, Telegram, Google, CloudFront (AWS), Fastly и списки
  доменов FlowSeal: общий (flowseal, в хостлистах) и Google/YouTube
  (flowseal-google, в hostlist-youtube.txt). В файлах они лежат между маркерами
  "# >>> NekoBhod auto: <имя>" и "# <<< NekoBhod auto: <имя>".
  Этот блок заменяется целиком, всё остальное в файле сохраняется.
  Обновить: меню [L] -> [1]. Проверить хэши: [L] -> [2].
  При обычном запуске [1] обновление идёт само, но не чаще раза в 7 дней.
  Хэши блоков хранятся в config\lists-update.state.

hostlist-auto.txt:
  Список обратной связи. Если домен трижды подряд не открылся (по умолчанию
  между неудачами не больше 60 секунд), движок сам дописывает его сюда и со
  следующего запроса применяет обход. Файл читается на лету, перезапуск не
  нужен. Очистить: [L] -> [3].

Примеры:
  example.com
  142.250.0.0/15
  2a00:1450::/32
