import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:shared_preferences/shared_preferences.dart';
import '../gge_client.dart';
import '../models.dart';

// ═══════════════════════════════════════════════════════════
//  CONSTANTS
// ═══════════════════════════════════════════════════════════
const int kFirePeaksKingdom = 3;
const int kFirePeaksChunk = 13;
const int kFirePeaksMaxTypes = 10;
const int kFirePeaksMaxTotal = 168;
const int kFirePeaksRadiusMin = 5;
const int kFirePeaksRadiusMax = 100;
const int kFirePeaksRadiusStep = 5;
const int kFirePeaksMaxChunks = 150;
const int kFirePeaksSsiTimeoutMs = 5000; // ⭐ جديد

// ═══════════════════════════════════════════════════════════
//  MODELS
// ═══════════════════════════════════════════════════════════

class FirePeaksTower {
  final int x, y, kid;
  final double distanceFromSource;
  final int sourceAreaId;
  final String sourceName;
  final int as;
  final int rs;
  final bool verified;

  FirePeaksTower({
    required this.x, required this.y, required this.kid,
    required this.distanceFromSource,
    required this.sourceAreaId, required this.sourceName,
    this.as = 0, this.rs = 0, this.verified = false,
  });

  FirePeaksTower copyWith({int? as, int? rs, bool? verified}) =>
      FirePeaksTower(
        x: x, y: y, kid: kid,
        distanceFromSource: distanceFromSource,
        sourceAreaId: sourceAreaId, sourceName: sourceName,
        as: as ?? this.as, rs: rs ?? this.rs,
        verified: verified ?? this.verified,
      );

  bool get isTower => verified && as >= 0;
  String get key => '$x,$y,$kid';
  String get coordsLabel => '($x,$y)';
}

class FpSpyUnit {
  final int wodId;
  final int amount;
  final UnitCatalogEntry? info;

  FpSpyUnit({required this.wodId, required this.amount, this.info});

  bool get isMelee => info?.role != 'ranged';
  String get displayName => info?.displayName ?? 'Unit #$wodId';
}

class FpWing {
  final List<FpSpyUnit> units;
  FpWing({required this.units});

  bool get isEmpty => units.isEmpty;
  int get totalUnits => units.fold(0, (s, u) => s + u.amount);
  int get meleeUnitCount =>
      units.where((u) => u.isMelee).fold(0, (s, u) => s + u.amount);
  int get rangedUnitCount =>
      units.where((u) => !u.isMelee).fold(0, (s, u) => s + u.amount);
  int get meleeAttack => meleeUnitCount * 10;
  int get rangedAttack => rangedUnitCount * 10;
}

class FpSpyReport {
  final int targetX, targetY;
  final FpWing left, middle, right, courtyard;
  final int defenseStrength;
  final int wallLevel, gateLevel, moatLevel, towerLevel;
  final int rs;

  FpSpyReport({
    required this.targetX, required this.targetY,
    required this.left, required this.middle,
    required this.right, required this.courtyard,
    required this.defenseStrength,
    this.wallLevel = 0, this.gateLevel = 0,
    this.moatLevel = 0, this.towerLevel = 0,
    this.rs = 0,
  });

  int get totalDefenders =>
      left.totalUnits + middle.totalUnits + right.totalUnits + courtyard.totalUnits;

  bool matches(FirePeaksTower t) => targetX == t.x && targetY == t.y;
}

class FpSpyResult {
  final bool success;
  final FpSpyReport? report;
  final String? error;
  final int attempts;
  final double finalAccuracy;

  FpSpyResult._({
    required this.success, this.report, this.error,
    this.attempts = 0, this.finalAccuracy = 0,
  });

  factory FpSpyResult.ok(FpSpyReport r, int attempts, double acc) =>
      FpSpyResult._(success: true, report: r, attempts: attempts, finalAccuracy: acc);
  factory FpSpyResult.fail(String err) =>
      FpSpyResult._(success: false, error: err);
}

class FpCounterSuggestion {
  final List<List<int>> left, middle, right;
  final String reason;

  FpCounterSuggestion({
    required this.left, required this.middle,
    required this.right, required this.reason,
  });
}

class FpAttackResult {
  final bool success;
  final int? movementId;
  final String? error;
  final int totalUnits;

  FpAttackResult._({
    required this.success, this.movementId,
    this.error, this.totalUnits = 0,
  });

  factory FpAttackResult.ok(int? mid, int total) =>
      FpAttackResult._(success: true, movementId: mid, totalUnits: total);
  factory FpAttackResult.fail(String err) =>
      FpAttackResult._(success: false, error: err);
}

class FpSettings {
  double spyAccuracy;
  int maxRetries;
  double retryDecrease;
  int radiusTiles;
  int sourceAreaId;

  FpSettings({
    this.spyAccuracy = 94.5,
    this.maxRetries = 3,
    this.retryDecrease = 0.95,
    this.radiusTiles = 65,
    this.sourceAreaId = 0,
  });

  static const _kAccuracy = 'fp_spy_accuracy_v1';
  static const _kRetries = 'fp_max_retries_v1';
  static const _kDecrease = 'fp_retry_decrease_v1';
  static const _kRadius = 'fp_radius_v1';
  static const _kSource = 'fp_source_v1';

  static Future<FpSettings> load() async {
    final p = await SharedPreferences.getInstance();
    return FpSettings(
      spyAccuracy: p.getDouble(_kAccuracy) ?? 94.5,
      maxRetries: p.getInt(_kRetries) ?? 3,
      retryDecrease: p.getDouble(_kDecrease) ?? 0.95,
      radiusTiles: (p.getInt(_kRadius) ?? 65)
          .clamp(kFirePeaksRadiusMin, kFirePeaksRadiusMax),
      sourceAreaId: p.getInt(_kSource) ?? 0,
    );
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setDouble(_kAccuracy, spyAccuracy);
    await p.setInt(_kRetries, maxRetries);
    await p.setDouble(_kDecrease, retryDecrease);
    await p.setInt(_kRadius, radiusTiles);
    await p.setInt(_kSource, sourceAreaId);
  }
}

class _SsiResult {
  final int scouts;
  final int as;
  final int rs;
  _SsiResult({required this.scouts, required this.as, required this.rs});
}

// ═══════════════════════════════════════════════════════════
//  SERVICE
// ═══════════════════════════════════════════════════════════

class FirePeaksAttackService {
  final GgeClient conn;
  FirePeaksAttackService(this.conn);

  int? _currentKid;
  DateTime? _lastJcaAt;

  Future<void> _ensureKingdom(int kid) async {
    if (_currentKid == kid && _lastJcaAt != null &&
        DateTime.now().difference(_lastJcaAt!).inMinutes < 5) return;
    try {
      await conn.sendXtAndWait(
        'jca', jsonEncode({'CID': -1, 'KID': kid}),
        responseCmd: 'jaa', timeoutMs: 8000, isAction: false,
      );
      _currentKid = kid;
      _lastJcaAt = DateTime.now();
    } catch (_) {}
  }

  // ⭐ scanArea: فلتر AS==-1 بس (مش AS<0 كلها)
  // ⭐ limit = 150
  Future<List<FirePeaksTower>> scanArea({
    required OwnedCastle source,
    required int radiusTiles,
    void Function(int done, int total)? onProgress,
  }) async {
    TrafficLog.add('ST',
        '[FP-SCAN] ▶ KID=${source.kingdomId} area=${source.areaId} '
        '(${source.x},${source.y}) R=$radiusTiles');

    await _ensureKingdom(source.kingdomId);

    final cx = source.x, cy = source.y;
    final minX = (cx - radiusTiles).clamp(1, 1000);
    final maxX = (cx + radiusTiles).clamp(1, 1000);
    final minY = (cy - radiusTiles).clamp(1, 1000);
    final maxY = (cy + radiusTiles).clamp(1, 1000);

    final startX = (minX ~/ kFirePeaksChunk) * kFirePeaksChunk;
    final endX = (maxX ~/ kFirePeaksChunk) * kFirePeaksChunk;
    final startY = (minY ~/ kFirePeaksChunk) * kFirePeaksChunk;
    final endY = (maxY ~/ kFirePeaksChunk) * kFirePeaksChunk;

    final chunks = <List<int>>[];
    for (int x = startX; x <= endX; x += kFirePeaksChunk) {
      for (int y = startY; y <= endY; y += kFirePeaksChunk) {
        chunks.add([
          x, y,
          (x + kFirePeaksChunk - 1).clamp(1, 1000),
          (y + kFirePeaksChunk - 1).clamp(1, 1000),
        ]);
      }
    }
    if (chunks.length > kFirePeaksMaxChunks) {
      chunks.removeRange(kFirePeaksMaxChunks, chunks.length);
    }

    TrafficLog.add('ST',
        '[FP-SCAN] chunks=${chunks.length} '
        'from=($startX,$startY) to=($endX,$endY)');

    final found = <FirePeaksTower>[];
    final seen = <String>{};
    int done = 0;
    int skippedEmpty = 0;
    int totalType2 = 0;

    for (final chunk in chunks) {
      try {
        final resp = await conn.sendXtAndWait(
          'gaa',
          jsonEncode({
            'KID': source.kingdomId,
            'AX1': chunk[0], 'AY1': chunk[1],
            'AX2': chunk[2], 'AY2': chunk[3],
          }),
          responseCmd: 'gaa', timeoutMs: 15000, isAction: false,
        );

        if (resp.resultCode == 0 && resp.payload != null) {
          final data = jsonDecode(resp.payload!) as Map<String, dynamic>;
          final ai = data['AI'] as List?;
          if (ai != null) {
            for (final entry in ai) {
              if (entry is! List || entry.length < 3) continue;
              if (_asInt(entry[0]) != 2) continue;
              totalType2++;

              final x = _asInt(entry[1]);
              final y = _asInt(entry[2]);
              final asVal = entry.length > 3 ? _asInt(entry[3]) : 0;
              final rsVal = entry.length > 5 ? _asInt(entry[5]) : 0;

              // ⭐ رجّعنا الفلتر بس لـ AS==-1 (فاضي حقيقي)
              if (asVal == -1) {
                skippedEmpty++;
                continue;
              }

              final key = '$x,$y';
              if (seen.contains(key)) continue;
              seen.add(key);

              final dx = (x - cx).toDouble();
              final dy = (y - cy).toDouble();
              found.add(FirePeaksTower(
                x: x, y: y, kid: source.kingdomId,
                distanceFromSource: sqrt(dx * dx + dy * dy),
                sourceAreaId: source.areaId,
                sourceName: source.displayName,
                as: asVal, rs: rsVal,
                verified: false,
              ));
            }
          }
        }
      } catch (_) {}

      done++;
      onProgress?.call(done, chunks.length);
      if (done < chunks.length) {
        await Future.delayed(Duration(milliseconds: 800 + Random().nextInt(400)));
      }
    }

    TrafficLog.add('ST',
        '[FP-SCAN] ✅ done found=${found.length} '
        '(type2=$totalType2, skippedEmpty=$skippedEmpty)');
    return found;
  }

  // ⭐ verifyTower: لو ssi فشل (timeout/network) - اعتمد على gaa
  Future<FirePeaksTower?> verifyTower({
    required FirePeaksTower tower,
    required OwnedCastle source,
  }) async {
    await _ensureKingdom(tower.kid);
    final ssi = await _ssi(tower);

    // لو ssi فشل (timeout/network) - trust gaa
    if (ssi == null) {
      TrafficLog.add('ST',
          '[FP-VERIFY] ssi failed for ${tower.coordsLabel} (timeout/network), '
          'trust gaa AS=${tower.as}');
      if (tower.as >= 0) {
        return tower.copyWith(verified: true);
      }
      return null;
    }

    // ssi نجح - لو AS=-1 يبقى فاضي مؤكد
    if (ssi.as == -1) return null;
    return tower.copyWith(verified: true, as: ssi.as, rs: ssi.rs);
  }

  // ⭐ _ssi: timeout 5s (بدل 15s) - أسرع
  Future<_SsiResult?> _ssi(FirePeaksTower target) async {
    try {
      final resp = await conn.sendXtAndWait(
        'ssi',
        jsonEncode({'TX': target.x, 'TY': target.y, 'KID': target.kid}),
        responseCmd: 'ssi',
        timeoutMs: kFirePeaksSsiTimeoutMs, // ⭐ 5s
        isAction: false,
        predicate: (m) {
          if (m.payload == null) return true;
          try {
            final data = jsonDecode(m.payload!) as Map;
            return (data['TX'] as num?)?.toInt() == target.x &&
                   (data['TY'] as num?)?.toInt() == target.y;
          } catch (_) { return true; }
        },
      );
      if (resp.resultCode != 0 || resp.payload == null) return null;

      final data = jsonDecode(resp.payload!) as Map<String, dynamic>;
      final scouts = _asInt(data['AS']);

      int asVal = -1;
      int rsVal = 0;
      final gaa = data['gaa'] as Map?;
      final ai = gaa?['AI'] as List?;
      if (ai != null && ai.isNotEmpty) {
        final first = ai[0];
        if (first is List && first.length >= 6) {
          asVal = _asInt(first[3]);
          rsVal = _asInt(first[5]);
        }
      }

      return _SsiResult(scouts: scouts, as: asVal, rs: rsVal);
    } catch (_) {
      return null;
    }
  }

  Future<bool> _csm({
    required FirePeaksTower target,
    required OwnedCastle source,
    required int scoutCount,
    required double accuracy,
  }) async {
    try {
      final resp = await conn.sendXtAndWait(
        'csm',
        jsonEncode({
          'SID': source.areaId,
          'TX': target.x, 'TY': target.y,
          'SC': scoutCount, 'ST': 0,
          'SE': accuracy.round(), 'HBW': -1,
          'KID': target.kid, 'PTT': 1, 'SD': 0,
        }),
        responseCmd: 'csm', timeoutMs: 25000, isAction: true,
        predicate: (m) {
          if (m.payload == null) return true;
          try {
            final data = jsonDecode(m.payload!) as Map;
            final ta = (data['A'] as Map?)?['M']?['TA'] as List?;
            if (ta == null || ta.length < 3) return true;
            return int.tryParse(ta[1].toString()) == target.x &&
                   int.tryParse(ta[2].toString()) == target.y;
          } catch (_) { return true; }
        },
      );
      return resp.resultCode == 0;
    } catch (_) {
      return false;
    }
  }

  Future<FpSpyReport?> _ssu(
    FirePeaksTower target,
    Map<int, UnitCatalogEntry> catalog,
  ) async {
    try {
      final resp = await conn.sendXtAndWait(
        'ssu',
        jsonEncode({'TX': target.x, 'TY': target.y}),
        responseCmd: 'ssu', timeoutMs: 20000, isAction: false,
        predicate: (m) {
          if (m.payload == null) return true;
          try {
            final data = jsonDecode(m.payload!) as Map;
            final ai = data['AI'] as Map?;
            if (ai == null) return true;
            return (ai['X'] as num?)?.toInt() == target.x &&
                   (ai['Y'] as num?)?.toInt() == target.y;
          } catch (_) { return true; }
        },
      );
      if (resp.resultCode != 0 || resp.payload == null) return null;
      return _parseSsuReport(resp.payload!, target, catalog);
    } catch (_) {
      return null;
    }
  }

  FpSpyReport? _parseSsuReport(
    String payload,
    FirePeaksTower tower,
    Map<int, UnitCatalogEntry> catalog,
  ) {
    try {
      final data = jsonDecode(payload) as Map<String, dynamic>;
      final ai = data['AI'] as Map?;
      if (ai == null) return null;

      final targetX = _asInt(ai['X'], tower.x);
      final targetY = _asInt(ai['Y'], tower.y);

      final s = data['S'] as List?;
      if (s == null || s.length < 3) return null;

      final left = _parseWing(s[0], catalog);
      final middle = _parseWing(s[1], catalog);
      final right = _parseWing(s[2], catalog);
      final courtyard =
          s.length > 3 ? _parseWing(s[3], catalog) : FpWing(units: []);

      final total = left.totalUnits + middle.totalUnits +
          right.totalUnits + courtyard.totalUnits;
      if (total == 0) return null;

      int wall = 0, gate = 0, moat = 0, towerLv = 0;
      final b = data['B'] as Map?;
      final e = b?['E'] as List?;
      if (e != null) {
        for (final eff in e) {
          if (eff is! List || eff.length < 2) continue;
          final effId = _asInt(eff[0]);
          final levelField = eff[1];
          final level = (levelField is List && levelField.isNotEmpty)
              ? _asInt(levelField[0])
              : 0;
          if (effId == 7) wall = level;
          if (effId == 8) gate = level;
          if (effId == 10) moat = level;
          if (effId == 11) towerLv = level;
        }
      }

      return FpSpyReport(
        targetX: targetX, targetY: targetY,
        left: left, middle: middle,
        right: right, courtyard: courtyard,
        defenseStrength: _asInt(data['AS']),
        wallLevel: wall, gateLevel: gate,
        moatLevel: moat, towerLevel: towerLv,
        rs: _asInt(data['RS']),
      );
    } catch (_) {
      return null;
    }
  }

  FpWing _parseWing(dynamic raw, Map<int, UnitCatalogEntry> catalog) {
    final units = <FpSpyUnit>[];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is! List || entry.length < 2) continue;
        final wodId = _asInt(entry[0]);
        final count = _asInt(entry[1]);
        if (wodId <= 0 || count <= 0) continue;
        if (count <= 5) continue;
        units.add(FpSpyUnit(
          wodId: wodId, amount: count, info: catalog[wodId],
        ));
      }
    }
    return FpWing(units: units);
  }

  Future<FpSpyResult> autoSpy({
    required FirePeaksTower target,
    required OwnedCastle source,
    required FpSettings settings,
    required Map<int, UnitCatalogEntry> catalog,
    void Function(String)? onStatus,
  }) async {
    await _ensureKingdom(target.kid);

    int attempts = 0;
    double accuracy = settings.spyAccuracy;
    final maxRetries = settings.maxRetries;
    String? lastError;

    while (attempts < maxRetries) {
      attempts++;
      onStatus?.call('محاولة $attempts/$maxRetries — ssi...');

      final ssi = await _ssi(target);
      if (ssi == null) {
        lastError = 'ssi failed';
        accuracy *= settings.retryDecrease;
        continue;
      }
      if (ssi.scouts <= 0) {
        return FpSpyResult.fail('no scouts available (${ssi.scouts})');
      }

      onStatus?.call(
          'محاولة $attempts/$maxRetries — csm (${ssi.scouts} جاسوس · دقة ${accuracy.toStringAsFixed(1)}%)...');

      final csmOk = await _csm(
        target: target, source: source,
        scoutCount: ssi.scouts, accuracy: accuracy,
      );
      if (!csmOk) {
        lastError = 'csm failed';
        accuracy *= settings.retryDecrease;
        await Future.delayed(const Duration(seconds: 5));
        continue;
      }

      onStatus?.call('محاولة $attempts/$maxRetries — انتظار 30 ثانية...');
      await Future.delayed(const Duration(seconds: 30));

      onStatus?.call('محاولة $attempts/$maxRetries — ssu...');
      final report = await _ssu(target, catalog);
      if (report == null) {
        lastError = 'ssu failed';
        accuracy *= settings.retryDecrease;
        continue;
      }

      return FpSpyResult.ok(report, attempts, accuracy);
    }

    return FpSpyResult.fail(lastError ?? 'max retries exceeded');
  }

  FpCounterSuggestion suggestCounter({
    required FpSpyReport report,
    required List<CastleUnit> available,
  }) {
    final combat = available
        .where((u) => u.isCombat && u.amount > 0 && u.info != null)
        .toList();
    if (combat.isEmpty) {
      return FpCounterSuggestion(
        left: [], middle: [], right: [],
        reason: 'لا توجد وحدات قتالية',
      );
    }

    combat.sort((a, b) => b.amount.compareTo(a.amount));
    final selected = combat.take(kFirePeaksMaxTypes).toList();

    final totalAvail = selected.fold<int>(0, (s, u) => s + u.amount);
    final totalToSend =
        totalAvail > kFirePeaksMaxTotal ? kFirePeaksMaxTotal : totalAvail;

    final flankMax = (totalToSend * 0.2).round();
    final middleMax = totalToSend - 2 * flankMax;

    final remaining = <int, int>{};
    for (final u in selected) remaining[u.wodId] = u.amount;

    List<List<int>> allocate(int targetUnits, int maxSlots) {
      final out = <List<int>>[];
      int allocated = 0;
      for (final u in selected) {
        if (allocated >= targetUnits) break;
        if (out.length >= maxSlots) break;
        final rem = remaining[u.wodId] ?? 0;
        if (rem <= 0) continue;
        final take = (targetUnits - allocated) < rem
            ? (targetUnits - allocated)
            : rem;
        if (take <= 0) continue;
        out.add([u.wodId, take]);
        remaining[u.wodId] = rem - take;
        allocated += take;
      }
      return out;
    }

    final left = allocate(flankMax, 2)
        .where((e) => e[0] > 0 && e[1] > 0).toList();
    final middle = allocate(middleMax, 6)
        .where((e) => e[0] > 0 && e[1] > 0).toList();
    final right = allocate(flankMax, 2)
        .where((e) => e[0] > 0 && e[1] > 0).toList();

    final total = left.fold<int>(0, (s, e) => s + e[1]) +
        middle.fold<int>(0, (s, e) => s + e[1]) +
        right.fold<int>(0, (s, e) => s + e[1]);

    return FpCounterSuggestion(
      left: left, middle: middle, right: right,
      reason: '20/60/20 · $total units',
    );
  }

  Future<FpAttackResult> attack({
    required FirePeaksTower target,
    required OwnedCastle source,
    required int lordId,
    required List<List<int>> leftUnits,
    required List<List<int>> middleUnits,
    required List<List<int>> rightUnits,
  }) async {
    final flat = [...leftUnits, ...middleUnits, ...rightUnits]
        .where((u) => u.length >= 2 && u[0] > 0 && u[1] > 0)
        .toList();
    if (flat.isEmpty) return FpAttackResult.fail('NO_UNITS');

    final uniqueIds = flat.map((u) => u[0]).toSet();
    if (uniqueIds.length > kFirePeaksMaxTypes) {
      return FpAttackResult.fail('TOO_MANY_TYPES (${uniqueIds.length})');
    }

    await _ensureKingdom(target.kid);

    try {
      final payload = {
        'SX': source.x, 'SY': source.y,
        'TX': target.x, 'TY': target.y, 'KID': target.kid,
        'LID': lordId,
        'WT': 0, 'HBW': -1, 'BPC': 0,
        'ATT': 0, 'AV': 0, 'LP': 0, 'FC': 0,
        'PTT': 1, 'SD': 0, 'ICA': 0, 'CD': 99,
        'A': [{
          'L': {
            'T': List.generate(2, (_) => [-1, 0]),
            'U': _fillUnits(leftUnits, 2),
          },
          'R': {
            'T': List.generate(2, (_) => [-1, 0]),
            'U': _fillUnits(rightUnits, 2),
          },
          'M': {
            'T': List.generate(3, (_) => [-1, 0]),
            'U': _fillUnits(middleUnits, 6),
          },
        }],
        'BKS': [],
        'AST': [-1, -1, -1],
        'RW': List.generate(8, (_) => [-1, 0]),
        'ASCT': 0,
      };
      final total = flat.fold<int>(0, (s, e) => s + e[1]);

      final resp = await conn.sendXtAndWait(
        'cra', jsonEncode(payload),
        responseCmd: 'cra', timeoutMs: 25000, isAction: true,
        predicate: (m) {
          if (m.payload == null) return true;
          try {
            final data = jsonDecode(m.payload!) as Map;
            final ta = (data['AAM'] as Map?)?['M']?['TA'] as List?;
            if (ta == null || ta.length < 3) return true;
            return int.tryParse(ta[1].toString()) == target.x &&
                   int.tryParse(ta[2].toString()) == target.y;
          } catch (_) { return true; }
        },
      );

      if (resp.resultCode == 0) {
        int? mid;
        if (resp.payload != null) {
          try {
            final data = jsonDecode(resp.payload!) as Map<String, dynamic>;
            final m = (data['AAM'] as Map?)?['M'] as Map?;
            mid = _asIntOrNull(m?['MID']);
          } catch (_) {}
        }
        return FpAttackResult.ok(mid, total);
      }

      if (resp.resultCode == 91) return FpAttackResult.fail('UNIT_NOT_SENDABLE_91');
      if (resp.resultCode == 218) return FpAttackResult.fail('LORD_BUSY_218');
      if (resp.resultCode == 181) return FpAttackResult.fail('MAX_MOVEMENTS_181');
      if (resp.resultCode == 313) return FpAttackResult.fail('TOO_MANY_UNITS_313');
      return FpAttackResult.fail('CRA ${resp.resultCode}');
    } catch (e) {
      return FpAttackResult.fail('$e');
    }
  }

  List<List<int>> _fillUnits(List<List<int>> units, int count) {
    final valid = units
        .where((u) => u.length >= 2 && u[0] > 0 && u[1] > 0)
        .toList();
    final out = <List<int>>[];
    for (int i = 0; i < count; i++) {
      if (i < valid.length) {
        out.add([valid[i][0], valid[i][1]]);
      } else {
        out.add([-1, 0]);
      }
    }
    return out;
  }

  static int _asInt(dynamic v, [int def = 0]) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? def;
    return def;
  }

  static int? _asIntOrNull(dynamic v) {
    if (v == null) return null;
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v);
    return null;
  }
}