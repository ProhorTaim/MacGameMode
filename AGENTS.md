# AGENTS.md — MacGameMode

Карта проекта для ИИ-агентов и разработчиков. Цель — быстро понять устройство репозитория, не ломать неочевидные инварианты и не переоткрывать уже пройденные подводные камни. Пользовательская документация — в [`README.md`](README.md), она на русском; UI, логи, комментарии и документация проекта тоже на русском.

## Что это

**MacGameMode** — утилита для macOS, превращающая Mac в подобие игровой консоли: закрывает обычные приложения, прячет Dock/меню-бар/UI-агентов, переводит главный дисплей в лёгкий режим и открывает полноэкранный игровой хаб. Выход — `⌃⌥⌘G`, кнопка в хабе/HUD или `gamemode off`; после выхода система возвращается в исходное состояние.

- Репозиторий: `github.com/ProhorTaim/MacGameMode`, основная ветка `main`, текущая версия в коде — `1.2.3` (тег `v1.2.3`).
- Продукт ставится в `~/Applications/GameMode.app`, CLI — симлинк `~/.local/bin/gamemode` на `GameMode.app/Contents/MacOS/gamemode-cli`.
- Внутренние имена (`GameMode.app`, `GameModeHub.app`, bundle id `local.gamemode.agent` / `local.gamemode.hub`, CLI `gamemode`, каталог поддержки `~/Library/Application Support/GameMode`) не переименовывать: на них завязаны TCC-разрешения, LaunchServices и совместимость.
- Нет root, нет SIP-выключения, нет SwiftPM/внешних зависимостей: только `swiftc`, системные фреймворки и shell-скрипты.

## Быстрые команды

```bash
./build.sh                  # собрать dist/GameMode.app (агент + hub + CLI) и dist/bin/gamemode
./tools/test-build.sh       # проверить plist'ы, бинарники, архитектуру, иконки
./install.sh                # build.sh + установка в ~/Applications, симлинк CLI, PATH в ~/.zprofile
./tools/package.sh          # dist/GameMode-<VERSION>-<ARCH>.dmg и .zip (нужен готовый dist/GameMode.app)
./tools/test-package.sh     # проверить .dmg и .zip
```

Переменные сборки: `VERSION` (по умолчанию `1.2.3`), `BUILD_NUMBER` (по умолчанию `3`), `ARCH` (`arm64` или `x86_64`; по умолчанию `uname -m`). Цель компиляции — `<ARCH>-apple-macos13.0`, режим `-swift-version 5`.

Проверка состояния без входа в режим:

```bash
gamemode status             # "Игровой режим: выключен" или фаза/статистика
gamemode log                # последние строки ~/Library/Application Support/GameMode/gamemode.log
```

## Архитектура

В `dist/GameMode.app` собираются три исполняемых файла из общих исходников:

1. **Агент `GameMode`** (`Sources/main.swift`, `Sources/AppDelegate.swift`, `Engine*.swift` и др.) — menu-bar приложение (`LSUIElement`, `local.gamemode.agent`). Управляет входом/выходом, глобальными горячими клавишами, HUD, перехватом медиа-клавиш, запуском игр и helper-хаба. Тяжёлые операции входа/выхода идут на последовательной очереди `engineQueue`; после каждой фазы состояние пишется в `state.json`.
2. **Хаб `GameModeHub.app`** (`Sources/Hub/*`) — отдельный helper-процесс (`local.gamemode.hub`) внутри `GameMode.app/Contents/Helpers/`. Это полноэкранное безрамочное окно на главном дисплее с библиотекой игр, настройками, пунктом управления, часами/батареей. Полностью на AppKit (программная вёрстка, без SwiftUI/xib/storyboard). Запускается агентом с аргументами `--hub`, `--enter` (экран включения режима) или `--loading <название> <путь>`, плюс `--parent <pid>`.
3. **CLI `gamemode-cli`** (`Sources/CLI/main.swift`) — команды `on/off/toggle/play/launcher/hud/status/log/games/help/version`. Если агент запущен, пишет команды в `command.txt` (или JSON `PlayCommand`); если нет — запускает `GameMode.app` с `--enter/--play/--launcher`, а `gamemode off` при отсутствии агента сам восстанавливает систему по `state.json`.

### Связь агент ↔ хаб

- **Хаб → агент:** хаб пишет JSON `PlayCommand` в `~/Library/Application Support/GameMode/command.txt` (через общий `GameModeEngine.writeCommand`). Агент раз в 0.25 с в `onTick()` забирает `command.txt` (`takeCommand()` удаляет файл) и диспетчеризует:
  - `play`, `launcher` — от CLI;
  - `hubPlay` (`path`, `name`) — запуск игры из хаба;
  - `exit` — штатный выход из режима;
  - `display` (`value` = spec из `config.json`) — смена разрешения на лету;
  - `setting` (`path` = ключ, `value`) — `quitApps`, `reopenApps`, `preventSleep`, `libraryStyle`. Другие ключи игнорируются.
  - Простые строки `enter/exit/toggle/hud` — команды CLI, когда агент уже запущен.
- **Агент → хаб:** распределённые уведомления `HubNotify` из `Sources/HubProtocol.swift`: `cancelLoading` (`userInfo["message"]`), `showLoading` (`name`, `path`), `showShutdown`, `enterFinished`, `show`.
- **Общие типы:** `PlayCommand`, `GameModeConfig`, `GameModeState`, `HubLibraryStyle` — в `Sources/EngineModels.swift`; их используют все три бинарника.

### state.json и фазы

`state.json` — источник правды для восстановления после падения. Пишется атомарно после каждой фазы входа. Фазы входа (`GameModeEngine.enter`, `Sources/Engine.swift`):

`preparing` → `display-mode` → `dock-prefs` → `freeze-ui` → `kill-extensions` → `quit-apps` → `kill-background` → `top-hogs` → `active`

(часть шагов пропускается по конфигу; `display-mode` идёт первым). `GameModeEngine.exit` (`Sources/EngineRestore.swift`):

1. Если система перезагружалась после входа (`bootDate > startedAt`) — только восстановить Dock и удалить состояние.
2. Вернуть настройки Dock (импорт `dock-backup.plist` + удалить временные ключи, которых не было в бэкапе), перезапустить Dock, вернуть исходный режим дисплея.
3. Разбудить (`SIGCONT`) и убить (`SIGKILL`) замороженные процессы, дать launchd поднять их заново, при необходимости `launchctl kickstart gui/<uid>/<label>`.
4. Подождать запуск виджетов/обоев/Siri (~1.1 с), при `reopenApps` открыть закрытые приложения через `open -g -b <bundleID>` (fallback — по пути).
5. Удалить `state.json` и `dock-backup.plist`.

При старте агент, найдя активный `state.json`, сначала вызывает `engine.exit(reason: "crash-recovery")` (не создавая меню/HUD, пока UI-агенты заморожены). Хаб при запуске следит за `state.json` и pid агента и сам закрывается, если режим выключен или агент исчез.

Watchdog агента (`AppDelegate.onTick`, `EngineRestore.enforceFrozen`): раз в 0.25 с тик, раз в 4 тика (~1 с) — проверка замороженных агентов, расширений и повторное добивание вернувшихся прожорливых процессов. Watchdog хаба (`HubApp`): таймер 0.5 с проверяет `parentPID` и `state.json`; часы/пункт управления обновляются раз в 1 с, батарея — раз в 5 с, геймпад опрашивается раз в 0.1 с.

Если хаб неожиданно упал, агент перезапускает интерактивный хаб не чаще 3 раз за 30 с; после этого остаётся HUD-пилюля. Если хаб не запустился сразу — тоже показывается HUD.

При включении режима агент сразу поднимает хаб в режиме `--enter`: пока идут фазы входа, на экране показывается полноэкранный экран «Включаю игровой режим…» в том же стиле, что и экран выключения (`HubLoadingView.showEntering`). После успешного `engine.enter` агент отправляет `enterFinished`, и хаб плавно открывает библиотеку; если хаб к этому моменту не запущен — запускает обычный `--hub`. При ошибке входа хаб режима `--enter` закрывается, а HUD показывает сообщение.

### Файлы данных

Каталог `~/Library/Application Support/GameMode/`:

| Файл | Назначение |
|---|---|
| `config.json` | настройки пользователя (создаётся при первом запуске) |
| `state.json` | состояние активного режима, пока режим включён |
| `command.txt` | очередь команд CLI/хаба агенту (короткоживущий файл) |
| `dock-backup.plist` | бэкап `defaults export com.apple.dock` на время режима |
| `gamemode.log` | журнал агента и хаба (текст, русский) |

## Сборка, установка, CI и релиз

- `build.sh` компилирует **три цели** тремя вызовами `swiftc` с явными списками файлов (`HUB_SRC`, `APP_SRC`, `CLI_SRC`). Общие файлы (`EngineModels`, `EngineSys`, `Engine`, `EngineRestore`, `EngineDisplay`, `EngineHogs`, `GameLibrary`) входят в несколько целей; `SystemControls` и `HubProtocol` — в агент и хаб, но не в CLI. **Новый `.swift` файл обязательно добавить в нужный массив в `build.sh`**, иначе он молча не попадёт в сборку.
- После сборки бинарники подписываются ad-hoc (`codesign --force --sign -`), сначала вложенный helper, затем основной бандл. Пересборка может сбрасывать TCC-разрешения (см. ниже).
- `install.sh` вызывает `build.sh`, копирует `dist/GameMode.app` в `~/Applications/GameMode.app`, делает симлинк `~/.local/bin/gamemode → ~/Applications/GameMode.app/Contents/MacOS/gamemode-cli` и добавляет `~/.local/bin` в PATH в `~/.zprofile`.
- `tools/package.sh` создаёт `.dmg` и `.zip` в `dist/` из `dist/GameMode.app`; `tools/test-build.sh` проверяет версии в `Info.plist`, наличие/исполняемость бинарников, архитектуру через `lipo`, иконки; `tools/test-package.sh` проверяет архивы. Если меняете структуру бандла или версию — синхронизируйте эти скрипты.
- CI (`.github/workflows/ci.yml`): на push в `main` и теги `v*`, PR в `main`, ручной запуск. Джоба `build` идёт на `macos-15-intel`, переключает Xcode на `Xcode_26.3` (macOS 26 SDK), собирает `arm64` и `x86_64`, прогоняет `test-build`, `package`, `test-package`, загружает `.dmg`/`.zip` артефактами. На теге `v*` джоба `release` создаёт/обновляет GitHub Release через `gh` (`GITHUB_TOKEN`).
- **Версия задаётся в нескольких местах:** значения по умолчанию `VERSION` в `build.sh`, `tools/package.sh`, `tools/test-build.sh`, `tools/test-package.sh`, fallback `VERSION="1.2.1"` в CI (при сборке по тегу версия берётся из имени тега), а также `gamemode version` (`Sources/CLI/main.swift` читает `CFBundleShortVersionString` из `Info.plist` бандла, запасное значение — `1.2.3`). При бампе версии обновите всё сразу и проверьте `README`/тег. CI для тега берёт версию из имени тега (`vX.Y.Z` без `v`).
- В локальном окружении может не быть `gh` CLI; пуш и релиз выполняются через настроенные пользователем credentials или CI. Не коммитьте `dist/`, `.build/`, `.DS_Store`, `*.swp` (они в `.gitignore`).

## Инварианты и правила безопасности

- **Никакого root и отключения SIP.** Все убиваемые/замораживаемые процессы принадлежат пользователю (`gui/<uid>`). Root-демоны, ядро, `WindowServer` не трогаем.
- **Dock и WindowManager (`com.apple.WindowManager.agent`) не убивать и не замораживать.** Dock нужен для полноэкранного режима; без WindowManager на macOS 26+ создание любого `NSWindow` блокируется навсегда (приложение стартует без окна). Dock прячется через `autohide=true`, `autohide-delay=1000`, `autohide-time-modifier=0.15` и перезапуск; при выходе обязательно восстановить бэкап и удалить ключи, которых в бэкапе не было.
- **SystemUIServer (`com.apple.SystemUIServer.agent`) тоже не замораживать и не убивать.** Он регистрирует системные горячие клавиши скриншотов (`⌘⇧3/4/5/6`) и запускает `/usr/sbin/screencapture` (Mach-service `com.apple.systemuiserver.screencapture`). Если заморозить SystemUIServer, скриншоты перестают работать на всё время режима: клавиши доходят до активного окна (хаба) и вызывают только системный «бип». Остальные UI-агенты (8 заданий в `uiTargets`) замораживаются как раньше.
- **Списки UI- и фоновых агентов** (`Engine.uiTargets`, `Engine.backgroundAgentLabels`, `GameModeEngine.backgroundXPCHelperNames` в `Sources/Engine.swift`; `protectedHogNames` в `Sources/EngineHogs.swift`) составлены вручную под macOS 27 (проверено на 27.3.1). Не добавляйте в них сеть/сертификаты/обнаружение устройств (`neagent`, `networkserviceproxy`, `trustd`, `rapportd`, `AMPDeviceDiscoveryAgent`, `SidecarRelay`, `ContinuityCaptureAgent`), ввод/раскладку (`TextInputSwitcher`, `keyboardservicesd`, `lsd`, `cfprefsd`), звук/Bluetooth (`audio*`, `bluetoothuserd`), безопасность (`secd`, `tccd`, `coreauth*`, `universalaccess*`), геймпады (`gamecontrolleragentd`), иконки (`iconservicesagent` — иначе в библиотеке будут заглушки вместо иконок игр), Dock/окна/сессию и любые KeepAlive-задания launchd. Фоновые агенты убиваются только если у задания нет `KeepAlive` и программа не обслуживает ни одно KeepAlive-задание.
- **Топ прожорливых** (`Sources/EngineHogs.swift`): по умолчанию добивать 10 самых тяжёлых по RSS процессов пользователя, исключая KeepAlive-задания, `protectedHogNames`, чужие `.app`-помощники, keep-списки, самого агента и предков, замороженных агентов, а в игре — саму игру, её потомков и файлы внутри её `.app`. Watchdog повторно добивает вернувшегося агента/прожорливого только при RSS ≥ 50 МБ (`hogRekillThresholdKB`) и не более 3 раз на путь за сессию (`hogRekillMaxAttempts`). Не снижайте эти пороги без причины — иначе получится бесконечная гонка с launchd.
- **Crash-safety:** любое новое поле состояния должно быть обратно совместимым (опциональное или с дефолтом при декодировании), а изменение фазы/системы — сохраняться в `state.json` до следующего шага, чтобы `gamemode off` или `crash-recovery` могли всё откатить. Для `config.json` новые ключи добавлять в `CodingKeys` и в `init(from:)` через `decodeIfPresent(...) ?? default`.
- **Дисплей:** меняется только главный (`CGMainDisplayID()`), только на текущую сессию (`CGConfigureDisplayWithDisplayMode`, без записи в системные настройки). `displayMode`: `"lowest"` — самый маленький HiDPI-режим (на встроенном экране 960×600 pt / backing 1920×1200 px), `"keep"` — не трогать, `"ШxВ"` — конкретный режим. Исходный режим сохраняется в `state.json` и возвращается при выходе. Не навязывайте режим в watchdog: полноэкранная игра может сама менять разрешение.
- **Игра:** режим после выхода игры **не выключается**, а возвращает интерактивный хаб; игра и её процессы защищены от закрытия/добивания. При запуске из выключенного режима через `gamemode play` сначала поднимается хаб в режиме «только экран загрузки». Если запуск игры не удался: из хаба — показать ошибку и оставить режим включённым; из CLI/старого лаунчера — выйти из режима с подсказкой в HUD. Тонкости таймаутов экрана загрузки (12 с с Accessibility, 2.5 с без) и обёрток — в `AppDelegate` и README.
- **Не трогайте пользовательские настройки, которые являются системными:** яркость, громкость, mute, Wi‑Fi, Bluetooth, выбранное разрешение в config — это обычные системные настройки, при выходе они не откатываются. В тестах **не выключайте Wi‑Fi и Bluetooth** (можно отключить мышь/клавиатуру/сеть).

## Игровой хаб: правила UI и поведения

- **Внешний вид:** спокойный абстрактный сине-графитовый фон (`#0A0D15` + синие/фиолетовые радиальные свечения). Liquid Glass используется только для функционального слоя (панели навигации/управления, кнопки, вкладки, тулбары, плавающие оверлеи) и не применяется к основному контентному полотну. `HubGlassPanel` в `HubTheme.swift` на macOS 26+ оборачивает системный `NSGlassEffectView` (на macOS 27+ — `effectIsInteractive` через KVC: так проект собирается и с macOS 26 SDK в CI, и получает свойство в 27), по умолчанию стиль `.regular`; `.clear` допустим только поверх насыщенного медиаконтента. На старых системах — сплошная адаптивная подложка-фолбэк. **Запрещены** `Material`, `NSVisualEffectView`, кастомные `LinearGradient`/блики, ручные белые обводки (`stroke`) и кастомные тени для имитации стекла; блики, преломление и окантовку рисует только система. Сайдбар и пункт управления используют `.regular`, чтобы текст оставался читаемым поверх иконок и карточек. Синий/красный бренд-акценты — только для выбранной карточки, кнопок и выхода; никаких резких переходов, «ИГРОВОЙ» бейдж в шапку не возвращать.
- **Переключатели и текст:** в настройках и пункте управления используются только системные `NSSwitch` (не самодельные круглые переключатели). Все подписи создаются через `HubLabelField`/`HubLabelCell`, которые оптически сдвигают текст на 1.5 pt вниз от геометрической середины (из-за нижнего выноса шрифта иначе текст выглядит выше центра кнопок и строк с иконками).
- **Сетка и отступы:** единые константы в `HubLayout` (`Sources/Hub/HubTheme.swift`): margin 10, gap 12, topBarHeight 60, sidebarWidthWide 214 / sidebarWidthCompact 190, libraryGutter 24. Хаб должен корректно перестраиваться под 960×600 pt и 1470×956 pt; правый желоб библиотеки отдельный, скроллбар не должен перекрывать карточки/создавать зазор. Верхняя панель кликабельна.
- **Виды библиотеки:** `HubLibraryStyle` (`EngineModels.swift`): `console` (по умолчанию) — горизонтальная лента крупных иконок без контейнеров/подложек (только сама иконка; выбранная заметно крупнее, под ней название, путь и кнопка «ИГРАТЬ»); `grid` — сетка карточек с крупными иконками; `list` — строки. Переключатель в шапке библиотеки — нативный `NSSegmentedControl` (`HubStyleSwitcher` в `HubLibraryStyles.swift`): на macOS 27 задаётся роль вкладок (`role = .tabs`, через KVC ради совместимости с macOS 26 SDK) и Apple сама рисует Liquid Glass-вкладки и системное стеклянное выделение, на macOS 26 — `borderShape = .capsule`; размер `.large` (28 pt) совпадает по толщине с кнопками «Обновить» и «Добавить игру» в шапке библиотеки, которые выровнены по середине текстового блока шапки. Подпись «Выбрано: …» вынесена на отдельную строку под «N игр · ↵ запустить» и обрезается многоточием, не наезжая на вкладки. Не заменяйте его самодельными вкладками. Выбор сохраняется через команду `setting` в `config.json` (`libraryStyle`) и восстанавливается при следующем запуске хаба. Не сбрасывайте выбранную игру при смене вида.
- **Библиотека как единое целое и Fade Edges:** страница библиотеки занимает всё окно (под сайдбаром и верхней панелью; `HubRootView` кладёт `libraryView` под `sidebar`/`topBar`), а контент выравнивается по `contentLeft` (сайдбар + зазор), поэтому стекло сайдбара перекрывает ленту «Консоли». Края маскируются градиентами (`CAGradientLayer.mask`): у «Сетки»/«Списка» и настроек — вертикальные fade сверху и снизу, у «Консоли» — горизонтальный fade слева под сайдбаром и у правого края. **Маску обязательно вешать на неподвижный слой (обёртка `scrollHost` вокруг скролла или `consoleView.layer`), а не на `NSClipView`/документ/сам `NSScrollView`:** слой clip-вью прокручивается вместе с контентом, и fade «уезжает» при скролле, а на слое `NSScrollView` маска у AppKit не применяется. Слой flipped-вью перевёрнут: `startPoint.y = 0` — верх, `1` — низ. Верх прозрачен до `headerBottom` и плавно проявляется на `topFadeIn = 24` ниже, чтобы заголовок и подзаголовок были читаемы поверх скролла; низ затухает на `fadeBottomH = 56` у самой границы окна, а контент заходит в fade на 20 pt (нет пустого зазора снизу). Тени/layer-backed `NSImageView` на macOS 27 могут не рисовать саму иконку — для иконок используйте обычный `NSImageView` без слоя/тени.
- **Hover при прокрутке/стрелках:** `HubScrollView` при любом изменении положения clip-вью (колесо, программный `scroll(to:)`, `reveal` по стрелкам в библиотеке и настройках) вызывает `HubHoverGate.noteScroll()`, который на 0.28 с подавляет `mouseEntered`/`mouseMoved` и сбрасывает `hovering` у контролов; `HubRootView.handle` делает то же при навигации с клавиатуры/геймпада. Без этого карточки/строки, проезжающие под неподвижным курсором, все подсвечиваются как наведённые. Не отключайте `postsBoundsChangedNotifications` и не убирайте проверку `HubHoverGate.isScrolling` в `HubControl`.
- **Без горизонтального сдвига:** `HubClipView` держит `bounds.origin.x = 0`, а `HubScrollView.scrollWheel` гасит горизонтальную составляющую жеста (в том числе на трекпаде). Сетка, список и настройки не должны сдвигаться по горизонтали; у «Консоли» горизонтальная прокрутка своя.
- **Карточка «Сетки»:** кружок с треугольником у выбранной карточки — кликабельная кнопка запуска (`HubGameCard.onPlay` → выбор + `onLaunch`), треугольник `HubPlayGlyph` рисуется по центру кружка; не заменяйте её декоративным `HubFlippedView`.
- **Пункт управления** (`HubControlCenter.swift`): яркость/громкость (системные, через `SystemControls`), Wi‑Fi (CoreWLAN) и Bluetooth (CoreBluetooth). Для Bluetooth используется системная template-иконка `NSImage(named: NSImage.bluetoothTemplateName)` с символьной конфигурацией, а не антенна/мобильная сеть. Панель закрывается кликом вне и `Esc`. Запрос Bluetooth-разрешения появляется только при первом нажатии переключателя; без разрешения строка показывает «Нет доступа». Открытие и закрытие панели анимированы в `HubRootView` (появление — fade + лёгкий scale/сдвиг ~0.22 с easeOut, затухание ~0.16 с easeIn); логическое состояние — `controlCenterOpen`, а токен `controlCenterAnimToken` защищает от гонок при быстрых переключениях. При `accessibilityDisplayShouldReduceMotion` анимация мгновенная. Не проверяйте только `isHidden` в логике открытия/закрытия.
- **Окно хаба:** безрамочное, на весь главный экран, `NSApp.setActivationPolicy(.accessory)`, `window.level = .statusBar` (25) — выше невидимого окна системного меню (уровень 24), чтобы физические клики в верхней полосе доходили до хаба. Не поднимайте и не опускайте уровень без проверки: системный UI скриншотов использует слои ~1498/2147483631, хаб его не перекрывает.
- **Диалог «Добавить игру»:** на время `NSOpenPanel` уровень окна хаба временно опускается до `.normal`, сам диалог ставится на `.modalPanel`, после закрытия уровень возвращается на `.statusBar`, а хаб снова становится ключевым (`HubApp.hubBrowseGame`, `activeOpenPanel`). Не открывайте панель поверх окна `.statusBar` без этого — она окажется под хабом и будет не видна. Пока `activeOpenPanel != nil`, локальный монитор клавиатуры и опрос геймпада не перехватывают ввод, чтобы стрелки/Return/Esc работали в диалоге.
- **Сворачивание сайдбара:** `HubRootView.setSidebarCollapsed` запускает плавную анимацию (`sidebarSlide` 0→1, таймер 60 Гц, easeInOut ~0.28 с): сайдбар уезжает за левый край и растворяется, а `pageFrame` синхронно интерполирует `contentX`, поэтому контент библиотеки/настроек плавно растягивается до левого отступа. `sidebarCollapsed` — только целевое состояние; не заменяйте анимацию мгновенным `isHidden`/layout и сохраняйте обработку `accessibilityDisplayShouldReduceMotion` (мгновенный переход). Во время анимации пересчитывается только видимая страница, скрытая получает актуальный `contentLeft` в `layoutPages()` при показе.
- **Клавиатура и геймпад:** локальный монитор `NSEvent` в `HubApp.handleKey` (`Sources/Hub/HubApp.swift`): стрелки, `Return`/пробел — выбор/запуск, `Esc` — назад, `Tab`/`Shift+Tab` — «Игры ↔ Настройки», `⌘Q` — выход из режима. Геймпад опрашивается через `GameController` (крестовина/стик, A, B, Menu). **Важно:** `handleKey` возвращает `true` (съедает событие) для клавиш с `Command`, `Option`, `Control`, `Shift` (кроме обработки `⌘Q`/`Tab`), но системные сочетания скриншотов (`⌘⇧3/4/5/6`, в том числе с `⌃` — в буфер) явно пропускаются насквозь (`return false` для keyCode 20/21/22/23 с `⌘⇧`). Не убирайте это исключение, иначе скриншоты перестанут работать при открытом хабе.
- **Запуск игры из хаба:** клик/Return → `hubLaunchGame` → `hubPlay` агенту → хаб показывает экран загрузки (`HubLoadingView`) → агент запускает/активирует игру, ждёт окно и сворачивает его в полноэкранный режим (Accessibility; без разрешения — просто активирует) → по готовности окна (или таймауту) агент убивает хаб и показывает HUD → после выхода игры снова открывает интерактивный хаб. Ошибки запуска приходят уведомлением `cancelLoading` (`HubToastView`). При выходе по `exit`/`⌘Q`/`⌃⌥⌘G` хаб показывает экран «Выключаю режим…» (`showShutdown`) и живёт до завершения восстановления. При включении режима до готовности агента показывается такой же полноэкранный экран «Включаю игровой режим…» (`showEntering`, режим `LoadingMode.enter`), затем он плавно сменяется библиотекой.
- **Стиль кода хаба:** AppKit-вьюхи — `NSView`-сабклассы (часто `HubFlippedView`), ручной `layout()`, общие цвета/шрифты/хелперы из `HubTheme`. Не тащите SwiftUI и внешние библиотеки.

## Конфигурация (config.json)

Путь: `~/Library/Application Support/GameMode/config.json`. Значения по умолчанию в `GameModeConfig` (`Sources/EngineModels.swift`):

| Ключ | По умолчанию | Смысл |
|---|---|---|
| `reopenApps` | `true` | открывать закрытые приложения после выхода |
| `quitApps` | `true` | закрывать обычные приложения при входе |
| `killUIChrome` | `true` | Dock/меню-бар/NC/Finder/Siri/виджеты/обои |
| `killBackgroundAgents` | `true` | убивать фоновые демоны и XPC-помощники без KeepAlive |
| `killExtensions` | `true` | убивать расширения виджетов/обоев |
| `preventSleep` | `true` | `IOPMAssertion` против сна в режиме |
| `displayMode` | `"lowest"` | `"lowest"` / `"keep"` / `"ШxВ"` |
| `topHogsCount` | `10` | сколько топ-RSS процессов добивать при входе (`0` — выкл.) |
| `keepBundleIDs` | `[]` | bundle id, которые никогда не закрывать |
| `keepAppNames` | `[]` | имена приложений/процессов-исключений (без учёта регистра; защищает и помощники) |
| `gameFolders` | `[]` | доп. папки для поиска игр (до 3 уровней) |
| `libraryStyle` | `"console"` | `"console"` / `"grid"` / `"list"` |

- Конфиг читается при каждом входе в режим и при обновлении настроек; `libraryStyle` хаб читает один раз при запуске, а изменения сразу отправляет агенту. Не затирайте пользовательский `config.json` дефолтами: на машине разработчика в нём могут быть keep-исключения (например, для OpenCode/текущей сессии) и `topHogsCount: 0`. Это локальные настройки, не часть репозитория.
- `README.md` синхронизирован с кодом: значение по умолчанию для `libraryStyle` — `"console"`. Источник правды — `EngineModels.swift`; при правках документации сверяйтесь с ним.
- Команда `setting` из хаба принимает ключи `quitApps`, `reopenApps`, `preventSleep`, `libraryStyle`; `display` — spec режима. Добавляя настройку в UI, не забудьте ветку в `applyHubSetting` (`AppDelegate.swift`), сохранение в `config.json`, обновление `HubSettingsView`/`HubRootView` и README.

## Проверка и тестирование

- Автотестов (XCTest) в проекте нет. Минимальная проверка после правок: `./build.sh` (или `./install.sh` для живой проверки), затем `./tools/test-build.sh`. После изменения упаковки — `./tools/package.sh && ./tools/test-package.sh`. Для релиза CI дополнительно собирает обе архитектуры.
- **Не оставляйте режим включённым после тестов.** Штатный выход: `~/.local/bin/gamemode off`; проверка: `gamemode status` должен сказать «выключен». Если агент завис: `pkill -9 -x GameMode` и снова `gamemode off` — CLI сам восстановит систему по `state.json`. После аварийного теста убедитесь, что `state.json` и `dock-backup.plist` удалены, а Dock/разрешение/приложения вернулись.
- **Осторожно с активными приложениями пользователя:** `gamemode on` закрывает все обычные приложения, кроме `keepBundleIDs`/`keepAppNames`. В локальном конфиге пользователя OpenCode и его помощники обычно внесены в keep-списки — не удаляйте их и не запускайте сценарии, которые могут завершить текущую сессию. Не убивайте `OpenCode`/`opencode`/`SafariPlatformSupport.Helper`.
- **Не переключайте Wi‑Fi/Bluetooth в автотестах** — это системные настройки, они влияют на весь Mac и могут отключить периферию. Проверять UI можно по коду/сборке или с согласия пользователя.
- **Синтетические нажатия клавиш** (`osascript`/`System Events`) обычно недоступны без Accessibility, поэтому горячие клавиши и системные сочетания проверяет пользователь физически. Для снимков экрана из shell работает `/usr/sbin/screencapture -x /tmp/file.png` (без интерактивного UI). Интерактивный `screencapture -i` создаёт окна на слоях 1498/2147483631 — уровень окна хаба 25 им не мешает.
- После пересборки/переустановки ad-hoc приложения macOS может сбросить разрешения. Accessibility нужен для перехвата медиа-клавиш и разворота окна игры: на macOS 27+ это **«Системные настройки → Конфиденциальность и безопасность → Обход защиты системы и приложений»** (System & App Protection Override, кнопка «+», затем включить «Управление всем Mac и всеми приложениями»), на macOS 26 и старше — «Универсальный доступ». Bluetooth-доступ запрашивается при первом нажатии переключателя Bluetooth в хабе. В логе агента ищите строки про перехват/разрешение.
- При отладке хаба учитывайте: `HubApp` завершается сам, если нет активного `state.json` в режиме `--hub` дольше ~3 с или если агент исчез; для интерактивного хаба нужен запущенный агент и активный режим. Вручную хаб запускать бессмысленно без агента.
- Полезные диагностические команды: `ps -o pid,lstart,comm -p $(pgrep -x GameMode)`; `pgrep -fl GameModeHub`; `plutil -p ~/Library/Preferences/com.apple.symbolichotkeys.plist`; `log show --last 5m --predicate 'process == "screencaptureui"'` (системный `/usr/bin/log`, не zsh-встроенный `log`). Для проверки прав: `AXIsProcessTrusted()` / `CGPreflightScreenCaptureAccess()` / `CGPreflightPostEventAccess()` в маленькой Swift-программе или через логи агента.

## Известные особенности и подводные камни

- **Скриншоты в хабе:** `HubApp.handleKey` пропускает системные сочетания `⌘⇧3/4/5/6` (keyCode 20/21/22/23) насквозь; если скриншоты снова перестанут работать при открытом хабе, проверяйте это исключение в первую очередь. `com.apple.replayd` входит в `backgroundAgentLabels`, и watchdog может повторно добивать его при RSS ≥ 50 МБ (до 3 раз), но это не ломает `screencapture -x`; при жалобах на скриншоты проверяйте обработку клавиш в хабе и системные горячие клавиши, а не только `replayd`.
- **Списки под macOS 27:** после крупного обновления системы имена процессов/plist'ов могут измениться — тогда правьте `uiTargets`, `backgroundAgentLabels`, `backgroundXPCHelperNames`, `protectedHogNames`. Не расширяйте списки «на глаз»: сначала снимите живой снимок процессов в режиме.
- **KeepAlive-задания:** их бесполезно убивать (launchd поднимет снова), поэтому UI-агенты не убиваются, а ловятся в эмбриональном состоянии (kill → дождаться перезапуска → SIGSTOP), фоновые — только без KeepAlive. Для UI-агентов с `pid = 0` watchdog ждёт появления процесса.
- **Загрузка игр:** внешние тома (`/Volumes/...`) автоматически не сканируются (системный запрос доступа); нужную папку добавляют в `gameFolders`. Плоские iOS-бандлы PlayCover не показываются — показывается сам PlayCover. Скриптовые обёртки/лаунчеры могут закрываться раньше игры — режим всё равно возвращает хаб.
- **Проверка состояния при отладке:** `gamemode status` при активном режиме печатает фазу, статистику, замороженных агентов, закрытые приложения и предупреждает, если агент не запущен, а `state.json` активен. `gamemode log` показывает последние 40 строк журнала. Подробности формата и пользовательских сценариев — в `README.md` (разделы «Что именно происходит при входе/выходе», «Устойчивость и аварийные ситуации», «Настройки», «Ограничения и предостережения»).

## Карта исходников

| Файл / группа | Ответственность |
|---|---|
| `Sources/main.swift` | точка входа агента (AppKit, `.accessory`) |
| `Sources/AppDelegate.swift` | жизненный цикл агента, меню-бар, горячие клавиши `⌃⌥⌘G`/`⌃⌥⌘H`, `command.txt`, вход/выход, запуск игр и возврат в хаб, хаб-процесс и его перезапуск, `IOPMAssertion` |
| `Sources/EngineModels.swift` | `HubLibraryStyle`, `GameModeConfig`, `PlayCommand`, `GameModeState`, `DisplayModeRecord`, `FrozenItem`, `KilledAgent`, `QuitCandidate`, `KilledHog` |
| `Sources/Engine.swift` | `GameModeEngine.shared`: пути, конфиг/состояние/лог, `uiTargets`, `backgroundAgentLabels`, `backgroundXPCHelperNames`, вход `enter()` |
| `Sources/EngineSys.swift` | системные утилиты: pid/пути/RSS, `run`, plist/launchctl, расширения, карантин агентов, `killBackgroundAgents`, `quitApps` |
| `Sources/EngineRestore.swift` | Dock-бэкап/восстановление, `exit()`, watchdog `enforceFrozen()`, `updateReopenApps` |
| `Sources/EngineDisplay.swift` | режимы дисплея: выбор, переключение при входе/на лету, восстановление |
| `Sources/EngineHogs.swift` | топ прожорливых, защита (`HogProtection`), `enforceTopHogs`, `keepAlivePrograms` |
| `Sources/GameLibrary.swift` | поиск установленных игр (`discoveredGames`, `findGame`, Steam/Epic/CrossOver, `gameFolders`) |
| `Sources/GameWindow.swift` | активация окна игры, разворот через Accessibility (`AXFullScreen`/растягивание), проверка/запрос разрешения |
| `Sources/SystemControls.swift` | яркость (DisplayServices динамически), громкость/mute (CoreAudio) |
| `Sources/HubProtocol.swift` | `HubNotify`, `HubLaunchMode`, `HubLaunchOptions` |
| `Sources/OSD.swift`, `Sources/MediaKeys.swift`, `Sources/HUD.swift` | OSD яркости/громкости, перехват аппаратных клавиш, HUD-пилюля |
| `Sources/Launcher.swift` | окно лаунчера (список игр, выбор разрешения) |
| `Sources/CLI/main.swift` | CLI `gamemode` |
| `Sources/Hub/main.swift` | точка входа хаба; разбирает аргументы и запускает `HubAppDelegate` |
| `Sources/Hub/HubApp.swift` | окно хаба, таймеры, клавиатура/геймпад, наблюдатели, watchdog, команды агенту |
| `Sources/Hub/HubRootView.swift` | корневая вьюха, страницы, делегат `HubRootDelegate`, тосты, загрузка/включение/выключение, анимация пункта управления, раскладка |
| `Sources/Hub/HubTheme.swift` | `HubLayout`, `HubTheme`, цвета/шрифты, фон, `HubGlassPanel` (системный `NSGlassEffectView` + фолбэк), glass API |
| `Sources/Hub/HubWidgets.swift` | общие виджеты (кнопки, переключатели, слайдеры, сегменты и т.п.) |
| `Sources/Hub/HubTopBar.swift`, `HubSidebar.swift` | верхняя панель и боковая панель |
| `Sources/Hub/HubLibraryView.swift` | страница библиотеки, вид «Сетка», карточка игры |
| `Sources/Hub/HubLibraryStyles.swift` | общая база видов, «Список», «Консоль», переключатель вида, пустое состояние/загрузка |
| `Sources/Hub/HubControlCenter.swift` | Wi‑Fi/Bluetooth, слайдеры яркости/громкости, панель пункта управления |
| `Sources/Hub/HubSettingsView.swift` | страница настроек (разрешение, переключатели) |
| `Sources/Hub/HubLoadingView.swift` | экраны загрузки, включения и выключения режима |
| `Resources/AppIcon.icns`, `Resources/AppIcon-1024.png`, `tools/make_icon.swift` | иконка приложения |
| `docs/screenshots/*.jpg` | скриншоты интерфейса для `README.md` (хаб, экран включения режима) |
| `build.sh`, `install.sh`, `tools/*.sh`, `.github/workflows/ci.yml` | сборка, установка, упаковка, проверки и CI |

## Чек-лист перед завершением задачи

1. Понять, какие цели затронуты (агент / хаб / CLI / скрипты), и при добавлении файлов обновить `build.sh`.
2. Сохранить обратную совместимость `config.json`/`state.json` и crash-safety фаз.
3. Собрать и проверить: `./build.sh && ./tools/test-build.sh` (при изменении упаковки — ещё `package`/`test-package`). Для живой проверки — `./install.sh` (помнить о сбросе TCC после ad-hoc пересборки).
4. Если менялось поведение хаба — проверить раскладку на 960×600 и 1470×956 pt, стили библиотеки, `⌘Q`/навигацию, прохождение системных скриншот-сочетаний.
5. Убедиться, что режим выключен (`gamemode status` → «выключен»), Wi‑Fi/Bluetooth не тронуты, OpenCode и пользовательские keep-приложения живы.
6. Обновить `README.md`/`AGENTS.md` при изменении пользовательского поведения, конфига, сборки или архитектуры. Не коммитить локальные артефакты и персональный `config.json`.
