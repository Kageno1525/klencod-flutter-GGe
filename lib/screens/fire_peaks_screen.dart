import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gge/gge_client.dart';
import 'package:gge/l10n/strings.dart';
import 'package:gge/models.dart';
import 'package:gge/services/fire_peaks_attack_service.dart';
import 'package:gge/theme.dart';
import 'package:gge/widgets/animated_widgets.dart';
import 'package:gge/widgets/unit_avatar.dart';
import 'package:gge/screens/unit_catalog_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Color kFpOrange = Color(0xFFFF6B35);
const Color kFpRed = Color(0xFFB71C1C);
const Color kFpGold = Color(0xFFFFB84D);
const Color kFpMelee = Color(0xFFEF4444);
const Color kFpRanged = Color(0xFF06B6D4);

class FirePeaksScreen extends StatefulWidget {
  final GgeClient client;
  const FirePeaksScreen({super.key, required this.client});

  @override
  State<FirePeaksScreen> createState() => _FirePeaksScreenState();
}

class _FirePeaksScreenState extends State<FirePeaksScreen> {
  late final FirePeaksAttackService _svc;
  late FpSettings _settings;

  List<OwnedCastle> _castles = [];
  OwnedCastle? _source;
  List<FirePeaksCastle> _castlesFound = [];
  bool _scanning = false;
  int _scanDone = 0, _scanTotal = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _svc = FirePeaksAttackService(widget.client);
    _init();
  }

  Future<void> _init() async {
    _settings = await FpSettings.load();
    try {
      final all = await widget.client.getCastles();
      final fp = all.where((c) => c.kingdomId == kFirePeaksKingdom).toList();
      if (!mounted) return;
      setState(() {
        _castles = fp.isNotEmpty ? fp : all;
        if (_castles.isNotEmpty) {
          try {
            _source = _castles.firstWhere((c) => c.areaId == _settings.sourceAreaId);
          } catch (_) {
            _source = _castles.firstWhere(
              (c) => c.kingdomId == kFirePeaksKingdom && c.areaType == 12,
              orElse: () => _castles.first,
            );
          }
          _settings.sourceAreaId = _source!.areaId;
        }
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _scan() async {
    if (_source == null) {
      _snack('اختر قلعة مصدر أولاً', AppTheme.red);
      return;
    }
    if (_scanning) return;
    setState(() {
      _scanning = true;
      _castlesFound = [];
      _scanDone = 0;
      _scanTotal = 0;
    });
    try {
      final myPid = widget.client.cachedPlayerId ?? 0;
      final allies = <int>{};
      if (widget.client.cachedAllianceMembers != null) {
        for (final m in widget.client.cachedAllianceMembers!) {
          allies.add(m.playerId);
        }
      }

      final found = await _svc.scanArea(
        source: _source!,
        radiusTiles: _settings.radiusTiles,
        allyIds: allies,
        myPid: myPid,
        onProgress: (d, t) {
          if (!mounted) return;
          setState(() {
            _scanDone = d;
            _scanTotal = t;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _castlesFound = found;
        _scanning = false;
      });
      if (found.isEmpty) {
        _snack('مفيش قلاع في النطاق ده', AppTheme.orange);
      } else {
        _snack('تم العثور على ${found.length} قلعة', AppTheme.green);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _scanning = false);
      _snack('$e', AppTheme.red);
    }
  }

  Future<void> _openCastle(FirePeaksCastle castle) async {
    if (_source == null) return;
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _FirePeaksCastleSheet(
        client: widget.client,
        source: _source!,
        castle: castle,
        svc: _svc,
        settings: _settings,
      ),
    );
    if (result == true && mounted) {
      setState(() {});
    }
  }

  Future<void> _openSettings() async {
    final result = await showModalBottomSheet<FpSettings>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _SettingsSheet(settings: _settings),
    );
    if (result != null && mounted) {
      setState(() => _settings = result);
      await result.save();
    }
  }

  void _snack(String msg, [Color? color]) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg, style: const TextStyle(decoration: TextDecoration.none), maxLines: 4),
        backgroundColor: color,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          AppTheme.background(context),
          SafeArea(
            child: Column(
              children: [
                _header(),
                if (_loading)
                  const Expanded(child: Center(child: CircularProgressIndicator(color: kFpOrange)))
                else ...[
                  _sourcePicker(),
                  _filterBar(),
                  if (_scanning) _progressBar(),
                  Expanded(
                    child: _castlesFound.isEmpty
                        ? _emptyView()
                        : ListView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
                            itemCount: _castlesFound.length,
                            itemBuilder: (_, i) => FadeSlideIn(
                              delay: Duration(milliseconds: 30 + i * 30),
                              child: _castleCard(_castlesFound[i]),
                            ),
                          ),
                  ),
                ],
              ],
            ),
          ),
          if (_source != null)
            Positioned(
              left: 16, right: 16, bottom: 16,
              child: GradientButton(
                label: _scanning
                    ? 'جارٍ المسح ($_scanDone/$_scanTotal)'
                    : 'مسح قلعة النار (${_settings.radiusTiles} tile)',
                icon: Icons.local_fire_department_rounded,
                gradient: const LinearGradient(colors: [kFpOrange, kFpRed]),
                loading: _scanning,
                onPressed: _scanning ? null : _scan,
              ),
            ),
        ],
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
      child: Row(
        children: [
          AppIconBtn(
            icon: Icons.arrow_back_rounded,
            onTap: () => Navigator.pop(context),
            size: 42,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('قلعة النار',
                    style: TextStyle(
                        fontSize: 20, fontWeight: FontWeight.w800,
                        color: AppTheme.textColor(context),
                        letterSpacing: -0.3, decoration: TextDecoration.none)),
                Text('${_castlesFound.length} قلعة',
                    style: TextStyle(
                        fontSize: 11, color: AppTheme.subTextColor(context),
                        decoration: TextDecoration.none)),
              ],
            ),
          ),
          AppIconBtn(
            icon: Icons.settings_rounded,
            onTap: _openSettings,
            color: kFpOrange,
            size: 42,
          ),
        ],
      ),
    );
  }

  Widget _sourcePicker() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: AppTheme.glassCard(
        context: context,
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Container(
              width: 36, height: 36,
              decoration: BoxDecoration(
                color: kFpOrange.withOpacity(0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.castle_rounded, color: kFpOrange, size: 18),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: DropdownButtonHideUnderline(
                child: DropdownButton<OwnedCastle>(
                  value: _source,
                  isExpanded: true,
                  isDense: true,
                  dropdownColor: Theme.of(context).colorScheme.surface,
                  borderRadius: BorderRadius.circular(12),
                  style: TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600,
                      color: AppTheme.textColor(context)),
                  items: _castles
                      .map((c) => DropdownMenuItem(
                            value: c,
                            child: Text(c.fullLabel,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: AppTheme.textColor(context), fontSize: 12)),
                          ))
                      .toList(),
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      _source = v;
                      _settings.sourceAreaId = v.areaId;
                      _settings.save();
                    });
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _filterBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Row(
        children: [
          GestureDetector(
            onTap: _openSettings,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: kFpOrange.withOpacity(0.15),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: kFpOrange.withOpacity(0.3)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.place_rounded, color: kFpOrange, size: 14),
                  const SizedBox(width: 6),
                  Text('${_settings.radiusTiles} tile',
                      style: const TextStyle(
                          color: kFpOrange, fontSize: 11,
                          fontWeight: FontWeight.bold, decoration: TextDecoration.none)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _progressBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: LinearProgressIndicator(
          value: _scanning && _scanTotal > 0 ? _scanDone / _scanTotal : null,
          minHeight: 4,
          backgroundColor: kFpOrange.withOpacity(0.1),
          valueColor: const AlwaysStoppedAnimation(kFpOrange),
        ),
      ),
    );
  }

  Widget _emptyView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: kFpOrange.withOpacity(0.12),
                shape: BoxShape.circle,
                border: Border.all(color: kFpOrange.withOpacity(0.3)),
              ),
              child: Icon(Icons.local_fire_department_rounded,
                  size: 48, color: kFpOrange.withOpacity(0.7)),
            ),
            const SizedBox(height: 16),
            Text('مفيش قلاع لسه',
                style: TextStyle(
                    color: AppTheme.textColor(context),
                    fontSize: 14, fontWeight: FontWeight.bold,
                    decoration: TextDecoration.none)),
            const SizedBox(height: 4),
            Text('دوس "مسح قلعة النار" عشان تبدأ',
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: AppTheme.subTextColor(context),
                    fontSize: 11, decoration: TextDecoration.none)),
          ],
        ),
      ),
    );
  }

  Widget _castleCard(FirePeaksCastle c) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GestureDetector(
        onTap: () => _openCastle(c),
        child: Container(
          decoration: BoxDecoration(
            color: AppTheme.isDark(context)
                ? Colors.white.withOpacity(0.04)
                : Colors.black.withOpacity(0.03),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: kFpOrange.withOpacity(0.2), width: 1.2),
          ),
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Container(
                width: 46, height: 46,
                decoration: BoxDecoration(
                  color: kFpOrange.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    const Icon(Icons.castle_rounded, color: kFpOrange, size: 20),
                    if (c.level > 0)
                      Positioned(
                        bottom: 2, right: 2,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                          decoration: BoxDecoration(
                            color: kFpRed,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text('${c.level}',
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 8,
                                  fontWeight: FontWeight.bold,
                                  decoration: TextDecoration.none)),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(c.coordsLabel,
                            style: TextStyle(
                                color: AppTheme.textColor(context),
                                fontWeight: FontWeight.bold, fontSize: 15,
                                decoration: TextDecoration.none)),
                        const SizedBox(width: 6),
                        if (c.level > 0)
                          _badge('Lv ${c.level}', kFpRed),
                        if (c.wallLevel > 0)
                          Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: _badge('W${c.wallLevel}/G${c.gateLevel}/M${c.moatLevel}',
                                AppTheme.blue),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        if (c.playerName != null && c.playerName!.isNotEmpty) ...[
                          Icon(Icons.person_rounded, size: 11,
                              color: AppTheme.subTextColor(context)),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(c.playerName!,
                                style: TextStyle(
                                    color: AppTheme.subTextColor(context),
                                    fontSize: 10.5, decoration: TextDecoration.none),
                                overflow: TextOverflow.ellipsis),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Icon(Icons.straighten_rounded, size: 11,
                            color: AppTheme.subTextColor(context)),
                        const SizedBox(width: 3),
                        Text('${c.distanceFromSource.toStringAsFixed(0)} tile',
                            style: TextStyle(
                                color: AppTheme.subTextColor(context),
                                fontSize: 10.5, decoration: TextDecoration.none)),
                      ],
                    ),
                    if (c.castleName.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(c.castleName,
                          style: TextStyle(
                              color: AppTheme.subTextColor(context).withOpacity(0.8),
                              fontSize: 10, fontStyle: FontStyle.italic,
                              decoration: TextDecoration.none),
                          overflow: TextOverflow.ellipsis),
                    ],
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded,
                  color: AppTheme.subTextColor(context)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _badge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withOpacity(0.18),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withOpacity(0.5)),
      ),
      child: Text(text,
          style: TextStyle(
              color: color, fontSize: 9, fontWeight: FontWeight.bold,
              decoration: TextDecoration.none)),
    );
  }
}

// ═══════════════════════════════════════════════════════════
//  Castle Attack Sheet
// ═══════════════════════════════════════════════════════════
class _FirePeaksCastleSheet extends StatefulWidget {
  final GgeClient client;
  final OwnedCastle source;
  final FirePeaksCastle castle;
  final FirePeaksAttackService svc;
  final FpSettings settings;

  const _FirePeaksCastleSheet({
    required this.client,
    required this.source,
    required this.castle,
    required this.svc,
    required this.settings,
  });

  @override
  State<_FirePeaksCastleSheet> createState() => _FirePeaksCastleSheetState();
}

class _FirePeaksCastleSheetState extends State<_FirePeaksCastleSheet> {
  Map<int, UnitCatalogEntry> _catalog = {};
  List<CastleUnit> _myUnits = [];
  List<CommanderInfo> _commanders = [];
  Lord? _selectedLord;

  FpSpyReport? _report;
  bool _spying = false;
  String _spyStatus = '';
  int? _spyAttempts;
  double? _spyAccuracy;

  final Map<int, int> _leftAmt = {};
  final Map<int, int> _middleAmt = {};
  final Map<int, int> _rightAmt = {};

  bool _loading = true;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      _catalog = await widget.client.loadCatalog();
      final units = await widget.client.getCastleUnits(
          widget.source.kingdomId, widget.source.areaId, _catalog);
      final combat = units.where((u) =>
          u.isCombat && u.amount > 0 && u.info != null).toList();
      final cmds = await widget.client.getCommanders();

      if (!mounted) return;
      setState(() {
        _myUnits = combat;
        for (final u in combat) {
          _leftAmt[u.wodId] = 0;
          _middleAmt[u.wodId] = 0;
          _rightAmt[u.wodId] = 0;
        }
        _commanders = cmds;
        final free = cmds.where((c) => !c.isBusy).toList();
        if (free.isNotEmpty) {
          try {
            _selectedLord = free.firstWhere((c) => c.lord.id != 0).lord;
          } catch (_) {
            _selectedLord = free.first.lord;
          }
        }
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() => _loading = false);
    }
  }

  int get _leftTotal => _leftAmt.values.fold(0, (s, e) => s + e);
  int get _middleTotal => _middleAmt.values.fold(0, (s, e) => s + e);
  int get _rightTotal => _rightAmt.values.fold(0, (s, e) => s + e);
  int get _grandTotal => _leftTotal + _middleTotal + _rightTotal;

  int get _selectedTypes {
    final s = <int>{};
    for (final e in _leftAmt.entries) { if (e.value > 0) s.add(e.key); }
    for (final e in _middleAmt.entries) { if (e.value > 0) s.add(e.key); }
    for (final e in _rightAmt.entries) { if (e.value > 0) s.add(e.key); }
    return s.length;
  }

  void _clearAll() {
    for (final k in _leftAmt.keys) { _leftAmt[k] = 0; }
    for (final k in _middleAmt.keys) { _middleAmt[k] = 0; }
    for (final k in _rightAmt.keys) { _rightAmt[k] = 0; }
    setState(() {});
  }

  Future<void> _runAutoSpy() async {
    if (_spying) return;
    setState(() {
      _spying = true;
      _spyStatus = 'بدء التجسس...';
      _spyAttempts = null;
      _spyAccuracy = null;
    });
    final res = await widget.svc.autoSpy(
      target: widget.castle,
      source: widget.source,
      settings: widget.settings,
      catalog: _catalog,
      onStatus: (s) {
        if (!mounted) return;
        setState(() => _spyStatus = s);
      },
    );
    if (!mounted) return;
    setState(() {
      _spying = false;
      _spyAttempts = res.attempts;
      _spyAccuracy = res.finalAccuracy;
      if (res.success && res.report != null) {
        _report = res.report;
        _spyStatus = '✓ التقرير جاهز (${res.attempts} محاولة · دقة ${res.finalAccuracy.toStringAsFixed(1)}%)';
      } else {
        _spyStatus = '❌ ${res.error ?? "فشل"}';
      }
    });
  }

  void _applyCounter() {
    final r = _report;
    if (r == null) {
      _snack('اعمل تجسس أول', kFpOrange);
      return;
    }
    if (_myUnits.isEmpty) {
      _snack('مفيش وحدات في قلعتك', AppTheme.red);
      return;
    }
    final s = widget.svc.suggestCounter(report: r, available: _myUnits);
    _clearAll();
    for (final u in s.left) { if (u[0] > 0) _leftAmt[u[0]] = u[1]; }
    for (final u in s.middle) { if (u[0] > 0) _middleAmt[u[0]] = u[1]; }
    for (final u in s.right) { if (u[0] > 0) _rightAmt[u[0]] = u[1]; }
    setState(() {});
    _snack(s.reason, kFpGold);
  }

  Future<void> _openMyUnits() async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _MyUnitsSheet(
        units: _myUnits,
        leftAmt: _leftAmt,
        middleAmt: _middleAmt,
        rightAmt: _rightAmt,
      ),
    );
  }

  Future<void> _attack() async {
    if (_selectedLord == null) {
      _snack('اختر قائد', AppTheme.red);
      return;
    }
    if (_grandTotal == 0) {
      _snack('اختر وحدات', kFpOrange);
      return;
    }
    if (_selectedTypes > kFirePeaksMaxTypes) {
      _snack('الحد الأقصى $kFirePeaksMaxTypes أنواع', AppTheme.red);
      return;
    }
    final left = <List<int>>[];
    final middle = <List<int>>[];
    final right = <List<int>>[];
    for (final u in _myUnits) {
      final l = _leftAmt[u.wodId] ?? 0;
      final m = _middleAmt[u.wodId] ?? 0;
      final r = _rightAmt[u.wodId] ?? 0;
      if (l > 0) left.add([u.wodId, l.clamp(0, u.amount)]);
      if (m > 0) middle.add([u.wodId, m.clamp(0, u.amount)]);
      if (r > 0) right.add([u.wodId, r.clamp(0, u.amount)]);
    }
    setState(() => _sending = true);
    final res = await widget.svc.attack(
      target: widget.castle,
      source: widget.source,
      lordId: _selectedLord!.id,
      leftUnits: left, middleUnits: middle, rightUnits: right,
    );
    if (!mounted) return;
    setState(() => _sending = false);
    if (res.success) {
      _snack('✓ هجوم بدأ (MID=${res.movementId})', AppTheme.green);
      Navigator.pop(context, true);
    } else {
      _snack(res.error ?? 'فشل الهجوم', AppTheme.red);
    }
  }

  void _snack(String msg, [Color? color]) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg, style: const TextStyle(decoration: TextDecoration.none), maxLines: 4),
        backgroundColor: color,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ));
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.92, minChildSize: 0.5, maxChildSize: 0.98,
      builder: (_, scrollCtrl) => Container(
        decoration: const BoxDecoration(
          color: Color(0xFF0B0B14),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            Container(
              width: 44, height: 5,
              margin: const EdgeInsets.only(top: 10),
              decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(3)),
            ),
            _buildHeader(),
            const Divider(),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator(color: kFpOrange))
                  : ListView(
                      controller: scrollCtrl,
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                      children: [
                        _buildSpySection(),
                        if (_report != null) ...[
                          const SizedBox(height: 14),
                          _buildReportSection(),
                          const SizedBox(height: 14),
                          _buildCounterSection(),
                        ],
                        const SizedBox(height: 14),
                        _buildMyUnitsButton(),
                        const SizedBox(height: 14),
                        _buildLordSection(),
                        const SizedBox(height: 14),
                        _buildSummary(),
                      ],
                    ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SizedBox(
                  width: double.infinity, height: 52,
                  child: ElevatedButton.icon(
                    onPressed: _sending || _loading ? null : _attack,
                    icon: _sending
                        ? const SizedBox(
                            width: 18, height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.gavel_rounded),
                    label: Text(
                        _sending ? 'جارٍ الإرسال...' : 'هجوم ($_grandTotal)',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 15,
                            decoration: TextDecoration.none)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: kFpOrange, foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14)),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Row(
        children: [
          Container(
            width: 40, height: 40,
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [kFpOrange, kFpRed]),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.castle_rounded, color: Colors.white, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.castle.coordsLabel,
                    style: const TextStyle(
                        color: Colors.white, fontSize: 16,
                        fontWeight: FontWeight.bold, decoration: TextDecoration.none)),
                if (widget.castle.playerName != null)
                  Text(widget.castle.playerName!,
                      style: const TextStyle(
                          color: Colors.white54, fontSize: 11,
                          decoration: TextDecoration.none),
                      overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          IconButton(
              icon: const Icon(Icons.close, color: Colors.white70),
              onPressed: () => Navigator.pop(context)),
        ],
      ),
    );
  }

  Widget _buildSpySection() {
    final spyIcon = _spying
        ? const SizedBox(
            width: 18, height: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: kFpOrange))
        : const Icon(Icons.visibility_rounded, color: kFpOrange, size: 20);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: kFpOrange.withOpacity(0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: kFpOrange.withOpacity(0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: kFpOrange.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: spyIcon,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('تجسس تلقائي',
                        style: TextStyle(color: kFpOrange, fontSize: 13,
                            fontWeight: FontWeight.bold, decoration: TextDecoration.none)),
                    Text(
                        _spying
                            ? _spyStatus
                            : (_report != null
                                ? '✓ التقرير جاهز'
                                : 'اضغط للبدء'),
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 11,
                            decoration: TextDecoration.none)),
                  ],
                ),
              ),
              ElevatedButton.icon(
                onPressed: _spying ? null : _runAutoSpy,
                icon: Icon(_report == null ? Icons.search_rounded : Icons.refresh_rounded, size: 16),
                label: Text(_report == null ? 'تجسس' : 'إعادة',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold,
                        decoration: TextDecoration.none)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: kFpOrange, foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
          if (_spying || _report != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.25),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                          _report != null ? Icons.check_circle_rounded : Icons.hourglass_top_rounded,
                          color: _report != null ? Colors.green : kFpGold, size: 14),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(_spyStatus,
                            style: const TextStyle(color: Colors.white70,
                                fontSize: 11, decoration: TextDecoration.none)),
                      ),
                    ],
                  ),
                  if (_spyAttempts != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                          'المحاولات: $_spyAttempts · الدقة النهائية: ${_spyAccuracy?.toStringAsFixed(1)}%',
                          style: const TextStyle(color: Colors.white54,
                              fontSize: 10, decoration: TextDecoration.none)),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildReportSection() {
    final r = _report!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.description_rounded, color: Colors.white, size: 18),
            const SizedBox(width: 8),
            const Text('تقرير التجسس',
                style: TextStyle(color: Colors.white, fontSize: 14,
                    fontWeight: FontWeight.bold, decoration: TextDecoration.none)),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.red.withOpacity(0.2),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.red.withOpacity(0.5)),
              ),
              child: Text('${r.totalDefenders} مدافع',
                  style: const TextStyle(color: Colors.red, fontSize: 11,
                      fontWeight: FontWeight.bold, decoration: TextDecoration.none)),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _WingCard(label: 'الجناح الأيسر', icon: Icons.arrow_back_rounded,
            wing: r.left, color: kFpOrange),
        const SizedBox(height: 8),
        _WingCard(label: 'الأمام', icon: Icons.vertical_align_top_rounded,
            wing: r.middle, color: kFpGold),
        const SizedBox(height: 8),
        _WingCard(label: 'الجناح الأيمن', icon: Icons.arrow_forward_rounded,
            wing: r.right, color: kFpOrange),
        if (!r.courtyard.isEmpty) ...[
          const SizedBox(height: 8),
          _WingCard(label: 'الفناء', icon: Icons.castle_rounded,
              wing: r.courtyard, color: AppTheme.purple),
        ],
      ],
    );
  }

  Widget _buildCounterSection() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: kFpGold.withOpacity(0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kFpGold.withOpacity(0.4)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: kFpGold.withOpacity(0.25),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.auto_awesome_rounded, color: kFpGold, size: 18),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('تركيبة مضادة تلقائية',
                    style: TextStyle(color: kFpGold, fontSize: 12,
                        fontWeight: FontWeight.bold, decoration: TextDecoration.none)),
                Text('توليد تلقائي من التقرير',
                    style: TextStyle(color: Colors.white54, fontSize: 10,
                        decoration: TextDecoration.none)),
              ],
            ),
          ),
          ElevatedButton.icon(
            onPressed: _applyCounter,
            icon: const Icon(Icons.flash_on_rounded, size: 16),
            label: const Text('توليد',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold,
                    decoration: TextDecoration.none)),
            style: ElevatedButton.styleFrom(
              backgroundColor: kFpGold, foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMyUnitsButton() {
    final totalAvail = _myUnits.fold<int>(0, (s, u) => s + u.amount);
    return GestureDetector(
      onTap: _openMyUnits,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.teal.withOpacity(0.12),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.teal.withOpacity(0.4)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.teal.withOpacity(0.25),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.groups_rounded, color: Colors.teal, size: 18),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('وحداتي في قلعة النار',
                      style: TextStyle(color: Colors.teal, fontSize: 13,
                          fontWeight: FontWeight.bold, decoration: TextDecoration.none)),
                  Text('$totalAvail وحدة متاحة · ${_myUnits.length} نوع',
                      style: const TextStyle(color: Colors.white54, fontSize: 10,
                          decoration: TextDecoration.none)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: Colors.teal),
          ],
        ),
      ),
    );
  }

  Widget _buildLordSection() {
    final avail = _commanders.where((c) => !c.isBusy).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('القائد',
            style: TextStyle(color: Colors.white70, fontSize: 12,
                fontWeight: FontWeight.bold, decoration: TextDecoration.none)),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.05),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white.withOpacity(0.1)),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<Lord>(
              value: _selectedLord,
              isExpanded: true, isDense: true,
              dropdownColor: const Color(0xFF1C1C2E),
              items: avail
                  .map((c) => DropdownMenuItem(
                        value: c.lord,
                        child: Text(
                            c.lord.id == 0 ? 'اللورد الرئيسي' : c.lord.displayName,
                            style: const TextStyle(color: Colors.white, fontSize: 13,
                                decoration: TextDecoration.none)),
                      ))
                  .toList(),
              onChanged: (v) => setState(() => _selectedLord = v),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSummary() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.04),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          _summaryItem('يسار', _leftTotal, kFpOrange),
          _summaryItem('أمام', _middleTotal, kFpGold),
          _summaryItem('يمين', _rightTotal, kFpOrange),
          _summaryItem('إجمالي', _grandTotal, Colors.white),
        ],
      ),
    );
  }

  Widget _summaryItem(String label, int value, Color color) {
    return Expanded(
      child: Column(
        children: [
          Text(label, style: const TextStyle(color: Colors.white54,
              fontSize: 10, decoration: TextDecoration.none)),
          const SizedBox(height: 2),
          Text('$value', style: TextStyle(color: color, fontSize: 14,
              fontWeight: FontWeight.bold, decoration: TextDecoration.none)),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════
//  Wing Card (shows melee/ranged power + unit avatars)
// ═══════════════════════════════════════════════════════════
class _WingCard extends StatelessWidget {
  final String label;
  final IconData icon;
  final FpWing wing;
  final Color color;

  const _WingCard({
    required this.label,
    required this.icon,
    required this.wing,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    if (wing.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.03),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withOpacity(0.2)),
        ),
        child: Row(
          children: [
            Icon(icon, color: color.withOpacity(0.6), size: 16),
            const SizedBox(width: 8),
            Text('$label — فاضي',
                style: TextStyle(color: AppTheme.subTextColor(context),
                    fontSize: 12, decoration: TextDecoration.none)),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withOpacity(0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 16),
              const SizedBox(width: 6),
              Text(label, style: TextStyle(color: color, fontSize: 13,
                  fontWeight: FontWeight.bold, decoration: TextDecoration.none)),
              const Spacer(),
              Text('${wing.totalUnits} مدافع',
                  style: const TextStyle(color: Colors.white70, fontSize: 11,
                      fontWeight: FontWeight.bold, decoration: TextDecoration.none)),
            ],
          ),
          const SizedBox(height: 10),
          // Power breakdown: melee vs ranged
          Row(
            children: [
              Expanded(
                child: _powerBox(
                  icon: Icons.gavel_rounded,
                  label: 'قريب ⚔️',
                  units: wing.meleeUnitCount,
                  power: wing.meleeAttack,
                  color: kFpMelee,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _powerBox(
                  icon: Icons.gps_fixed_rounded,
                  label: 'بعيد 🏹',
                  units: wing.rangedUnitCount,
                  power: wing.rangedAttack,
                  color: kFpRanged,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Unit avatars list
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: wing.units.map((u) => _UnitChip(unit: u)).toList(),
          ),
        ],
      ),
    );
  }

  Widget _powerBox({
    required IconData icon,
    required String label,
    required int units,
    required int power,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withOpacity(0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 12),
              const SizedBox(width: 4),
              Expanded(
                child: Text(label,
                    style: TextStyle(color: color, fontSize: 10,
                        fontWeight: FontWeight.bold, decoration: TextDecoration.none)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text('$units وحدة',
              style: const TextStyle(color: Colors.white70, fontSize: 10,
                  decoration: TextDecoration.none)),
          Text('قوة $power',
              style: TextStyle(color: color, fontSize: 14,
                  fontWeight: FontWeight.w900, decoration: TextDecoration.none)),
        ],
      ),
    );
  }
}

class _UnitChip extends StatelessWidget {
  final FpSpyUnit unit;
  const _UnitChip({required this.unit});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => openUnitCatalog(context, unit.info),
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.05),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: (unit.isMelee ? kFpMelee : kFpRanged).withOpacity(0.3),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            UnitAvatar(info: unit.info, size: 32),
            const SizedBox(width: 6),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(unit.displayName,
                    style: const TextStyle(color: Colors.white, fontSize: 10,
                        fontWeight: FontWeight.bold, decoration: TextDecoration.none),
                    overflow: TextOverflow.ellipsis),
                Text('${unit.amount}×',
                    style: TextStyle(
                        color: unit.isMelee ? kFpMelee : kFpRanged,
                        fontSize: 11, fontWeight: FontWeight.w900,
                        decoration: TextDecoration.none)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════
//  My Units Sheet
// ═══════════════════════════════════════════════════════════
class _MyUnitsSheet extends StatelessWidget {
  final List<CastleUnit> units;
  final Map<int, int> leftAmt;
  final Map<int, int> middleAmt;
  final Map<int, int> rightAmt;

  const _MyUnitsSheet({
    required this.units,
    required this.leftAmt,
    required this.middleAmt,
    required this.rightAmt,
  });

  @override
  Widget build(BuildContext context) {
    final total = units.fold<int>(0, (s, u) => s + u.amount);
    return Container(
      height: MediaQuery.of(context).size.height * 0.85,
      decoration: const BoxDecoration(
        color: Color(0xFF0B0B14),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Container(
              width: 44, height: 5,
              margin: const EdgeInsets.only(top: 10, bottom: 12),
              decoration: BoxDecoration(
                  color: Colors.white24, borderRadius: BorderRadius.circular(3)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.teal.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.groups_rounded, color: Colors.teal, size: 18),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('وحداتي في قلعة النار',
                            style: TextStyle(color: Colors.white, fontSize: 15,
                                fontWeight: FontWeight.bold, decoration: TextDecoration.none)),
                        Text('$total وحدة · ${units.length} نوع',
                            style: const TextStyle(color: Colors.white54, fontSize: 11,
                                decoration: TextDecoration.none)),
                      ],
                    ),
                  ),
                  IconButton(
                      icon: const Icon(Icons.close, color: Colors.white),
                      onPressed: () => Navigator.pop(context)),
                ],
              ),
            ),
            const Divider(color: Colors.white12),
            Expanded(
              child: units.isEmpty
                  ? const Center(
                      child: Text('مفيش وحدات قتالية',
                          style: TextStyle(color: Colors.white54,
                              decoration: TextDecoration.none)))
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                      itemCount: units.length,
                      itemBuilder: (_, i) => _myUnitRow(units[i]),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _myUnitRow(CastleUnit u) {
    final l = leftAmt[u.wodId] ?? 0;
    final m = middleAmt[u.wodId] ?? 0;
    final r = rightAmt[u.wodId] ?? 0;
    final used = l + m + r;
    final roleColor = u.info?.role == 'ranged' ? kFpRanged : kFpMelee;
    final icon = u.info?.role == 'ranged'
        ? Icons.gps_fixed_rounded
        : Icons.gavel_rounded;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: roleColor.withOpacity(0.25)),
      ),
      child: Row(
        children: [
          UnitAvatar(
            info: u.info, size: 48,
            onLongPress: () => openUnitCatalog(context, u.info),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, color: roleColor, size: 12),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(u.displayName,
                          style: const TextStyle(color: Colors.white,
                              fontSize: 12, fontWeight: FontWeight.bold,
                              decoration: TextDecoration.none),
                          overflow: TextOverflow.ellipsis),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Text('متاح: ${u.amount}',
                        style: const TextStyle(color: Colors.white54,
                            fontSize: 10, decoration: TextDecoration.none)),
                    const SizedBox(width: 8),
                    if (used > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: kFpGold.withOpacity(0.2),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text('مستخدم: $used',
                            style: const TextStyle(color: kFpGold,
                                fontSize: 9, fontWeight: FontWeight.bold,
                                decoration: TextDecoration.none)),
                      ),
                  ],
                ),
              ],
            ),
          ),
          // Show L/M/R badge if used
          if (used > 0)
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (l > 0) _wingTag('L', l, kFpOrange),
                if (m > 0) _wingTag('M', m, kFpGold),
                if (r > 0) _wingTag('R', r, kFpOrange),
              ],
            ),
        ],
      ),
    );
  }

  Widget _wingTag(String wing, int count, Color color) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: color.withOpacity(0.2),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text('$wing $count',
            style: TextStyle(color: color, fontSize: 9,
                fontWeight: FontWeight.bold, decoration: TextDecoration.none)),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════
//  Settings Sheet
// ═══════════════════════════════════════════════════════════
class _SettingsSheet extends StatefulWidget {
  final FpSettings settings;
  const _SettingsSheet({required this.settings});

  @override
  State<_SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<_SettingsSheet> {
  late double _accuracy;
  late int _retries;
  late double _decrease;
  late double _radius;

  @override
  void initState() {
    super.initState();
    _accuracy = widget.settings.spyAccuracy;
    _retries = widget.settings.maxRetries;
    _decrease = widget.settings.retryDecrease;
    _radius = widget.settings.radiusTiles.toDouble();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.only(
        left: 16, right: 16, top: 12,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      decoration: const BoxDecoration(
        color: Color(0xFF0B0B14),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 44, height: 5,
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                      color: Colors.white24, borderRadius: BorderRadius.circular(3)),
                ),
              ),
              const Row(
                children: [
                  Icon(Icons.settings_rounded, color: kFpOrange, size: 20),
                  SizedBox(width: 8),
                  Text('إعدادات قلعة النار',
                      style: TextStyle(color: Colors.white, fontSize: 16,
                          fontWeight: FontWeight.bold, decoration: TextDecoration.none)),
                ],
              ),
              const SizedBox(height: 16),

              // Accuracy slider
              _settingLabel('دقة التجسس', '${_accuracy.toStringAsFixed(1)}%'),
              Slider(
                value: _accuracy, min: 50, max: 100, divisions: 50,
                activeColor: kFpOrange,
                label: '${_accuracy.toStringAsFixed(1)}%',
                onChanged: (v) => setState(() => _accuracy = v),
              ),
              const Text('الدقة الأعلى = تقرير أدق، لكن فشل أكثر → إعادة تلقائية',
                  style: TextStyle(color: Colors.white54, fontSize: 10,
                      decoration: TextDecoration.none)),
              const SizedBox(height: 14),

              // Retries
              _settingLabel('عدد المحاولات', '$_retries'),
              Row(
                children: [
                  Expanded(
                    child: Slider(
                      value: _retries.toDouble(), min: 1, max: 10, divisions: 9,
                      activeColor: kFpOrange,
                      label: '$_retries',
                      onChanged: (v) => setState(() => _retries = v.round()),
                    ),
                  ),
                  Text('$_retries',
                      style: const TextStyle(color: kFpGold, fontSize: 16,
                          fontWeight: FontWeight.bold, decoration: TextDecoration.none)),
                ],
              ),
              const SizedBox(height: 14),

              // Retry decrease
              _settingLabel('تخفيض الدقة بعد الفشل', '×${_decrease.toStringAsFixed(2)}'),
              Slider(
                value: _decrease, min: 0.7, max: 1.0, divisions: 30,
                activeColor: kFpOrange,
                label: '×${_decrease.toStringAsFixed(2)}',
                onChanged: (v) => setState(() => _decrease = v),
              ),
              const SizedBox(height: 14),

              // Radius
              _settingLabel('نطاق المسح', '${_radius.toInt()} tile'),
              Slider(
                value: _radius,
                min: kFirePeaksRadiusMin.toDouble(),
                max: kFirePeaksRadiusMax.toDouble(),
                divisions: (kFirePeaksRadiusMax - kFirePeaksRadiusMin) ~/ kFirePeaksRadiusStep,
                activeColor: kFpOrange,
                label: '${_radius.toInt()}',
                onChanged: (v) => setState(() => _radius =
                    (v / kFirePeaksRadiusStep).round() * kFirePeaksRadiusStep.toDouble()),
              ),
              const SizedBox(height: 20),

              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white70,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      child: const Text('إلغاء'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () {
                        final s = widget.settings
                          ..spyAccuracy = _accuracy
                          ..maxRetries = _retries
                          ..retryDecrease = _decrease
                          ..radiusTiles = _radius.toInt();
                        Navigator.pop(context, s);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: kFpOrange, foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      child: const Text('حفظ',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _settingLabel(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12,
              fontWeight: FontWeight.bold, decoration: TextDecoration.none)),
          const Spacer(),
          Text(value, style: const TextStyle(color: kFpGold, fontSize: 13,
              fontWeight: FontWeight.bold, decoration: TextDecoration.none)),
        ],
      ),
    );
  }
}