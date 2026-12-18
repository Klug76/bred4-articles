# Скриншоты статей

Harness снимает кадры Bred4/Bred3 внутри одноразового Hyper-V-клона,
постобрабатывает их и рендерит HTML-исходники. На хосте GUI не запускается.

`run-shots.ps1` **не создаёт и не удаляет VM**. Клон создаётся отдельно
локальным `vm-ui-test` (`04_make_clone.ps1 -Project articles`), имя —
`articles-<runid>-01`; клоны проекта bred4 и других проектов не трогать.
После прогона клон удаляется через `06_cleanup_clones.ps1 -Project articles`.

## Состав

```
tools/shots/
  run-shots.ps1          host: push, scheduled task, pull, assertions
  guest/lib.ps1          in-guest Win32 helpers
  guest/run.ps1          in-guest entry point
  guest/profiles/        article profiles (current: notepad-replacement)
  post/finalize.ps1      crop/scale/composite to 760 px
  post/render-html.ps1   Chrome headless for fig-03/cover
  fixtures/              sample.c and foo4.txt
```

## Входы

- `-VmName` — существующий одноразовый клон статей.
- `-GuestUser` / `-GuestPassword` — только лабораторная учётка; пароль
  можно передать через `BRED4_SHOTS_GUEST_PASSWORD`, в git его нет.
- `-GuestRoot` — рабочий каталог в госте; для новых кадров берите
  нейтральный путь без локальных имён, например `C:\article`.
- `-Bred4Exe` — ReleaseStatic 0.3.0.
- `-Bred3Exe` — Bred3 3.0.3U с `/UTF-8`; профиль проверяет SHA256.
- `-AssetsZip` — assets Bred4 для подсветки; не коммитить.
- `-FixturesDir` — каталог с `sample.c` и `foo4.txt`.
- `-JQuery` — jQuery 4.1.0; профиль проверяет SHA256.
- `-Profile` — имя профиля без `.ps1`.

Бинарники, assets и jQuery в git не входят. `out/inputs.json` рядом с
`shots.json` фиксирует пути, размеры и SHA256 фактически использованных входов.
Профиль проверяет SHA256 Bred3 и jQuery; если у вас другая сборка, обновите
`$ExpectedBred3Sha256`/`$ExpectedJQuerySha256` в профиле.

## Запуск

```powershell
.\tools\shots\run-shots.ps1 `
  -VmName articles-YYYYMMDD-HHMMSS-01 `
  -GuestUser <lab-user> `
  -GuestRoot C:\article `
  -Bred4Exe <path-to-bred4.exe> `
  -Bred3Exe <path-to-bred3_2k.exe> `
  -AssetsZip <path-to-assets.zip> `
  -FixturesDir .\tools\shots\fixtures `
  -JQuery <path-to-jquery.min.js> `
  -Profile notepad-replacement
```

Результат — `tools/shots/out`: `shots.json`, PNG, `guest.log`,
`bred4_dbg.log`, `inputs.json`. Хост требует `status=PASS`, проверяет
ожидаемые имена и размеры кадров, screen/DPI и хэши jQuery/Bred3. Одного
`done.txt` недостаточно.

## Кадры текущей статьи

Контракт: экран 1024×768, 96 DPI; окна Bred3/Bred4 1024×720; Bred4 —
`[settings]`, `theme=dark`/`light`, `font_pt=12`, `show_line_numbers=1`;
Bred3 — светлая тема по умолчанию, шрифт 12 pt, окно задаётся `MoveWindow`.

| Кадр | Raw | Final |
|---|---|---|
| fig-02 Bred3/Bred4 | 1024×720 каждый | композит 760×444 |
| fig-04 jQuery | 746×553 | 760×563 |
| fig-05 Open | 819×456 | 760×423 |
| fig-06 C + selection | 1024×720 | 760×720 |
| fig-03 архитектура | HTML | 760×560 |
| cover | HTML | 1600×900 |

`post/finalize.ps1` читает `$FinalPlan`/`$CompositePlan` из профиля и
пишет в `tools/shots/final`; `post/render-html.ps1` рендерит fig-03 и
cover. Автоматически в `articles/*/images` ничего не копируется:
сначала проверьте размеры и глазами, потом обновите статью.

```powershell
.\tools\shots\post\finalize.ps1 -Profile notepad-replacement
.\tools\shots\post\render-html.ps1 `
  -Chrome "C:\Program Files\Google\Chrome\Application\chrome.exe" `
  -ArticleDir .\articles\notepad-replacement `
  -Profile notepad-replacement
```

## Новая статья

1. Скопируйте `guest/profiles/notepad-replacement.ps1` в
   `guest/profiles/<slug>.ps1`.
2. Задайте `$ExpectedScreen`, `$ExpectedShots`, `$FinalPlan`,
   `$CompositePlan`, `$HtmlPlan`.
3. Добавьте фикстуры и при необходимости поля входа.
4. Запустите `run-shots.ps1 -Profile <slug>`; `check_article.py` уже
   подхватит новую статью.

## Грабли

- `Register-ScheduledTask` всегда с параметром `-Action`; без него cmdlet
  ждёт ввод и вешает PowerShell Direct.
- Guest-скрипты только ASCII: PowerShell 5.1 читает BOM-less файлы как
  ANSI.
- `settings.ini` без секции `[settings]` игнорируется; тёмная тема также
  требует системные `AppsUseLightTheme=0`/`SystemUsesLightTheme=0`.
- `WM_VSCROLL` в Bred4 читает `GetScrollInfo(SIF_TRACKPOS)`, а не
  `HIWORD(wParam)`; для середины отправляйте повторный `SB_PAGEDOWN`.
- Заголовок окна показывает путь к файлу. Перед добавлением кадра
  проверьте его глазами; существующие fig-04/fig-06 оставлены как есть по
  решению автора, новые кадры должны быть без локальных путей.
- Закрывайте приложение по PID/`WM_CLOSE`; `Kill-ByName` — только
  стартовый сброс в одноразовом клоне.
- Chrome-рендер требует шрифты Consolas, Segoe UI, Microsoft YaHei и
  Segoe UI Emoji; на другой машине обложка может отличаться.
- `run-shots.ps1` не управляет VM: если клона нет, создайте его отдельно и
  удалите после прогона.
