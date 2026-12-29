import 'dart:async';

import 'package:agent_core/agent_core.dart';
import 'package:ai_dashboard/app/app.dart';
import 'package:ai_dashboard/app/router.dart';
import 'package:ai_dashboard/data/backend/http_backend.dart';
import 'package:ai_dashboard/features/agents/agent_chat_screen.dart';
import 'package:ai_dashboard/features/agents/agents_screen.dart';
import 'package:ai_dashboard/features/dashboard/dashboard_screen.dart';
import 'package:ai_dashboard/features/projects/project_dashboard_screen.dart';
import 'package:ai_dashboard/features/projects/projects_screen.dart';
import 'package:ai_dashboard/features/sessions/sessions_screen.dart';
import 'package:ai_dashboard/features/settings/settings_screen.dart';
import 'package:ai_dashboard/features/tasks/new_task_screen.dart';
import 'package:ai_dashboard/features/tasks/tasks_screen.dart';
import 'package:ai_dashboard/features/todos/todo_list_screen.dart';
import 'package:ai_dashboard/features/todos/todo_lists_view.dart';
import 'package:ai_dashboard/providers/backend_providers.dart';
import 'package:ai_dashboard/providers/settings_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _destinations = {
  'Projects': ProjectsScreen,
  'Tasks': TasksScreen,
  'Agents': AgentsScreen,
  'Overview': DashboardScreen,
  'Settings': SettingsScreen,
  'Sessions': SessionsScreen,
};

Future<void> _pumpApp(
  WidgetTester tester, {
  required Size physicalSize,
  required double pixelRatio,
}) async {
  tester.view.physicalSize = physicalSize;
  tester.view.devicePixelRatio = pixelRatio;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        backendProvider.overrideWith((ref) {
          final backend = MockAgentBackend(
            simulate: false,
            latency: Duration.zero,
          );
          ref.onDispose(backend.dispose);
          return backend;
        }),
      ],
      child: const App(),
    ),
  );
  // Status dots animate forever, so pump fixed frames instead of settling.
  await tester.pump(const Duration(milliseconds: 100));
  expect(find.byType(SessionsScreen), findsOneWidget);
}

Future<void> _openDrawer(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Menu'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

/// Visits every destination through [navigation] (the phone drawer or the
/// rail), switches Tasks to its lists and then pushes every full-screen route.
Future<void> _visitEverything(WidgetTester tester, Type navigation) async {
  for (final MapEntry(key: label, value: screen) in _destinations.entries) {
    if (navigation == Drawer) await _openDrawer(tester);
    final entry = find.descendant(
      of: find.byType(navigation),
      matching: find.text(label),
    );
    await tester.ensureVisible(entry);
    await tester.pump();
    await tester.tap(entry);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(screen), findsOneWidget, reason: label);
  }

  final router = ProviderScope.containerOf(tester.element(find.byType(App)))
      .read(routerProvider);

  router.go(AppRoutes.tasks);
  await tester.pump(const Duration(milliseconds: 500));
  await tester.ensureVisible(find.text('My lists'));
  await tester.pump();
  await tester.tap(find.text('My lists'));
  await tester.pump(const Duration(milliseconds: 500));
  expect(find.byType(TodoListsView), findsOneWidget);

  router.push(AppRoutes.agent('a1'));
  await _pumpChat(tester);
  expect(find.byType(AgentChatScreen), findsOneWidget);
  expect(find.textContaining('Route and signature'), findsOneWidget);

  router.push(AppRoutes.project('p2'));
  await tester.pump(const Duration(milliseconds: 500));
  expect(find.byType(ProjectDashboardScreen), findsOneWidget);

  router.push(AppRoutes.todoList('l1'));
  await tester.pump(const Duration(milliseconds: 500));
  expect(find.byType(TodoListScreen), findsOneWidget);

  // A to-do handed off to an agent opens the page prefilled.
  router.push(AppRoutes.newTask(title: 'Ship the lists', agentId: 'a1'));
  await tester.pump(const Duration(milliseconds: 500));
  expect(find.byType(NewTaskScreen), findsOneWidget);
  expect(find.text('Ship the lists'), findsOneWidget);
}

/// Waits for a pushed chat route to animate in, then gives its streams a
/// frame each: the chats resolve which chat to show, and only then does its
/// message stream subscribe.
Future<void> _pumpChat(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 100));
}

/// Opens the "New list" sheet from the Tasks tab. Sheets animate in after
/// the frame that pushes them, so it pumps once more before waiting.
Future<BottomSheet> _openNewListSheet(WidgetTester tester) async {
  ProviderScope.containerOf(tester.element(find.byType(App)))
      .read(routerProvider)
      .go(AppRoutes.tasks);
  await tester.pump(const Duration(milliseconds: 500));
  await tester.tap(find.text('My lists'));
  await tester.pump(const Duration(milliseconds: 500));
  await tester.tap(find.text('New list'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  return tester.widget<BottomSheet>(find.byType(BottomSheet));
}

void main() {
  testWidgets('every tab and detail screen renders on a phone-sized screen', (
    tester,
  ) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    expect(find.byType(NavigationRail), findsNothing);
    await _visitEverything(tester, Drawer);
  });

  testWidgets('wide browser window uses the side rail and renders everything', (
    tester,
  ) async {
    await _pumpApp(tester, physicalSize: const Size(1440, 900), pixelRatio: 1);
    expect(find.byTooltip('Menu'), findsNothing);
    await _visitEverything(tester, NavigationRail);
  });

  testWidgets('landscape phone keeps the drawer and fits every screen', (
    tester,
  ) async {
    await _pumpApp(tester, physicalSize: const Size(2745, 1236), pixelRatio: 3);
    expect(find.byType(NavigationRail), findsNothing);
    await _visitEverything(tester, Drawer);
  });

  testWidgets('a session starts from the home composer', (tester) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(App)),
    );
    Future<void> pick(String what, String name) async {
      await tester.tap(find.byTooltip('Choose $what'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.text(name),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    Future<void> send(String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await _pumpChat(tester);
    }

    // Busy and nowhere to queue it, so the prompt stays in the composer.
    await pick('agent', 'Codex');
    await pick('project', 'No project');
    final before = container.read(sessionsProvider).length;
    Object? error;
    await runZonedGuarded(() => send('Tidy the footer'), (e, _) => error = e);
    expect(error, isA<BackendException>());
    expect(find.byType(AgentChatScreen), findsNothing);
    expect(find.text('Tidy the footer'), findsOneWidget);
    expect(container.read(sessionsProvider), hasLength(before));

    // With a project it queues as a task for the busy agent.
    await pick('project', 'ai_dashboard');
    await send('Sort the imports\nIn every file');
    expect(find.byType(AgentChatScreen), findsNothing);
    expect(find.textContaining('starts when Codex is free'), findsOneWidget);
    final task = container
        .read(tasksProvider)
        .value!
        .singleWhere((t) => t.title == 'Sort the imports');
    expect(task.state, TaskState.waiting);
    expect(task.description, 'Sort the imports\nIn every file');
    // Let the snackbar uncover the composer.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));

    await pick('agent', 'Codex #2');
    expect(find.text('portfolio-site'), findsOneWidget);
    await pick('project', 'No project');
    await send('Tidy the footer');

    expect(find.byType(AgentChatScreen), findsOneWidget);
    final session = container
        .read(sessionsProvider)
        .singleWhere((s) => s.chat.title == 'Tidy the footer');
    expect(session.agent.name, 'Codex #2');
    expect(session.project, isNull);
    expect(session.needsYou, isTrue);

    // The next session starts from the defaults again.
    container.read(routerProvider).pop();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('No project'), findsNothing);
  });

  testWidgets('a chat only shows the status of its own work', (tester) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    final router = ProviderScope.containerOf(tester.element(find.byType(App)))
        .read(routerProvider);
    router.push(AppRoutes.agent('a1', chatId: 'c5'));
    await _pumpChat(tester);
    expect(find.byTooltip('Stop agent'), findsNothing);
    expect(find.textContaining('Running'), findsNothing);
    expect(find.text('Claude #1 is working in another chat'), findsOneWidget);

    router.pushReplacement(AppRoutes.agent('a1', chatId: 'c1'));
    await _pumpChat(tester);
    expect(find.byTooltip('Stop agent'), findsOneWidget);
  });

  testWidgets('messages arriving below keep the place being read', (
    tester,
  ) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(App)),
    );
    final backend = container.read(backendProvider);
    Future<void> add(String text) async {
      unawaited(backend.sendPrompt('c5', text));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
    }

    container.read(routerProvider).push(AppRoutes.agent('a1', chatId: 'c5'));
    await _pumpChat(tester);
    for (var i = 0; i < 12; i++) {
      await add('Marker $i');
    }
    final list = find.descendant(
      of: find.byType(AgentChatScreen),
      matching: find.byType(CustomScrollView),
    );
    await tester.drag(list, const Offset(0, 900));
    await tester.pump(const Duration(seconds: 1));
    Finder? shown;
    for (var i = 0; i < 12; i++) {
      final marker = find.text('Marker $i').hitTestable();
      if (marker.evaluate().isNotEmpty) shown = find.text('Marker $i');
    }
    final before = tester.getTopLeft(shown!).dy;
    await add('Short');
    expect(tester.getTopLeft(shown).dy, moreOrLessEquals(before, epsilon: 1));
    // Taller than the screen and everything laid out around it.
    await add(List.filled(120, 'A long line').join('\n'));
    expect(tester.getTopLeft(shown).dy, moreOrLessEquals(before, epsilon: 1));
  });

  testWidgets('leaving a written task asks before discarding it', (
    tester,
  ) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    ProviderScope.containerOf(tester.element(find.byType(App)))
        .read(routerProvider)
        .push(AppRoutes.newTask());
    await tester.pump(const Duration(milliseconds: 500));
    await tester.enterText(find.byType(TextField).first, 'Half an idea');
    await tester.pump();

    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    await back();
    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Half an idea'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Discard'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(NewTaskScreen), findsNothing);
  });

  testWidgets('home lists what needs the owner first and searches', (
    tester,
  ) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Checkout test plan'), lessThan(top('Recent')));
    expect(top('Agent chat screen'), greaterThan(top('Recent')));
    // Only the chat an agent last worked in carries its status.
    expect(top('Router review'), greaterThan(top('Recent')));

    await tester.tap(find.byTooltip('Search'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField).first, 'router');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Router review'), findsOneWidget);
    expect(find.text('Checkout test plan'), findsNothing);
  });

  testWidgets('an empty chat greets the owner with suggestions', (
    tester,
  ) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(App)),
    );
    container.read(routerProvider).push(AppRoutes.agent('a1', chatId: 'c1'));
    await _pumpChat(tester);
    await container.read(backendProvider).clearMessages('c1');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('Good to see you again'), findsOneWidget);
  });

  testWidgets('agent replies render Markdown without overflowing a phone', (
    tester,
  ) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    ProviderScope.containerOf(tester.element(find.byType(App)))
        .read(routerProvider)
        .push(AppRoutes.agent('a4'));
    await _pumpChat(tester);

    expect(find.byType(Table), findsOneWidget);
    expect(find.textContaining('Hides real bugs'), findsOneWidget);
    expect(find.textContaining('**'), findsNothing);
    expect(find.textContaining('```'), findsNothing);
    expect(find.textContaining('re-sends all'), findsOneWidget);
  });

  testWidgets('attached files show on the prompt and in the composer', (
    tester,
  ) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    ProviderScope.containerOf(tester.element(find.byType(App)))
        .read(routerProvider)
        .push(AppRoutes.agent('a2', chatId: 'c2'));
    await _pumpChat(tester);

    expect(find.text('chat-mockup.png'), findsOneWidget);
    await tester.tap(find.byTooltip('Add'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Attach files'), findsOneWidget);
    expect(find.text('Take a photo'), findsOneWidget);
    expect(find.text('Assign to folder / task'), findsOneWidget);
  });

  testWidgets('a task attachment is deleted from the task details', (
    tester,
  ) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    ProviderScope.containerOf(tester.element(find.byType(App)))
        .read(routerProvider)
        .go(AppRoutes.tasks);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(
      find.textContaining('Implement Stripe webhook handler').first,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('stripe-event.json'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove stripe-event.json'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('stripe-event.json'), findsNothing);
  });

  testWidgets('command output stays clear of the system navigation bar', (
    tester,
  ) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    tester.view.padding = const FakeViewPadding(bottom: 48 * 3);
    tester.view.viewPadding = const FakeViewPadding(bottom: 48 * 3);
    ProviderScope.containerOf(tester.element(find.byType(App)))
        .read(routerProvider)
        .push(AppRoutes.project('p2'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Run command'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    for (var i = 0; i < 3; i++) {
      await tester.enterText(find.byType(TextField), 'git status');
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }
    // The last run's scroll starts a frame after its output arrives.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    final output = find.ancestor(
      of: find.byType(SelectableText),
      matching: find.byType(Container),
    );
    expect(tester.getRect(output.first).bottom, lessThanOrEqualTo(780 - 48));
  });

  testWidgets('project tests and history open after scrolling another tab', (
    tester,
  ) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    ProviderScope.containerOf(tester.element(find.byType(App)))
        .read(routerProvider)
        .push(AppRoutes.project('p2'));
    await tester.pump(const Duration(milliseconds: 500));
    for (final tab in ['Tests (3)', 'History']) {
      await tester.dragFrom(const Offset(180, 600), const Offset(0, -500));
      await tester.pump(const Duration(milliseconds: 500));
      // The toolbar and tabs stay, and the next tab starts below them.
      expect(find.byType(BackButton), findsOneWidget);
      await tester.tap(find.text(tab));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      if (tab != 'History') {
        expect(
          tester.getTopLeft(find.text('Test runs')).dy,
          greaterThan(tester.getBottomLeft(find.byType(TabBar)).dy),
        );
      }
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('quick commands can be added and deleted per project', (
    tester,
  ) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(App)),
    );
    container.read(routerProvider).push(AppRoutes.project('p2'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Run command'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    await tester.tap(find.text('Edit'));
    await tester.pump();
    await tester.tap(find.byTooltip('Delete').first);
    await tester.pump();
    await tester.tap(find.text('Add command'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField).last, '  make lint ');
    await tester.tap(find.text('Save'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Done'));
    await tester.pump();

    expect(container.read(projectProvider('p2'))?.quickCommands, [
      ...Project.defaultQuickCommands.skip(1),
      'make lint',
    ]);
    expect(find.widgetWithText(ActionChip, 'make lint'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, 'git status'), findsNothing);
  });

  testWidgets('back closes the drawer, then goes home before exiting', (
    tester,
  ) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    final router = ProviderScope.containerOf(tester.element(find.byType(App)))
        .read(routerProvider);
    router.go(AppRoutes.projects);
    await tester.pump(const Duration(milliseconds: 500));
    await _openDrawer(tester);
    expect(find.byType(Drawer), findsOneWidget);

    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(Drawer), findsNothing);
    expect(router.state.uri.path, AppRoutes.projects);

    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pump(const Duration(milliseconds: 500));
    expect(router.state.uri.path, AppRoutes.sessions);

    expect(await tester.binding.handlePopRoute(), isFalse);
  });

  testWidgets('an agent question is answered by picking an option', (
    tester,
  ) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    ProviderScope.containerOf(tester.element(find.byType(App)))
        .read(routerProvider)
        .push(AppRoutes.agent('a3'));
    await _pumpChat(tester);

    expect(find.text('Or answer in your own words…'), findsOneWidget);
    await tester.tap(find.text('Add edge cases'));
    await tester.pump();
    await tester.tap(find.text('Submit'));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Answered'), findsOneWidget);
    expect(find.text('→ Add edge cases'), findsOneWidget);
  });

  testWidgets('new task page creates a queued task for the chosen agent', (
    tester,
  ) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    ProviderScope.containerOf(tester.element(find.byType(App)))
        .read(routerProvider)
        .push(AppRoutes.newTask());
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(NewTaskScreen), findsOneWidget);

    await tester.tap(find.byTooltip('Choose agent'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.widgetWithText(MenuItemButton, 'Codex'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField).first, 'Add rate limiting');
    await tester.enterText(find.byType(TextField).last, 'Use a token bucket');
    await tester.pump();
    await tester.tap(find.byTooltip('Create task'));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(NewTaskScreen), findsNothing);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(App)),
    );
    final task = container
        .read(tasksProvider)
        .value!
        .singleWhere((t) => t.title == 'Add rate limiting');
    expect(task.state, TaskState.waiting);
    expect(task.description, 'Use a token bucket');
    expect(container.read(agentProvider(task.agentId!))!.name, 'Codex');
  });

  testWidgets('the chat title lists project chats and switches between them', (
    tester,
  ) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    ProviderScope.containerOf(tester.element(find.byType(App)))
        .read(routerProvider)
        .push(AppRoutes.agent('a1'));
    await _pumpChat(tester);
    expect(find.textContaining('Route and signature'), findsOneWidget);

    await tester.tap(find.text('Stripe webhooks'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Chats with Claude #1'), findsOneWidget);
    expect(find.text('General'), findsWidgets);

    await tester.tap(find.text('Router review'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('Every route has'), findsOneWidget);
    expect(find.textContaining('Route and signature'), findsNothing);
  });

  testWidgets('a project chat opens empty and is created on the first prompt', (
    tester,
  ) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(App)),
    );
    container.read(routerProvider).push(AppRoutes.agent('a5', projectId: 'p3'));
    await _pumpChat(tester);
    expect(find.textContaining('in portfolio-site?'), findsOneWidget);
    expect(find.textContaining('running a prompt on your PC'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Add a sitemap');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    final chat = container.read(
      latestChatProvider((agentId: 'a5', projectId: 'p3')),
    );
    expect(chat?.title, 'Add a sitemap');
    expect(find.text('Add a sitemap'), findsNWidgets(2));
  });

  testWidgets('the composer picks the model, completes commands and shows '
      'usage', (tester) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(App)),
    );
    container.read(routerProvider).push(AppRoutes.agent('a1'));
    await _pumpChat(tester);

    await tester.tap(find.text('Opus 5.5 · High'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Model and effort'), findsOneWidget);
    await tester.tap(find.text('Sonnet'));
    await tester.ensureVisible(find.text('Max'));
    await tester.pump();
    await tester.tap(find.text('Max'));
    await tester.pump(const Duration(milliseconds: 100));
    final agent = container.read(agentProvider('a1'))!;
    expect((agent.model, agent.effort), ('sonnet', EffortLevel.max));
    Navigator.of(tester.element(find.text('Model and effort'))).pop();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Sonnet 5 · Max'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '/comp');
    await tester.pump();
    await tester.tap(find.textContaining('/compact', findRichText: true));
    await tester.pump();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      '/compact ',
    );

    await tester.tap(find.byTooltip('Context 71% used'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Usage limits'), findsOneWidget);
    expect(find.text('Current session'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Compact now'), findsOneWidget);
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('every screen fits at 200% text size in ${mode.name} theme', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pumpApp(
        tester,
        physicalSize: const Size(1080, 2340),
        pixelRatio: 3,
      );
      ProviderScope.containerOf(tester.element(find.byType(App)))
          .read(settingsProvider.notifier)
          .setThemeMode(mode);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await _visitEverything(tester, Drawer);
    });
  }

  testWidgets('the page title condenses into the toolbar on scroll', (
    tester,
  ) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    ProviderScope.containerOf(tester.element(find.byType(App)))
        .read(routerProvider)
        .go(AppRoutes.dashboard);
    await tester.pump(const Duration(milliseconds: 500));
    final title = find.descendant(
      of: find.byType(DashboardScreen),
      matching: find.text('Overview'),
    );
    final expanded = tester.getSize(title).height;
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.getSize(title).height, lessThan(expanded));
    expect(tester.getTopLeft(title).dy, lessThan(56));
  });

  testWidgets('sheets show a drag handle on phones', (tester) async {
    await _pumpApp(tester, physicalSize: const Size(1080, 2340), pixelRatio: 3);
    expect((await _openNewListSheet(tester)).showDragHandle, isTrue);
    expect(find.byTooltip('Close'), findsNothing);
  });

  testWidgets('sheets swap the drag handle for a close button on desktop', (
    tester,
  ) async {
    await _pumpApp(tester, physicalSize: const Size(1440, 900), pixelRatio: 1);
    expect((await _openNewListSheet(tester)).showDragHandle, isFalse);

    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(BottomSheet), findsNothing);
  });
}
