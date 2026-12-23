# Bred4 — статьи и материалы

Материалы о разработке [Bred4](https://github.com/Klug76/bred4) — замены «Блокнота» для Windows и macOS: статьи и скиллы для AI-агентов.

Articles and agent skills around Bred4, a Notepad replacement for Windows and macOS.

## Статьи

| Статья | Статус | Habr | Исходник |
|---|---|---|---|
| Замена «Блокнота» | отклонена песочницей Хабра (2026-12-23, п.4 — сгенерированные материалы); повторная подача не планируется | [habr.com/ru/sandbox/321728](https://habr.com/ru/sandbox/321728/) | [article.md](articles/notepad-replacement/article.md) |

## Скиллы

| Скилл | Что делает |
|---|---|
| [vm-ui-test](skills/vm-ui-test/SKILL.md) | GUI-приёмка Windows-приложения в одноразовом Hyper-V-клоне |

Подробности — [skills/README.md](skills/README.md).

## Проверки

Проверка статей: `python tools/check_article.py`. Тесты: `python -I -m unittest discover -s tools/tests`. Скриншоты и VM — [tools/shots/README.md](tools/shots/README.md).

## Лицензии

Текст и изображения статей — [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/), код, скиллы и служебные документы — MIT. Подробности — [LICENSE.md](LICENSE.md).
