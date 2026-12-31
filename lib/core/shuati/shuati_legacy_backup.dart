/// 旧版原生刷题模块（12-17 提交 `5d33071a` 移除前）本地 `shuati.db` 的只读备份导出。
///
/// 只读打开数据库，不建库、不迁移、不修改原文件；输出 PWA `exportService.ts`
/// 的 `ExportDataV3` JSON（`version: 3`），可直接在 shuatipwa 网页
/// 「设置 → 恢复备份」（`importFullBackup`，支持 `.json`）恢复。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

/// 旧版原生刷题库默认文件名（位于应用文档目录，非 sqflite 默认 databases 目录）。
const String kShuatiLegacyDbFileName = 'shuati.db';

class ShuatiLegacySummary {
  const ShuatiLegacySummary({
    required this.databasePath,
    required this.bankCount,
    required this.questionCount,
    required this.recordCount,
  });

  final String databasePath;
  final int bankCount;
  final int questionCount;
  final int recordCount;

  bool get hasData => questionCount > 0 || recordCount > 0;
}

Future<String> defaultShuatiLegacyDbPath() async {
  final dir = await getApplicationDocumentsDirectory();
  return p.join(dir.path, kShuatiLegacyDbFileName);
}

Future<Database> _openReadOnly(String path, DatabaseFactory? factory) {
  final f = factory ?? databaseFactory;
  return f.openDatabase(
    path,
    options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
  );
}

/// 检测应用文档目录下的旧 `shuati.db` 是否存在且包含题目或练习记录。
///
/// 路径解析失败、文件不存在、表结构不符或无法只读打开时均返回 `null`，
/// 调用方照常打开新版刷题。
Future<ShuatiLegacySummary?> inspectShuatiLegacyDb({
  String? databasePath,
  DatabaseFactory? factory,
}) async {
  Database? db;
  try {
    final path = databasePath ?? await defaultShuatiLegacyDbPath();
    if (!File(path).existsSync()) return null;
    db = await _openReadOnly(path, factory);
    final tables = await db.query(
      'sqlite_master',
      columns: ['name'],
      where: 'type = ? AND name IN (?, ?, ?)',
      whereArgs: ['table', 'banks', 'questions', 'records'],
    );
    if (tables.length < 3) return null;

    final banks = await _count(db, 'banks');
    final questions = await _count(db, 'questions');
    final records = await _count(db, 'records');
    return ShuatiLegacySummary(
      databasePath: path,
      bankCount: banks,
      questionCount: questions,
      recordCount: records,
    );
  } catch (_) {
    return null;
  } finally {
    await db?.close();
  }
}

Future<int> _count(DatabaseExecutor db, String table) async {
  final rows = await db.rawQuery('SELECT COUNT(*) AS c FROM $table');
  return (rows.first['c'] as num?)?.toInt() ?? 0;
}

/// 将旧 `shuati.db` 的全部题库、题目、记录、收藏、永久错题、非凭据设置导出为
/// PWA 兼容的 v3 备份 JSON 字符串。
Future<String> exportShuatiLegacyBackupJson({
  String? databasePath,
  DatabaseFactory? factory,
  DateTime Function()? clock,
}) async {
  final path = databasePath ?? await defaultShuatiLegacyDbPath();
  final db = await _openReadOnly(path, factory);
  try {
    final bankRows = await db.query('banks', orderBy: 'created_at, id');
    final questionRows = await db.query('questions', orderBy: 'sort_order, id');
    final recordRows = await db.query('records', orderBy: 'id');
    final favoriteRows = await db.query('favorites', orderBy: 'id');
    final wrongRows = await db.query('wrong_questions', orderBy: 'id');
    final aiRows = await db.query('ai_explanations', orderBy: 'id');
    final settingRows = await db.query('settings', orderBy: 'key');

    final questionsByBank = <String, List<Map<String, Object?>>>{};
    for (final r in questionRows) {
      final q = _questionToJson(r);
      questionsByBank.putIfAbsent(q['bankId']! as String, () => []).add(q);
    }

    final settings = [
      for (final r in settingRows)
        if (!isAiOrSecretSettingKey(r['key']! as String))
          <String, Object?>{
            'key': r['key'],
            'value': _decode(r['value_json']),
            'updatedAt': r['updated_at'],
          },
    ];
    final ai = [for (final r in aiRows) _aiToJson(r)];
    final wrong = [for (final r in wrongRows) _wrongToJson(r)];

    final data = <String, Object?>{
      'version': 3,
      'exportedAt': (clock ?? DateTime.now)().millisecondsSinceEpoch,
      'banks': [for (final r in bankRows) _bankToJson(r)],
      'questions': questionsByBank,
      'records': [for (final r in recordRows) _recordToJson(r)],
      'favorites': [for (final r in favoriteRows) _favoriteToJson(r)],
      if (ai.isNotEmpty) 'aiExplanations': ai,
      if (settings.isNotEmpty) 'settings': settings,
      if (wrong.isNotEmpty) 'wrongQuestions': wrong,
    };
    return jsonEncode(data);
  } finally {
    await db.close();
  }
}

/// 与旧 `ShuatiBackupSchema.isAiOrSecretSettingKey` 一致：导出时剔除 AI/密钥配置。
bool isAiOrSecretSettingKey(String key) {
  final k = key.toLowerCase();
  if (k.startsWith('ai_') || k.startsWith('ai-') || k.startsWith('ai.')) {
    return true;
  }
  return k.contains('apikey') ||
      k.contains('api_key') ||
      k.contains('api-key') ||
      k.contains('secret') ||
      k.contains('token') ||
      k.contains('password');
}

Object? _decode(Object? raw) {
  if (raw is! String) return null;
  try {
    return jsonDecode(raw);
  } on FormatException {
    return null;
  }
}

List<String> _stringList(Object? decoded) {
  if (decoded is! List) return const [];
  return [
    for (final e in decoded)
      if (e is String) e,
  ];
}

Map<String, String>? _stringMap(Object? decoded) {
  if (decoded is! Map) return null;
  return {
    for (final e in decoded.entries)
      if (e.key is String && e.value is String)
        e.key as String: e.value as String,
  };
}

const Set<String> _questionTypes = {
  'single',
  'multiple',
  'judge',
  'blank',
  'short',
};

Map<String, Object?> _bankToJson(Map<String, Object?> r) => {
  'id': r['id'],
  'name': r['name'],
  if (r['description'] != null) 'description': r['description'],
  'createdAt': r['created_at'],
  'updatedAt': r['updated_at'],
  'questionCount': r['question_count'],
  if (r['source_file_name'] != null) 'sourceFileName': r['source_file_name'],
  if (r['source_file_ext'] != null) 'sourceFileExt': r['source_file_ext'],
};

Map<String, Object?> _questionToJson(Map<String, Object?> r) {
  final options = _stringMap(_decode(r['options_json']));
  final optionExplanations = _stringMap(_decode(r['option_explanations_json']));
  final rawType = r['type'] as String?;
  return {
    'id': r['id'],
    'bankId': r['bank_id'],
    'type': _questionTypes.contains(rawType) ? rawType! : 'short',
    'question': r['question'],
    'options': ?options,
    'answer': _stringList(_decode(r['answer_json'])),
    if (r['explanation'] != null) 'explanation': r['explanation'],
    'optionExplanations': ?optionExplanations,
    if (r['tags_json'] != null) 'tags': _stringList(_decode(r['tags_json'])),
    if (r['content_hash'] != null) 'contentHash': r['content_hash'],
    if (r['answer_hash'] != null) 'answerHash': r['answer_hash'],
  };
}

Map<String, Object?> _recordToJson(Map<String, Object?> r) {
  final rawStatus = r['status'] as String?;
  final status = switch (rawStatus) {
    'correct' || 'wrong' || 'unanswered' => rawStatus!,
    _ => 'unanswered',
  };
  return {
    'id': r['id'],
    'bankId': r['bank_id'],
    'questionId': r['question_id'],
    'userAnswer': _stringList(_decode(r['user_answer_json'])),
    'status': status,
    'timestamp': r['timestamp'],
  };
}

Map<String, Object?> _favoriteToJson(Map<String, Object?> r) => {
  'id': r['id'],
  'bankId': r['bank_id'],
  'questionId': r['question_id'],
  'timestamp': r['timestamp'],
};

Map<String, Object?> _wrongToJson(Map<String, Object?> r) => {
  'id': r['id'],
  'bankId': r['bank_id'],
  'questionId': r['question_id'],
  'firstWrongAt': r['first_wrong_at'],
  'lastWrongAt': r['last_wrong_at'],
  'wrongCount': r['wrong_count'],
  if (r['last_record_id'] != null) 'lastRecordId': r['last_record_id'],
};

Map<String, Object?> _aiToJson(Map<String, Object?> r) => {
  'id': r['id'],
  'bankId': r['bank_id'],
  'questionId': r['question_id'],
  'explanation': r['explanation'],
  if (r['model'] != null) 'model': r['model'],
  'createdAt': r['created_at'],
};
