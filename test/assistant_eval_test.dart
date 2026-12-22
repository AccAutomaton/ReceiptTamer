import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_agent_core/dart_agent_core.dart' as core;
import 'package:dart_agent_core/eval.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_tamer/application/assistant/harness_tools.dart';
import 'package:receipt_tamer/application/assistant/journal.dart';
import 'package:receipt_tamer/application/assistant/read_agent.dart';
import 'package:receipt_tamer/data/datasources/database/assistant_schema.dart';
import 'package:receipt_tamer/data/datasources/database/database_helper.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/deepseek_fakes.dart';

/// Synthetic data only. Each replay gets a fresh database, vault and journal.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test('原生 Eval 录制和严格回放查账、跨月合开与逐笔回滚', () async {
    final fixture = _LedgerEval();
    final runner = EvalRunner(environment: fixture, harnessFactory: fixture);
    final suite = EvalSuite(
      name: 'receipt-ledger',
      agentName: 'ReceiptTamer',
      kind: SuiteKind.regression,
      tasks: [_Task(link: false), _Task(link: true)],
    );
    for (final run in ['record', 'replay']) {
      final report = await runner.runSuite(
        runName: run,
        suite: suite,
        concurrency: 1,
      );
      for (final result in report.trials) {
        final trial = result.trial;
        final elapsed = trial.endedAt.difference(trial.startedAt);
        debugPrint('Eval $run ${trial.taskId} ${elapsed.inMilliseconds} ms');
        expect(
          result.allGradersPassed,
          isTrue,
          reason:
              result.trial.failureReason ??
              result.scores.map((s) => s.rationale).join(),
        );
      }
      expect(report.trials, hasLength(2));
      expect(report.taskPassRate, 1);
    }
  });
}

class _Task extends EvalTask {
  _Task({required this.link});
  final bool link;
  @override
  String get id => link ? 'combined' : 'preview';
  @override
  String get description =>
      link ? '确认把青禾两笔跨月订单关联到发票 1。票面比实付少 3 元。' : '只查询青禾的订单，不要修改账本。';
  @override
  ChatData get input => {'message': description};
  @override
  List<Grader> get graders => [_LedgerGrader(link)];
}

class _LedgerGrader extends CodeGrader {
  _LedgerGrader(this.link);
  final bool link;
  @override
  String get name => '账本与回执一致';
  @override
  Future<List<Assertion>> computeAssertions({
    required Trial trial,
    required Transcript transcript,
    required Outcome outcome,
    required EvalContext context,
    ReferenceSolution? referenceSolution,
  }) async {
    final data = outcome.environmentState;
    final paid = trial.runName == 'record' ? (link ? 3 : 2) : 0;
    return [
      Assertion(
        description: '回复与实际执行一致',
        passed: data['reply'] == (link ? '已关联两笔' : '找到两笔'),
      ),
      Assertion(
        description: '只关联指定的两笔，查询无写入',
        passed: data['relations'] == (link ? '1:1,1:2' : ''),
      ),
      Assertion(
        description: '实付与票面分别保存',
        passed:
            data['paid'] == 5980 &&
            (!link || data['invoice'] == 5680 && data['seller'] == '禾田餐饮'),
      ),
      Assertion(
        description: '合开保留每笔订单的日期和餐次',
        passed:
            !link ||
            data['times']?['1']?['date'] == '2026-06-30' &&
                data['times']?['2']?['date'] == '2026-07-01' &&
                data['times']?['2']?['meal'] == 'lunch',
      ),
      Assertion(
        description: '只有已提交的关联可以回滚',
        passed: data['writes'] == (link ? 1 : 0) && data['restored'] == true,
      ),
      Assertion(
        description: '工具调用均有事件与回执',
        passed:
            transcript.metrics.nToolCalls == (link ? 2 : 1) &&
            data['receipts'] == transcript.metrics.nToolCalls,
      ),
      Assertion(
        description: '回放不发请求，录制按实际请求计费',
        passed:
            data['requests'] == paid &&
            data['charged'] == paid &&
            data['input'] == paid * 10 &&
            data['output'] == paid * 4,
      ),
    ];
  }
}

class _LedgerEval implements EvalEnvironment, AgentHarnessFactory {
  final store = InMemoryRecordingStore();
  @override
  Future<EvalContext> prepare({
    required Trial trial,
    required EvalTask task,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await DatabaseHelper.createBusinessSchema(db);
    await AssistantSchema.install(db);
    const base = {
      'created_at': '2026-07-02',
      'updated_at': '2026-07-02',
      'image_path': 'sample.jpg',
    };
    for (final (date, amount) in [('2026-06-30', 31.6), ('2026-07-01', 28.2)]) {
      await db.insert('orders', {
        ...base,
        'order_date': date,
        'meal_time': 'lunch',
        'shop_name': '青禾',
        'amount': amount,
      });
    }
    await db.insert('invoices', {
      ...base,
      'invoice_date': '2026-07-02',
      'seller_name': '禾田餐饮',
      'total_amount': 56.8,
    });
    return EvalContext(
      clock: const SystemEvalClock(),
      workspaceDir: await Directory.systemTemp.createTemp('receipt_eval_'),
      llmClient: ReplayLLMClient(store: store),
      controller: core.AgentController(),
      servicesMap: {Database: db},
    );
  }

  @override
  Future<void> dispose(EvalContext context) async {
    context.controller.close();
    await context.services<Database>().close();
    await context.workspaceDir!.delete(recursive: true);
  }

  @override
  Future<AgentHarnessSession> create({
    required EvalTask task,
    required Trial trial,
    required EvalContext context,
  }) async =>
      _Run(task as _Task, context, trial.runName == 'record' ? store : null);
}

class _Run implements AgentHarnessSession {
  _Run(this.task, this.context, this.record);
  final _Task task;
  final EvalContext context;
  final RecordingStore? record;
  final fx = DeepSeekFixture();

  @override
  Future<void> dispose() async => fx.adapter.dispose();

  @override
  Future<({Transcript transcript, Outcome outcome})> run() async {
    final id = (await fx.adapter.connect('sk-fixture-only')).connectionId!;
    fx.requests.clear();
    fx.intercept = (_) async {
      final step = fx.requests.length;
      final call = step == 1 || (step == 2 && task.link);
      return jsonResponse({
        'choices': [
          {
            'finish_reason': call ? 'tool_calls' : 'stop',
            'message': {
              'role': 'assistant',
              if (call)
                'tool_calls': [
                  {
                    'type': 'function',
                    'id': 'op_$step',
                    'function': {
                      'name': step == 1 ? 'orders_search' : 'link_orders',
                      'arguments': jsonEncode(
                        step == 1
                            ? {'name': '青禾'}
                            : {
                                'invoice_id': 1,
                                'order_ids': [1, 2],
                              },
                      ),
                    },
                  },
                ]
              else
                'content': task.link ? '已关联两笔' : '找到两笔',
            },
          },
        ],
        'usage': {
          'prompt_tokens': 10,
          'prompt_cache_hit_tokens': 2,
          'prompt_cache_miss_tokens': 8,
          'completion_tokens': 4,
        },
      });
    };
    final db = context.services<Database>();
    final history = ChatHistory(
      AssistantJournal(database: db, directory: context.workspaceDir!),
    );
    final user = await history.append('user', task.description);
    final tools = HarnessTools(
      history,
      user.id,
      {},
      () => false,
      (_) {},
      (_) {},
    );
    final reply = await ReceiptAgent(fx.adapter).run(
      connectionId: id,
      tools: tools.tools,
      input: [core.UserMessage.text(task.description)],
      controller: context.controller,
      decorateClient: (client) => record == null
          ? context.llmClient
          : RecordingLLMClient(inner: client, store: record!),
      cancelSignal: Completer<void>().future,
    );
    final tail = await history.append('assistant', reply);
    final usage = (await fx.adapter.account()).today;
    final receipts = (await history.load()).where((m) => m.isTool);
    final writes = receipts.where((m) => m.hasLedgerChange);
    final rows = await db.query('invoice_order_relations', orderBy: 'order_id');
    final data = {
      'reply': reply,
      'requests': fx.requests.length,
      'charged': usage.chatRequests,
      'input': usage.input,
      'output': usage.output,
      'receipts': receipts.length,
      'writes': writes.length,
      'relations': rows
          .map((r) => "${r['invoice_id']}:${r['order_id']}")
          .join(','),
      'paid': receipts.first.data['result']['total_cents'],
      'invoice': writes.firstOrNull?.data['result']['invoice_cents'],
      'seller': writes.firstOrNull?.data['result']['seller_name'],
      'times': writes.firstOrNull?.data['result']['order_times'],
    };
    if (writes.isNotEmpty) await history.rewind(writes.single, tail.id);
    data['restored'] =
        (await db.query('invoice_order_relations')).isEmpty &&
        (await db.query('orders')).length == 2 &&
        (await db.query('invoices')).length == 1 &&
        !(await history.load()).any((m) => m.hasLedgerChange);
    return (
      // EvalRunner fills this from its own controller subscriptions.
      transcript: Transcript(
        messages: const [],
        toolCalls: const [],
        metrics: const TranscriptMetrics(
          nTurns: 0,
          nToolCalls: 0,
          nTotalTokens: 0,
        ),
      ),
      outcome: Outcome(environmentState: data),
    );
  }
}
