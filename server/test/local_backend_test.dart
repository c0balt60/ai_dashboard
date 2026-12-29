import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_core/agent_core.dart';
import 'package:ai_dashboard_server/config.dart';
import 'package:ai_dashboard_server/desktop_sessions.dart';
import 'package:ai_dashboard_server/local_backend.dart';
import 'package:ai_dashboard_server/runners/agent_runner.dart';
import 'package:ai_dashboard_server/state_store.dart';
import 'package:ai_dashboard_server/test_summary.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class FakeTurn {
  FakeTurn(
    this.prompt,
    this.workingDir,
    this.sessionId,
    this.model,
    this.effort,
    this.attachments,
  );

  final String prompt;
  final String workingDir;
  final String? sessionId;
  final String? model;
  final EffortLevel? effort;
  final List<Attachment> attachments;
  final changes = <TurnChange>[];
  final controller = StreamController<RunnerEvent>();
  var cancelled = false;

  void emit(RunnerEvent event) {
    controller.add(event);
    if (event is FinishedEvent) controller.close();
  }
}

/// Hands out turns the test drives by hand.
class FakeRunner implements AgentRunner {
  final turns = <FakeTurn>[];

  @override
  AgentTurn start({
    required String prompt,
    required String workingDir,
    String? sessionId,
    String? model,
    EffortLevel? effort,
    List<Attachment> attachments = const [],
  }) {
    final turn = FakeTurn(
      prompt,
      workingDir,
      sessionId,
      model,
      effort,
      attachments,
    );
    turns.add(turn);
    return AgentTurn(
      turn.controller.stream,
      () async {
        turn.cancelled = true;
        if (!turn.controller.isClosed) {
          turn.emit(const FinishedEvent(success: false, error: 'Stopped'));
        }
      },
      apply: (change) {
        turn.changes.add(change);
        return true;
      },
    );
  }

  @override
  Future<RunnerOptions> discover(String workingDir) async => (
    models: const [
      ModelOption(
        value: 'opus',
        label: 'Opus',
        resolved: 'claude-opus-5-5',
        efforts: EffortLevel.values,
      ),
      ModelOption(value: 'haiku', label: 'Haiku', resolved: 'claude-haiku-4-5'),
    ],
    commands: const [SlashCommand('compact'), SlashCommand('model')],
  );
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 10));

void main() {
  late Directory dir;
  late ServerConfig config;
  late FakeRunner runner;

  LocalAgentBackend create({String? claudeDir}) => LocalAgentBackend(
    config,
    runnerFor: (_) => runner,
    store: StateStore(config.dataDir, debounce: Duration.zero),
    branchOf: (_) async => 'main',
    desktopDirs: ({ignore = const {}}) async => claudeDir == null
        ? const []
        : busyClaudeDirs(ignore: ignore, claudeDir: claudeDir),
    desktopRefresh: const Duration(milliseconds: 10),
  );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('local_backend');
    final project = Directory('${dir.path}/app')..createSync();
    runner = FakeRunner();
    config = ServerConfig(
      token: 'x' * 24,
      dataDir: '${dir.path}/data',
      projects: [
        ProjectConfig(
          id: 'app',
          name: 'app',
          path: project.path,
          testCommand: 'echo "00:01 +3 -1: Some tests failed."; exit 1',
        ),
      ],
      agents: const [
        AgentConfig(
          id: 'claude',
          name: 'Claude',
          type: AgentType.claudeCode,
          projectId: 'app',
        ),
      ],
    );
  });

  tearDown(() => dir.delete(recursive: true));

  Future<Agent> agent(LocalAgentBackend b) async =>
      (await b.watchAgents().first).single;

  test('a prompt runs a turn, posts replies and resumes the session', () async {
    final backend = create();
    addTearDown(backend.dispose);

    await backend.sendPrompt('claude', 'Explain main.dart');
    expect((await agent(backend)).status, AgentStatus.running);
    expect((await agent(backend)).activeChatId, 'claude');
    final turn = runner.turns.single;
    expect(turn.workingDir, config.projects.single.path);

    turn
      ..emit(const SessionEvent('s-1'))
      ..emit(const ActivityEvent('Reading main.dart'))
      ..emit(const ReplyEvent('It boots the app.'))
      ..emit(const FinishedEvent(success: true));
    await settle();

    expect((await agent(backend)).status, AgentStatus.waiting);
    final messages = await backend.watchMessages('claude').first;
    expect(messages.map((m) => (m.role, m.text)), [
      (MessageRole.user, 'Explain main.dart'),
      (MessageRole.agent, 'It boots the app.'),
    ]);

    await backend.sendPrompt('claude', 'Thanks');
    expect(runner.turns.last.sessionId, 's-1');
  });

  test('a Claude prompt the server did not start marks its project busy '
      'until its turn ends', () async {
    final claudeDir = p.join(dir.path, 'claude');
    final transcripts = Directory(p.join(claudeDir, 'projects', 'app'))
      ..createSync(recursive: true);
    final cwd = p.join(config.projects.single.path, 'lib');
    void write(String session, List<(String, Object?)> turns) =>
        File(p.join(transcripts.path, '$session.jsonl')).writeAsStringSync(
          [
            for (final (type, content) in turns)
              jsonEncode({
                'type': type,
                'cwd': cwd,
                'sessionId': session,
                'message': {
                  'content': content,
                  if (type == 'assistant')
                    'stop_reason': content == null ? 'end_turn' : 'tool_use',
                },
              }),
            jsonEncode({'type': 'last-prompt', 'sessionId': session}),
          ].join('\n'),
        );
    final backend = create(claudeDir: claudeDir);
    addTearDown(() async {
      backend.dispose();
      // Lets a scan that is still reading let go of the transcripts, which
      // Windows won't delete while they are open.
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    Future<bool> busy() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      return (await backend.watchProjects().first).single.busyOnDesktop;
    }

    write('desktop', [('user', 'Fix the tests'), ('assistant', const [])]);
    expect(await busy(), isTrue);

    write('desktop', [('user', 'Fix the tests'), ('assistant', null)]);
    expect(await busy(), isFalse);

    write('desktop', [('user', 'Go on'), ('user', '[Request interrupted')]);
    expect(await busy(), isFalse);

    await backend.sendPrompt('claude', 'Explain main.dart');
    runner.turns.single.emit(const SessionEvent('own'));
    write('own', [('user', 'Explain main.dart')]);
    expect(await busy(), isFalse);
  });

  test('questions from desktop sessions wait in a Desktop chat until answered '
      'on the phone or at the PC', () async {
    final backend = create();
    addTearDown(backend.dispose);
    final transcript = File(p.join(dir.path, 'desktop.jsonl'));
    void write(List<Json> content) => transcript.writeAsStringSync(
      '${jsonEncode({
        'type': 'assistant',
        'message': {'content': content},
      })}\n',
      mode: FileMode.append,
    );
    Future<QuestionAnswer?> ask(String toolUseId) {
      write([
        {'type': 'tool_use', 'name': 'AskUserQuestion', 'id': toolUseId},
      ]);
      return backend.askFromDesktop({
        'session_id': 'desktop',
        'transcript_path': transcript.path,
        'cwd': p.join(config.projects.single.path, 'lib'),
        'tool_input': {
          'questions': [
            {
              'question': 'Which database?',
              'header': 'Database',
              'options': [
                {'label': 'Postgres'},
                {'label': 'SQLite'},
              ],
            },
          ],
        },
      });
    }

    final answer = ask('tu-1');
    await settle();
    final chat = (await backend.watchChats().first).singleWhere(
      (c) => c.title == 'Desktop',
    );
    expect(chat.projectId, 'app');
    final question = (await backend.watchMessages(chat.id).first).single;
    expect(question.isOpenQuestion, isTrue);
    expect((await agent(backend)).status, AgentStatus.waiting);

    await backend.answerQuestion(chat.id, question.id, {
      'Which database?': 'SQLite',
    });
    expect((await answer)!.answers, {'Which database?': 'SQLite'});
    expect((await agent(backend)).status, AgentStatus.idle);

    final atPc = ask('tu-2');
    await settle();
    write([
      {'type': 'tool_result', 'tool_use_id': 'tu-2'},
    ]);
    expect(await atPc, isNull);
    expect((await backend.watchMessages(chat.id).first).last.answers, isEmpty);
  });

  test('attachments are saved in the project, ignored by git and deleted with '
      'their chat', () async {
    final project = config.projects.single.path;
    final backend = create();
    addTearDown(backend.dispose);
    final chat = await backend.createChat('claude', projectId: 'app');

    await backend.sendPrompt(
      chat.id,
      'What broke?',
      files: [
        FileUpload(r'..\crash.log', Uint8List.fromList([1, 2, 3])),
        FileUpload('crash.log', Uint8List(1)),
      ],
    );
    final turn = runner.turns.single;
    final [first, second] = turn.attachments;
    expect(first.name, 'crash.log');
    expect(second.name, 'crash (1).log');
    expect(File(first.path).readAsBytesSync(), [1, 2, 3]);
    expect(
      p.isWithin(p.join(project, '.attachments', chat.id), first.path),
      isTrue,
    );
    expect(turn.prompt, startsWith('What broke?\n\nAttached files:\n'));
    expect(turn.prompt, contains(second.path));
    final message = (await backend.watchMessages(chat.id).first).first;
    expect(message.text, 'What broke?');
    expect(message.attachments.map((a) => a.name), [first.name, second.name]);
    turn.emit(const FinishedEvent(success: true));
    await settle();

    expect(File('$project/.attachments/.gitignore').readAsStringSync(), '*\n');
    expect(File('$project/.gitignore').existsSync(), isFalse);
    await expectLater(
      backend.sendPrompt(
        chat.id,
        'Too big',
        files: [FileUpload('big.bin', Uint8List(maxAttachmentBytes + 1))],
      ),
      throwsArgumentError,
    );

    await backend.deleteChat(chat.id);
    expect(Directory('$project/.attachments/${chat.id}').existsSync(), isFalse);
  });

  test('a task attachment can be deleted', () async {
    final project = config.projects.single.path;
    final backend = create();
    addTearDown(backend.dispose);
    final task = await backend.createTask(
      'Fix the crash',
      'app',
      files: [
        FileUpload('crash.log', Uint8List(1)),
        FileUpload('shot.png', Uint8List(1)),
      ],
    );
    final [log, shot] = task.attachments;

    await backend.deleteTaskAttachment(task.id, 'crash.log');
    expect(File(log.path).existsSync(), isFalse);
    var tasks = await backend.watchTasks().first;
    expect(tasks.single.attachments.single.name, 'shot.png');

    await backend.deleteTaskAttachment(task.id, 'shot.png');
    expect(File(shot.path).existsSync(), isFalse);
    expect(
      Directory('$project/.attachments/tasks/${task.id}').existsSync(),
      isFalse,
    );
    tasks = await backend.watchTasks().first;
    expect(tasks.single.attachments, isEmpty);
    await expectLater(
      backend.deleteTaskAttachment(task.id, 'shot.png'),
      throwsArgumentError,
    );
  });

  test('steps fold into thinking and questions wait for answers', () async {
    final backend = create();
    addTearDown(backend.dispose);
    const question = AgentQuestion(
      question: 'Which database?',
      header: 'Database',
      options: [QuestionOption('Postgres'), QuestionOption('SQLite')],
    );

    await backend.sendPrompt('claude', 'Add storage');
    final turn = runner.turns.single;
    turn
      ..emit(const ReplyEvent('Let me look around.'))
      ..emit(const ThinkingEvent('Reading main.dart'))
      ..emit(const QuestionEvent('q-1', [question]));
    await settle();

    var messages = await backend.watchMessages('claude').first;
    expect(messages.map((m) => m.role), [
      MessageRole.user,
      MessageRole.thinking,
      MessageRole.question,
    ]);
    expect(messages[1].steps, ['Let me look around.', 'Reading main.dart']);
    expect(messages[2].isOpenQuestion, isTrue);
    expect((await agent(backend)).status, AgentStatus.waiting);

    await backend.answerQuestion('claude', messages[2].id, {
      'Which database?': 'SQLite',
    });
    final answer = turn.changes.single as QuestionAnswer;
    expect(answer.id, 'q-1');
    expect(answer.answers, {'Which database?': 'SQLite'});
    expect((await agent(backend)).status, AgentStatus.running);
    expect(
      () => backend.answerQuestion('claude', messages[2].id, const {}),
      throwsArgumentError,
    );

    turn.emit(const QuestionEvent('q-2', [question]));
    await settle();
    await backend.sendPrompt('claude', 'Whatever is simplest');
    expect(
      (turn.changes.last as QuestionAnswer).response,
      'Whatever is simplest',
    );

    turn
      ..emit(const ThinkingEvent('Editing db.dart'))
      ..emit(const ReplyEvent('Stored in SQLite.'))
      ..emit(const FinishedEvent(success: true));
    await settle();
    messages = await backend.watchMessages('claude').first;
    expect(messages.map((m) => m.role), [
      MessageRole.user,
      MessageRole.thinking,
      MessageRole.question,
      MessageRole.question,
      MessageRole.user,
      MessageRole.thinking,
      MessageRole.agent,
    ]);
    expect(messages[2].answers, {'Which database?': 'SQLite'});
    expect(messages[3].answers, isEmpty);
    expect(messages.last.text, 'Stored in SQLite.');
  });

  test(
    'a queued task starts right away, tracks steps and records tests',
    () async {
      final backend = create();
      addTearDown(backend.dispose);

      final created = await backend.createTask(
        'Fix login',
        'app',
        agentId: 'claude',
      );
      var task = (await backend.watchTasks().first).single;
      expect(task.state, TaskState.active);
      expect(runner.turns.single.prompt, contains('Fix login'));
      final chat = (await backend.watchChats().first).singleWhere(
        (c) => c.id == task.chatId,
      );
      expect((chat.title, chat.projectId), ('Fix login', 'app'));
      expect(
        (await backend.watchMessages(chat.id).first).first.text,
        contains('Fix login'),
      );

      runner.turns.single.emit(
        const StepsEvent([
          TaskStep('Find bug', done: true),
          TaskStep('Fix it'),
        ]),
      );
      await settle();
      task = (await backend.watchTasks().first).single;
      expect(task.steps, hasLength(2));
      expect(task.progress, closeTo(0.475, 0.001));

      runner.turns.single.emit(const FinishedEvent(success: true));
      await settle();
      task = (await backend.watchTasks().first).single;
      expect(task.id, created.id);
      expect(task.state, TaskState.completed);
      expect((await agent(backend)).status, AgentStatus.completed);

      Future<Project> latest() async =>
          (await backend.watchProjects().first).single;
      for (var i = 0; i < 100; i++) {
        final run = (await latest()).latestTestRun;
        if (run != null && run.status != TestStatus.running) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final run = (await latest()).latestTestRun!;
      expect(run.status, TestStatus.failed);
      expect((run.passed, run.failed), (3, 1));
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test('stopping cancels the turn and moves its task to the backlog', () async {
    final backend = create();
    addTearDown(backend.dispose);

    await backend.createTask('Refactor', 'app', agentId: 'claude');
    await backend.stopAgent('claude');
    await settle();

    expect(runner.turns.single.cancelled, isTrue);
    final task = (await backend.watchTasks().first).single;
    expect(task.state, TaskState.backlog);
    expect(task.agentId, isNull);
    expect((await agent(backend)).status, AgentStatus.idle);
  });

  test('state survives a restart and interrupted work is requeued', () async {
    final first = create();
    await first.sendPrompt('claude', 'Remember me');
    runner.turns.single
      ..emit(const SessionEvent('s-9'))
      ..emit(const FinishedEvent(success: true));
    await settle();
    await first.createTask('Long job', 'app', agentId: 'claude');
    await first.createTodoList('Release');
    await first.setQuickCommands('app', [' make lint', '', 'make lint']);
    first.dispose();

    runner = FakeRunner();
    final second = create();
    addTearDown(second.dispose);

    final messages = await second.watchMessages('claude').first;
    expect(messages.first.text, 'Remember me');
    expect((await second.watchTodoLists().first).single.title, 'Release');
    expect((await second.watchProjects().first).single.quickCommands, [
      'make lint',
    ]);
    final task = (await second.watchTasks().first).single;
    expect(task.state, TaskState.active, reason: 'restarted on boot');
    expect(
      runner.turns.single.sessionId,
      isNull,
      reason: 'tasks run in the project chat, not the general one',
    );

    runner.turns.single.emit(const FinishedEvent(success: false));
    await settle();
    await second.sendPrompt('claude', 'Still there?');
    expect(runner.turns.last.sessionId, 's-9');
  });

  test('each chat keeps its own history and CLI session', () async {
    final backend = create();
    addTearDown(backend.dispose);

    final chat = await backend.createChat('claude', projectId: 'app');
    await backend.sendPrompt(chat.id, 'Plan the refactor');
    runner.turns.last
      ..emit(const SessionEvent('project-session'))
      ..emit(const FinishedEvent(success: true));
    await settle();

    await backend.sendPrompt('claude', 'What is a monad?');
    expect(runner.turns.last.sessionId, isNull);
    runner.turns.last.emit(const FinishedEvent(success: true));
    await settle();

    await backend.sendPrompt(chat.id, 'Go ahead');
    expect(runner.turns.last.sessionId, 'project-session');
    runner.turns.last.emit(const FinishedEvent(success: true));
    await settle();

    final chats = await backend.watchChats().first;
    expect(
      chats.singleWhere((c) => c.id == chat.id).title,
      'Plan the refactor',
    );
    expect(await backend.watchMessages(chat.id).first, hasLength(2));
    await expectLater(
      backend.deleteChat('claude'),
      throwsArgumentError,
      reason: 'the general chat stays',
    );
  });

  test('a task gets its notes and ticks off the to-do it came from', () async {
    final backend = create();
    addTearDown(backend.dispose);

    final list = await backend.createTodoList('Release');
    final item = await backend.addTodoItem(list.id, title: 'Fix login');
    await backend.createTask(
      'Fix login',
      'app',
      agentId: 'claude',
      description: 'Users with SSO get a blank page.',
      todo: TodoLink(listId: list.id, itemId: item.id),
    );
    expect(runner.turns.single.prompt, contains('blank page'));

    runner.turns.single.emit(const FinishedEvent(success: true));
    await settle();
    final stored = (await backend.watchTodoLists().first).single.items.single;
    expect(stored.done, isTrue);

    // Let the test command it triggered finish before the folder is deleted.
    for (var i = 0; i < 100; i++) {
      final run = (await backend.watchProjects().first).single.latestTestRun;
      if (run != null && run.status != TestStatus.running) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('runCommand runs in the project folder and reports failures', () async {
    final backend = create();
    addTearDown(backend.dispose);

    final ok = await backend.runCommand('app', 'echo hello');
    expect(ok.trim(), 'hello');
    final failed = await backend.runCommand('app', 'exit 3');
    expect(failed, contains('[exit code 3]'));
    expect(await backend.runCommand('nope', 'ls'), startsWith('error:'));
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('test summaries are read from common runners', () {
    final dart = parseTestSummary(
      '00:01 +1: a\n00:02 +1 -1: b [E]\r\n00:03 +2 -1: Some tests failed.',
    );
    expect((dart.passed, dart.failed), (2, 1));
    expect(dart.failing, ['b']);

    final pytest = parseTestSummary(
      'FAILED tests/x.py::t - boom\n=== 1 failed, 4 passed ===',
    );
    expect((pytest.passed, pytest.failed), (4, 1));
    expect(pytest.failing, ['tests/x.py::t']);

    final unknown = parseTestSummary('build ok');
    expect((unknown.passed, unknown.failed), (0, 0));
    expect(unknown.failing, isEmpty);
  });

  test(
    'the picked model reaches the CLI and switches a running turn',
    () async {
      final backend = create();
      addTearDown(backend.dispose);
      await settle();
      final options = (await backend.watchAgentOptions().first).single;
      expect(options.models.map((m) => m.value), ['opus', 'haiku']);

      await backend.setAgentModel(
        'claude',
        model: 'haiku',
        effort: EffortLevel.high,
      );
      await backend.sendPrompt('claude', 'Explain main.dart');
      final turn = runner.turns.single;
      // Haiku has no effort levels, so the flag stays off.
      expect((turn.model, turn.effort), ('haiku', null));

      await backend.setAgentModel(
        'claude',
        model: 'opus',
        effort: EffortLevel.max,
      );
      expect(turn.changes.map((c) => c.runtimeType), [
        ModelChange,
        EffortChange,
      ]);
      expect((turn.changes.first as ModelChange).model, 'opus');
      final messages = await backend.watchMessages('claude').first;
      expect(
        messages.last.text,
        'Switched to Opus 5.5 · Max from the next step',
      );
      final updated = await agent(backend);
      expect((updated.model, updated.effort), ('opus', EffortLevel.max));
    },
  );

  test(
    '/model, /effort and /clear work without a turn, even when busy',
    () async {
      final backend = create();
      addTearDown(backend.dispose);
      await settle();

      await backend.sendPrompt('claude', 'Start working');
      final turn = runner.turns.single;
      await backend.sendPrompt('claude', '/model haiku');
      await backend.sendPrompt('claude', '/effort nonsense');
      await backend.sendPrompt('claude', '/clear');
      expect(runner.turns, hasLength(1));
      expect((await agent(backend)).model, 'haiku');
      expect((turn.changes.single as ModelChange).model, 'haiku');
      final texts = [
        for (final m in await backend.watchMessages('claude').first)
          if (m.role == MessageRole.system) m.text,
      ];
      expect(texts[0], 'Switched to Haiku 4.5 from the next step');
      expect(texts[1], startsWith('No effort level "nonsense"'));
      expect(texts[2], contains('still working in this chat'));

      turn.emit(const FinishedEvent(success: true));
      await settle();
      await backend.sendPrompt('claude', '/clear');
      final cleared = await backend.watchMessages('claude').first;
      expect(cleared.single.text, 'Started a new conversation');

      await backend.sendPrompt('claude', '/compact keep the plan');
      expect(runner.turns.last.prompt, '/compact keep the plan');
    },
  );

  test('model, usage, context and notices from the CLI are recorded', () async {
    config = ServerConfig(
      token: config.token,
      dataDir: config.dataDir,
      projects: config.projects,
      agents: const [
        AgentConfig(id: 'claude', name: 'Claude', type: AgentType.claudeCode),
        AgentConfig(
          id: 'claude2',
          name: 'Claude 2',
          type: AgentType.claudeCode,
        ),
      ],
    );
    final backend = create();
    addTearDown(backend.dispose);

    await backend.sendPrompt('claude', 'Hello');
    final usage = UsageLimits(
      windows: const [UsageWindow(kind: 'five_hour', utilization: 0.4)],
      updatedAt: DateTime(2030),
    );
    runner.turns.single
      ..emit(const ModelEvent('claude-opus-5-5'))
      ..emit(UsageEvent(usage))
      ..emit(const ContextEvent(usedTokens: 42000))
      ..emit(const ContextEvent(maxTokens: 1000000))
      ..emit(const CommandsEvent(['compact', 'my-project-command']))
      ..emit(const NoticeEvent('Compacted the conversation'))
      ..emit(const FinishedEvent(success: true));
    await settle();

    final agents = await backend.watchAgents().first;
    final claude = agents.firstWhere((a) => a.id == 'claude');
    expect(claude.activeModel, 'claude-opus-5-5');
    // Both agents share the account, so both show its limits.
    expect(
      [for (final a in agents) a.usage?.windows.single.utilization],
      [0.4, 0.4],
    );
    final chat = (await backend.watchChats().first).firstWhere(
      (c) => c.id == 'claude',
    );
    expect(
      (chat.context?.usedTokens, chat.context?.maxTokens),
      (42000, 1000000),
    );
    final options = (await backend.watchAgentOptions().first).firstWhere(
      (o) => o.agentId == 'claude',
    );
    expect(options.commands.map((c) => c.name), [
      'compact',
      'model',
      'my-project-command',
    ]);
    final messages = await backend.watchMessages('claude').first;
    expect(messages.last.text, 'Compacted the conversation');

    await backend.clearMessages('claude');
    final cleared = (await backend.watchChats().first).firstWhere(
      (c) => c.id == 'claude',
    );
    expect(cleared.context, isNull);
  });
}
