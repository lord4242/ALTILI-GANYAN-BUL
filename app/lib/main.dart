import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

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
const String kBannerRaceAsset = 'assets/images/banner_race.png';
const String kTjkBadgeAsset = 'assets/images/tjk_badge.png';

void main() => runApp(const AltiliApp());

class AltiliApp extends StatelessWidget {
  const AltiliApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'ALTILI GANYAN BUL',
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

class _CouponPageState extends State<CouponPage> {
  // Production Worker: TJK official programme is the source of truth.
  static const String apiBaseUrl = 'https://altili-ganyan-bul.iselbisecim.workers.dev';

  bool providerConfigured = false;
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
  String? selectedVenueId;
  bool loadingVenues = false;
  bool loadingRaces = false;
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

  DateTime raceDate = DateTime.now();

  bool get hasAllLegs => selections.every((Set<int> leg) => leg.isNotEmpty);

  int get combinations =>
      hasAllLegs ? selections.fold<int>(1, (int v, Set<int> leg) => v * leg.length) : 0;

  double get total => combinations.toDouble();

  double get budget =>
      double.tryParse(budgetController.text.replaceAll(',', '.').trim()) ?? 0;

  bool get withinBudget => budget > 0 && total <= budget;

  @override
  void initState() {
    super.initState();
    _checkProvider();
    _loadVenues();
  }

  String _isoDate(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  Future<void> _loadVenues() async {
    if (mounted) setState(() { loadingVenues = true; venuesMessage = 'TJK programı yükleniyor'; });
    try {
      final response = await http.get(
        Uri.parse('$apiBaseUrl/api/races').replace(
          queryParameters: <String, String>{'date': _isoDate(raceDate)},
        ),
      ).timeout(const Duration(seconds: 20));
      final Map<String, dynamic> data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode != 200 || data['ok'] != true) {
        throw Exception(data['message']?.toString() ?? 'TJK programı alınamadı.');
      }
      final List<dynamic> rows = data['venues'] as List<dynamic>? ?? <dynamic>[];
      if (!mounted) return;
      setState(() {
        venues = rows.map((dynamic e) => Map<String, dynamic>.from(e as Map)).toList();
        selectedVenueId = venues.isEmpty ? null : (venues.any((e) => e['id'] == selectedVenueId)
            ? selectedVenueId : venues.first['id'].toString());
        venuesMessage = venues.isEmpty ? 'Bu tarihte TJK programı bulunamadı' : '${venues.length} TJK yarış merkezi';
        loadingVenues = false;
        raceRows = <Map<String, dynamic>>[];
        for (final leg in selections) { leg.clear(); }
      });
      if (selectedVenueId != null) await _loadSelectedRaces();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        venues = <Map<String, dynamic>>[];
        selectedVenueId = null;
        raceRows = <Map<String, dynamic>>[];
        racesMessage = 'Koşu verisi alınamadı';
        for (final leg in selections) { leg.clear(); }
        venuesMessage = 'TJK programı alınamadı';
        loadingVenues = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: panelLight, content: Text('TJK programı: $error')),
      );
    }
  }

  Future<void> _loadSelectedRaces() async {
    final venueId = selectedVenueId;
    if (venueId == null) return;
    if (mounted) setState(() { loadingRaces = true; racesMessage = 'Koşular yükleniyor'; });
    try {
      final response = await http.get(Uri.parse('$apiBaseUrl/api/races').replace(
        queryParameters: <String, String>{'date': _isoDate(raceDate), 'venueId': venueId},
      )).timeout(const Duration(seconds: 25));
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode != 200 || data['ok'] != true) {
        throw Exception(data['message']?.toString() ?? 'Koşu verisi alınamadı');
      }
      final sixliRows = data['sixliRaces'] as List<dynamic>? ?? <dynamic>[];
      final rows = sixliRows
          .map((e) => Map<String, dynamic>.from(e as Map)).toList();
      if (rows.length != 6) {
        throw Exception('TJK 6\'lı ganyanın başlangıç koşusunu doğrulayamadı; yanlış ayaklar gösterilmedi.');
      }
      if (!mounted) return;
      setState(() {
        raceRows = rows;
        for (final leg in selections) { leg.clear(); }
        racesMessage = rows.isEmpty
            ? (data['message']?.toString() ?? 'Ayrıştırılabilir koşu yok')
            : '${rows.length} koşu • ${data['runnerCount'] ?? 0} at';
        loadingRaces = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        raceRows = <Map<String, dynamic>>[];
        for (final leg in selections) { leg.clear(); }
        racesMessage = 'Koşu verisi alınamadı';
        loadingRaces = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: panelLight, content: Text('TJK koşuları: $error')),
      );
    }
  }

  Future<void> _openOfficialProgram() async {
    final selected = venues.where((e) => e['id'].toString() == selectedVenueId).toList();
    if (selected.isEmpty) return;
    String officialUrl = selected.first['url']?.toString() ?? '';
    try {
      final response = await http.get(
        Uri.parse('$apiBaseUrl/api/races').replace(
          queryParameters: <String, String>{
            'date': _isoDate(raceDate),
            'venueId': selectedVenueId!,
          },
        ),
      ).timeout(const Duration(seconds: 20));
      if (response.statusCode == 200) {
        final Map<String, dynamic> data = jsonDecode(response.body) as Map<String, dynamic>;
        officialUrl = (data['programPdfUrl'] ?? data['officialUrl'] ?? officialUrl).toString();
      }
    } catch (_) {
      // Keep the official venue page as a safe fallback.
    }
    final bool opened = await launchUrl(Uri.parse(officialUrl), mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(backgroundColor: panelLight, content: Text('TJK resmi programı açılamadı.')),
      );
    }
  }

  Future<void> _checkProvider() async {
    try {
      final response = await http
          .get(Uri.parse('$apiBaseUrl/api/status'))
          .timeout(const Duration(seconds: 10));
      final Map<String, dynamic> data =
          jsonDecode(response.body) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        serverReachable = response.statusCode == 200 && data['ok'] == true;
        providerConfigured = serverReachable && data['aiConfigured'] == true;
        checkingProvider = false;
        providerMessage = providerConfigured
            ? 'Yapay zekâ bağlantısı hazır'
            : (serverReachable
                ? 'Sunucu bağlı • TJK yarış verisi henüz bağlı değil'
                : 'Sunucu yanıt vermedi');
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        providerConfigured = false;
        serverReachable = false;
        checkingProvider = false;
        providerMessage = 'Sunucuya ulaşılamıyor';
      });
    }
  }

  @override
  void dispose() {
    budgetController.dispose();
    super.dispose();
  }

  void toggleHorse(int leg, int horse) {
    setState(() {
      if (selections[leg].contains(horse)) {
        selections[leg].remove(horse);
      } else {
        selections[leg].add(horse);
        if (budget > 0 && combinations > budget) {
          selections[leg].remove(horse);
        }
      }
    });
  }

  Future<void> pickDate() async {
    final DateTime now = DateTime.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: raceDate,
      firstDate: now.subtract(const Duration(days: 30)),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked != null) {
      setState(() {
        raceDate = picked;
        raceRows = <Map<String, dynamic>>[];
        for (final leg in selections) { leg.clear(); }
      });
      _loadVenues();
    }
  }

  bool generatingCoupon = false;

  Future<void> generateCoupon() async {
    if (budget <= 0 || selectedVenueId == null || raceRows.length < 6) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Bütçe, yarış merkezi ve altı koşunun TJK verisi gerekli.')));
      return;
    }
    setState(() => generatingCoupon = true);
    try {
      final response = await http.post(
        Uri.parse('$apiBaseUrl/coupon'),
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({'date': _isoDate(raceDate), 'venueId': selectedVenueId, 'budget': budget}),
      ).timeout(const Duration(seconds: 35));
      final Map<String, dynamic> data = jsonDecode(response.body) as Map<String, dynamic>;
      if (response.statusCode != 200 || data['ok'] != true) {
        throw Exception(data['message']?.toString() ?? 'Gerçek yarış verisi çözümlenemedi.');
      }
      final List<dynamic> legs = data['legs'] as List<dynamic>;
      setState(() {
        for (var i = 0; i < 6; i++) {
          final horses = (legs[i]['horses'] as List<dynamic>)
              .map((dynamic h) => (h['number'] as num).toInt()).toSet();
          selections[i]..clear()..addAll(horses);
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: panelLight, content: Text('Kupon hazır • ${data['combinations']} kombinasyon • ${data['aiUsed'] == true ? 'Yapay zekâ analizi' : 'İstatistiksel analiz'}')),
      );
    } catch (error) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: panelLight, content: Text('Kupon oluşturulamadı: $error')),
      );
    } finally {
      if (mounted) setState(() => generatingCoupon = false);
    }
  }

  String dateLabel(DateTime d) {
    final DateTime now = DateTime.now();
    final bool isToday = d.year == now.year && d.month == now.month && d.day == now.day;
    final String base = '${d.day} ${monthsTr[d.month - 1]}';
    return isToday ? '$base (Bugün)' : base;
  }

  Widget _assetOrIcon({
    required String path,
    required IconData fallbackIcon,
    required double size,
    Color iconColor = gold,
    BoxFit fit = BoxFit.contain,
  }) {
    return Image.asset(
      path,
      width: size,
      height: size,
      fit: fit,
      errorBuilder: (_, __, ___) => Icon(fallbackIcon, size: size * 0.72, color: iconColor),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: navy,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _header(),
              const SizedBox(height: 8),
              _raceSelector(),
              const SizedBox(height: 5),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _openOfficialProgram,
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('Resmi TJK Programını Aç'),
                  style: TextButton.styleFrom(
                    foregroundColor: goldBright,
                    visualDensity: VisualDensity.compact,
                    textStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(height: 5),
              _budgetRow(),
              const SizedBox(height: 10),
              _couponCard(),
              const SizedBox(height: 10),
              _notice(),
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
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: <Color>[Color(0xFF050B12), Color(0xFF101D2B), Color(0xFF26384A)],
                ),
              ),
              child: const Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: EdgeInsets.only(right: 4),
                  child: Text('🏇', style: TextStyle(fontSize: 92)),
                ),
              ),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  colors: <Color>[
                    Color(0xF500050A),
                    Color(0xE600070D),
                    Color(0x9900070D),
                    Color(0x1000070D),
                  ],
                  stops: <double>[0, .48, .70, 1],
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
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Container(
              width: 32,
              height: 32,
              color: panelLight,
              child: _assetOrIcon(
                path: kTjkBadgeAsset,
                fallbackIcon: Icons.flag_circle,
                size: 32,
                fit: BoxFit.cover,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            flex: 4,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'TJK Yarış Programı',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: Colors.white),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: <Widget>[
                      Icon(Icons.circle, size: 7, color: providerConfigured ? green : orange),
                      const SizedBox(width: 4),
                      Text(
                        loadingVenues ? 'TJK programı yükleniyor' : venuesMessage,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: providerConfigured ? green : orange,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            flex: 4,
            child: Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 5),
              decoration: BoxDecoration(
                color: panelLight,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: borderCol),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  isExpanded: true,
                  value: selectedVenueId,
                  icon: const Icon(Icons.keyboard_arrow_down, size: 14, color: Colors.white70),
                  dropdownColor: panelLight,
                  items: venues
                      .map(
                        (Map<String, dynamic> venue) => DropdownMenuItem<String>(
                          value: venue['id'].toString(),
                          child: Row(
                            children: <Widget>[
                              const Icon(Icons.location_on_outlined, size: 12, color: Colors.white70),
                              const SizedBox(width: 2),
                              Expanded(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    venue['name'].toString(),
                                    maxLines: 1,
                                    softWrap: false,
                                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (String? v) {
                    if (v != null) {
                      setState(() {
                        selectedVenueId = v;
                        raceRows = <Map<String, dynamic>>[];
                        for (final leg in selections) { leg.clear(); }
                      });
                      _loadSelectedRaces();
                    }
                  },
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            flex: 4,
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

  Widget _budgetRow() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Padding(
          padding: EdgeInsets.only(left: 2, bottom: 6),
          child: Text(
            'Kupon Tutarı (TL)',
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
                onTap: generatingCoupon ? null : generateCoupon,
                borderRadius: BorderRadius.circular(13),
                child: Container(
                  height: 52,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(13),
                    gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[goldBright, gold, Color(0xFFE0A81E)],
                    ),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: const <Widget>[
                        Icon(Icons.auto_fix_high, color: Colors.black, size: 20),
                        SizedBox(width: 6),
                        Text(
                          'Yapay Zekâ ile\nAltılı Kupon Oluştur',
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          style: TextStyle(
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
          const Padding(
            padding: EdgeInsets.fromLTRB(3, 0, 3, 9),
            child: Row(
              children: <Widget>[
                Icon(Icons.flag, color: Colors.white, size: 20),
                SizedBox(width: 7),
                Text(
                  'Önerilen Altılı Kupon',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16.5),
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
    final List<int> selected = selections[index].toList()..sort();
    final Color badgeColor = preset.isFavorite ? green : orange;

    return InkWell(
      onTap: () => chooseHorses(index),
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
                  preset.label,
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                ),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              flex: 5,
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
            const SizedBox(width: 4),
            Container(
              width: 66,
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: badgeColor.withOpacity(0.10),
                border: Border.all(color: badgeColor, width: 1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  _legDataStatus(index),
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(fontSize: 10.5, color: badgeColor, fontWeight: FontWeight.w800),
                ),
              ),
            ),
            const SizedBox(width: 5),
            SizedBox(
              width: 90,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  _legOddsText(index),
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(fontSize: 11, color: Colors.white70, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _legDataStatus(int index) {
    if (loadingRaces) return 'Yükleniyor';
    if (index >= raceRows.length) return 'Veri yok';
    final runners = raceRows[index]['runners'] as List<dynamic>? ?? <dynamic>[];
    return runners.isEmpty ? 'Veri yok' : '${runners.length} at';
  }

  String _legOddsText(int index) {
    if (index >= raceRows.length) return 'Oran yok';
    final runners = raceRows[index]['runners'] as List<dynamic>? ?? <dynamic>[];
    final odds = runners.map((e) => (e as Map)['odds'])
        .where((e) => e is num && e > 0).cast<num>().toList();
    if (odds.isEmpty) return 'Oran yok';
    odds.sort();
    return 'En iyi ${odds.first}';
  }

  Widget _notice() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderCol, width: 1),
      ),
      child: const Row(
        children: <Widget>[
          Icon(Icons.info_outline, color: Colors.white70, size: 20),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Canlı yarış verisi ve doğrulanmış performans bilgisi gelmeden tahmin gösterilmez. Kupon önerileri kazanç garantisi vermez.',
              style: TextStyle(fontSize: 10.5, color: Colors.white70, height: 1.3),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> chooseHorses(int leg) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: panel,
      builder: (BuildContext sheetContext) => StatefulBuilder(
        builder: (BuildContext context, StateSetter refreshSheet) => Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '${leg + 1}. Ayak - At Seçimi',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: List<Widget>.generate(
                  leg < raceRows.length
                      ? (raceRows[leg]['runners'] as List<dynamic>? ?? <dynamic>[]).length
                      : 0, (int i) {
                  final runner = Map<String, dynamic>.from(
                    (raceRows[leg]['runners'] as List<dynamic>)[i] as Map,
                  );
                  final int horse = (runner['number'] as num).toInt();
                  final bool selected = selections[leg].contains(horse);
                  return FilterChip(
                    label: Text('${runner['number']}. ${runner['name'] ?? ''}'),
                    selected: selected,
                    selectedColor: gold,
                    onSelected: (_) {
                      toggleHorse(leg, horse);
                      refreshSheet(() {});
                    },
                  );
                }),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: gold, foregroundColor: Colors.black),
                  onPressed: () => Navigator.pop(sheetContext),
                  child: const Text('Tamam'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
