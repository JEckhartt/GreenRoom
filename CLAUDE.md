# Green Room: guide for Claude

Character chat app for one person's iPhone: a web app in a Capacitor shell. No server and no login; everything is stored on the device. `README.md` describes what every feature does; this file is about working on the code.

UI text, comments and commit messages are in English, also when the conversation isn't.

## Finding your way

The whole app (CSS, HTML and JavaScript) is `index.html`: over 1 MB, about 14,000 lines. **Never read it in full.** Start from its section markers, then read only the range you need:

```
grep -n '^// ----------' index.html          # JavaScript sections
grep -n '/\* ----------' index.html          # CSS sections
grep -n 'class="view"' index.html            # screens
grep -nE 'function renderList|renderList\(' index.html   # a function and who calls it
```

Order in the file: a small script in `<head>` (account + theme, before anything is drawn), the CSS, one `<section class="view">` per screen, then one big script. Many comments say *why* something is the way it is, often after an iOS bug. Read them before changing code, and keep them true.

| Looking for | Start at |
|---|---|
| Screens opening and closing, menus | `openView`, `closeView`, `showSheet` |
| Characters, personas (list, grid, folders) | `renderList`, `row`, `gestures`, `setThumb` |
| Editor, profile | `openEditor`, `saveEditor`, `renderProfile` |
| Alts (versions of a character) | `altsOf`, `joinAlts`, `oneEach`, `nameAlt` |
| Chats screen; an open chat | `renderChats`; `openChat`, `render`, `addBubble` |
| Sending a message | `send` → `buildMessages` → `aiTurn` → `streamChat` |
| Group chats | `groupRun`, `pickSpeakers` |
| Prompt text and block order | `buildMessagesInner`, `blockTexts`, `layoutFor` |
| Memory, tracker | `runSummary`, `maybeAutoMem`, `trkRun` |
| Look and themes | `LOOK_DEFAULTS`, `applyLook`, `activeLook` |
| Settings; Chat settings | `buildSettings`, `setStPage`; `openChatSettings`, `setCsTab` |
| Stories | `writeStory`, `openBook`, `openReader` |
| Backup | `writeBackup`, `readBackup`, `importBackup` |

Other files: `fonts/` and `lib/` (bundled, so nothing loads from the internet), `ios/App/App/*.swift` (native parts), `proxy.js` (optional local proxy, not in the app).

## How the code works

- Plain JavaScript in one classic script: no framework, modules, bundler or TypeScript. `$('id')` is `getElementById`. Keep it that way.
- The script runs top to bottom at start. A `const` or `let` used during start-up must be defined above that point.
- `cur` is the open chat (`{ chat, c: character, p: persona or null }`), `history` its messages, `busy` whether the AI is writing. All three can change while you `await`. Take `const s = cur, hist = history` first, save to those, and check `cur?.chat.id === s.chat.id` before touching the screen.
- AI requests go through `streamChat` (it logs them and handles Stop). Other requests to a proxy use `pfetch`, never bare `fetch`: in the app they must go out through iOS.
- `setBusy(true)` always pairs with `setBusy(false)` in a `finally`.
- Text from users, cards or the AI goes in with `textContent`, `rich()` (Markdown), `sanitizeHtml()` or `escHtml()`, never raw in `innerHTML`.

## Stored data: people's chats depend on this

- `localStorage`, through `store.get/set/del` (adds the account's prefix): `cfg`, `folders`, `albums`, `stories` and small view state. It holds 5 MB at 2 bytes a character; when it's full, saves fail.
- `chars`, `personas`, `chats`, `lorebooks` and `npcs` go through the same `store.get/set`, but are stored in IndexedDB as `list.<name>` (`LISTS`, `openLists`). `store.set` returns before they are stored: `await store.saved('chars')` says whether it worked, `store.flush()` waits for all (do that before `location.reload()`). In a backup they are still under `storage`.
- So the app's code is in `<script type="text/plain" id="appCode">` and runs once those lists are read.
- IndexedDB, through `idb`: messages (`m.<chatId>`, use `msgGet`/`msgSet`), pictures (`av_`, `img_`, `alb_`), files, story text, vector indexes. Anything large goes here.
- Renaming or restructuring a stored field needs a one-time migration at start-up that keeps old data working; see the `Boot` section for examples. Never drop data you don't recognise.
- The backup copies all of `localStorage` under the prefix, the lists and all of `idb`, so new data is included by itself. Its file format has never changed: old backups must keep importing.
- New records in `idb` that belong to a chat or character are also removed in `deleteChat` / `deleteItems`.
- Never change the app ID `app.greenroom.chat`: iOS would install a second, empty app.

## Built-in prompts

The Built-in prompts page reads prompt texts out of the app's own source code, so their form matters:

- Wrap every instruction the app sends: `` BP('group.name')`…` `` for templates, `BPS('group.name', '…')` for plain strings.
- List it in `BUILTIN_PROMPTS` with the **literal start of that text as it is in the source**. Change the first words of a prompt and you change that entry too.
- Name new `${expressions}` in `BP_NAMES`.
- Keep existing ids: edits people made are saved under them.

## Look

- Colours come from the theme variables (`--bg`, `--ink`, `--ink-soft`, `--line`, `--field`, `--card`, …), never fixed values. Accent as text is `--accent-ink`; text on the accent is `--on-accent`.
- One design, five palettes: `plain` (called Dark in the app, the default), `original` (called Auto: follows the phone's light or dark), `light`, `dim`, `green`, each with any accent. The design is the last section of the CSS (`The design`), written on `html[data-theme]`; it lies over the older rules above it, so look there first when a rule seems to do nothing. It must not override anything Look can change. Use its in-between greys (`--bar`, `--box`, `--edge`, `--val`, `--dim`, …) and `--on-pic` for text on a picture. Check at least one light and one dark.
- iPhone runs WebKit, not Chrome: a `<button>` as `display: block` with `align-items: flex-start` shrinks its content (a 100% wide picture became 0 wide). Check layout in WebKit (e.g. WebKitGTK's MiniBrowser) with many characters, open folders, long names and pictures that aren't 3:4.
- Style outside chats: editorial. A big title, thin lines instead of cards, small spaced capitals for details. On pages with settings or fields, every section starts with a title bar (`.group-title`, `.jan-h`) that stays on top while you scroll; text buttons there have no capitals.
- **Characters, Personas, Lorebooks and Albums share one CSS block** (`:is(#chars, #personas, #lorebooks, #albums)`), and Characters and Personas also share `renderList` and `row`. For a change to one screen only, scope it to that screen's id.
- Characters has a list, a compact list and a grid, plus folders, search, the All switch, swipe actions and multi-select. Check each one your change touches.
- The Chat screen's look is settled: leave it alone when restyling other screens.
- Keep clear of the notch and home bar with `--sat` and `--sab`. Buttons with only an icon get an `aria-label`.

## iPhone limits

- iOS closes the app when it uses too much memory. Show pictures with `setThumb` or `shrinkSrc`, not full size in lists, and handle large files in pieces.
- Typing lag has been hard to get rid of. Do no layout work on each key press, and attach editing listeners only while editing.
- Desktop Chrome doesn't reproduce iOS keyboard, selection and scrolling behaviour. Say so when a change there is untested on the phone.

## Native code (Swift)

There is no Mac: Swift is compiled only by GitHub Actions, so after a push that touches `ios/`, check that the run succeeded.

- New Swift file: put it in `ios/App/App/`, add it to `project.pbxproj` in all four places (search for `StoryPdf.swift`), and register the plugin in `MainViewController` (in `NativeStream.swift`).
- Call plugins as `window.Capacitor?.Plugins?.Name`, with a fallback, so the app also runs in a browser.
- npm plugin: install it, then `npx cap sync ios`. Don't edit `ios/App/CapApp-SPM/Package.swift` by hand.
- A new permission needs its usage text in `Info.plist`, or iOS ends the app when it asks.
- The IPA is unsigned and gets signed later with a certificate we don't control. Features that need an entitlement (push, HealthKit, iCloud, App Groups for widgets) may not work: ask before building one.

## Checking a change

There are no automated tests. Before saying something works, run the app in a browser: serve the repo root (`python3 -m http.server`; no build needed) and open it with Playwright at iPhone size (390 × 844, touch). Look at a screenshot and check that there are no page errors.

Test data, in the page (makes 15 characters and 7 personas):

```js
await createDummy(); localStorage.setItem('gr.dummyOn', '1');
sessionStorage.setItem('gr.account', 'dummy'); location.reload();
```

Replies without an API key: let the test server answer `POST /api/v1/chat/completions` with a streamed reply (`data: {"choices":[{"delta":{"content":"Hi"}}]}`, then `data: [DONE]`), and then:

```js
cfg.proxies = [{ id: 'fake', name: 'Fake', url: location.origin + '/api/v1', key: 'x', model: 'fake' }];
cfg.proxyId = 'fake'; saveCfg();
await newChat(chars[0].id, personas[0].id); closeView('chatset');
await send('Hi');
```

After changing prompts, this must return an empty list:

```js
BUILTIN_PROMPTS.flatMap(g => g[2].flatMap(i => i[2].map(x => x[0]))).filter(id => !bpParts(id))
```

## Git and releases

- The default branch is `claude/sharp-albattani-wjpum5`; there is no `main`. Start new work from it.
- Every push builds an IPA. **A push to the default branch also replaces the `latest-build` release, which is the version that gets installed.** Use another branch unless asked to release; its IPA is under the run's artifacts (`GreenRoom-ipa`).
- One change per commit, with a short title that says what changed for the user. Update `README.md` in the same commit when behaviour changes.
- This repository is public: never commit API keys, backups or personal chats.
- Discover, Play and Storyline were removed on purpose. The code that still mentions them cleans up old data; don't build on it. The Library (EPUB books with translations) was removed too: books people had added are still stored (`books`, `book_…`, `bookcover_…`, `btr_…`) and still go into backups.
