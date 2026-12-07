import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

const navy = Color(0xFF050B12), panel = Color(0xFF101C29), gold = Color(0xFFFFD34F), green = Color(0xFF39E66B);
void main() => runApp(const AltiliApp());

class AltiliApp extends StatelessWidget {
  const AltiliApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false, title: 'ALTILI GANYAN BUL',
    theme: ThemeData(brightness: Brightness.dark, scaffoldBackgroundColor: navy, colorScheme: const ColorScheme.dark(primary: gold, surface: panel), useMaterial3: true),
    home: const CouponPage(),
  );
}

class RaceSource {
  final String name, url;
  const RaceSource(this.name, this.url);
}
const raceSources = <RaceSource>[
  RaceSource('TJK', 'https://www.tjk.org/'),
  RaceSource('Puanlı Bülten', 'https://puanlibulten.com/'),
  RaceSource('Beygir', 'https://www.beygir.com/'),
  RaceSource('Hipodrom', 'https://www.hipodrom.com/'),
  RaceSource('Altılı Ganyan', 'https://www.altiliganyan.com/'),
  RaceSource('Bilyoner At Yarışı Tahminleri', 'https://www.bilyoner.com/tjk/at-yarisi-tahminleri'),
  RaceSource('TJK Bülten', 'https://tjkbulten.com/'),
];

class CouponPage extends StatefulWidget {
  const CouponPage({super.key});
  @override
  State<CouponPage> createState() => _CouponPageState();
}
class _CouponPageState extends State<CouponPage> {
  final budgetController = TextEditingController(text: '100');
  final selections = List<Set<int>>.generate(6, (_) => <int>{});
  final cities = const ['İstanbul','Ankara','İzmir','Adana','Bursa','Şanlıurfa','Antalya','Kocaeli','Diyarbakır','Elazığ'];
  String city = 'İstanbul';
  DateTime raceDate = DateTime.now();
  String status = 'Canlı yarış verisi henüz bağlanmadı. Gerçek at ve oran verisi bağlanınca öneriler gösterilecek.';
  bool showSources = false;

  bool get hasAllLegs => selections.every((leg) => leg.isNotEmpty);
  int get combinations => hasAllLegs ? selections.fold<int>(1, (v, leg) => v * leg.length) : 0;
  double get total => combinations.toDouble();
  double get budget => double.tryParse(budgetController.text.replaceAll(',', '.')) ?? 0;
  bool get withinBudget => budget > 0 && total <= budget;

  @override
  void dispose() { budgetController.dispose(); super.dispose(); }

  void toggleHorse(int leg, int horse) {
    setState(() {
      if (selections[leg].contains(horse)) {
        selections[leg].remove(horse);
      } else {
        selections[leg].add(horse);
        if (budget > 0 && combinations > budget) {
          selections[leg].remove(horse);
          status = 'Bu seçim bütçeyi aşıyor. Bütçeyi yükselt veya at sayısını azalt.';
          return;
        }
      }
      status = 'Seçimlerin güncellendi. Kombinasyon ve tutar otomatik hesaplanıyor.';
    });
  }

  Future<void> pickDate() async {
    final picked = await showDatePicker(
      context: context, initialDate: raceDate,
      firstDate: DateTime.now().subtract(const Duration(days: 30)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      builder: (context, child) => Theme(data: ThemeData.dark().copyWith(colorScheme: const ColorScheme.dark(primary: gold, surface: panel)), child: child!),
    );
    if (picked != null) setState(() => raceDate = picked);
  }

  Future<void> openSource(RaceSource source) async {
    final uri = Uri.parse(source.url);
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Bağlantı açılamadı.')));
    }
  }

  void generateCoupon() {
    setState(() {
      if (budget <= 0) {
        status = 'Lütfen geçerli bir TL bütçesi gir.';
      } else if (!withinBudget) {
        status = 'Kupon tutarı bütçeni aşıyor. At seçimlerini azalt.';
      } else {
        status = 'Yapay zekâ tahmini için doğrulanmış canlı yarış programı, at ve oran verisi gerekiyor. Bu bağlantı henüz kurulmadığı için sahte tahmin üretmedim. Kaynakları aşağıdan açabilirsin.';
      }
    });
  }

  String dateLabel(DateTime d) => '${d.day} ${const ['Ocak','Şubat','Mart','Nisan','Mayıs','Haziran','Temmuz','Ağustos','Eylül','Ekim','Kasım','Aralık'][d.month - 1]}';

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
      _header(), const SizedBox(height: 12), _raceSelector(), const SizedBox(height: 16),
      _budgetAndGenerate(), const SizedBox(height: 18), _couponCard(), const SizedBox(height: 14),
      _notice(), const SizedBox(height: 14), _sourcesCard(),
    ])),
  );

  Widget _header() => Container(
    height: 112, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), gradient: const LinearGradient(colors: [Color(0xFF182637), Color(0xFF050A10)]), border: Border.all(color: const Color(0xFF344455))),
    child: Row(children: [
      const Text('♞', style: TextStyle(fontSize: 56, color: gold)), const SizedBox(width: 8),
      const Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('ALTILI GANYAN', maxLines: 1, style: TextStyle(fontSize: 23, fontWeight: FontWeight.w900, fontStyle: FontStyle.italic, color: Colors.white, letterSpacing: -0.8)),
        Text('Sürpriz Avcısı!', style: TextStyle(fontSize: 19, fontStyle: FontStyle.italic, color: gold, fontWeight: FontWeight.w700)),
        SizedBox(height: 7), Text('BÜTÇENE GÖRE KUPON HAZIRLA', style: TextStyle(fontSize: 9, color: Colors.white70, letterSpacing: 1.2)),
      ])),
      const Icon(Icons.emoji_events, color: gold, size: 46),
    ]),
  );

  Widget _raceSelector() => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFF465565))),
    child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 8, children: [
      const Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.flag_circle, color: gold, size: 30), SizedBox(width: 7),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('TJK Yarış Programı', style: TextStyle(fontWeight: FontWeight.bold)),
          Text('● Canlı veri bekleniyor', style: TextStyle(fontSize: 10, color: Colors.orangeAccent)),
        ]),
      ]),
      DropdownButton<String>(value: city, underline: const SizedBox(), items: cities.map((c) => DropdownMenuItem(value: c, child: Text(c, style: const TextStyle(fontSize: 13)))).toList(), onChanged: (v) { if (v != null) setState(() => city = v); }),
      OutlinedButton.icon(onPressed: pickDate, icon: const Icon(Icons.calendar_month, size: 17), label: Text(dateLabel(raceDate))),
    ]),
  );

  Widget _budgetAndGenerate() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    const Padding(padding: EdgeInsets.only(left: 8, bottom: 7), child: Text('Kupon Tutarı (TL)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16))),
    Row(children: [
      Expanded(flex: 5, child: Container(height: 54, decoration: BoxDecoration(color: panel, border: Border.all(color: gold, width: 1.5), borderRadius: BorderRadius.circular(13)), child: Row(children: [
        IconButton(onPressed: () { final v = (budget - 10).clamp(10, 1000000); budgetController.text = v.toStringAsFixed(0); setState(() {}); }, icon: const Icon(Icons.remove, color: Colors.white)),
        Expanded(child: TextField(controller: budgetController, textAlign: TextAlign.center, keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {}), decoration: const InputDecoration(border: InputBorder.none, isDense: true, contentPadding: EdgeInsets.zero))),
        IconButton(onPressed: () { final v = budget + 10; budgetController.text = v.toStringAsFixed(0); setState(() {}); }, icon: const Icon(Icons.add, color: Colors.white)),
      ]))),
      const SizedBox(width: 10),
      Expanded(flex: 6, child: SizedBox(height: 54, child: ElevatedButton.icon(
        onPressed: generateCoupon, icon: const Icon(Icons.auto_awesome, color: Colors.black),
        label: const Text('Yapay Zekâ ile\nAltılı Kupon Oluştur', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13, color: Colors.black)),
        style: ElevatedButton.styleFrom(backgroundColor: gold, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13))),
      ))),
    ]),
  ]);

  Widget _couponCard() => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(18), border: Border.all(color: const Color(0xFF536171), width: 1.3)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Padding(padding: EdgeInsets.fromLTRB(5, 3, 5, 12), child: Row(children: [
        Icon(Icons.flag, color: gold, size: 24), SizedBox(width: 9),
        Text('Önerilen Altılı Kupon', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 19)),
      ])),
      ...List.generate(6, (i) => _legRow(i)),
      const Divider(color: Colors.white54, height: 24),
      Row(children: [
        const Icon(Icons.layers, color: gold, size: 25), const SizedBox(width: 8),
        Expanded(child: Text('Kombinasyon: $combinations', style: const TextStyle(fontSize: 15))),
        Container(width: 1, height: 30, color: Colors.white54), const SizedBox(width: 10),
        const Icon(Icons.monetization_on_outlined, color: gold, size: 25), const SizedBox(width: 5),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          const Text('Kupon Tutarı', style: TextStyle(fontSize: 11, color: Colors.white70)),
          Text('${total.toStringAsFixed(0)} TL', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: hasAllLegs && withinBudget ? green : Colors.white70)),
        ]),
      ]),
      const SizedBox(height: 8),
      const Text('At seçmek veya değiştirmek için ilgili ayağa dokun. Oran ve favori analizi canlı veri bağlantısıyla doldurulacak.', style: TextStyle(color: Colors.white60, fontSize: 10)),
    ]),
  );

  Future<void> chooseHorses(int leg) async {
    await showModalBottomSheet<void>(
      context: context, isScrollControlled: true, backgroundColor: panel,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, refreshSheet) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${leg + 1}. Ayak - At Seçimi', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              const Text('At numaralarını seçmek için dokun.', style: TextStyle(color: Colors.white70, fontSize: 12)),
              const SizedBox(height: 14),
              Wrap(spacing: 8, runSpacing: 8, children: List.generate(20, (i) {
                final horse = i + 1;
                final selected = selections[leg].contains(horse);
                return FilterChip(
                  label: Text('$horse', style: TextStyle(color: selected ? Colors.black : Colors.white, fontWeight: FontWeight.bold)),
                  selected: selected, selectedColor: gold, backgroundColor: const Color(0xFF253548), showCheckmark: false,
                  onSelected: (_) { toggleHorse(leg, horse); refreshSheet(() {}); },
                );
              })),
              const SizedBox(height: 14),
              SizedBox(width: double.infinity, child: ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: gold, foregroundColor: Colors.black),
                onPressed: () => Navigator.pop(sheetContext), child: const Text('Seçimi Tamamla'),
              )),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _legRow(int index) {
    final selected = selections[index].toList()..sort();
    return InkWell(
      onTap: () => chooseHorses(index), borderRadius: BorderRadius.circular(9),
      child: Container(
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: BoxDecoration(color: index.isEven ? const Color(0xFF0A121C) : const Color(0xFF172536), borderRadius: BorderRadius.circular(9)),
        child: Row(children: [
          SizedBox(width: 61, child: Text('${index + 1}. Ayak', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold))),
          Expanded(child: selected.isEmpty
            ? const Text('At seç', style: TextStyle(fontSize: 11, color: Colors.white54))
            : Wrap(spacing: 3, children: selected.map((horse) => Container(
                width: 25, height: 25, alignment: Alignment.center,
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(5)),
                child: Text('$horse', style: const TextStyle(color: Colors.black, fontSize: 13, fontWeight: FontWeight.w900)),
              )).toList())),
          const SizedBox(width: 5),
          Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: BoxDecoration(border: Border.all(color: index.isEven ? green : Colors.orange), borderRadius: BorderRadius.circular(7)),
            child: Text(index.isEven ? 'Favori' : '☆ Sürpriz', style: TextStyle(fontSize: 9, color: index.isEven ? green : Colors.orange, fontWeight: FontWeight.bold))),
          const SizedBox(width: 7),
          const Text('Oran: —', style: TextStyle(fontSize: 10, color: Colors.white70)),
        ]),
      ),
    );
  }

  Widget _notice() => Container(
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xFF536171))),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Row(children: [Icon(Icons.info_outline, color: Colors.white70), SizedBox(width: 8), Expanded(child: Text('Veri ve tahmin durumu', style: TextStyle(fontWeight: FontWeight.bold)))]),
      const SizedBox(height: 7), Text(status, style: const TextStyle(fontSize: 12, height: 1.4, color: Colors.white70)),
      const SizedBox(height: 6), const Text('Bu uygulama kazanç garantisi vermez. Canlı veri sağlayıcısı bağlanmadan at adı, oran veya yapay zekâ tahmini uydurulmaz.', style: TextStyle(fontSize: 11, color: Colors.white54, height: 1.35)),
    ]),
  );

  Widget _sourcesCard() => Container(
    decoration: BoxDecoration(color: panel, borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xFF465565))),
    child: Column(children: [
      ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 13), leading: const Icon(Icons.language, color: gold),
        title: const Text('Yarış ve tahmin kaynakları', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
        subtitle: const Text('Sıralı kaynak bağlantıları', style: TextStyle(fontSize: 11)),
        trailing: Icon(showSources ? Icons.expand_less : Icons.expand_more),
        onTap: () => setState(() => showSources = !showSources),
      ),
      if (showSources) ...raceSources.asMap().entries.map((entry) {
        final source = entry.value;
        return ListTile(
          dense: true,
          leading: CircleAvatar(radius: 13, backgroundColor: gold, child: Text('${entry.key + 1}', style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 12))),
          title: Text(source.name, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          trailing: const Icon(Icons.open_in_new, size: 17, color: gold),
          onTap: () => openSource(source),
        );
      }),
    ]),
  );
}
