import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'api_failure.dart';
import 'race_client_api.dart';
import 'direct_race_api.dart';

const Color navy = Color(0xFF040A12);
const Color panel = Color(0xFF0E1926);
const Color panelDark = Color(0xFF09121C);
const Color panelLight = Color(0xFF142334);
const Color borderCol = Color(0xFF394A5E);
const Color gold = Color(0xFFFFCF40);
const Color goldBright = Color(0xFFFFE17D);
const Color green = Color(0xFF39E66B);
const Color orange = Color(0xFFFF9F2E);

const String kLogoHorseAsset = 'assets/images/logo_horse.png';
const String kBannerRaceAsset = 'assets/images/banner_race.jpg';
const String kTjkBadgeAsset = 'assets/images/tjk_badge.png';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: navy,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: navy,
    systemNavigationBarDividerColor: navy,
    systemNavigationBarIconBrightness: Brightness.light,
    systemNavigationBarContrastEnforced: false,
  ));
  runApp(const AltiliApp());
}

class AltiliApp extends StatelessWidget {
  const AltiliApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'ALTILI GANYAN BUL',
      // Keep system dialogs (including the Material date picker) in Turkish
      // regardless of the Android device language.
      locale: const Locale('tr', 'TR'),
      supportedLocales: const <Locale>[Locale('tr', 'TR')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: navy,
        colorScheme: const ColorScheme.dark(
          primary: gold,
          surface: panel,
        ),
        useMaterial3: true,
      ),
      home: const CouponPage(),
    );
  }
}

class LegPreset {
  final String label;
  final bool isFavorite;
  final String oddsText;
  final List<int> horses;

  const LegPreset({
    required this.label,
    required this.isFavorite,
    required this.oddsText,
    required this.horses,
  });
}

class CouponPage extends StatefulWidget {
  const CouponPage({super.key});

  @override
  State<CouponPage> createState() => _CouponPageState();
}

class _CouponPageState extends State<CouponPage> with WidgetsBindingObserver {
  final RaceClientApi _directApi = RaceClientApi();
  // Production Worker: TJK official programme is the source of truth.
  static const String apiBaseUrl = 'https://altili-ganyan-bul.iselbisecim.workers.dev';
  final DirectRaceApi directApi = DirectRaceApi();

  bool providerConfigured = false;
  bool _sourcesExpanded = false;
  bool serverReachable = false;
  bool checkingProvider = true;
  String providerMessage = 'Sunucu kontrol ediliyor';

  final TextEditingController budgetController = TextEditingController(text: '100');

  final List<Set<int>> selections = <Set<int>>[
    <int>{},
    <int>{},
    <int>{},
    <int>{},
    <int>{},
    <int>{},
  ];

  final List<LegPreset> legPresets = const <LegPreset>[
    LegPreset(label: '1. Ayak', isFavorite: false, oddsText: 'Oran yok', horses: <int>[]),
    LegPreset(label: '2. Ayak', isFavorite: false, oddsText: 'Oran yok', horses: <int>[]),
    LegPreset(label: '3. Ayak', isFavorite: false, oddsText: 'Oran yok', horses: <int>[]),
    LegPreset(label: '4. Ayak', isFavorite: false, oddsText: 'Oran yok', horses: <int>[]),
    LegPreset(label: '5. Ayak', isFavorite: false, oddsText: 'Oran yok', horses: <int>[]),
    LegPreset(label: '6. Ayak', isFavorite: false, oddsText: 'Oran yok', horses: <int>[]),
  ];

  List<Map<String, dynamic>> venues = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> raceRows = <Map<String, dynamic>>[];
  // Keep the complete meeting card separate from the six verified coupon legs.
  // Foreign meetings often have races but no sixli pool; those races must remain visible.
  List<Map<String, dynamic>> programRaces = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> sixliPools = <Map<String, dynamic>>[];
  bool analyzingAllRaces = false;
  String allRaceAnalysisMessage = "";
  List<Map<String, dynamic>> allRaceAnalyses = <Map<String, dynamic>>[];
  int selectedSixliNumber = 1;
  String? selectedVenueId;
  // Keep each sixli's selections independently. Switching between the 1st
  // and 2nd sixli must never erase the coupon already prepared for the other.
  final Map<String, List<Set<int>>> _savedSelectionsByPool = <String, List<Set<int>>>{};
  final Set<String> _readyPoolKeys = <String>{};
  int _couponRequestId = 0;

  String _poolKey({int? sixliNumber}) =>
      '${_isoDate(raceDate)}|${selectedVenueId ?? ''}|${sixliNumber ?? selectedSixliNumber}';

  String _apiFailureMessage(Map<String, dynamic> data, String fallback) =>
      apiFailureMessage(data, fallback);

  static const String _savedCouponsStorageKey = 'saved_sixli_coupons_v1';

  Future<void> _restoreSavedCoupons() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_savedCouponsStorageKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final coupons = decoded['coupons'] as Map<String, dynamic>? ?? <String, dynamic>{};
      for (final entry in coupons.entries) {
        final legs = entry.value as List<dynamic>;
        if (legs.length != 6) continue;
        _savedSelectionsByPool[entry.key] = legs
            .map((dynamic leg) => (leg as List<dynamic>)
                .map((dynamic number) => (number as num).toInt())
                .toSet())
            .toList();
      }
      _readyPoolKeys
        ..clear()
        ..addAll((decoded['ready'] as List<dynamic>? ?? <dynamic>[])
            .map((dynamic key) => key.toString()));

      // Restore the last active programme context as well as the coupons.
      // Otherwise a saved coupon for a non-default venue/date looks missing
      // after the app restarts because the first venue is selected again.
      // A saved programme date is only a coupon-restoration context, not
      // the live feed date. Never reopen yesterday's TJK programme after
      // midnight: start on today's local calendar date and fetch fresh data.
      final today = _calendarDay(_istanbulNow());
      final savedDate = decoded['activeDate']?.toString();
      final parsedDate = savedDate == null ? null : DateTime.tryParse(savedDate);
      final savedDateIsToday = parsedDate != null &&
          _isoDate(_calendarDay(parsedDate)) == _isoDate(today);
      raceDate = today;
      _followsToday = true;
      final savedVenue = decoded['activeVenueId']?.toString();
      if (savedDateIsToday && savedVenue != null && savedVenue.isNotEmpty) {
        selectedVenueId = savedVenue;
      } else {
        selectedVenueId = null;
      }
      final savedSixli = decoded['activeSixliNumber'];
      selectedSixliNumber = savedDateIsToday &&
              savedSixli is num && (savedSixli == 1 || savedSixli == 2)
          ? savedSixli.toInt()
          : 1;
    } catch (_) {
      // A damaged old preference must not prevent the live TJK programme loading.
    }
  }

  // Serialize preference writes. Rapidly switching between the 1st and 2nd
  // sixli can otherwise let an older asynchronous write finish last and
  // overwrite the newest saved coupon snapshot.
  Future<void> _couponPersistenceQueue = Future<void>.value();

  Future<void> _persistSavedCoupons() {
    final String snapshot = jsonEncode({
      'coupons': _savedSelectionsByPool.map((key, legs) =>
          MapEntry(key, legs.map((leg) => leg.toList()..sort()).toList())),
      'ready': _readyPoolKeys.toList()..sort(),
      'activeDate': _isoDate(raceDate),
      'activeVenueId': selectedVenueId,
      'activeSixliNumber': selectedSixliNumber,
    });

    _couponPersistenceQueue = _couponPersistenceQueue
        .catchError((Object _) {})
        .then((_) async {
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString(_savedCouponsStorageKey, snapshot);
          } catch (_) {
            // Keep the current session usable if local storage is temporarily unavailable.
          }
        });
    return _couponPersistenceQueue;
  }

  void _saveActiveSelections() {
    _savedSelectionsByPool[_poolKey()] =
        selections.map((leg) => Set<int>.from(leg)).toList();
    if (couponReady) _readyPoolKeys.add(_poolKey());
    else _readyPoolKeys.remove(_poolKey());
    unawaited(_persistSavedCoupons());
  }

  void _restoreSelections(int sixliNumber) {
    final saved = _savedSelectionsByPool[_poolKey(sixliNumber: sixliNumber)];
    for (var i = 0; i < 6; i++) {
      selections[i]
        ..clear()
        ..addAll(saved != null && i < saved.length ? saved[i] : <int>{});
    }
    couponReady = _readyPoolKeys.contains(_poolKey(sixliNumber: sixliNumber));
  }

  void _clearActiveSelections() {
    for (final leg in selections) {
      leg.clear();
    }
    couponReady = false;
  }

  Future<void> _selectSixli(int number) async {
    if (number == selectedSixliNumber || loadingRaces || generatingCoupon) return;
    final available = sixliPools.any((pool) =>
        pool['sixliNumber'] == number &&
        (pool['races'] as List<dynamic>? ?? <dynamic>[]).length == 6);
    if (!available) return;
    setState(() {
      _saveActiveSelections();
      selectedSixliNumber = number;
      raceRows = <Map<String, dynamic>>[];
      _restoreSelections(number);
      unawaited(_persistSavedCoupons());
    });
    await _loadSelectedRaces();
  }
  bool loadingVenues = false;
  bool loadingRaces = false;
  int _raceRequestId = 0;
  int _analysisRequestId = 0;
  String racesMessage = 'Koşu programı bekleniyor';
  String venuesMessage = 'TJK programı yükleniyor';

  final List<String> monthsTr = const <String>[
    'Ocak',
    'Şubat',
    'Mart',
    'Nisan',
    'Mayıs',
    'Haziran',
    'Temmuz',
    'Ağustos',
    'Eylül',
    'Ekim',
    'Kasım',
    'Aralık',
  ];

  DateTime raceDate = DateTime.now().toUtc().add(const Duration(hours: 3));
  bool _followsToday = true;
  Timer? _dayRolloverTimer;
  DateTime? _lastProgramRefreshAt;

  // TJK's programme day follows Europe/Istanbul (UTC+3), not the phone's
  // timezone. This keeps users abroad on the same official TJK date.
  DateTime _istanbulNow() => DateTime.now().toUtc().add(const Duration(hours: 3));

  DateTime _calendarDay(DateTime value) =>
      DateTime(value.year, value.month, value.day);

  Future<void> _refreshForTodayIfNeeded({bool force = false}) async {
    if (!_followsToday || !mounted) return;
    final today = _calendarDay(_istanbulNow());
    final dayChanged = _isoDate(today) != _isoDate(raceDate);
    if (dayChanged) {
      setState(() {
        _saveActiveSelections();
        raceDate = today;
        selectedVenueId = null;
        selectedSixliNumber = 1;
        raceRows = <Map<String, dynamic>>[];
        programRaces = <Map<String, dynamic>>[];
        sixliPools = <Map<String, dynamic>>[];
        allRaceAnalyses = <Map<String, dynamic>>[];
        allRaceAnalysisMessage = '';
        analyzingAllRaces = false;
        loadingRaces = false;
        loadingVenues = false;
        _clearActiveSelections();
      });
      _lastProgramRefreshAt = null;
      await _persistSavedCoupons();
      await _loadVenues();
      return;
    }

    // Refresh the live programme every five minutes while the app is in use.
    // Android timers pause in the background; resume forces an immediate read.
    if (loadingVenues || loadingRaces) return;
    final lastRefresh = _lastProgramRefreshAt;
    if (!force && lastRefresh != null &&
        DateTime.now().difference(lastRefresh) < const Duration(minutes: 5)) return;
    await _loadVenues();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshForTodayIfNeeded(force: true));
    }
  }

  bool get hasAllLegs => selections.every((Set<int> leg) => leg.isNotEmpty);

  List<Map<String, dynamic>>? get verifiedSelectedPoolRaces {
    for (final pool in sixliPools) {
      if ((pool['sixliNumber'] as num?)?.toInt() != selectedSixliNumber) continue;
      final raw = pool['races'] as List<dynamic>? ?? <dynamic>[];
      if (raw.length != 6) continue;
      final races = raw.map((e) => Map<String, dynamic>.from(e as Map)).toList()
        ..sort((a, b) => ((a['number'] as num?)?.toInt() ?? 0)
            .compareTo((b['number'] as num?)?.toInt() ?? 0));
      final firstRace = selectedSixliNumber == 1 ? 1 : 7;
      final valid = races.asMap().entries.every((entry) {
        final race = entry.value;
        final number = (race['number'] as num?)?.toInt();
        final poolNumber = (race['sixliNumber'] as num?)?.toInt();
        final runners = race['runners'] as List<dynamic>? ?? <dynamic>[];
        return number == firstRace + entry.key &&
            (poolNumber == null || poolNumber == selectedSixliNumber) &&
            runners.isNotEmpty;
      });
      if (valid) return races;
    }
    return null;
  }

  bool get hasVerifiedSelectedPool => verifiedSelectedPoolRaces != null;

  Set<int> _verifiedHorseNumbers(Map<String, dynamic> race) {
    final runners = race['runners'] as List<dynamic>? ?? <dynamic>[];
    return runners.map((dynamic runner) {
      final map = Map<String, dynamic>.from(runner as Map);
      return (map['number'] as num?)?.toInt() ?? -1;
    }).where((number) => number > 0).toSet();
  }

  int get combinations =>
      hasAllLegs ? selections.fold<int>(1, (int v, Set<int> leg) => v * leg.length) : 0;

  double get total => combinations.toDouble();

  double get budget =>
      double.tryParse(budgetController.text.replaceAll(',', '.').trim()) ?? 0;

  bool get withinBudget => budget > 0 && total <= budget;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _dayRolloverTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => unawaited(_refreshForTodayIfNeeded()),
    );
    _checkProvider();
    _initializeApp();
  }

  Future<void> _initializeApp() async {
    await _restoreSavedCoupons();
    if (!mounted) return;
    await _loadVenues();
  }

  String _isoDate(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  int _venueRequestId = 0;

  Future<void> _loadVenues() async {
    final int requestId = ++_venueRequestId;
    ++_raceRequestId;
    _lastProgramRefreshAt = DateTime.now();
    final requestedDate = _isoDate(raceDate);
    if (mounted) setState(() { loadingVenues = true; loadingRaces = false; venuesMessage = 'TJK resmi programı doğrudan alınıyor'; });
    try {
      final rows = await _directApi.loadVenues(requestedDate);
      if (!mounted || requestId != _venueRequestId || requestedDate != _isoDate(raceDate)) return;
      setState(() {
        venues = rows;
        selectedVenueId = venues.isEmpty ? null :
          (venues.any((e) => e['id'].toString() == selectedVenueId) ? selectedVenueId : venues.first['id'].toString());
        venuesMessage = venues.isEmpty ? 'TJK programında yarış merkezi bulunamadı' : '${venues.length} TJK yarış merkezi bulundu';
        loadingVenues = false; raceRows = []; programRaces = []; sixliPools = []; _clearActiveSelections();
      });
      unawaited(_persistSavedCoupons());
      if (selectedVenueId != null) await _loadSelectedRaces();
    } catch (error) {
      if (!mounted || requestId != _venueRequestId) return;
      setState(() {
        venues = []; selectedVenueId = null; raceRows = []; programRaces = []; sixliPools = [];
        loadingVenues = false; loadingRaces = false;
        venuesMessage = 'TJK doğrudan bağlantısı başarısız: $error';
        racesMessage = venuesMessage; _clearActiveSelections();
      });
    }
  }

    Future<void> _loadSelectedRaces() async {
    final int requestId = ++_raceRequestId;
    final requestedDate = _isoDate(raceDate);
    final venue = venues.where((v) => v['id'].toString() == selectedVenueId).firstOrNull;
    if (venue == null) { if (mounted) setState(() => loadingRaces = false); return; }
    setState(() { loadingRaces = true; racesMessage = 'TJK resmi koşu ve at listesi okunuyor'; raceRows = []; programRaces = []; sixliPools = []; });
    try {
      final races = await _directApi.loadRaces(venue['url'].toString());
      final pools = _directApi.pools(races);
      final selected = pools.where((p) => p['sixliNumber'] == selectedSixliNumber).firstOrNull ??
          (pools.isNotEmpty ? pools.first : null);
      final effective = (selected?['sixliNumber'] as num?)?.toInt() ?? selectedSixliNumber;
      final rows = (selected?['races'] as List<dynamic>? ?? []).map((e) => Map<String,dynamic>.from(e as Map)).toList();
      if (!mounted || requestId != _raceRequestId || requestedDate != _isoDate(raceDate)) return;
      setState(() {
        programRaces = races; sixliPools = pools; selectedSixliNumber = effective;
        raceRows = rows; loadingRaces = false;
        racesMessage = pools.isEmpty ? '${races.length} koşu okundu; altılı için altı ardışık ve doğrulanmış ayak bulunamadı.' :
          '${races.length} TJK koşusu • ${races.fold<int>(0,(n,r)=>n+(r['runners'] as List).length)} at';
        if (rows.length == 6) _restoreSelections(effective); else _clearActiveSelections();
      });
      unawaited(_persistSavedCoupons());
    } catch (error) {
      if (!mounted || requestId != _raceRequestId) return;
      setState(() { programRaces=[]; raceRows=[]; sixliPools=[]; loadingRaces=false; _clearActiveSelections(); racesMessage='TJK koşu verisi okunamadı: $error'; });
    }
  }

    Future<void> analyzeAllRaces() async {
    if (analyzingAllRaces || selectedVenueId == null || programRaces.isEmpty) return;
    final requestId = ++_analysisRequestId;
    final date = _isoDate(raceDate);
    final venue = venues.where((v)=>v['id'].toString()==selectedVenueId).firstOrNull;
    if (venue == null) return;
    setState(() { analyzingAllRaces=true; allRaceAnalyses=[]; allRaceAnalysisMessage='Altı karşılaştırma kaynağı ve Gemini doğrudan sorgulanıyor...'; });
    try {
      final research = await _directApi.research(date,venue['name'].toString(),programRaces);
      final prompt = 'Yalnızca verilen TJK koşu/at numaralarını kullan. Eksik AGF, oran, form, istatistik veya olasılık uydurma. Veri yoksa null bırak ve tahmin üretme. Altı ayak şartı yalnızca doğrulanmış havuz için geçerlidir. JSON döndür: {"analyses":[{"raceNumber":1,"horses":[{"number":1,"reason":"..."}],"reason":"..."}]}. TJK: ${jsonEncode(programRaces)}. Kaynaklar: ${jsonEncode(research)}';
      final result = await _directApi.gemini(prompt);
      final analyses=(result['analyses'] as List? ?? []).whereType<Map>().map((e)=>Map<String,dynamic>.from(e)).toList();
      for(final a in analyses){
        final race=programRaces.where((r)=>r['number']==a['raceNumber']).firstOrNull;
        if(race==null) throw Exception('Gemini mevcut olmayan koşu numarası döndürdü.');
        final valid=_verifiedHorseNumbers(race);
        for(final h in (a['horses'] as List? ?? [])){
          final n=(h as Map)['number'];
          if(n is! num || n.toInt()!=n || !valid.contains(n.toInt())) throw Exception('Gemini TJK listesinde olmayan at numarası döndürdü.');
        }
      }
      if(!mounted||requestId!=_analysisRequestId||date!=_isoDate(raceDate))return;
      setState(() { allRaceAnalyses=analyses; allRaceAnalysisMessage='Gemini yanıtı alındı • ${research.where((s)=>s['status']=='read').length}/6 karşılaştırma kaynağı doğrulandı.'; analyzingAllRaces=false; });
    } catch(error){
      if(!mounted||requestId!=_analysisRequestId)return;
      setState(() { allRaceAnalysisMessage='Doğrudan analiz başarısız: $error'; analyzingAllRaces=false; });
    }
  }

    Widget _raceStatusCard() {
    final String message = loadingRaces
        ? 'TJK koşu ve at verileri yükleniyor...'
        : racesMessage.trim().isNotEmpty
            ? racesMessage
            : 'Bu tarih ve hipodrom için koşu verisi bulunamadı.';
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: loadingRaces ? gold : orange),
      ),
      child: Row(
        children: <Widget>[
          if (loadingRaces)
            const SizedBox(
              width: 19,
              height: 19,
              child: CircularProgressIndicator(strokeWidth: 2.2, color: gold),
            )
          else
            const Icon(Icons.warning_amber_rounded, color: orange, size: 21),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sourceStatusCard() {
    final bool tjkAvailable = venues.isNotEmpty || programRaces.isNotEmpty;
    final String tjkStatus = loadingVenues || loadingRaces
        ? 'Yükleniyor'
        : tjkAvailable
            ? 'Program verisi alındı'
            : 'Beklemede · D1 bağlantısı gerekli';
    const List<String> comparisonSources = <String>[
      'Fanatik Hipodrom',
      'Puanlı Altılı Bülten',
      'eBayi',
      'İstinye Ganyan',
      'Altılı Ganyan',
      'Hipodrom Hazır Kuponlar',
    ];

    Widget sourceRow(String name, String status, {bool primary = false}) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Expanded(
              flex: 6,
              child: Text(
                name,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: primary ? goldBright : Colors.white,
                  fontSize: 12,
                  fontWeight: primary ? FontWeight.w900 : FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              flex: 4,
              child: Align(
                alignment: Alignment.centerRight,
                child: Text(
                  status,
                  textAlign: TextAlign.end,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white60, fontSize: 10),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: borderCol),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            onTap: () => setState(() => _sourcesExpanded = !_sourcesExpanded),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      const Expanded(
                        child: Text(
                          'VERİ KAYNAKLARI',
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: gold,
                            fontSize: 13,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        _sourcesExpanded ? Icons.expand_less : Icons.expand_more,
                        color: gold,
                        size: 20,
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'Kaynaklar: TJK + 6 · Beklemede',
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.start,
                    style: TextStyle(color: Colors.white60, fontSize: 10),
                  ),
                ],
              ),
            ),
          ),
          if (_sourcesExpanded) ...<Widget>[
            const SizedBox(height: 5),
            sourceRow('TJK · Ana kaynak', tjkStatus, primary: true),
            const Divider(height: 10, color: borderCol),
            ...comparisonSources.map(
              (name) => sourceRow(name, 'Beklemede · veri yok'),
            ),
            const SizedBox(height: 3),
            const Text(
              'Karşılaştırma kaynaklarından doğrulanmış veri gelmeden oran, tahmin veya kupon gösterilmez.',
              style: TextStyle(color: Colors.white54, fontSize: 10, height: 1.3),
            ),
          ],
        ],
      ),
    );
  }

  Widget _programRacesCard() {
    if (programRaces.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: borderCol),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            'ALGILANAN KOŞULAR • ${programRaces.length}',
            style: const TextStyle(color: gold, fontSize: 14, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 8),
          ...programRaces.map((race) {
            final runners = race['runners'] as List<dynamic>? ?? <dynamic>[];
            final time = race['time']?.toString();
            final title = race['title']?.toString() ?? 'Koşu ${race['number']}';
            return Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(color: panelDark, borderRadius: BorderRadius.circular(9)),
              child: Row(
                children: <Widget>[
                  SizedBox(
                    width: 72,
                    child: Text(
                      time != null && time.isNotEmpty ? time : '${race['number']}. Koşu',
                      style: const TextStyle(color: goldBright, fontWeight: FontWeight.w800, fontSize: 12),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12),
                    ),
                  ),
                  Text(
                    '${runners.length} at',
                    style: const TextStyle(color: Colors.white70, fontSize: 11),
                  ),
                ],
              ),
            );
          }),
          if (sixliPools.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                'Koşular algılandı; bu merkezde doğrulanmış altılı havuzu bulunmadığı için kupon üretimi kapalı.',
                style: TextStyle(color: Colors.white70, fontSize: 11, height: 1.35),
              ),
            ),
        ],
      ),
    );
  }

  Widget _allRaceAnalysisCard() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: borderCol),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Text('TÜM KOŞULARIN YAPAY ZEKÂ ANALİZİ',
            style: TextStyle(color: gold, fontSize: 14, fontWeight: FontWeight.w900)),
          const SizedBox(height: 7),
          const Text('Altılı dışındaki koşular ve yurt dışı yarışları dâhil, seçili hipodromun TJK programındaki her koşu ayrı incelenir.',
            style: TextStyle(color: Colors.white70, fontSize: 12, height: 1.35)),
          const SizedBox(height: 10),
          SizedBox(
            height: 44,
            child: ElevatedButton.icon(
              onPressed: analyzingAllRaces || selectedVenueId == null ? null : analyzeAllRaces,
              icon: analyzingAllRaces
                  ? const SizedBox(width: 17, height: 17, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                  : const Icon(Icons.auto_awesome, size: 18),
              label: Text(analyzingAllRaces ? 'BÜTÜN KOŞULAR İNCELENİYOR' : 'BÜTÜN KOŞULARI ANALİZ ET',
                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12)),
              style: ElevatedButton.styleFrom(
                backgroundColor: gold, foregroundColor: Colors.black,
                disabledBackgroundColor: panelLight, disabledForegroundColor: Colors.white70,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
          if (allRaceAnalysisMessage.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Text(allRaceAnalysisMessage, style: const TextStyle(color: Colors.white70, fontSize: 11)),
          ],
          ...allRaceAnalyses.map((race) {
            final horses = race['horses'] as List<dynamic>? ?? <dynamic>[];
            return Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(color: panelDark, borderRadius: BorderRadius.circular(9)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(children: <Widget>[
                    Expanded(child: Text(
                      '${race['raceNumber']}. KOŞU  ${race['time'] ?? ''}',
                      style: const TextStyle(color: gold, fontWeight: FontWeight.w900, fontSize: 13))),
                    Text(race['aiUsed'] == true ? 'GEMINI AI' : 'TJK VERİSİ',
                      style: const TextStyle(color: Colors.white54, fontSize: 9, fontWeight: FontWeight.w800)),
                  ]),
                  if (horses.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Wrap(spacing: 6, runSpacing: 5, children: horses.map((dynamic horse) =>
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(5)),
                          child: Text('${horse['number']} - ${horse['name']}',
                            style: const TextStyle(color: Colors.black, fontSize: 11, fontWeight: FontWeight.w800)),
                        )).toList()),
                    )
                  else
                    const Padding(padding: EdgeInsets.only(top: 5), child: Text('Yeterli veri yok; tahmin üretilmedi.',
                      style: TextStyle(color: Colors.white54, fontSize: 11))),
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(race['reason']?.toString() ?? '',
                      style: const TextStyle(color: Colors.white70, fontSize: 11, height: 1.35)),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Future<void> _checkProvider() async {
    if(!mounted)return;
    setState(() { checkingProvider=true; serverReachable=false; providerConfigured=false; providerMessage='Doğrudan Gemini bağlantısı bekleniyor'; });
    try {
      await _directApi.gemini('Return only JSON: {"ok":true}');
      if(!mounted)return;
      setState(() { providerConfigured=true; serverReachable=true; checkingProvider=false; providerMessage='Gemini API yanıt verdi'; });
    } catch(error) {
      if(!mounted)return;
      setState(() { providerConfigured=false; serverReachable=false; checkingProvider=false; providerMessage='Gemini hazır değil: $error'; });
    }
  }

    @override
  void dispose() {
    _dayRolloverTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    budgetController.dispose();
    directApi.close();
    super.dispose();
  }

  Future<void> pickDate() async {
    final DateTime now = _calendarDay(_istanbulNow());
    final DateTime? picked = await showDatePicker(
      // Force Turkish independently of the Android system language.
      locale: const Locale('tr', 'TR'),
      helpText: 'YARIŞ TARİHİNİ SEÇ',
      cancelText: 'İPTAL',
      confirmText: 'TAMAM',
      context: context,
      initialDate: raceDate,
      firstDate: now.subtract(const Duration(days: 30)),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null) {
      setState(() {
        _saveActiveSelections();
        raceDate = _calendarDay(picked);
        _followsToday = _isoDate(raceDate) == _isoDate(_calendarDay(_istanbulNow()));
        _analysisRequestId++;
        selectedSixliNumber = 1;
        raceRows = <Map<String, dynamic>>[];
        programRaces = <Map<String, dynamic>>[];
        allRaceAnalyses = <Map<String, dynamic>>[];
        allRaceAnalysisMessage = '';
        analyzingAllRaces = false;
        loadingRaces = false;
        _clearActiveSelections();
        unawaited(_persistSavedCoupons());
      });
      _loadVenues();
    }
  }

  bool generatingCoupon = false;
  bool couponReady = false;
  int _couponGenerationCount = 0;
  String get _nextRiskScenario => const <String>['safe', 'balanced', 'surprise'][_couponGenerationCount % 3];

  Future<void> generateCoupon() async {
    if(generatingCoupon)return;
    final verified=verifiedSelectedPoolRaces;
    if(verified==null||verified.length!=6){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Altı ardışık TJK ayağı doğrulanmadan kupon üretilemez.')));return;
    }
    if(budget<=0){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Geçerli bir kupon bütçesi gir.')));return;}
    final scenario=_nextRiskScenario, requestId=++_couponRequestId, key=_poolKey();
    final snapshotDate=_isoDate(raceDate);
    setState(() { generatingCoupon=true; _couponGenerationCount++; });
    try{
      final venue=venues.where((v)=>v['id'].toString()==selectedVenueId).firstOrNull;
      if(venue==null)throw Exception('TJK hipodromu seçilmedi.');
      final research=await _directApi.research(snapshotDate,venue['name'].toString(),verified);
      final prompt='Sadece TJK listesinde bulunan at numaralarını seç. Altı ayak için tam altı elemanlı legs döndür; her leg raceNumber ve horses [{number,reason}] içersin. Kaynak verisi olmayan at için tahmin/oran/AGF uydurma; o ayağı boş bırak ve reason ile belirt. Gerçek TJK runner verisi olmayan ayağa seçim yapma. Önceki kupon: ${couponReady?jsonEncode(selections.map((s)=>s.toList()).toList()):"yok"}. Bütçe: $budget TL. Strateji: $scenario. TJK altılı: ${jsonEncode(verified)}. Altı karşılaştırma kaynağı: ${jsonEncode(research)}. JSON: {"legs":[{"raceNumber":1,"horses":[{"number":1,"reason":"..."}]}]}.';
      final result=await _directApi.gemini(prompt);
      final legs=result['legs'] as List?;
      if(legs==null||legs.length!=6)throw Exception('Gemini altı ayak döndürmedi.');
      final generated=<Set<int>>[];
      for(var i=0;i<6;i++){
        final leg=Map<String,dynamic>.from(legs[i] as Map);
        if((leg['raceNumber'] as num?)?.toInt()!=((verified[i]['number'] as num).toInt()))throw Exception('Gemini ayak sırasını değiştirdi.');
        final allowed=_verifiedHorseNumbers(verified[i]);
        final horses=leg['horses'] as List? ?? [];
        final chosen=<int>{};
        for(final h in horses){
          final n=(h as Map)['number'];
          if(n is! num||n.toInt()!=n||!allowed.contains(n.toInt()))throw Exception('${i+1}. ayakta TJK listesinde olmayan at reddedildi.');
          chosen.add(n.toInt());
        }
        if(chosen.isEmpty)throw Exception('${i+1}. ayakta gerçek veriye dayalı seçim yok; kupon üretilmedi.');
        generated.add(chosen);
      }
      _savedSelectionsByPool[key]=generated;_readyPoolKeys.add(key);await _persistSavedCoupons();
      if(mounted)setState(() { for(var i=0;i<6;i++){ selections[i]..clear()..addAll(generated[i]); } couponReady=true; });
    }catch(error){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor:panelLight,content:Text('Kupon oluşturulamadı: $error')));
    }finally{if(mounted&&requestId==_couponRequestId)setState(()=>generatingCoupon=false);}
  }

  String dateLabel(DateTime d) {
    final DateTime now = _istanbulNow();
    final bool isToday = d.year == now.year && d.month == now.month && d.day == now.day;
    final String base = '${d.day} ${monthsTr[d.month - 1]}';
    return isToday ? '$base (Bugün)' : base;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: navy,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 48),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _header(),
              const SizedBox(height: 8),
              _raceSelector(),
              const SizedBox(height: 8),
              _sourceStatusCard(),
              const SizedBox(height: 8),
              if (loadingRaces || (programRaces.isEmpty && racesMessage.isNotEmpty)) ...<Widget>[
                _raceStatusCard(),
                const SizedBox(height: 8),
              ],
              _sixliSelector(),
              const SizedBox(height: 10),
              _budgetRow(),
              const SizedBox(height: 10),
              if (raceRows.length == 6) _couponCard(),
              if (programRaces.isNotEmpty) ...<Widget>[
                _programRacesCard(),
                const SizedBox(height: 10),
              ],
              _allRaceAnalysisCard(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(15),
      child: SizedBox(
        height: 138,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            Image.asset(
              kBannerRaceAsset,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Container(color: panelDark),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: <Color>[
                    Color(0xB800050A),
                    Color(0x7000070D),
                    Color(0x2500070D),
                    Color(0x0000070D),
                  ],
                  stops: <double>[0, .40, .68, 1],
                ),
              ),
            ),
            Positioned(
              left: 9,
              top: 13,
              bottom: 13,
              child: Row(
                children: <Widget>[
                  const SizedBox(
                    width: 57,
                    height: 76,
                    child: Center(child: Text('🐎', style: TextStyle(fontSize: 48))),
                  ),
                  const SizedBox(width: 4),
                  const Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'ALTILI GANYAN',
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w900,
                          fontStyle: FontStyle.italic,
                          color: Colors.white,
                          letterSpacing: -.6,
                        ),
                      ),
                      Text(
                        'Sürpriz Avcısı!',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          fontStyle: FontStyle.italic,
                          color: Colors.white,
                        ),
                      ),
                      SizedBox(height: 3),
                      SizedBox(
                        width: 112,
                        child: Divider(
                          color: Color(0xFFFF334B),
                          thickness: 2.5,
                          height: 4,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showVenuePicker() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        side: BorderSide(color: borderCol),
      ),
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(sheetContext).size.height * 0.62,
          child: Column(
            children: <Widget>[
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white30,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(18, 16, 18, 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Hipodrom seç',
                    style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              const Divider(height: 1, color: borderCol),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: venues.length,
                  separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0x223C4A5E)),
                  itemBuilder: (itemContext, index) {
                    final venue = venues[index];
                    final String id = venue['id'].toString();
                    // A venue list is not a sixli availability check; keep every meeting selectable.
                    final bool selected = id == selectedVenueId;
                    return ListTile(
                      dense: true,
                      enabled: true,
                      leading: Icon(
                        selected ? Icons.check_circle : Icons.location_on_outlined,
                        color: selected ? gold : Colors.white70,
                        size: 20,
                      ),
                      title: Text(
                        venue['name'].toString(),
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                        ),
                      ),
                      onTap: () {
                              Navigator.of(sheetContext).pop();
                              if (id == selectedVenueId) return;
                              setState(() {
                                _saveActiveSelections();
                                selectedVenueId = id;
                                _analysisRequestId++;
                                raceRows = <Map<String, dynamic>>[];
                                programRaces = <Map<String, dynamic>>[];
                                allRaceAnalyses = <Map<String, dynamic>>[];
                                allRaceAnalysisMessage = '';
                                analyzingAllRaces = false;
                                _clearActiveSelections();
                                unawaited(_persistSavedCoupons());
                              });
                              _loadSelectedRaces();
                            },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _raceSelector() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderCol, width: 1),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            flex: 1,
            child: Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 5),
              decoration: BoxDecoration(
                color: panelLight,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: borderCol),
              ),
              child: InkWell(
                onTap: venues.isEmpty ? null : _showVenuePicker,
                borderRadius: BorderRadius.circular(9),
                child: Row(
                  children: <Widget>[
                    const Icon(Icons.location_on_outlined, size: 12, color: Colors.white70),
                    const SizedBox(width: 3),
                    Expanded(
                      child: Text(
                        venues.firstWhere(
                          (venue) => venue['id'].toString() == selectedVenueId,
                          orElse: () => <String, dynamic>{'name': 'Hipodrom seç'},
                        )['name'].toString(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: Colors.white, fontWeight: FontWeight.w700),
                      ),
                    ),
                    const Icon(Icons.keyboard_arrow_down, size: 14, color: Colors.white70),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            flex: 1,
            child: InkWell(
              onTap: pickDate,
              borderRadius: BorderRadius.circular(9),
              child: Container(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 5),
                decoration: BoxDecoration(
                  color: panelLight,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: borderCol),
                ),
                child: Row(
                  children: <Widget>[
                    const Icon(Icons.calendar_month, size: 13, color: Colors.white70),
                    const SizedBox(width: 3),
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          dateLabel(raceDate),
                          maxLines: 1,
                          softWrap: false,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                    const Icon(Icons.keyboard_arrow_down, size: 14, color: Colors.white70),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sixliSelector() {
    bool available(int number) => sixliPools.any((pool) =>
        pool['sixliNumber'] == number &&
        (pool['races'] as List<dynamic>? ?? <dynamic>[]).length == 6);

    Widget option(int number) {
      final bool isAvailable = available(number);
      final bool isSelected = selectedSixliNumber == number;
      return Expanded(
        child: InkWell(
          onTap: isAvailable && !loadingRaces && !generatingCoupon
              ? () => _selectSixli(number)
              : null,
          borderRadius: BorderRadius.circular(8),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
            decoration: BoxDecoration(
              color: !isAvailable
                  ? const Color(0xFF0A111B)
                  : isSelected
                      ? const Color(0xFF493A16)
                      : panelLight,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isSelected ? gold : borderCol,
                width: isSelected ? 1.2 : 1,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                if (isSelected && isAvailable)
                  const Icon(Icons.check_circle, color: gold, size: 12)
                else
                  Icon(
                    isAvailable ? Icons.flag_outlined : Icons.lock_outline,
                    color: isAvailable ? Colors.white70 : Colors.white30,
                    size: 12,
                  ),
                const SizedBox(width: 3),
                Flexible(
                  child: Text(
                    isAvailable ? '$number. ALTILI' : '$number. ALTILI YOK',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isAvailable
                          ? (isSelected ? goldBright : Colors.white)
                          : Colors.white38,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      children: <Widget>[
        option(1),
        if (available(2)) ...<Widget>[
          const SizedBox(width: 6),
          option(2),
        ],
      ],
    );
  }

  Widget _budgetRow() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Padding(
          padding: EdgeInsets.only(left: 2, bottom: 6),
          child: Text(
            'Azami Bütçe (TL)',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: Colors.white),
          ),
        ),
        Row(
          children: <Widget>[
            Expanded(
              flex: 5,
              child: Container(
                height: 52,
                decoration: BoxDecoration(
                  color: panel,
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: gold, width: 1.4),
                ),
                child: Row(
                  children: <Widget>[
                    SizedBox(
                      width: 36,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        onPressed: () {
                          final double v = (budget - 10).clamp(10, 1000000).toDouble();
                          budgetController.text = v.toStringAsFixed(0);
                          setState(() {});
                        },
                        icon: const Icon(Icons.remove, size: 20),
                      ),
                    ),
                    Expanded(
                      child: TextField(
                        controller: budgetController,
                        textAlign: TextAlign.center,
                        keyboardType: TextInputType.number,
                        style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          isDense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 36,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        onPressed: () {
                          final double v = budget + 10;
                          budgetController.text = v.toStringAsFixed(0);
                          setState(() {});
                        },
                        icon: const Icon(Icons.add, size: 20),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 6,
              child: InkWell(
                onTap: generatingCoupon || loadingRaces || !hasVerifiedSelectedPool
                    ? null
                    : generateCoupon,
                borderRadius: BorderRadius.circular(13),
                child: Container(
                  height: 52,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(13),
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: hasVerifiedSelectedPool
                          ? const <Color>[goldBright, gold, Color(0xFFE0A81E)]
                          : const <Color>[Color(0xFF647080), Color(0xFF485362), Color(0xFF35404D)],
                    ),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        if (generatingCoupon)
                          const SizedBox(
                            width: 19,
                            height: 19,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              valueColor: AlwaysStoppedAnimation<Color>(Colors.black),
                            ),
                          )
                        else
                          const Icon(Icons.auto_fix_high, color: Colors.black, size: 20),
                        const SizedBox(width: 6),
                        Text(
                          generatingCoupon
                              ? 'KUPON HAZIRLANIYOR...'
                              : hasVerifiedSelectedPool
                                  ? 'Yapay Zekâ ile\nAltılı Kupon Oluştur'
                                  : 'ÖNCE GEÇERLİ ALTILI YÜKLENMELİ',
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          style: const TextStyle(
                            color: Colors.black,
                            fontWeight: FontWeight.w900,
                            fontSize: 13,
                            height: 1.15,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        if (generatingCoupon) ...<Widget>[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            decoration: BoxDecoration(
              color: const Color(0xFF172638),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: gold, width: 1.2),
            ),
            child: const Row(
              children: <Widget>[
                SizedBox(
                  width: 23,
                  height: 23,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.8,
                    valueColor: AlwaysStoppedAnimation<Color>(gold),
                  ),
                ),
                SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text('YAPAY ZEKÂ DEVREDE', style: TextStyle(color: gold, fontWeight: FontWeight.w900, fontSize: 13)),
                      SizedBox(height: 3),
                      Text('TJK yarış verileri analiz ediliyor, altılı kupon hazırlanıyor...', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _couponCard() {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderCol, width: 1.1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(3, 0, 3, 9),
            child: Row(
              children: <Widget>[
                Icon(Icons.flag, color: couponReady ? green : Colors.white, size: 18),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    couponReady
                        ? '$selectedSixliNumber. ALTILI KUPON HAZIR'
                        : '$selectedSixliNumber. ALTILI KUPONU',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                      letterSpacing: 0.35,
                      color: couponReady ? green : Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
          ...List<Widget>.generate(6, (int i) => _legRow(i)),
          const Divider(color: Colors.white24, height: 18),
          SizedBox(
            height: 28,
            child: Row(
              children: <Widget>[
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      children: <Widget>[
                        const Icon(Icons.layers, color: gold, size: 19),
                        const SizedBox(width: 6),
                        Text(
                          'Kombinasyon: $combinations',
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                        ),
                      ],
                    ),
                  ),
                ),
                Container(width: 1, height: 22, color: borderCol),
                const SizedBox(width: 8),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Row(
                      children: <Widget>[
                        const Icon(Icons.monetization_on, color: gold, size: 19),
                        const SizedBox(width: 5),
                        const Text(
                          'Kupon Tutarı: ',
                          style: TextStyle(fontSize: 13, color: Colors.white70, fontWeight: FontWeight.w600),
                        ),
                        Text(
                          '${total.toStringAsFixed(0)} TL',
                          style: TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 17,
                            color: hasAllLegs && withinBudget ? green : Colors.white70,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _legRow(int index) {
    final LegPreset preset = legPresets[index];
    final raceNumber = index < raceRows.length ? raceRows[index]['number'] : null;
    final String legLabel = raceNumber == null
        ? preset.label
        : '${raceNumber}. Koşu';
    final List<int> selected = selections[index].toList()..sort();

    return InkWell(
      onTap: null,
      borderRadius: BorderRadius.circular(9),
      child: Container(
        margin: const EdgeInsets.only(bottom: 5),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 7),
        decoration: BoxDecoration(
          color: index.isEven ? panelDark : panelLight,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 56,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  legLabel,
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                ),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: selected
                      .map(
                        (int h) => Container(
                          width: 21,
                          height: 21,
                          margin: const EdgeInsets.only(right: 4),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            '$h',
                            style: const TextStyle(
                              color: Colors.black,
                              fontWeight: FontWeight.w900,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

}

extension _MainFirstOrNull<T> on Iterable<T> { T? get firstOrNull => isEmpty ? null : first; }
