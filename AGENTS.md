# AGENTS.md

Instructions for AI coding agents (Claude Code, Codex, Gemini CLI, Aider, …) working in this repo.

## What this project is

A **mobile-first Flutter app (Android is the primary target)** for monitoring and controlling AI coding agents that run on the owner's always-on main PC, which acts as the "server". The owner uses it while away from the computer to:

- prompt agents and chat with them
- run commands in project folders on the PC
- assign agents to a specific folder or task
- watch agent status, git branches, test results and task progress
- have several agents work on a project at the same time

**Current state:** every screen is built. The app shows either built-in demo data (`MockAgentBackend`) or the real PC through the **server in `server/`**, which drives the agent CLIs (`LocalAgentBackend`) and also serves the web build. Settings > Server switches between them. The phone reaches the PC over Tailscale (`tailscale serve` in front of the server, which listens on localhost only).

## Features and screens

| Screen | Route | Contents |
|---|---|---|
| Sessions (home) | `/sessions` (shell) | Every chat across agents and projects (`sessionsProvider`): the PC link, "Needs you" (waiting or failed), "Recent", search, and a docked composer with project and agent pickers that starts a new chat and opens it |
| Overview | `/dashboard` (shell) | PC connection and ping, active agents, stat tiles (active agents, running tasks, test pass rate, done in 24h), 7-day completion bars, activity feed, recent projects |
| Projects | `/projects` (shell) | All/Active filter chips; projects with running agents above "Other projects" |
| Project Dashboard | `/project/:id` (full screen) | Tabs: Overview (agent, task and test summary, agents, branch, current task progress and steps), Tests (runs with failing tests), History (past tasks and activity log). A FAB opens "Run command" (with the project's quick commands as chips; "Edit" adds, edits, deletes, reorders or resets them, saved on the PC as `Project.quickCommands` via `setQuickCommands`) and an app-bar action opens "Assign agent" |
| Agents | `/agents` (shell) | Status filter chips and agent rows grouped by need |
| Agent Screen (chat) | `/agent/:id?chat=&project=` (full screen) | Opens `chat`, else the agent's latest chat in `project` (a draft that is created on the first prompt if there is none), else its latest chat. Header with the chat title over "agent · project" and its status; tapping it opens the chats sheet (General plus one section per project, new chat buttons, switch agent). Greeting with suggestions while empty. The owner's messages are bubbles, replies are plain full-width text, and each stretch of work is one quiet collapsed row (`ThinkingBubble`) that lists its steps. Question cards (`QuestionCard`, Claude Code style: a tab per question, numbered options or checkboxes, "Other" with a text field, Submit; typing in the composer answers in your own words instead). `Composer` with the model and effort pill (model sheet), the context ring (usage sheet) and stop while the agent runs; typing `/` lists slash commands above it in an `OverlayPortal`. New/rename/clear/delete chat, assign to folder/task, stop |
| Tasks | `/tasks` (shell) | Two views picked by chips under the header. **Agent queue:** grouped as Active, Waiting, Backlog, Done (kanban columns on wide screens); rows show title, agent, project and state; task details sheet (with its attached files, each deletable). **My lists:** the user's own to-do lists (`TodoList`/`TodoItem`) with progress, timeline and overdue count. The FAB follows the view (New task / New list) |
| New Task | `/new-task?project=&title=&notes=&agent=&list=&item=` (full screen, all optional) | Assistant-style page: greeting, and docked at the bottom template chips, a suggest chip and a composer card whose text becomes the task title, a notes field (the task `description`) with an attach button, and project and agent dropdown buttons (`MenuAnchor`) inside it (no agent means backlog). Opened from the Tasks FAB, the Overview "+" and a to-do's "send to agent", which prefills it and links the task to the to-do (`list`/`item` → `TodoLink`) |
| To-do list | `/list/:id` (full screen) | Open items soonest due first, collapsible Done. Items are tagged with projects and agents, have an optional start and due date, and can be handed off as a prefilled agent task, whose state then shows on the item. Rename, clear done, delete |
| Settings | `/settings` (shell) | Demo data / My PC switch, PC URL and access token, live connection status and test, simulation toggle (demo only), theme, and on Android only push notification status, per-event toggles and a test button. Everything is saved with shared_preferences |

**Agent status system:** `running`, `waiting`, `completed`, `failed` and `idle`. Every status, task-state, test, log, to-do due-date, PC-connection and usage-level (`usageVisual`) visual comes from `lib/widgets/status/status_visuals.dart`, so reuse `StatusDot`, `StatusBadge` and `AgentAvatar` instead of restyling them per screen.

## Architecture

```
packages/agent_core/        pure Dart, shared by app and server: models (with toJson/fromJson), the AgentBackend contract, MockAgentBackend + seed, protocol.dart (ApiPaths, Topics, WebSocket frames)
server/                     the PC server (shelf): bin/server.dart · lib/api.dart (REST + WebSocket + static web app) · local_backend.dart (real agents, state.json persistence) · runners/ (Claude Code, Codex, Gemini CLI, Aider) · push/ (PushNotifier, FcmSender) · process_utils.dart (runShell, git branch) · config.dart · tool/install_task.ps1 (autostart at log on) · tool/install_hook.dart (desktop questions hook)
lib/
  main.dart                 loads SharedPreferences, shows stray BackendExceptions as snackbars, ProviderScope(child: App())
  app/                      app.dart (MaterialApp.router) · app_version.dart (version shown in About) · router.dart (go_router + AppRoutes) · shell_scaffold.dart (menu drawer on phones, side rail from 840dp) · theme.dart (M3 light/dark + StatusColors and AppSurfaces ThemeExtensions)
  data/models/models.dart   re-exports package:agent_core/models.dart
  data/backend/             http_backend.dart (HttpAgentBackend, ConnectionStatus, BackendException) · socket_connect*.dart (WebSocket with native pings)
  data/push/                push_messaging.dart (PushMessaging, FirebasePushMessaging)
  providers/                backend_providers.dart (streams + derived views) · settings_provider.dart · push_provider.dart (PushController)
  widgets/                  shared rows (AgentTile, TaskTile, ProjectTile), common.dart (SectionHeader, GroupedBlock, EmptyState, AsyncValueView, StatTile, InfoChip)
                            page.dart (AppPage, CollapsingHeader, HeaderCapsule, HeaderLeading, ShellMenu) · layout.dart (Breakpoints, ContentWidth, ResponsiveGrid, KeyboardScope) · composer.dart (Composer, ComposerPill, ContextButton) · prompt_bar.dart (AiOrb, PromptBarFrame, PromptGreeting, submitOnEnter)
  widgets/status/           status system (see above)
  widgets/sheets/           app_sheet (showAppSheet, SheetHeader, SheetNotice) · assign_agent, run_command, todo_list, todo_item, model (model and effort), usage (context and limits) bottom sheets
  features/<area>/          one folder per screen area
  utils/time_format.dart    timeAgo, formatDuration, clockTime
tool/bump_version.dart      bumps pubspec.yaml and lib/app/app_version.dart together
```

### Data flow
- The UI never touches a backend class directly.
  - It watches providers in `backend_providers.dart` (`agentsProvider`, `projectsProvider`, `tasksProvider`, `chatsProvider`, `messagesProvider(chatId)`, plus derived ones like `agentProvider(id)`, `latestChatProvider`, `taskForTodoProvider`, `tasksByStateProvider` and `dashboardStatsProvider`).
  - It triggers actions with `ref.read(backendProvider).someAction(...)`.
- **`AgentBackend`** (`packages/agent_core/lib/src/backend/agent_backend.dart`) is the only contract with the PC. Each `watch*` stream emits a full snapshot straight away and again on every change.
- **Sessions:** `Agent.activeChatId` is the chat of the agent's latest turn, so `sessionsProvider` can say which chat its status is about. It is null from servers older than 5.0, where the latest chat stands in.
- **Chats:** every agent has a default "General" `AgentChat` whose id is the agent id; other chats belong to one project. Messages, prompts and CLI sessions are per chat. `Agent.projectIds` lists every project an agent belongs to (`setAgentProjects`); `projectId`/`workingDir` are where it works right now, and a prompt in a project chat moves it there.
- **Models, usage and slash commands:**
  - `Agent.model`/`effort` are the owner's picks (null = CLI default), set with `setAgentModel`; `activeModel` is what the CLI last reported and `usage` (`UsageLimits`) its account limits. Backends pass each new report through `trackingDays`, which keeps each weekly window's `dayStart` (the share used when the day began); `dailyPace` turns it into today's even share of what is left until the reset, shown as a "Today" bar under each weekly bar in the usage sheet. `AgentChat.context` (`ContextUsage`) is how full that chat's CLI session is.
  - `watchAgentOptions` (topic `agentOptions`) lists each agent's `ModelOption`s (with supported `EffortLevel`s) and `SlashCommand`s. The server asks Claude Code with the SDK `initialize` control request at startup (no model call) and adds command names from each turn's `init`; other CLIs offer the `models` from their config entry.
  - A prompt starting with `/` is a slash command and goes to the CLI as the prompt. `/model`, `/effort` and `/clear` are answered by the backend (`builtin_commands.dart`, shared by mock and server), so they also work while the agent is busy.
- **Thinking and questions:** besides `user`/`agent`/`system`, a `ChatMessage` can be `thinking` (its `steps`: reasoning, remarks between tool calls, tools used) or `question` (its `AgentQuestion`s, with `answers` null while open, empty once given up or answered in the owner's own words). The server holds each reply text back until the turn either ends (then it is the reply) or carries on (then it becomes a thinking step). A question sets the agent to `waiting`; `answerQuestion` hands the answers to the running turn, and `sendPrompt` in that chat answers it as a free-form `response`.
- **Tasks from to-dos:** `AgentTask.description` holds the notes and `AgentTask.brief` is the title plus notes the agent receives. A `TodoLink` makes the backend tick the to-do off when the task completes and untick it if the task is reopened.
- **Attachments:**
  - `sendPrompt` and `createTask` take `files` (`FileUpload`: name and bytes, base64 in the JSON body, at most `maxAttachmentBytes`, 20 MB each). The text of a prompt may be empty when it carries files.
  - The server saves them with `saveUpload` (`server/lib/attachments.dart`) under `.attachments/<chatId>/` in the chat's folder (the project folder, or for the general chat the agent's folder or `scratch`), or `.attachments/tasks/<taskId>/` for tasks. `.attachments` holds a `.gitignore` of `*`, so git skips it without touching the project's own `.gitignore`. Deleting a chat deletes its folder; `/clear` keeps it. A task's files are deleted one at a time with `deleteTaskAttachment` (the x on their chips in the task details sheet).
  - The saved files become `ChatMessage.attachments` / `AgentTask.attachments` (`Attachment`: name, size, path). `withAttachments` appends their paths to the prompt for every CLI, and Claude Code also gets PNG/JPEG/GIF/WebP images up to the API's 5 MB as inline `image` blocks (`claudeUserMessage`).
  - In the app, `lib/widgets/attachments.dart` has `AttachButton` (`file_picker`; also the camera via `image_picker` on phones), `AttachmentChip` and `FileDropTarget`. That last one takes files pasted or dropped on the page, on web only (`file_drop_web.dart` with `package:web`; a stub elsewhere).
- **`backendProvider`** builds a `MockAgentBackend` or an `HttpAgentBackend` from the settings (mode, URL, token); changing them swaps the backend. `connectionStatusProvider` exposes the live link (null in demo mode).
- **`MockAgentBackend`** keeps state in memory. A `Timer.periodic` tick (every 3s) moves tasks forward, completes or fails them, promotes waiting tasks and adds test runs. Prompts get canned replies after `latency`. `simulate: false, latency: Duration.zero` makes it deterministic for tests.
- **Wire protocol** (`protocol.dart`): actions are JSON requests under `/api` with `Authorization: Bearer <token>`; streams are topics on one WebSocket at `/api/ws` (token in the `token` query parameter), answered with full snapshots. `HttpAgentBackend` reconnects with backoff and re-subscribes.
- **`LocalAgentBackend`** (server): agents and projects come from `server/config.json`. Claude Code runs with `--input-format stream-json`: stdin stays open during the turn so model and effort changes reach it as `set_model`/`apply_flag_settings` control requests (applied from its next step), and it closes once the result arrives. The parser (`ClaudeStreamParser`) turns `rate_limit_event`, per-message `usage`, `modelUsage.contextWindow` and `compact_boundary` into usage and context updates, and skips `<synthetic>` echoes of local commands. It also runs with `--permission-prompt-tool stdio`, so the CLI asks over stdin before using a tool its permissions don't already allow: `AskUserQuestion` becomes a `QuestionEvent` whose answer goes back as a `can_use_tool` control response (`updatedInput` with `answers`), and any other tool is allowed straight away (`replyTo`), so agents never stall on a permission prompt whatever their `extraArgs` say. One turn per agent at a time, each a CLI process with the prompt on stdin, in the chat's project folder (the default chat uses the agent's current folder, or a `scratch` folder in the data dir). Each chat keeps its CLI session id and the folder it belongs to, so the next turn in that chat resumes it. Tasks queued for an agent start when it is free, each in its own chat named after the task (`AgentTask.chatId`, made on first start and reused on re-runs while it exists and belongs to the same agent), and a finished task runs the project's `testCommand`. `runCommand` goes through PowerShell `-EncodedCommand` on Windows. State persists to `state.json` in the data dir.
- **Desktop sessions:** every 5s `LocalAgentBackend` asks `busyClaudeDirs` (`server/lib/desktop_sessions.dart`) where Claude Code is mid-turn in a session the server didn't start (terminal, VS Code, desktop app). It reads the tail of each transcript in `~/.claude/projects` (or `CLAUDE_CONFIG_DIR`) written in the last 10 minutes: a turn is open while the last main-chain message is a prompt, a tool result or an assistant message with `stop_reason` null or `tool_use`. Projects containing such a folder get `Project.busyOnDesktop`, and the chat screen shows a warning banner above the composer (sending still works).
- **Desktop questions:** `server/tool/install_hook.dart` adds a Claude Code `PermissionRequest` HTTP hook (matcher `AskUserQuestion`) to the global `~/.claude/settings.json`, posting to `ApiPaths.desktopQuestion`. Claude Code runs the hook alongside its own dialog, and whichever answers first wins. `LocalAgentBackend.askFromDesktop` posts the question in a Claude agent's "Desktop" chat for the session's project (the general chat outside every project), sets the agent `waiting` (the push notifier also fires on entering `waiting`), and holds the request until `answerQuestion`/`sendPrompt` answers it. The reply is `updatedInput` with `answers`, as in the runner's `can_use_tool` response. Every `desktopRefresh` it checks the transcript with `openQuestionId`; once the `AskUserQuestion` call has a `tool_result` (answered at the PC), the card closes and the request returns `{}`. The server's own sessions return `{}` straight away, because their `can_use_tool` request handles them.
- **Push notifications** (Android only, FCM):
  - `pushProvider` (kept alive by `App`) sends the PC a `PushDevice` (FCM token plus the `PushEvent`s in `AppSettings.notifyOn`) via `PUT /api/push/device` each time the link comes up, the toggles change or the token rotates. An empty event set unregisters the phone. Tapping a notification pushes the route that `PushController.routeFor` builds from its `agentId`/`chatId`/`projectId` data. While the app is open, a notification shows as a snackbar instead.
  - The server's `PushNotifier` compares the agent and task snapshots of any backend, so `--simulate` works too. It waits `settle` (3s) per agent, then sends each device the first `PushEvent` it asked for, in enum order (failed, completed, asked, replied, waiting). An open question sends `asked` ("<agent> has a question" with the question and its options, via `describeQuestions`) instead of `replied`. Only tasks that were `active` count, so moving a task by hand doesn't notify. Devices are stored in `push.json` in the data dir.
  - Setup: the Firebase `android/app/google-services.json` (gitignored; CI writes it from the `GOOGLE_SERVICES_JSON` secret, and without it the Google Services plugin is skipped and push is off) and a service-account key set as `firebaseServiceAccount` in `server/config.json` (gitignored as `server/firebase-service-account.json`). The channel id `agent_updates` must match in `MainActivity.kt`, `AndroidManifest.xml` and `FcmSender.channelId`.

### Navigation
- The six destinations (Sessions, Projects, Tasks, Agents, Overview, Settings) sit in a `StatefulShellRoute.indexedStack`, so each keeps its own back stack. Phones reach them from the drawer behind the round menu button (`ShellMenu`), desktop windows from the side rail. The drawer has no edge swipe, because that is Android's back gesture.
- System back closes the drawer, then pops the current destination's stack, then goes to Sessions (a `PopScope` in `ShellScaffold`); only back on Sessions closes the app.
- Project and agent detail routes are top-level routes on the root navigator, so they cover the shell.
- Use `context.push(AppRoutes.project(id))` or `AppRoutes.agent(id)` for detail screens, and `context.go(AppRoutes.tasks)` etc. to switch destinations.

## Tech stack and API notes

- Flutter 3.47 / Dart 3.13. Switch expressions, records, patterns and dot-shorthands are all fine.
- **flutter_riverpod 3.x:**
  - `StateProvider` is legacy, so don't use it. Use a `Notifier`, or keep local UI state in `State`.
  - Family arguments go through the constructor.
  - `AsyncValue.value` is nullable.
  - No code generation, no freezed and no build_runner.
- **go_router 18.**
- Keep dependencies minimal. Add a package only when it clearly pays for itself.
- When unsure of an API, read the source in `%LOCALAPPDATA%\Pub\Cache\hosted\pub.dev\` or `C:\Users\elmtc\flutter\packages\flutter\lib` instead of guessing, and avoid deprecated APIs.

## UI rules (Claude app style, mobile first, web friendly)

The look follows the Claude mobile app: warm cream or charcoal pages, flat rows, floating round header buttons, a docked composer, and a coral accent used sparingly. From One UI it keeps the ergonomics: main actions within thumb reach, bottom sheets, the back gesture and large text.

- Every screen is an `AppPage` (`lib/widgets/page.dart`): round menu or back button, a left-aligned serif title that condenses into the toolbar on scroll, slivers, optional pull-to-refresh, FAB and docked `bottomBar` (which brings its own side padding). Screens with sub-tabs use `CollapsingHeader(tabs: …)` as the only header of a `NestedScrollView` (see the project dashboard). Only the agent chat has its own compact header, built from `HeaderLeading` and `HeaderCapsule`.
- At most three header actions, plain `IconButton`s that share one capsule. Everything else goes in a `PopupMenuButton` with the tooltip "More" at the far right, with text-only items.
- Pages are flat: no gradients or glows. The serif (`serifFamily`, only bundled in weight 500) is for page titles and greetings, everything else is the system font.
- Related rows go in one `GroupedBlock` 16dp from the screen edge under a `SectionHeader` (small muted text, 24dp in). Rows are flat on the page, without cards or dividers: `ListTile`s or the shared `AgentTile`, `ProjectTile` and `TaskTile`. Use `GroupedBlock(grid: true)` for lists that should become a card grid on wide screens. Use a `Card` only for something that stands on its own, such as a question or a chart.
- The accent (`primary`) marks the one main action and selected state, never decoration.
- Don't read `MediaQuery.viewInsetsOf` high up in a screen, which rebuilds it on every frame of the keyboard animation. `KeyboardScope.isOpen(context)` says whether the keyboard is up.
- Give message and session rows a `ValueKey`, so their state survives reordering.
- Switches sit on the right of their row (`SwitchListTile`).
- Dialogs open at the bottom on phones through the theme. Confirm destructive actions with `confirmAction` (known exception: the x on a task's attached file deletes at once).
- Status is never color alone: always show the `StatusVisual` icon or label too.
- Everything has to work at 200% text size. Let text wrap (`maxLines: 2` or more, `Wrap` instead of `Row` for badges and metadata) before it is cut off, and never give text a fixed height.
- From 840dp the shell shows a side rail and content centers at max 1100dp. Card lists go in `ResponsiveGrid`. Keep scroll views full width and center with padding, so the mouse wheel works anywhere. Never wrap a `LayoutBuilder` in `IntrinsicHeight`.
- Single-column layouts, 16px side padding, touch targets of at least 48dp, and `SafeArea` everywhere.
- Actions open modal bottom sheets. Open them with `showAppSheet` and start them with a `SheetHeader`: phones get a drag handle, desktop windows (`Breakpoints.isDesktop`) get a close button instead. Sheets add bottom padding from `MediaQuery.viewInsets` so the keyboard never covers inputs.
- Primary actions go in FABs, filters in horizontally scrolling chips, and refreshes use pull-to-refresh.
- Colors come from the theme `ColorScheme` or `StatusColors.of(context)`. Never hardcode colors, except in the monospace terminal output box.
- Text in a `Row` must be able to shrink: use `Expanded`/`Flexible` with `TextOverflow.ellipsis`. The smoke test runs at 360dp wide and fails on overflows.
- Always dispose controllers (`TextEditingController`, `AnimationController`).

## Code conventions (owner preferences)

- **Comments:** only file- and class-level doc comments, plus comments on genuinely tricky logic. No section-divider comments and no per-field or obvious comments.
- **Commits:** split work into several logical commits (dependencies, then data layer, then shared widgets, then each feature, then tests). Never dump everything into one commit, and don't commit straight to `main`; use a feature branch.
- **Versioning:** every change set bumps the version, which shows in Settings > About. Pick `major`, `minor`, `patch` or `build` as described in `VERSIONING.md`, run `tool/bump_version.dart`, and commit the bump on its own as the last commit (`Bump version to X.Y.Z`). Never edit the version by hand.
- **Releases:** when a new `major.minor.patch` reaches `main`, `.github/workflows/android-release.yml` tests the app, builds signed APKs and publishes them as the GitHub release `vX.Y.Z`, which the phone updates from. `build` bumps don't create a release.
- Match the surrounding code style. Run `dart format` before committing.
- **Secrets:** never commit API keys or tokens. The server token lives in the gitignored `server/config.json` (or `AI_DASHBOARD_TOKEN`); the app stores it from Settings. The Android keystore, `android/key.properties`, `android/app/google-services.json` and `server/firebase-service-account.json` are gitignored too.

## Commands

Flutter is **not on PATH** on the owner's machine, so use full paths:

```powershell
C:\Users\elmtc\flutter\bin\cache\dart-sdk\bin\dart.exe format lib test
C:\Users\elmtc\flutter\bin\flutter.bat analyze          # must report "No issues found!"
C:\Users\elmtc\flutter\bin\flutter.bat test
C:\Users\elmtc\flutter\bin\cache\dart-sdk\bin\dart.exe tool/bump_version.dart patch   # or major | minor | build, see VERSIONING.md
C:\Users\elmtc\flutter\bin\flutter.bat run -d edge      # web testing (Chrome isn't installed; Edge is)
C:\Users\elmtc\flutter\bin\flutter.bat run -d web-server --web-hostname 0.0.0.0 --web-port 8080   # open from a phone on the LAN
C:\Users\elmtc\flutter\bin\flutter.bat build web --release   # the server serves build/web

# From server/ (needs config.json, see config.example.json):
C:\Users\elmtc\flutter\bin\cache\dart-sdk\bin\dart.exe run bin/server.dart --simulate   # mock agents
C:\Users\elmtc\flutter\bin\cache\dart-sdk\bin\dart.exe run bin/server.dart              # real agents
C:\Users\elmtc\flutter\bin\cache\dart-sdk\bin\dart.exe test
```

Only build an APK when asked: `flutter.bat build apk --release --split-per-abi` (signed when `android/key.properties` exists).

## Testing

- `test/widget_test.dart` is the smoke test. It overrides `backendProvider` with `MockAgentBackend(simulate: false, latency: Duration.zero)`, visits every tab and pushes the agent-chat and project routes, once on a phone view (1080×2340 at 3x) and once on a desktop view (1440×900 at 1x, via the side rail). It also visits every screen at 200% text size in light and dark, and checks that the page title condenses on scroll.
- `test/http_backend_test.dart` runs `HttpAgentBackend` against the real server handler in-process (streams, actions, wrong token, reconnect). `test/push_test.dart` does the same for push registration, with a fake `PushMessaging`. `test/settings_test.dart` checks settings persistence.
- `packages/agent_core/test/` covers the mock and the JSON/protocol round trips. `server/test/` covers the API, the runners (fixtures plus a fake CLI), `LocalAgentBackend` (with a fake runner) and `PushNotifier` (with a fake sender).
- `test/version_test.dart` checks that `lib/app/app_version.dart` matches the `pubspec.yaml` version.
- Status dots animate forever, so **never use `pumpAndSettle`**. Use `pump(const Duration(...))` instead.
- Keep the suite small and meaningful, and run it once per change rather than repeatedly.

## Known gaps / next steps

- Only the Claude Code runner follows a checked output format. Its stream-json input, control requests, `initialize` response and the `AskUserQuestion` `can_use_tool` round trip were checked against Claude Code 2.1.281. Its `thinking` blocks arrive empty by default, so Claude's thinking bubbles hold its remarks and tool steps rather than its reasoning. The Codex, Gemini CLI and Aider runners follow their documented flags and should be verified against the installed versions.
- Most screens fire backend actions without catching errors. `main.dart` shows failed requests as a snackbar, but sheets don't reset their busy state on failure.
- Push notifications are Android only and untested on a device until the Firebase files are in place. The first real Android build with the Google Services plugin (AGP 9, plugin 4.5.0) hasn't been verified yet.
- Scrolling up in a chat while the agent posts moves the text you are reading, because the reversed list measures from the bottom. Leaving the New task page drops its text without asking.
- Attachments: picking from the camera (Android) and paste/drop (web) haven't been tried on a device yet, and `file_picker` 13 hasn't been in an Android build yet. Only Claude sees images directly; the other CLIs get the paths and open them only if they can.
- Desktop questions were checked headless (stream-json) against Claude Code 2.1.281, but not yet in the interactive terminal. A session closed at the PC leaves its card open until it is answered or the server restarts.
- The Claude-style rebuild was checked with rendered screenshots and widget tests, not yet on a real phone.
- Web uses path URLs. The server falls back to `index.html`, but any other static host would need the same rewrite.
