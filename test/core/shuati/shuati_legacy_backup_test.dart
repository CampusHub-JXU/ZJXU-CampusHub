import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jxu_campus_hub/core/shuati/shuati_legacy_backup.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
  });

  late Directory tempDir;
  late String dbPath;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('shuati_legacy_test_');
    dbPath = '${tempDir.path}${Platform.pathSeparator}shuati.db';
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  Future<void> seedDb({bool withRows = true}) async {
    final db = await databaseFactoryFfi.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (d, _) async {
          await d.execute('''CREATE TABLE banks (
          id TEXT PRIMARY KEY, name TEXT NOT NULL, description TEXT,
          created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
          question_count INTEGER NOT NULL DEFAULT 0,
          source_file_name TEXT, source_file_ext TEXT
        )''');
          await d.execute('''CREATE TABLE questions (
          id TEXT PRIMARY KEY, bank_id TEXT NOT NULL, type TEXT NOT NULL,
          question TEXT NOT NULL, options_json TEXT, answer_json TEXT NOT NULL,
          explanation TEXT, option_explanations_json TEXT, tags_json TEXT,
          content_hash TEXT, answer_hash TEXT,
          sort_order INTEGER NOT NULL DEFAULT 0,
          imported_at INTEGER NOT NULL DEFAULT 0
        )''');
          await d.execute('''CREATE TABLE records (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          bank_id TEXT NOT NULL, question_id TEXT NOT NULL,
          user_answer_json TEXT NOT NULL, status TEXT NOT NULL,
          timestamp INTEGER NOT NULL
        )''');
          await d.execute('''CREATE TABLE favorites (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          bank_id TEXT NOT NULL, question_id TEXT NOT NULL, timestamp INTEGER NOT NULL
        )''');
          await d.execute('''CREATE TABLE wrong_questions (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          bank_id TEXT NOT NULL, question_id TEXT NOT NULL,
          first_wrong_at INTEGER NOT NULL, last_wrong_at INTEGER NOT NULL,
          wrong_count INTEGER NOT NULL, last_record_id INTEGER
        )''');
          await d.execute('''CREATE TABLE ai_explanations (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          bank_id TEXT NOT NULL, question_id TEXT NOT NULL,
          explanation TEXT NOT NULL, model TEXT, created_at INTEGER NOT NULL
        )''');
          await d.execute('''CREATE TABLE settings (
          key TEXT PRIMARY KEY, value_json TEXT NOT NULL, updated_at INTEGER NOT NULL
        )''');
        },
      ),
    );
    if (withRows) {
      await db.insert('banks', {
        'id': 'b1',
        'name': '管理学原理',
        'description': null,
        'created_at': 1000,
        'updated_at': 2000,
        'question_count': 2,
        'source_file_name': 'bank.xlsx',
        'source_file_ext': 'xlsx',
      });
      // 故意逆序插入，验证导出按 sort_order 恢复题目顺序。
      await db.insert('questions', {
        'id': 'q2',
        'bank_id': 'b1',
        'type': 'judge',
        'question': '管理就是决策',
        'answer_json': '["对"]',
        'sort_order': 2,
      });
      await db.insert('questions', {
        'id': 'q1',
        'bank_id': 'b1',
        'type': 'single',
        'question': '第一题',
        'options_json': '{"A":"甲","B":"乙"}',
        'answer_json': '["A"]',
        'option_explanations_json': '{"A":"甲正确"}',
        'tags_json': '["重点"]',
        'content_hash': 'h1',
        'sort_order': 1,
      });
      await db.insert('records', {
        'bank_id': 'b1',
        'question_id': 'q1',
        'user_answer_json': '["A"]',
        'status': 'correct',
        'timestamp': 3000,
      });
      await db.insert('records', {
        'bank_id': 'b1',
        'question_id': 'q2',
        'user_answer_json': '["错"]',
        'status': 'wrong',
        'timestamp': 4000,
      });
      await db.insert('favorites', {
        'bank_id': 'b1',
        'question_id': 'q1',
        'timestamp': 3500,
      });
      await db.insert('wrong_questions', {
        'bank_id': 'b1',
        'question_id': 'q2',
        'first_wrong_at': 4000,
        'last_wrong_at': 4000,
        'wrong_count': 1,
        'last_record_id': 2,
      });
      await db.insert('ai_explanations', {
        'bank_id': 'b1',
        'question_id': 'q2',
        'explanation': '解析文本',
        'model': 'm1',
        'created_at': 4100,
      });
      await db.insert('settings', {
        'key': 'theme',
        'value_json': '"dark"',
        'updated_at': 100,
      });
      await db.insert('settings', {
        'key': 'ai_apiKey',
        'value_json': '"sk-x"',
        'updated_at': 100,
      });
      await db.insert('settings', {
        'key': 'openai_token',
        'value_json': '"tok"',
        'updated_at': 100,
      });
    }
    await db.close();
  }

  test('不存在的库文件返回 null，且只读检查不会创建文件', () async {
    final summary = await inspectShuatiLegacyDb(
      databasePath: dbPath,
      factory: databaseFactoryFfi,
    );
    expect(summary, isNull);
    expect(File(dbPath).existsSync(), isFalse);
  });

  test('空表库 hasData 为 false；有数据时计数准确且只读不改动原库', () async {
    await seedDb(withRows: false);
    final empty = await inspectShuatiLegacyDb(
      databasePath: dbPath,
      factory: databaseFactoryFfi,
    );
    expect(empty, isNotNull);
    expect(empty!.hasData, isFalse);

    await File(dbPath).delete();
    await seedDb(withRows: true);
    final summary = await inspectShuatiLegacyDb(
      databasePath: dbPath,
      factory: databaseFactoryFfi,
    );
    expect(summary, isNotNull);
    expect(summary!.bankCount, 1);
    expect(summary.questionCount, 2);
    expect(summary.recordCount, 2);
    expect(summary.hasData, isTrue);

    // 确认原库版本与行数未被迁移或写入。
    final verify = await databaseFactoryFfi.openDatabase(dbPath);
    expect(await verify.getVersion(), 1);
    final qRows = await verify.query('questions');
    final sRows = await verify.query('settings');
    await verify.close();
    expect(qRows, hasLength(2));
    expect(sRows, hasLength(3));
  });

  test('导出 PWA v3 备份 JSON：camelCase 字段、按题型映射且剔除密钥设置', () async {
    await seedDb();
    final jsonText = await exportShuatiLegacyBackupJson(
      databasePath: dbPath,
      factory: databaseFactoryFfi,
      clock: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
    );
    final data = jsonDecode(jsonText) as Map<String, dynamic>;

    expect(data['version'], 3);
    expect(data['exportedAt'], 1700000000000);
    final banks = data['banks'] as List;
    expect(banks, hasLength(1));
    expect(banks.first['questionCount'], 2);
    expect(banks.first['sourceFileName'], 'bank.xlsx');
    expect(banks.first.containsKey('description'), isFalse);

    final questions = (data['questions'] as Map)['b1'] as List;
    expect(questions.map((q) => q['id']).toList(), ['q1', 'q2']);
    expect(questions[0]['type'], 'single');
    expect(questions[0]['options'], {'A': '甲', 'B': '乙'});
    expect(questions[0]['answer'], ['A']);
    expect(questions[0]['optionExplanations'], {'A': '甲正确'});
    expect(questions[0]['tags'], ['重点']);
    expect(questions[0]['contentHash'], 'h1');

    final records = data['records'] as List;
    expect(records, hasLength(2));
    expect(records[0]['bankId'], 'b1');
    expect(records[0]['questionId'], 'q1');
    expect(records[0]['userAnswer'], ['A']);
    expect(records[0]['status'], 'correct');

    expect(data['favorites'], hasLength(1));
    expect((data['wrongQuestions'] as List).first['lastRecordId'], 2);
    expect((data['aiExplanations'] as List).first['explanation'], '解析文本');

    final settings = data['settings'] as List;
    expect(settings.map((s) => s['key']).toList(), ['theme']);
    expect(settings.first['value'], 'dark');
  });
}
