import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:shared_preferences/shared_preferences.dart';
import '../gge_client.dart';
import '../models.dart';

const int kFirePeaksKingdom = 3;
const int kFirePeaksChunk = 13;
const int kFirePeaksRadiusMin = 5;
const int kFirePeaksRadiusMax = 100;
const int kFirePeaksRadiusStep = 5;
const int kFirePeaksMaxTypes = 10;

// ═══════════════════════════════════════════════════════════
//  Target Tower (برج الطائفين)
// ═══════════════════════════════════════════════════════════
class FirePeaksTower {
  final int x, y, kid;
  final int as;
  final int rs;
  final int field4;
  final double distanceFromSource;
  final int sourceAreaId;
  final String sourceName;
  DateTime? lastSpyAt;

  FirePeaksTower({
    required this.x, required this.y, required this.kid,
    required this.as, required this.rs, required this.field4,
    required this.distanceFromSource,
    required this.sourceAreaId, required this.sourceName,
    this.lastSpyAt,
  });

  bool get isDead => rs > 0 && rs < 100000;
  bool get isAlive => !isDead;
  String get key => '$x,$y,$kid';
  String get coordsLabel => '($x,$y)';

  FirePeaksTower copyWith({DateTime? lastSpyAt}) => FirePeaksTower(
        x: x, y: y, kid: kid, as: as, rs: rs, field4: field4,
        distanceFromSource: distanceFromSource,
        sourceAreaId: sourceAreaId, sourceName: sourceName,
        lastSpyAt: lastSpyAt ?? this.lastSpyAt,
      );
}

// ═══════════════════════════════════════════════════════════
//  Spy Units + Wings + Report
// ═══════════════════════════════════════════════════════════
class FpSpyUnit {
  final int wodId, amount;
  final UnitCatalogEntry? info;
  FpSpyUnit({required this.wodId, required this.amount, this.info});

  String get displayName => info?.displayName ?? 'Unit #$wodId';
  bool get isMelee => info?.role == 'melee';
  bool get isRanged => info?.role == 'ranged';
  int get meleePower => (info?.meleeAttack ?? 0) * amount;
  int get rangedPower => (info?.rangedAttack ?? 0) * amount;
}

class FpWing {
  final List<FpSpyUnit> units;
  FpWing({required this.units});
  static final empty = FpWing(units: []);

  int get totalUnits => units.fold(0, (s, u) => s + u.amount);
  int get meleeAttack => units.where((u) => u.isMelee).fold(0, (s, u) => s + u.meleePower);
  int get rangedAttack => units.where((u) => u.isRanged).fold(0, (s, u) => s + u.rangedPower);
  int get totalAttack => meleeAttack + rangedAttack;
  int get meleeUnitCount => units.where((u) => u.isMelee).fold(0, (s, u) => s + u.amount);
  int get rangedUnitCount => units.where((u) => u.isRanged).fold(0, (s, u) => s + u.amount);
  bool get isEmpty => units.isEmpty;
}

class FpSpyReport {
  final int targetX, targetY, targetKid;
  final FpWing left, middle, right, courtyard;
  final int asDefense, dl;
  final DateTime fetchedAt;

  FpSpyReport({
    required this.targetX, required this.targetY, required this.targetKid,
    required this.left, required this.middle, required this.right,
    required this.courtyard,
    this.asDefense = 0, this.dl = 0,
    required this.fetchedAt,
  });

  bool get hasData =>
      left.totalUnits + middle.totalUnits + right.totalUnits + courtyard.totalUnits > 0;

  int get totalDefenders =>
      left.totalUnits + middle.totalUnits + right.totalUnits + courtyard.totalUnits;

  int get totalPower =>
      left.totalAttack + middle.totalAttack + right.totalAttack + courtyard.totalAttack;

  bool matches(int x, int y) => targetX == x && targetY == y;
}

class FpSpyResult {
  final bool success;
  final String? error;
  final FpSpyReport? report;
  final int attempts;
  final double finalAccuracy;

  FpSpyResult._({
    required this.success, this.error, this.report,
    this.attempts = 1, this.finalAccuracy = 94.5,
  });
  factory FpSpyResult.ok(FpSpyReport r, {int attempts = 1, double accuracy = 94.5}) =>
      FpSpyResult._(success: true, report: r, attempts: attempts, finalAccuracy: accuracy);
  factory FpSpyResult.fail(String e, {int attempts = 1, double accuracy = 94.5}) =>
      FpSpyResult._(success: false, error: e, attempts: attempts, finalAccuracy: accuracy);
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
    this.radiusTiles = 5,
    this.sourceAreaId = 0,
  });

  static const _kAcc = 'fp_accuracy';
  static const _kRet = 'fp_retries';
  static const _kDec = 'fp_decrease';
  static const _kRad = 'fp_radius';
  static const _kSrc = 'fp_source';

  static Future<FpSettings> load() async {
    final p = await SharedPreferences.getInstance();
    return FpSettings(
      spyAccuracy: p.getDouble(_kAcc) ?? 94.5,
      maxRetries: p.getInt(_kRet) ?? 3,
      retryDecrease: p.getDouble(_kDec) ?? 0.95,
      radiusTiles: (p.getInt(_kRad) ?? 5).clamp(kFirePeaksRadiusMin, kFirePeaksRadiusMax),
      sourceAreaId: p.getInt(_kSrc) ?? 0,
    );
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setDouble(_kAcc, spyAccuracy);
    await p.setInt(_kRet, maxRetries);
    await p.setDouble(_kDec, retryDecrease);
    await p.setInt(_kRad, radiusTiles);
    await p.setInt(_kSrc, sourceAreaId);
  }
}

class FpCounterSuggestion {
  final List<List<int>> left, middle, right;
  final String reason;
  FpCounterSuggestion({required this.left, required this.middle, required this.right, required this.reason});
  factory FpCounterSuggestion.empty(String r) =>
      FpCounterSuggestion(left: [], middle: [], right: [], reason: r);
  int get totalUnits =>
      left.fold<int>(0, (s, e) => s + e[1]) +
      middle.fold<int>(0, (s, e) => s + e[1]) +
      right.fold<int>(0, (s, e) => s + e[1]);
}

class FpAttackResult {
  final bool success;
  final String? error;
  final int? movementId;
  final int totalUnits;
  FpAttackResult._({required this.success, this.error, this.movementId, this.totalUnits = 0});
  factory FpAttackResult.ok(int mid, int units) =>
      FpAttackResult._(success: true, movementId: mid, totalUnits: units);
  factory FpAttackResult.fail(String e) => FpAttackResult._(success: false, error: e);
}

// ═══════════════════════════════════════════════════════════
//  Service
// ═══════════════════════════════════════════════════════════
class FirePeaksAttackService {
  final GgeClient conn;
  FirePeaksAttackService(this.conn);

  int? _currentKid;
  DateTime? _lastJcaAt, _lastScanAt;

  Future<void> _ensureKingdom(int kid) async {
    if (_currentKid == kid && _lastJcaAt != null &&
        DateTime.now().difference(_lastJcaAt!).inMinutes < 5) return;
    try {
      await conn.sendXtAndWait('jca',
          jsonEncode({'CID': -1, 'KID': kid}),
          responseCmd: 'jaa', timeoutMs: 8000, isAction: false);
      _currentKid = kid;
      _lastJcaAt = DateTime.now();
    } catch (_) {}
  }

  // ═══════════════════════════════════════════════════════════
  //  SCAN — gaa (قائمة) + ssi probe (تفاصيل)
  // ═══════════════════════════════════════════════════════════
  Future<List<FirePeaksTower>> scanArea({
    required OwnedCastle source,
    required int radiusTiles,
    void Function(int done, int total)? onProgress,
  }) async {
    if (_lastScanAt != null && DateTime.now().difference(_lastScanAt!).inSeconds < 10) {
      throw Exception('SCAN_COOLDOWN: انتظر 10 ثواني');
    }
    _lastScanAt = DateTime.now();
    await _ensureKingdom(source.kingdomId);

    final cx = source.x, cy = source.y;
    final minX = (cx - radiusTiles).clamp(1, 1000);
    final maxX = (cx + radiusTiles).clamp(1, 1000);
    final minY = (cy - radiusTiles).clamp(1, 1000);
    final maxY = (cy + radiusTiles).clamp(1, 1000);

    final chunks = <List<int>>[];
    for (int x = (minX ~/ kFirePeaksChunk) * kFirePeaksChunk;
        x <= (maxX ~/ kFirePeaksChunk) * kFirePeaksChunk;
        x += kFirePeaksChunk) {
      for (int y = (minY ~/ kFirePeaksChunk) * kFirePeaksChunk;
          y <= (maxY ~/ kFirePeaksChunk) * kFirePeaksChunk;
          y += kFirePeaksChunk) {
        chunks.add([x, y, (x + kFirePeaksChunk - 1).clamp(1, 1000),
            (y + kFirePeaksChunk - 1).clamp(1, 1000)]);
      }
    }
    if (chunks.length > 40) chunks.removeRange(40, chunks.length);

    TrafficLog.add('ST',
        '[FP-Scan] source=($cx,$cy) KID=${source.kingdomId} radius=$radiusTiles chunks=${chunks.length}');

    // ─── Phase 1: gaa عادي → نجمع type-2 candidates ─────────
    final candidates = <List<int>>[];
    final seen = <String>{};
    int doneChunks = 0;

    for (final chunk in chunks) {
      try {
        final resp = await conn.sendXtAndWait('gaa',
            jsonEncode({'KID': source.kingdomId, 'AX1': chunk[0],
                'AY1': chunk[1], 'AX2': chunk[2], 'AY2': chunk[3]}),
            responseCmd: 'gaa', timeoutMs: 15000, isAction: false);
        if (resp.resultCode == 0 && resp.payload != null) {
          final data = jsonDecode(resp.payload!) as Map<String, dynamic>;
          for (final entry in (data['AI'] as List? ?? [])) {
            if (entry is! List || entry.length < 5) continue;
            if (_asInt(entry[0]) != 2) continue;
            final x = _asInt(entry[1]), y = _asInt(entry[2]);
            final key = '$x,$y';
            if (seen.contains(key)) continue;
            seen.add(key);
            candidates.add([x, y]);
          }
        } else {
          TrafficLog.add('ER',
              '[FP-Scan] gaa chunk [${chunk[0]},${chunk[1]},${chunk[2]},${chunk[3]}] err=${resp.resultCode}');
        }
      } catch (e) {
        TrafficLog.add('ER',
            '[FP-Scan] gaa chunk [${chunk[0]},${chunk[1]}] exception: $e');
      }
      doneChunks++;
      onProgress?.call(doneChunks, chunks.length + candidates.length);
      if (doneChunks < chunks.length) {
        await Future.delayed(Duration(milliseconds: 600 + Random().nextInt(300)));
      }
    }

    TrafficLog.add('ST', '[FP-Scan] Phase1: ${candidates.length} candidates');
    if (candidates.isEmpty) return [];

    // ─── Phase 2: ssi probe — BATCH SIZE = 3 (تقليل التوازي) ─
    // السبب: _xtCtrl broadcast → لو فيه 20 بالتوازي، كلهم هياخدوا نفس الـ response!
    final towers = <FirePeaksTower>[];
    int probeHits = 0, probeFails = 0, probeNulls = 0;
    const batchSize = 3;

    for (int i = 0; i < candidates.length; i += batchSize) {
      final batch = candidates.skip(i).take(batchSize).toList();
      final results = await Future.wait(
        batch.map((c) => _ssiProbe(c[0], c[1], source.kingdomId)),
      );

      for (int j = 0; j < results.length; j++) {
        final info = results[j];
        final c = batch[j];
        if (info == null) {
          probeNulls++;
          continue;
        }
        final asVal = info['as'] ?? 0;
        if (asVal <= 0) {
          probeFails++;
          continue;
        }
        probeHits++;
        final dx = c[0] - cx, dy = c[1] - cy;
        towers.add(FirePeaksTower(
          x: c[0], y: c[1], kid: source.kingdomId,
          as: asVal,
          rs: info['rs'] ?? 0,
          field4: info['field4'] ?? 0,
          distanceFromSource: sqrt(dx * dx + dy * dy),
          sourceAreaId: source.areaId,
          sourceName: source.displayName,
        ));
      }

      final done = chunks.length + (i + batchSize < candidates.length
          ? i + batchSize
          : candidates.length);
      onProgress?.call(done, chunks.length + candidates.length);
      if (i + batchSize < candidates.length) {
        await Future.delayed(const Duration(milliseconds: 100));
      }
    }

    towers.sort((a, b) => a.distanceFromSource.compareTo(b.distanceFromSource));
    TrafficLog.add('ST',
        '[FP-Scan] DONE: towers=${towers.length} hits=$probeHits fails=$probeFails nulls=$probeNulls');
    return towers;
  }

  /// 🔧 FIXED: predicate على TX/TY عشان نتفادى broadcast collision
  Future<Map<String, int>?> _ssiProbe(int x, int y, int kid) async {
    try {
      final resp = await conn.sendXtAndWait('ssi',
        jsonEncode({'TX': x, 'TY': y, 'KID': kid}),
        responseCmd: 'ssi', timeoutMs: 10000, isAction: false,
        // ✅ الفلتر الحيوي: لازم الـ response يكون لنفس الـ TX/TY
        predicate: (m) {
          if (m.payload == null) return false;
          try {
            final data = jsonDecode(m.payload!) as Map;
            final tx = (data['TX'] as num?)?.toInt();
            final ty = (data['TY'] as num?)?.toInt();
            return tx == x && ty == y;
          } catch (_) {
            return false;
          }
        },
      );
      if (resp.resultCode != 0 || resp.payload == null) {
        TrafficLog.add('ST', '[FP-Probe] ($x,$y) err=${resp.resultCode}');
        return null;
      }
      final data = jsonDecode(resp.payload!) as Map<String, dynamic>;
      final gaa = data['gaa'] as Map?;
      final ai = gaa?['AI'];
      if (ai == null || ai is! List || ai.isEmpty) return null;

      // ✅ يدعم شكلين:
      //   ssi → AI = [[2, x, y, as, f4, rs, kid]]  (nested)
      //   adi → AI = [2, x, y, as, f4, rs, kid]    (flat)
      final dynamic first = ai[0];
      final List entry = first is List ? first : ai;

      if (entry.length < 7) return null;
      final asVal = _asInt(entry[3]);
      if (asVal <= 0) return null;

      TrafficLog.add('ST',
          '[FP-Probe] ($x,$y) ✅ TOWER AS=$asVal RS=${_asInt(entry[5])}');
      return {
        'as': asVal,
        'rs': _asInt(entry[5]),
        'field4': _asInt(entry[4]),
      };
    } catch (e) {
      TrafficLog.add('ER', '[FP-Probe] ($x,$y) exception: $e');
      return null;
    }
  }

  // ═══════════════════════════════════════════════════════════
  //  AUTO SPY (ssi → csm → wait → ssu)
  // ═══════════════════════════════════════════════════════════
  Future<FpSpyResult> autoSpy({
    required FirePeaksTower target,
    required OwnedCastle source,
    required FpSettings settings,
    required Map<int, UnitCatalogEntry> catalog,
    void Function(String status)? onStatus,
  }) async {
    try {
      await _ensureKingdom(target.kid);
      onStatus?.call('ssi: جلب عدد الجواسيس...');

      final ssiResp = await conn.sendXtAndWait('ssi',
          jsonEncode({'TX': target.x, 'TY': target.y, 'KID': target.kid}),
          responseCmd: 'ssi', timeoutMs: 15000, isAction: false,
          predicate: (m) {
            if (m.payload == null) return false;
            try {
              final d = jsonDecode(m.payload!) as Map;
              return (d['TX'] as num?)?.toInt() == target.x &&
                     (d['TY'] as num?)?.toInt() == target.y;
            } catch (_) { return false; }
          });
      if (ssiResp.resultCode != 0 || ssiResp.payload == null) {
        return FpSpyResult.fail('SSI_${ssiResp.resultCode}');
      }
      final ssiData = jsonDecode(ssiResp.payload!) as Map<String, dynamic>;
      final scoutCount = _asInt(ssiData['AS']);
      if (scoutCount <= 0) return FpSpyResult.fail('NO_SCOUTS');
      onStatus?.call('عدد الجواسيس: $scoutCount');

      double acc = settings.spyAccuracy;
      int attempts = 0;

      while (attempts < settings.maxRetries) {
        attempts++;
        onStatus?.call('محاولة $attempts/${settings.maxRetries} (دقة ${acc.toStringAsFixed(1)}%)');

        final csmResp = await conn.sendXtAndWait('csm',
            jsonEncode({
              'SID': source.areaId, 'TX': target.x, 'TY': target.y,
              'SC': scoutCount, 'SE': acc, 'ST': 0, 'HBW': -1,
              'KID': target.kid, 'PTT': 1, 'SD': 0,
            }),
            responseCmd: 'csm', timeoutMs: 25000, isAction: true);
        if (csmResp.resultCode != 0) {
          if (attempts >= settings.maxRetries) {
            return FpSpyResult.fail('CSM_${csmResp.resultCode}',
                attempts: attempts, accuracy: acc);
          }
          acc *= settings.retryDecrease;
          await Future.delayed(const Duration(seconds: 5));
          continue;
        }

        onStatus?.call('انتظار التقرير (~30 ثانية)...');
        await Future.delayed(const Duration(seconds: 30));

        onStatus?.call('جلب التقرير (ssu)...');
        try {
          final ssuResp = await conn.sendXtAndWait('ssu',
              jsonEncode({'TX': target.x, 'TY': target.y}),
              responseCmd: 'ssu', timeoutMs: 15000, isAction: false,
              predicate: (m) {
                if (m.payload == null) return false;
                try {
                  final d = jsonDecode(m.payload!) as Map;
                  final ai = d['AI'] as Map?;
                  final tx = (ai?['X'] as num?)?.toInt();
                  final ty = (ai?['Y'] as num?)?.toInt();
                  return tx == target.x && ty == target.y;
                } catch (_) { return true; }
              });
          if (ssuResp.resultCode == 0 && ssuResp.payload != null) {
            final report = _parseSsu(ssuResp.payload!, target, catalog);
            if (report != null && report.hasData) {
              onStatus?.call('✓ التقرير جاهز');
              return FpSpyResult.ok(report, attempts: attempts, accuracy: acc);
            }
          }
        } catch (_) {}

        if (attempts < settings.maxRetries) {
          acc *= settings.retryDecrease;
          onStatus?.call('إعادة المحاولة بدقة ${acc.toStringAsFixed(1)}%');
          await Future.delayed(const Duration(seconds: 3));
        }
      }
      return FpSpyResult.fail('MAX_RETRIES', attempts: attempts, accuracy: acc);
    } catch (e) {
      return FpSpyResult.fail('$e');
    }
  }

  FpSpyReport? _parseSsu(String payload, FirePeaksTower target,
      Map<int, UnitCatalogEntry> catalog) {
    try {
      final data = jsonDecode(payload) as Map<String, dynamic>;
      final s = data['S'] as List?;
      if (s == null) return null;

      FpWing parseWing(dynamic d) {
        final units = <FpSpyUnit>[];
        if (d is! List) return FpWing(units: units);
        for (final e in d) {
          if (e is! List || e.length < 2) continue;
          final wodId = _asInt(e[0]), amt = _asInt(e[1]);
          if (wodId <= 0 || amt <= 0) continue;
          if (amt <= 5) continue;  // معدة
          final info = catalog[wodId];
          units.add(FpSpyUnit(wodId: wodId, amount: amt, info: info));
        }
        return FpWing(units: units);
      }

      int asDef = 0, dl = 0;
      final ai = data['AI'] as Map?;
      if (ai != null) dl = _asInt(ai['DL']);
      asDef = _asInt(data['AS']);

      return FpSpyReport(
        targetX: target.x, targetY: target.y, targetKid: target.kid,
        left: s.isNotEmpty ? parseWing(s[0]) : FpWing.empty,
        middle: s.length > 1 ? parseWing(s[1]) : FpWing.empty,
        right: s.length > 2 ? parseWing(s[2]) : FpWing.empty,
        courtyard: s.length > 3 ? parseWing(s[3]) : FpWing.empty,
        asDefense: asDef, dl: dl,
        fetchedAt: DateTime.now(),
      );
    } catch (_) { return null; }
  }

  // ═══════════════════════════════════════════════════════════
  //  AUTO COUNTER
  // ═══════════════════════════════════════════════════════════
  FpCounterSuggestion suggestCounter({
    required FpSpyReport report,
    required List<CastleUnit> available,
    int maxTypes = kFirePeaksMaxTypes,
  }) {
    final combat = available.where((u) =>
        u.isCombat && u.amount > 0 && u.info != null).toList();
    if (combat.isEmpty) return FpCounterSuggestion.empty('لا توجد وحدات قتالية');

    int totalEnemy = report.totalPower;
    if (totalEnemy <= 0) {
      totalEnemy = report.asDefense > 0 ? report.asDefense : report.totalDefenders * 10;
    }
    if (totalEnemy <= 0) return FpCounterSuggestion.empty('التقرير فارغ');

    const safety = 1.5;
    final targetTotal = (totalEnemy * safety).ceil();

    int wingTarget(int enemyPower) {
      if (enemyPower <= 0) return 0;
      return totalEnemy > 0 ? (targetTotal * enemyPower / totalEnemy).ceil() : 0;
    }

    final sorted = List<CastleUnit>.from(combat)..sort((a, b) {
      final pa = (a.info!.rangedAttack + a.info!.meleeAttack);
      final pb = (b.info!.rangedAttack + b.info!.meleeAttack);
      return pb.compareTo(pa);
    });
    final remaining = <int, int>{for (final u in sorted) u.wodId: u.amount};

    List<List<int>> allocate({
      required int targetPower,
      required int maxSlots,
      required int enemyMelee,
      required int enemyRanged,
    }) {
      if (targetPower <= 0) return [];
      final out = <List<int>>[];
      int power = 0;

      bool preferMelee = enemyRanged > enemyMelee;
      final preferred = sorted.where((u) => preferMelee
          ? u.info!.role == 'melee'
          : u.info!.role == 'ranged').toList();
      final fallback = sorted.where((u) => preferMelee
          ? u.info!.role != 'melee'
          : u.info!.role != 'ranged').toList();

      for (final list in [preferred, fallback]) {
        for (final u in list) {
          if (out.length >= maxSlots || power >= targetPower) break;
          final rem = remaining[u.wodId] ?? 0;
          if (rem <= 0) continue;
          final upow = u.info!.rangedAttack + u.info!.meleeAttack;
          if (upow <= 0) continue;
          final need = ((targetPower - power) / upow).ceil();
          final take = need < rem ? need : rem;
          if (take <= 0) continue;
          out.add([u.wodId, take]);
          remaining[u.wodId] = rem - take;
          power += take * upow;
        }
      }
      return out;
    }

    int lPow, mPow, rPow;
    if (report.totalPower > 0) {
      lPow = wingTarget(report.left.totalAttack);
      mPow = wingTarget(report.middle.totalAttack);
      rPow = wingTarget(report.right.totalAttack);
    } else {
      final lUnits = report.left.totalUnits;
      final mUnits = report.middle.totalUnits;
      final rUnits = report.right.totalUnits;
      final totalU = lUnits + mUnits + rUnits;
      if (totalU > 0) {
        lPow = (targetTotal * lUnits / totalU).ceil();
        mPow = (targetTotal * mUnits / totalU).ceil();
        rPow = (targetTotal * rUnits / totalU).ceil();
      } else {
        lPow = mPow = rPow = (targetTotal / 3).ceil();
      }
    }

    final leftOut = allocate(
      targetPower: lPow, maxSlots: 2,
      enemyMelee: report.left.meleeUnitCount, enemyRanged: report.left.rangedUnitCount,
    );
    final middleOut = allocate(
      targetPower: mPow, maxSlots: 6,
      enemyMelee: report.middle.meleeUnitCount, enemyRanged: report.middle.rangedUnitCount,
    );
    final rightOut = allocate(
      targetPower: rPow, maxSlots: 2,
      enemyMelee: report.right.meleeUnitCount, enemyRanged: report.right.rangedUnitCount,
    );

    int typeCount() => {...leftOut.map((e) => e[0]),
        ...middleOut.map((e) => e[0]), ...rightOut.map((e) => e[0])}.length;
    while (typeCount() > maxTypes && middleOut.isNotEmpty) middleOut.removeLast();
    while (typeCount() > maxTypes && rightOut.isNotEmpty) rightOut.removeLast();
    while (typeCount() > maxTypes && leftOut.isNotEmpty) leftOut.removeLast();

    final total = leftOut.fold<int>(0, (s, e) => s + e[1]) +
        middleOut.fold<int>(0, (s, e) => s + e[1]) +
        rightOut.fold<int>(0, (s, e) => s + e[1]);

    return FpCounterSuggestion(
      left: leftOut, middle: middleOut, right: rightOut,
      reason: 'تركيبة مضادة — $total وحدة · قوة ~$targetTotal',
    );
  }

  // ═══════════════════════════════════════════════════════════
  //  ATTACK
  // ═══════════════════════════════════════════════════════════
  Future<FpAttackResult> attack({
    required FirePeaksTower target,
    required OwnedCastle source,
    required int lordId,
    required List<List<int>> leftUnits,
    required List<List<int>> middleUnits,
    required List<List<int>> rightUnits,
  }) async {
    final flat = [...leftUnits, ...middleUnits, ...rightUnits]
        .where((u) => u.length >= 2 && u[0] > 0 && u[1] > 0).toList();
    if (flat.isEmpty) return FpAttackResult.fail('NO_UNITS');
    if (flat.map((e) => e[0]).toSet().length > 10) return FpAttackResult.fail('TOO_MANY_TYPES');

    await _ensureKingdom(target.kid);
    try {
      final total = flat.fold<int>(0, (s, e) => s + e[1]);
      final payload = {
        'SX': source.x, 'SY': source.y, 'TX': target.x, 'TY': target.y,
        'KID': target.kid, 'LID': lordId,
        'WT': 0, 'HBW': -1, 'BPC': 0, 'ATT': 0, 'AV': 0, 'LP': 0, 'FC': 0,
        'PTT': 1, 'SD': 0, 'ICA': 0, 'CD': 99,
        'A': [{
          'L': {'T': List.generate(2, (_) => [-1, 0]), 'U': _fill(leftUnits, 2)},
          'R': {'T': List.generate(2, (_) => [-1, 0]), 'U': _fill(rightUnits, 2)},
          'M': {'T': List.generate(3, (_) => [-1, 0]), 'U': _fill(middleUnits, 6)},
        }],
        'BKS': [], 'AST': [-1, -1, -1],
        'RW': List.generate(8, (_) => [-1, 0]), 'ASCT': 0,
      };

      final resp = await conn.sendXtAndWait('cra', jsonEncode(payload),
          responseCmd: 'cra', timeoutMs: 25000, isAction: true);

      if (resp.resultCode == 0) {
        int? mid;
        if (resp.payload != null) {
          try {
            final d = jsonDecode(resp.payload!) as Map<String, dynamic>;
            mid = _asInt(d['A']?['M']?['MID']);
          } catch (_) {}
        }
        return FpAttackResult.ok(mid ?? -1, total);
      }
      return FpAttackResult.fail('CRA ${resp.resultCode}');
    } catch (e) {
      return FpAttackResult.fail('$e');
    }
  }

  List<List<int>> _fill(List<List<int>> units, int count) {
    final valid = units.where((u) => u.length >= 2 && u[0] > 0 && u[1] > 0).toList();
    return List.generate(count, (i) =>
        i < valid.length ? [valid[i][0], valid[i][1]] : [-1, 0]);
  }

  static int _asInt(dynamic v, [int def = 0]) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? def;
    return def;
  }
}