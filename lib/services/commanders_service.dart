import 'dart:convert';
import '../gge_client.dart';
import '../models.dart';

class CommandersService {
  final GgeClient conn;
  CommandersService(this.conn);

  Future<List<CommanderInfo>> getCommanders() async {
    final lordsResp =
        await conn.sendXtAndWait('gli', '{}', responseCmd: 'gli');
    if (lordsResp.resultCode != 0) return [];

    final decoded = jsonDecode(lordsResp.payload!) as Map<String, dynamic>;
    final lords = <Lord>[];
    final ourLids = <int>{};

    final commanders = (decoded['C'] as List?) ?? [];
    for (final l in commanders) {
      if (l is! Map) continue;
      final lord = Lord(
        id: _asInt(l['ID']),
        visibleIndex: _asInt(l['VIS']),
        factionId: _asInt(l['FID']),
        name: _asString(l['N']),
      );
      lords.add(lord);
      ourLids.add(lord.id);
    }

    final gamResp =
        await conn.sendXtAndWait('gam', '{}', responseCmd: 'gam');
    final movementsMap = <int, LordMovement>{};

    final myPid = conn.cachedPlayerId;
    final fetchedAt = DateTime.now();

    if (gamResp.resultCode == 0 && gamResp.payload != null) {
      final data = jsonDecode(gamResp.payload!) as Map<String, dynamic>;

      final ownersMap = <int, String>{};
      for (final o in (data['O'] as List? ?? [])) {
        if (o is Map) {
          ownersMap[_asInt(o['OID'])] = _asString(o['N']) ?? 'Unknown';
        }
      }

      for (final m in (data['M'] as List? ?? [])) {
        if (m is! Map) continue;
        final mov = m['M'] as Map<String, dynamic>?;
        if (mov == null) continue;

        final um = m['UM'] as Map<String, dynamic>?;

        int? lid = _asIntOrNull((um?['L'] as Map?)?['ID']);
        lid ??= _asIntOrNull(mov['LID']);
        lid ??= _asIntOrNull(m['LID']);

        if (lid == null || !ourLids.contains(lid)) continue;

        final tt = _asIntOrNull(mov['TT']);
        final pt = _asIntOrNull(mov['PT']);
        final movType = _asInt(mov['T']);
        final twd = _asIntOrNull(um?['TWD']);
        final pwd = _asIntOrNull(um?['PWD']);
        final mid = _asInt(mov['MID']);
        final ta = mov['TA'] as List?;
        final sa = mov['SA'] as List?;

        // ✅ FIX: فلترة حركات اللاعب نفسه فقط
        // gam بيرجع حركات كل الألاينس — لازم نتأكد إن الحركة بتاعتنا
        // UM.L.ID محلي لكل لاعب، فلازم نفلتر بـ player ID (SA[4]/TA[4])
        if (myPid == null || myPid <= 0) continue;
        final sourcePid = sa != null && sa.length > 4 ? _asInt(sa[4]) : 0;
        final targetPid = ta != null && ta.length > 4 ? _asInt(ta[4]) : 0;
        final isOurs = movType == 2
            ? targetPid == myPid    // return: إحنا الوجهة
            : sourcePid == myPid;   // attack/station: إحنا المصدر
        if (!isOurs) continue;

        // تجاهل حركة اللورد "الوهمية"
        if (lid == 0 && sa != null && sa.length > 4 && myPid != null) {
          final sid = _asInt(sa[3]);
          final oid = _asInt(sa[4]);
          if (sid == oid && sid == myPid) continue;
        }

        bool isDone;
        if (movType == 1) {
          // ✅ FIX: guard ضد TWD=0/PWD=0 (بتخلي حركة حقيقية تتخطى)
          if (twd != null && pwd != null && twd > 0) {
            isDone = twd <= pwd;
          } else if (tt != null && tt > 0) {
            // fallback: احسب من TT/PT لو TWD مش موجود
            isDone = pt != null && pt >= tt;
          } else {
            isDone = false;
          }
        } else {
          if (tt != null && tt > 0) {
            isDone = pt != null && pt >= tt;
          } else {
            isDone = pt != null && pt > 0;
          }
        }

        if (isDone) continue;

        final targetX = ta != null && ta.length > 1 ? _asInt(ta[1]) : 0;
        final targetY = ta != null && ta.length > 2 ? _asInt(ta[2]) : 0;

        String targetName = ta != null && ta.length > 10
            ? (_asString(ta[10]) ?? '')
            : '';
        if (targetName.isEmpty) {
          targetName = ownersMap[targetPid] ?? 'Unknown';
        }

        movementsMap[lid] = LordMovement(
          movementId: mid,
          type: movType,
          totalTime: tt ?? 0,
          paidTime: pt ?? 0,
          targetX: targetX,
          targetY: targetY,
          targetKid: _asInt(mov['KID']),
          targetPlayerName: targetName,
          fetchedAt: fetchedAt,
          stationTotalSeconds: twd,
          stationPaidSeconds: pwd,
        );
      }
    }

    final result = <CommanderInfo>[];
    for (final lord in lords) {
      result.add(CommanderInfo(
        lord: lord,
        movement: movementsMap[lord.id],
      ));
    }

    result.sort((a, b) {
      if (a.lord.id == 0) return -1;
      if (b.lord.id == 0) return 1;
      return a.lord.visibleIndex.compareTo(b.lord.visibleIndex);
    });

    return result;
  }

  /// ✅ استرجاع بـ mcm فقط — زي النسخة القديمة اللي كانت شغالة
  Future<TransferResult> recall(int movementId) async {
    try {
      await Future.delayed(const Duration(seconds: 2));
      final resp = await conn.sendXtAndWait(
        'mcm',
        jsonEncode({'MID': movementId}),
        responseCmd: 'mcm',
        timeoutMs: 15000,
        isAction: true,
      );
      if (resp.resultCode != 0) {
        return TransferResult.fail(errorName(resp.resultCode));
      }
      return TransferResult.ok();
    } catch (e) {
      return TransferResult.fail('$e');
    }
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

  static String? _asString(dynamic v) {
    if (v == null) return null;
    if (v is String) return v;
    return v.toString();
  }
}