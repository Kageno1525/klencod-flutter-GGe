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
//  Target Castle
// ═══════════════════════════════════════════════════════════
class FirePeaksCastle {
  final int x, y, kid, areaId, ownerOid;
  final String castleName;
  final String? playerName, allianceName;
  final int level, wallLevel, gateLevel, moatLevel;
  final double distanceFromSource;
  final int sourceAreaId;
  final String sourceName;
  DateTime? lastSpyAt;

  FirePeaksCastle({
    required this.x, required this.y, required this.kid,
    required this.areaId, required this.ownerOid,
    required this.castleName, this.playerName, this.allianceName,
    this.level = 0, this.wallLevel = 0, this.gateLevel = 0, this.moatLevel = 0,
    required this.distanceFromSource,
    required this.sourceAreaId, required this.sourceName,
    this.lastSpyAt,
  });

  String get key => '$x,$y,$kid';
  String get coordsLabel => '($x,$y)';
  String get displayName => castleName.isNotEmpty ? castleName : 'Castle';

  FirePeaksCastle copyWith({DateTime? lastSpyAt}) => FirePeaksCastle(
        x: x, y: y, kid: kid, areaId: areaId, ownerOid: ownerOid,
        castleName: castleName, playerName: playerName, allianceName: allianceName,
        level: level, wallLevel: wallLevel, gateLevel: gateLevel, moatLevel: moatLevel,
        distanceFromSource: distanceFromSource, sourceAreaId: sourceAreaId,
        sourceName: sourceName, lastSpyAt: lastSpyAt ?? this.lastSpyAt,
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
  final DateTime fetchedAt;

  FpSpyReport({
    required this.targetX, required this.targetY, required this.targetKid,
    required this.left, required this.middle, required this.right,
    required this.courtyard, required this.fetchedAt,
  });

  bool get hasData =>
      left.totalUnits + middle.totalUnits + right.totalUnits + courtyard.totalUnits > 0;

  int get totalDefenders =>
      left.totalUnits + middle.totalUnits + right.totalUnits + courtyard.totalUnits;

  int get totalPower =>
      left.totalAttack + middle.totalAttack + right.totalAttack + courtyard.totalAttack;

  bool matches(int x, int y) => targetX == x && targetY == y;
}

// ═══════════════════════════════════════════════════════════
//  Spy Result
// ═══════════════════════════════════════════════════════════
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

// ═══════════════════════════════════════════════════════════
//  Settings
// ═══════════════════════════════════════════════════════════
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

// ═══════════════════════════════════════════════════════════
//  Counter Suggestion
// ═══════════════════════════════════════════════════════════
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

// ═══════════════════════════════════════════════════════════
//  Attack Result
// ═══════════════════════════════════════════════════════════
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

  // ─── SCAN ────────────────────────────────────────────────
  Future<List<FirePeaksCastle>> scanArea({
    required OwnedCastle source,
    required int radiusTiles,
    required Set<int> allyIds,
    required int myPid,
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

    final found = <FirePeaksCastle>[];
    final seen = <String>{};
    int done = 0;

    for (final chunk in chunks) {
      try {
        final resp = await conn.sendXtAndWait('gaa',
            jsonEncode({'KID': source.kingdomId, 'AX1': chunk[0],
                'AY1': chunk[1], 'AX2': chunk[2], 'AY2': chunk[3]}),
            responseCmd: 'gaa', timeoutMs: 15000, isAction: false);
        if (resp.resultCode == 0 && resp.payload != null) {
          final data = jsonDecode(resp.payload!) as Map<String, dynamic>;
          final owners = <int, Map<String, dynamic>>{};
          for (final o in (data['OI'] as List? ?? [])) {
            if (o is Map) {
              final oid = _asInt(o['OID']);
              if (oid > 0) owners[oid] = Map<String, dynamic>.from(o);
            }
          }
          for (final entry in (data['AI'] as List? ?? [])) {
            if (entry is! List || entry.length < 5) continue;
            if (_asInt(entry[0]) != 12) continue;
            final x = _asInt(entry[1]), y = _asInt(entry[2]);
            final areaId = _asInt(entry[3]), ownerOid = _asInt(entry[4]);
            if (ownerOid <= 0 || ownerOid == myPid || allyIds.contains(ownerOid)) continue;
            final key = '$x,$y';
            if (seen.contains(key)) continue;
            seen.add(key);

            final owner = owners[ownerOid];
            final dx = x - cx, dy = y - cy;
            found.add(FirePeaksCastle(
              x: x, y: y, kid: source.kingdomId, areaId: areaId,
              ownerOid: ownerOid,
              castleName: entry.length > 10 ? (entry[10]?.toString() ?? '') : '',
              playerName: owner?['N']?.toString(),
              allianceName: owner?['AN']?.toString(),
              level: entry.length > 5 ? _asInt(entry[5]) : 0,
              wallLevel: entry.length > 6 ? _asInt(entry[6]) : 0,
              gateLevel: entry.length > 7 ? _asInt(entry[7]) : 0,
              moatLevel: entry.length > 8 ? _asInt(entry[8]) : 0,
              distanceFromSource: sqrt(dx * dx + dy * dy),
              sourceAreaId: source.areaId, sourceName: source.displayName,
            ));
          }
        }
      } catch (_) {}
      done++;
      onProgress?.call(done, chunks.length);
      if (done < chunks.length) {
        await Future.delayed(Duration(milliseconds: 800 + Random().nextInt(400)));
      }
    }
    found.sort((a, b) => a.distanceFromSource.compareTo(b.distanceFromSource));
    return found;
  }

  // ─── AUTO SPY ────────────────────────────────────────────
  Future<FpSpyResult> autoSpy({
    required FirePeaksCastle target,
    required OwnedCastle source,
    required FpSettings settings,
    required Map<int, UnitCatalogEntry> catalog,
    void Function(String status)? onStatus,
  }) async {
    try {
      await _ensureKingdom(target.kid);
      onStatus?.call('ssi: جلب عدد الجواسيس...');

      // 1. ssi → AS (scout count)
      final ssiResp = await conn.sendXtAndWait('ssi',
          jsonEncode({'TX': target.x, 'TY': target.y, 'KID': target.kid}),
          responseCmd: 'ssi', timeoutMs: 15000, isAction: false);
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
              responseCmd: 'ssu', timeoutMs: 15000, isAction: false);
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

  FpSpyReport? _parseSsu(String payload, FirePeaksCastle target,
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
          final info = catalog[wodId];
          // 🔥 Filter: only soldiers (melee or ranged from catalog)
          if (info == null) continue;
          if (info.role != 'melee' && info.role != 'ranged') continue;
          units.add(FpSpyUnit(wodId: wodId, amount: amt, info: info));
        }
        return FpWing(units: units);
      }

      return FpSpyReport(
        targetX: target.x, targetY: target.y, targetKid: target.kid,
        left: s.isNotEmpty ? parseWing(s[0]) : FpWing.empty,
        middle: s.length > 1 ? parseWing(s[1]) : FpWing.empty,
        right: s.length > 2 ? parseWing(s[2]) : FpWing.empty,
        courtyard: s.length > 3 ? parseWing(s[3]) : FpWing.empty,
        fetchedAt: DateTime.now(),
      );
    } catch (_) { return null; }
  }

  // ─── AUTO COUNTER ────────────────────────────────────────
  FpCounterSuggestion suggestCounter({
    required FpSpyReport report,
    required List<CastleUnit> available,
    int maxTypes = kFirePeaksMaxTypes,
  }) {
    final combat = available.where((u) =>
        u.isCombat && u.amount > 0 && u.info != null).toList();
    if (combat.isEmpty) return FpCounterSuggestion.empty('لا توجد وحدات قتالية');

    final totalEnemy = report.totalPower;
    if (totalEnemy <= 0) return FpCounterSuggestion.empty('التقرير فارغ');

    // Target: 1.5x safety factor
    const safety = 1.5;
    final targetTotal = (totalEnemy * safety).ceil();

    int wingTarget(int enemyPower) =>
        totalEnemy > 0 ? (targetTotal * enemyPower / totalEnemy).ceil() : 0;

    // Sort by attack power (strongest first)
    final sorted = List<CastleUnit>.from(combat)..sort((a, b) {
      final pa = (a.info!.rangedAttack + a.info!.meleeAttack);
      final pb = (b.info!.rangedAttack + b.info!.meleeAttack);
      return pb.compareTo(pa);
    });
    final remaining = <int, int>{for (final u in sorted) u.wodId: u.amount};

    // Counter preference per wing based on enemy composition
    List<List<int>> allocate({
      required int targetPower,
      required int maxSlots,
      required int enemyMelee,
      required int enemyRanged,
    }) {
      final out = <List<int>>[];
      int power = 0;

      // Prefer melee if enemy has more ranged, prefer ranged if enemy has more melee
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

    final leftOut = allocate(
      targetPower: wingTarget(report.left.totalAttack),
      maxSlots: 2,
      enemyMelee: report.left.meleeUnitCount,
      enemyRanged: report.left.rangedUnitCount,
    );
    final middleOut = allocate(
      targetPower: wingTarget(report.middle.totalAttack),
      maxSlots: 6,
      enemyMelee: report.middle.meleeUnitCount,
      enemyRanged: report.middle.rangedUnitCount,
    );
    final rightOut = allocate(
      targetPower: wingTarget(report.right.totalAttack),
      maxSlots: 2,
      enemyMelee: report.right.meleeUnitCount,
      enemyRanged: report.right.rangedUnitCount,
    );

    // Enforce max types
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

  // ─── ATTACK ──────────────────────────────────────────────
  Future<FpAttackResult> attack({
    required FirePeaksCastle target,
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