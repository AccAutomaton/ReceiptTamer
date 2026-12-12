part of 'deepseek_adapter.dart';

enum _Task { chat, recognition, summary }

/// CNY estimate for confirmed usage only. An incomplete response never counts
/// as zero tokens or an observed balance delta.
class DeepSeekUsage {
  const DeepSeekUsage({
    this.requests = 0,
    this.unconfirmed = 0,
    this.input = 0,
    this.output = 0,
    this.cacheHit = 0,
    this.cacheMiss = 0,
    this.chatRequests = 0,
    this.recognitionRequests = 0,
    this.summaryRequests = 0,
    this.estimatedCny,
  });
  final int requests, unconfirmed, input, output, cacheHit, cacheMiss;
  final int chatRequests, recognitionRequests, summaryRequests;
  final double? estimatedCny;
}

// Snapshot of https://api-docs.deepseek.com/zh-cn/quick_start/pricing/
// A rate in hundredths of one yuan per million tokens is an integer in
// hundred-millionths of one yuan per token. Accumulate before rounding.
class _FlashRates {
  static const version = 'deepseek-flash.CNY.2026-12-12';
  // Published holiday schedules (国办发明电〔2025〕7号、〔2026〕10号).
  static const _holidays = {
    2026: [
      (101, 103),
      (215, 223),
      (404, 406),
      (501, 505),
      (619, 621),
      (925, 927),
      (1001, 1007),
    ],
    2027: [
      (101, 103),
      (205, 213),
      (403, 405),
      (501, 505),
      (609, 609),
      (915, 915),
      (1001, 1007),
    ],
  };

  static bool peak(DateTime at) {
    final cn = at.toUtc().add(const Duration(hours: 8));
    final day = cn.month * 100 + cn.day;
    if (cn.weekday > DateTime.friday ||
        (_holidays[cn.year]?.any((r) => day >= r.$1 && day <= r.$2) ?? false)) {
      return false;
    }
    return (cn.hour >= 9 && cn.hour < 12) || (cn.hour >= 14 && cn.hour < 18);
  }
}

/// Contains only request IDs, timings, usage and prices. A pending entry is
/// durable before sending, so interruption cannot silently report a free call.
class _UsageLog {
  _UsageLog(this.prefs, String id) : _key = 'deepseek.usage.v1.$id';
  final SharedPreferences prefs;
  final String _key;
  late final Map<String, dynamic> _entries =
      jsonDecode(prefs.getString(_key) ?? '{}') as Map<String, dynamic>;

  Future<void> _persist() async {
    if (!await prefs.setString(_key, jsonEncode(_entries))) {
      await prefs.reload();
      throw DeepSeekAdapter._storage;
    }
  }

  Future<void> begin(String ticket, _Task task, DateTime now) async {
    final previous = DateTime(now.year, now.month - 1).millisecondsSinceEpoch;
    _entries.removeWhere((_, item) => item['at'] < previous);
    _entries[ticket] = {
      'task': task.name,
      'at': now.millisecondsSinceEpoch,
      'rate': _FlashRates.version,
      'peak': _FlashRates.peak(now),
    };
    await _persist();
  }

  Future<void> discard(String ticket) async {
    _entries.remove(ticket);
    await _persist();
  }

  Future<void> finish(String ticket, Object? usage) async {
    final row = _entries[ticket];
    if (row == null || row['cost'] != null || usage is! Map) return;
    final input = usage['prompt_tokens'];
    final output = usage['completion_tokens'];
    final hit = usage['prompt_cache_hit_tokens'];
    final miss = usage['prompt_cache_miss_tokens'];
    if (input is! int ||
        output is! int ||
        hit is! int ||
        miss is! int ||
        hit < 0 ||
        miss < 0 ||
        input != hit + miss ||
        output < 0) {
      return;
    }
    final rate = row['peak'] == true ? 2 : 1;
    row.addAll(<String, dynamic>{
      'hit': hit,
      'miss': miss,
      'out': output,
      'cost': (hit * 2 + miss * 100 + output * 400) * rate,
    });
    await _persist();
  }

  DeepSeekUsage summary(DateTime now, {required bool today}) {
    final start = DateTime(now.year, now.month, today ? now.day : 1);
    final end = today
        ? DateTime(now.year, now.month, now.day + 1)
        : DateTime(now.year, now.month + 1);
    int hit = 0, miss = 0, out = 0, total = 0, pending = 0, cost = 0;
    final counts = <String, int>{};
    for (final entry in _entries.values) {
      final time = entry['at'] as int;
      if (time < start.millisecondsSinceEpoch ||
          time >= end.millisecondsSinceEpoch) {
        continue;
      }
      total++;
      if (entry['cost'] == null) {
        pending++;
        continue;
      }
      counts.update(entry['task'] as String, (n) => n + 1, ifAbsent: () => 1);
      hit += entry['hit'] as int;
      miss += entry['miss'] as int;
      out += entry['out'] as int;
      cost += entry['cost'] as int;
    }
    return DeepSeekUsage(
      requests: total,
      unconfirmed: pending,
      input: hit + miss,
      output: out,
      cacheHit: hit,
      cacheMiss: miss,
      chatRequests: counts[_Task.chat.name] ?? 0,
      recognitionRequests: counts[_Task.recognition.name] ?? 0,
      summaryRequests: counts[_Task.summary.name] ?? 0,
      estimatedCny: pending > 0 && pending == total ? null : cost / 100000000,
    );
  }
}
