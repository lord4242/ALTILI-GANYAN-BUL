import 'package:flutter/material.dart';

const navy = Color(0xFF050B12);
const panel = Color(0xFF0F1A26);
const panelDark = Color(0xFF09111A);
const panelLight = Color(0xFF152434);
const gold = Color(0xFFFFD34F);
const goldBright = Color(0xFFFFE07D);
const green = Color(0xFF39E66B);
const orange = Color(0xFFFF9F2E);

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
  final Set<int> horses;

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
  final TextEditingController budgetController = TextEditingController(text: '100');

  final List<Set<int>> selections = <Set<int>>[
    <int>{2, 5},
    <int>{1, 4, 7},
    <int>{3, 6},
    <int>{2, 5, 8},
    <int>{1},
    <int>{3, 4},
  ];

  final List<LegPreset> legPresets = const <LegPreset>[
    LegPreset(label: '1. Ayak', isFavorite: true, oddsText: 'Oran: 2,35 - 4,80', horses: <int>{2, 5}),
    LegPreset(label: '2. Ayak', isFavorite: false, oddsText: 'Oran: 5,20 - 8,75', horses: <int>{1, 4, 7}),
    LegPreset(label: '3. Ayak', isFavorite: true, oddsText: 'Oran: 2,10 - 4,40', horses: <int>{3, 6}),
    LegPreset(label: '4. Ayak', isFavorite: false, oddsText: 'Oran: 6,30 - 12,40', horses: <int>{2, 5, 8}),
    LegPreset(label: '5. Ayak', isFavorite: true, oddsText: 'Oran: 1,85', horses: <int>{1}),
    LegPreset(label: '6. Ayak', isFavorite: false, oddsText: 'Oran: 4,90 - 7,60', horses: <int>{3, 4}),
  ];

  final List<String> cities = const <String>[
    'İstanbul',
    'Ankara',
    'İzmir',
    'Adana',
    'Bursa',
    'Şanlıurfa',
    'Antalya',
    'Kocaeli',
    'Diyarbakır',
    'Elazığ',
  ];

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

  String city = 'İstanbul';
  DateTime raceDate = DateTime.now();
  String status = 'Canlı yarış verisi henüz bağlanmadı.';

  bool get hasAllLegs => selections.every((Set<int> leg) => leg.isNotEmpty);

  int get combinations =>
      hasAllLegs ? selections.fold<int>(1, (int v, Set<int> leg) => v * leg.length) : 0;

  double get total => combinations.toDouble();

  double get budget =>
      double.tryParse(budgetController.text.replaceAll(',', '.').trim()) ?? 0;

  bool get withinBudget => budget > 0 && total <= budget;

  @override
  void dispose() {
    budgetController.dispose();
    super.dispose();
  }

  void toggleHorse(int leg, int horse) {
    setState(() {
      if (selections[leg].contains(horse)) {
        selections[leg].remove(horse);
        status = '${leg + 1}. ayaktan$horse numaralı at çıkarıldı.';
      } else {
        selections[leg].add(horse);
        if (budget > 0 && combinations > budget) {
          selections[leg].remove(horse);
          status = 'Bu seçim bütçeyi aşıyor. Bütçeyi yükselt veya at sayısını azalt.';
          return;
        }
        status = '${leg + 1}. ayağa $horse numaralı at eklendi.';
      }
    });
  }

  Future<void> pickDate() async {
    final DateTime now = DateTime.now();
    final DateTime initial = raceDate.isBefore(now.subtract(const Duration(days: 30))) ||
            raceDate.isAfter(now.add(const Duration(days: 365)))
        ? now
        : raceDate;

    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: now.subtract(const Duration(days: 30)),
      lastDate: now.add(const Duration(days: 365)),
      builder: (BuildContext context, Widget? child) => Theme(
        data: ThemeData.dark().copyWith(
          colorScheme: const ColorScheme.dark(
            primary: gold,
            onPrimary: Colors.black,
            surface: panel,
          ),
        ),
        child: child!,
      ),
    );

    if (picked != null) {
      setState(() => raceDate = picked);
    }
  }

  void generateCoupon() {
    setState(() {
      if (budget <= 0) {
        status = 'Lütfen geçerli bir TL bütçesi gir.';
      } else if (!withinBudget) {
        status = 'Kupon tutarı bütçeni aşıyor. At seçimlerini azalt veya bütçeyi artır.';
      } else {
        status = 'Kupon kombinasyonu (${combinations.toString()}) bütçene uygun (${total.toStringAsFixed(0)} TL).';
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: panelLight,
        content: Text(
          status,
          style: const TextStyle(color: Colors.white, fontSize: 12),
        ),
      ),
    );
  }

  String dateLabel(DateTime d) {
    final DateTime now = DateTime.now();
    final bool isToday = d.year == now.year && d.month == now.month && d.day == now.day;
    final String base = '${d.day}${monthsTr[d.month - 1]}';
    return isToday ? '$base (Bugün)' : base;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: navy,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
          children: <Widget>[
            _header(),
            const SizedBox(height: 10),
            _raceSelector(),
            const SizedBox(height: 12),
            _budgetAndGenerate(),
            const SizedBox(height: 14),
            _couponCard(),
            const SizedBox(height: 12),
            _notice(),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    return Container(
      height: 122,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Color(0xFF1A2B3E),
            Color(0xFF0A131E),
            Color(0xFF050A10),
          ],
        ),
        border: Border.all(color: const Color(0xFF3A4C60), width: 1.2),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 12,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              color: const Color(0xFF142130),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF475A70)),
            ),
            child: const Icon(Icons.pets, size: 36, color: gold),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'ALTILI GANYAN',
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.fade,
                  style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w900,
                    fontStyle: FontStyle.italic,
                    color: Colors.white,
                    letterSpacing: -0.6,
                    height: 1.05,
                  ),
                ),
                SizedBox(height: 2),
                Text(
                  'Sürpriz Avcısı!',
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 19,
                    fontStyle: FontStyle.italic,
                    color: gold,
                    fontWeight: FontWeight.w700,
                    height: 1.1,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Container(
            width: 96,
            height: 98,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[
                  Color(0xFF2B3E54),
                  Color(0xFF101B27),
                ],
              ),
              border: Border.all(color: const Color(0xFF465A70)),
            ),
            child: const Stack(
              alignment: Alignment.center,
              children: <Widget>[
                Icon(Icons.emoji_events, size: 54, color: gold),
                Positioned(
                  bottom: 8,
                  child: Text(
                    'TJK • ANALİZ',
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      color: Colors.white70,
                      letterSpacing: 0.8,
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

  Widget _raceSelector() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF3E4E60), width: 1.1),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: panelLight,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFF52667D)),
            ),
            child: const Icon(Icons.flag_circle, color: gold, size: 24),
          ),
          const SizedBox(width: 8),
          const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                'TJK Yarış Programı',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 12.5,
                  color: Colors.white,
                ),
              ),
              SizedBox(height: 2),
              Row(
                children: <Widget>[
                  Icon(Icons.circle, size: 7, color: green),
                  SizedBox(width: 4),
                  Text(
                    'Canlı Veriler',
                    style: TextStyle(
                      fontSize: 11,
                      color: green,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: panelLight,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF4B5E73)),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  isExpanded: true,
                  value: city,
                  icon: const Icon(Icons.location_on, size: 15, color: Colors.white70),
                  dropdownColor: panelLight,
                  items: cities
                      .map(
                        (String c) => DropdownMenuItem<String>(
                          value: c,
                          child: Text(
                            c,
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (String? v) {
                    if (v != null) setState(() => city = v);
                  },
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          InkWell(
            onTap: pickDate,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: panelLight,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF4B5E73)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Icon(Icons.calendar_month, size: 14, color: Colors.white70),
                  const SizedBox(width: 5),
                  Text(
                    dateLabel(raceDate),
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(width: 3),
                  const Icon(Icons.keyboard_arrow_down, size: 15, color: Colors.white70),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _budgetAndGenerate() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Padding(
          padding: EdgeInsets.only(left: 4, bottom: 7),
          child: Text(
            'Kupon Tutarı (TL)',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: Colors.white),
          ),
        ),
        Row(
          children: <Widget>[
            Expanded(
              flex: 5,
              child: Container(
                height: 56,
                decoration: BoxDecoration(
                  color: panel,
                  border: Border.all(color: gold, width: 1.5),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: <Widget>[
                    IconButton(
                      onPressed: () {
                        final double v = (budget - 10).clamp(10, 1000000).toDouble();
                        budgetController.text = v.toStringAsFixed(0);
                        setState(() {});
                      },
                      icon: const Icon(Icons.remove, color: Colors.white, size: 20),
                    ),
                    Expanded(
                      child: TextField(
                        controller: budgetController,
                        textAlign: TextAlign.center,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          isDense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
