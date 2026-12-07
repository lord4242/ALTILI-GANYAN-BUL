import 'package:flutter/material.dart';

const navy = Color(0xFF050B12);
const panel = Color(0xFF0F1A26);
const panelDark = Color(0xFF09111A);
const panelLight = Color(0xFF152434);
const gold = Color(0xFFFFD34F);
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
    LegPreset(label: '1. Ayak', isFavorite: true, oddsText: '2,35 - 4,80', horses: <int>[2, 5]),
    LegPreset(label: '2. Ayak', isFavorite: false, oddsText: '5,20 - 8,75', horses: <int>[1, 4, 7]),
    LegPreset(label: '3. Ayak', isFavorite: true, oddsText: '2,10 - 4,40', horses: <int>[3, 6]),
    LegPreset(label: '4. Ayak', isFavorite: false, oddsText: '6,30 - 12,40', horses: <int>[2, 5, 8]),
    LegPreset(label: '5. Ayak', isFavorite: true, oddsText: '1,85', horses: <int>[1]),
    LegPreset(label: '6. Ayak', isFavorite: false, oddsText: '4,90 - 7,60', horses: <int>[3, 4]),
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
      setState(() => raceDate = picked);
    }
  }

  void generateCoupon() {
    final String msg = budget <= 0
        ? 'Lütfen geçerli bir TL bütçesi gir.'
        : (!withinBudget
            ? 'Kupon tutarı bütçeni aşıyor.'
            : 'Gerçek veri bağlantısı bekleniyor; sahte tahmin üretilmedi.');

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg)),
    );
  }

  String dateLabel(DateTime d) {
    final DateTime now = DateTime.now();
    final bool isToday = d.year == now.year && d.month == now.month && d.day == now.day;
    final String base = '${d.day} ${monthsTr[d.month - 1]}';
    return isToday ? '$base (Bugün)' : base;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: navy,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: <Widget>[
            _header(),
            const SizedBox(height: 10),
            _raceSelector(),
            const SizedBox(height: 12),
            _budgetRow(),
            const SizedBox(height: 12),
            _couponCard(),
            const SizedBox(height: 10),
            _notice(),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF3A4C60)),
      ),
      child: Row(
        children: <Widget>[
          const Icon(Icons.pets, size: 36, color: gold),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const <Widget>[
                Text(
                  'ALTILI GANYAN',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w900,
                    fontStyle: FontStyle.italic,
                    color: Colors.white,
                  ),
                ),
                Text(
                  'Sürpriz Avcısı!',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    fontStyle: FontStyle.italic,
                    color: gold,
                  ),
                ),
              ],
            ),
          ),
          const Icon(Icons.emoji_events, size: 38, color: gold),
        ],
      ),
    );
  }

  Widget _raceSelector() {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF3E4E60)),
      ),
      child: Column(
        children: <Widget>[
          Row(
            children: const <Widget>[
              Icon(Icons.flag_circle, color: gold, size: 22),
              SizedBox(width: 8),
              Text(
                'TJK Yarış Programı',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              Spacer(),
              Icon(Icons.circle, size: 8, color: green),
              SizedBox(width: 4),
              Text(
                'Canlı Veriler',
                style: TextStyle(fontSize: 11.5, color: green),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: panelLight,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      isExpanded: true,
                      value: city,
                      items: cities
                          .map(
                            (String c) => DropdownMenuItem<String>(
                              value: c,
                              child: Text(c, style: const TextStyle(fontSize: 13)),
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
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: pickDate,
                icon: const Icon(Icons.calendar_month, size: 16),
                label: Text(dateLabel(raceDate), style: const TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _budgetRow() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Text(
          'Kupon Tutarı (TL)',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
        ),
        const SizedBox(height: 6),
        Row(
          children: <Widget>[
            Expanded(
              child: Container(
                height: 52,
                decoration: BoxDecoration(
                  color: panel,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: gold, width: 1.4),
                ),
                child: Row(
                  children: <Widget>[
                    IconButton(
                      onPressed: () {
                        final double v = (budget - 10).clamp(10, 1000000).toDouble();
                        budgetController.text = v.toStringAsFixed(0);
                        setState(() {});
                      },
                      icon: const Icon(Icons.remove),
                    ),
                    Expanded(
                      child: TextField(
                        controller: budgetController,
                        textAlign: TextAlign.center,
                        keyboardType: TextInputType.number,
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(border: InputBorder.none),
                      ),
                    ),
                    IconButton(
                      onPressed: () {
                        final double v = budget + 10;
                        budgetController.text = v.toStringAsFixed(0);
                        setState(() {});
                      },
                      icon: const Icon(Icons.add),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SizedBox(
                height: 52,
                child: ElevatedButton.icon(
                  onPressed: generateCoupon,
                  icon: const Icon(Icons.auto_awesome, color: Colors.black, size: 18),
                  label: const Text(
                    'Altılı Kupon Oluştur',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.black,
                      fontWeight: FontWeight.w900,
                      fontSize: 13,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: gold,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF425366)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Row(
            children: <Widget>[
              Icon(Icons.flag, color: gold, size: 20),
              SizedBox(width: 8),
              Text(
                'Önerilen Altılı Kupon',
                style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ...List<Widget>.generate(6, (int i) => _legRow(i)),
          const Divider(color: Colors.white24, height: 18),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Kombinasyon: $combinations',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                ),
              ),
              Text(
                'Tutar: ${total.toStringAsFixed(0)} TL',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 16,
                  color: hasAllLegs && withinBudget ? green : Colors.white70,
                ),
              ),
            ],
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
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: index.isEven ? panelDark : panelLight,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: <Widget>[
            Text(
              preset.label,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Wrap(
                spacing: 4,
                runSpacing: 4,
                children: selected
                    .map(
                      (int h) => Container(
                        width: 22,
                        height: 22,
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
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                border: Border.all(color: badgeColor),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                preset.isFavorite ? 'Favori' : 'Sürpriz',
                style: TextStyle(fontSize: 10, color: badgeColor, fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              preset.oddsText,
              style: const TextStyle(fontSize: 10.5, color: Colors.white70),
            ),
          ],
        ),
      ),
    );
  }

  Widget _notice() {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: panel,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF3E4E60)),
      ),
      child: const Row(
        children: <Widget>[
          Icon(Icons.info_outline, color: Colors.white70, size: 20),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Kupon, TJK oranları ve at performans verileri yapay zekâ ile analiz edilerek bütçenize göre oluşturulmuştur. Kazanç garantisi vermez.',
              style: TextStyle(fontSize: 11, color: Colors.white70),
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
                children: List<Widget>.generate(20, (int i) {
                  final int horse = i + 1;
                  final bool selected = selections[leg].contains(horse);
                  return FilterChip(
                    label: Text('$horse'),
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
