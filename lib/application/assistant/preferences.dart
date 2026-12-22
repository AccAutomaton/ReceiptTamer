part of 'journal.dart';

const preferenceTools = {'remember', 'recall', 'forget'};
const _preferences = 'assistant_preferences';

/// A preference is always anchored to the user's typed message. Neither OCR
/// nor a model-generated summary is authority to change a durable setting.
extension ChatPreferences on ChatHistory {
  static final _remember = RegExp(
    r'记住|记下来|记一下|记到偏好|记为偏好|以后|往后|今后|从现在起|下次都|长期|(?:更新|修改|更正|调整|设置).{0,8}偏好|偏好.{0,8}(?:改为|改成|换成)|\b(?:remember|always|from now on)\b',
    caseSensitive: false,
  );
  static final _negative = RegExp(
    r'不要记|(?:^|[，。！？\s]|请|先|也)别记|不用记|无需记|不想让你记|记住了哪些|记住了什么|记得什么|记住了吗|能记住吗|do not remember',
    caseSensitive: false,
  );
  static final _forget = RegExp(
    r'忘记|忘掉|忘了|取消.{0,10}(?:规则|偏好|要求|记忆|习惯)|(?:删除|清除|移除).{0,10}(?:偏好|记忆|习惯|规则|要求)|不再记|不要再记|别再记|\bforget\b',
    caseSensitive: false,
  );
  static final _ambiguous = RegExp(r'^(?:那条|刚才|这个|它|全部|所有|这些|所有偏好)$');
  static final _unsafe = RegExp(r'[\x00-\x1f\x7f<>]');

  Future<void> applyPreferences(core.AgentState state) async {
    final rows = await run(
      (db) => db.query(
        _preferences,
        columns: ['topic', 'value'],
        orderBy: 'changed',
      ),
    );
    const key = '当前有效的长期偏好';
    state.systemReminders.remove(key);
    if (rows.isNotEmpty) {
      state.systemReminders[key] = jsonEncode({
        for (final r in rows) r['topic'] as String: r['value'],
      });
    }
  }

  Future<ChatEntry> preference(
    String tool,
    ChatData args,
    int turn,
    bool Function() cancelled,
  ) => run(
    (db) => db.transaction((tx) async {
      if (cancelled()) throw _stale;
      final users = await tx.query(
        _timeline,
        columns: ['body'],
        where: "kind='user' AND id=? AND id>?",
        whereArgs: [turn, await ChatAgentStorage.floor(tx)],
      );
      if (users.length != 1) throw _stale;
      final typed = users.single['body'] as String;
      final key = (args['key'] as String? ?? '').trim();
      final value = (args['value'] as String? ?? '').trim();
      final rows = await tx.query(_preferences, orderBy: 'changed');
      final current = rows.where((r) => r['topic'] == key).firstOrNull;
      final String body;
      final ChatData result;
      var changed = false;
      switch (tool) {
        case 'recall':
          final records = [
            for (final row in rows)
              if ((row['topic'] as String).contains(key))
                {'label': row['topic'], 'text': row['value']},
          ];
          body = '查询偏好 · ${records.length} 条';
          result = {'records': records};
        case 'remember':
          if (!_remember.hasMatch(typed) ||
              _negative.hasMatch(typed) ||
              (_forget.hasMatch(typed) &&
                  !typed.contains('改为') &&
                  !typed.contains('改成'))) {
            throw const JournalConflict('需要你明确说明希望长期记住的偏好');
          }
          if (key.isEmpty ||
              value.isEmpty ||
              key.length > 40 ||
              value.length > 200 ||
              _unsafe.hasMatch(key + value) ||
              _ambiguous.hasMatch(key)) {
            throw const JournalConflict('请用简短明确的主题和内容描述偏好');
          }
          final same = rows.where((r) => r['value'] == value).firstOrNull;
          if (current == null && same == null && rows.length >= 32) {
            throw const JournalConflict('偏好已满，请先忘记不再使用的偏好');
          }
          changed = same == null;
          body = changed
              ? '${current == null ? '已记住' : '已更新'} · $value'
              : '已记住 · $value';
          result = {
            'key': same?['topic'] ?? key,
            'value': value,
            'changed': changed,
          };
        case 'forget':
          if (!_forget.hasMatch(typed) ||
              RegExp(
                r'不要忘|别忘|忘了吗|没忘|不要删除|不要清除|do not forget',
                caseSensitive: false,
              ).hasMatch(typed)) {
            throw const JournalConflict('需要你明确说明要忘记哪条偏好');
          }
          if (current == null || _ambiguous.hasMatch(key)) {
            throw const JournalConflict('没有找到对应偏好，请确认要忘记哪一条');
          }
          changed = true;
          body = '已忘记 · $key';
          result = {'key': key, 'changed': true};
        default:
          throw const JournalConflict('不支持的偏好操作');
      }
      if (cancelled()) throw _stale;
      final entry = await _insert(tx, 'tool', body, {
        'tool': tool,
        'args': args,
        'source': turn,
        'result': result,
      });
      if (changed) {
        if (tool == 'forget') {
          await tx.delete(_preferences, where: 'topic=?', whereArgs: [key]);
        } else {
          await tx.insert(_preferences, {
            'topic': key,
            'value': value,
            'source': turn,
            'changed': entry.id,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
      return entry;
    }),
  );
}
