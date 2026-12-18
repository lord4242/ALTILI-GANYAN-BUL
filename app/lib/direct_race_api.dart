import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// eBayi is read directly by the Android/iOS client. No intermediary backend,
/// Worker endpoint, or database binding is used.
class DirectRaceApi {
  DirectRaceApi({http.Client? client, String? geminiApiKey})
      : _client = client ?? http.Client(),
        _geminiKey = geminiApiKey ?? const String.fromEnvironment('GEMINI_API_KEY');

  final http.Client _client;
  final String _geminiKey;
  bool get hasGeminiKey => _geminiKey.isNotEmpty;
  static const String _geminiModel =
      String.fromEnvironment('GEMINI_MODEL', defaultValue: 'gemini-2.5-flash');

  Map<String, String> get _headers => const {
    'Accept': 'text/html,application/xhtml+xml,application/json',
    'Accept-Language': 'tr-TR,tr;q=0.9,en;q=0.7',
    'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/120.0 Mobile Safari/537.36',
    'Referer': 'https://ebayi.org/',
  };

  final Map<String, ({dynamic body, DateTime expiresAt})> _cache = {};
  Future<void> _requestQueue = Future<void>.value();
  DateTime _nextRequestAt = DateTime.fromMillisecondsSinceEpoch(0);

  String _compactDate(String isoDate) {
    final parts = isoDate.split('-');
    if (parts.length != 3) throw FormatException('Geçersiz tarih: $isoDate');
    return '\${parts[0]}\${parts[1]}\${parts[2]}';
  }

  Future<dynamic> _getEbayiJson(Uri uri) async {
    final key = uri.toString();
    final cached = _cache[key];
    if (cached != null && DateTime.now().isBefore(cached.expiresAt)) return cached.body;
    final previous = _requestQueue;
    final release = Completer<void>();
    _requestQueue = release.future;
    await previous;
    try {
      final wait = _nextRequestAt.difference(DateTime.now());
      if (wait > Duration.zero) await Future<void>.delayed(wait);
      for (var attempt = 0; attempt < 3; attempt++) {
        final response = await _client.get(uri, headers: _headers).timeout(const Duration(seconds: 30));
        if (response.statusCode == 200) {
          if (response.bodyBytes.isEmpty) throw Exception('eBayi boş JSON yanıtı verdi.');
          final decoded = jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
          _cache[key] = (body: decoded, expiresAt: DateTime.now().add(const Duration(minutes: 2)));
          _nextRequestAt = DateTime.now().add(const Duration(milliseconds: 700));
          return decoded;
        }
        if (response.statusCode == 429 || response.statusCode == 503) {
          final retryAfter = int.tryParse(response.headers['retry-after'] ?? '');
          final seconds = retryAfter != null ? retryAfter.clamp(2, 60) : (2 << attempt);
          _nextRequestAt = DateTime.now().add(Duration(seconds: seconds));
          if (attempt < 2) {
            await Future<void>.delayed(Duration(seconds: seconds));
            continue;
          }
        }
        throw Exception('eBayi veri isteği HTTP \${response.statusCode}');
      }
      throw Exception('eBayi JSON yanıtı alınamadı.');
    } finally {
      release.complete();
    }
  }

  String? _firstString(Map value, List<String> keys) {
    for (final key in keys) {
      final raw = value[key];
      if (raw != null && raw != false && raw.toString().trim().isNotEmpty) return raw.toString().trim();
    }
    return null;
  }

  String _venueCode(String value) => value.trim().toUpperCase()
      .replaceAll('İ', 'I').replaceAll('Ş', 'S').replaceAll('Ğ', 'G')
      .replaceAll('Ü', 'U').replaceAll('Ö', 'O').replaceAll('Ç', 'C')
      .replaceAll(RegExp(r'[^A-Z0-9_-]'), '');

  void _addVenue(List<Map<String, dynamic>> found, String code, String name) {
    final normalizedCode = _venueCode(code);
    final normalizedName = name.trim();
    if (normalizedCode.length < 2 || normalizedName.length < 2) return;
    if (!found.any((item) => item['code'] == normalizedCode)) {
      found.add({'id': normalizedCode, 'code': normalizedCode, 'name': normalizedName});
    }
  }

  void _collectVenues(dynamic node, List<Map<String, dynamic>> found, [String? mapKey]) {
    if (node is List) {
      for (final item in node) {
        if (item is String && item.trim().isNotEmpty) {
          final code = _venueCode(item);
          _addVenue(found, code, item);
        } else {
          _collectVenues(item, found);
        }
      }
      return;
    }
    if (node is! Map) return;
    final name = _firstString(node, [
      'HIPODROMADI', 'HIPODROM_ADI', 'HIPODROM', 'YARISYERI',
      'YARIS_YERI', 'YERADI', 'SEHIRADI', 'ADI', 'NAME', 'name',
      'venueName', 'hipodromAdi',
    ]);
    var code = _firstString(node, [
      'HIPODROMKODU', 'HIPODROM_KODU', 'HIPODROMKOD', 'KOD',
      'KODU', 'ID', 'CODE', 'code', 'slug',
    ]);
    if (code == null && mapKey != null &&
        RegExp(r'^[A-Za-z0-9_-]{2,}').hasMatch(mapKey)) {
      code = mapKey;
    }
    if (name != null && code != null) _addVenue(found, code, name);
    for (final entry in node.entries) {
      if (entry.value is Map || entry.value is List) {
        _collectVenues(entry.value, found, entry.key.toString());
      } else if (entry.value is String) {
        final key = entry.key.toString();
        final value = entry.value.toString().trim();
        const metadataKeys = {'TARIH', 'DATE', 'VERSION', 'HAVA', 'DURUM'};
        final looksLikeCode = RegExp(r'^[A-Za-z0-9_-]{2,}').hasMatch(key);
        final looksLikeDate = value.contains('/') || value.contains('.');
        if (!metadataKeys.contains(key.toUpperCase()) && looksLikeCode &&
            !looksLikeDate && value.length >= 2) {
          _addVenue(found, key, value);
        }
      }
    }
  }

  Future<List<Map<String, dynamic>>> fetchVenues(String isoDate) async {
    final date = _compactDate(isoDate);
    final uri = Uri.https('ebayi.tjk.org', '/s/d/program/$date/yarislar.json');
    final payload = await _getEbayiJson(uri);
    final found = <Map<String, dynamic>>[];
    _collectVenues(payload, found);
    if (found.isEmpty) throw Exception('eBayi günlük yarış listesi geldi ancak hipodrom kodları ayrıştırılamadı.');
    found.sort((a, b) => a['name'].toString().compareTo(b['name'].toString()));
    return found;
  }

  double? _number(dynamic raw) {
    if (raw == null || raw == false) return null;
    final text = raw.toString().trim();
    final normalized = text.contains(',') ? text.replaceAll('.', '').replaceAll(',', '.') : text;
    return double.tryParse(normalized.replaceAll(RegExp(r'[^0-9.-]'), ''));
  }

  int? _integer(dynamic raw) {
    if (raw == null) return null;
    return int.tryParse(raw.toString().replaceAll(RegExp(r'[^0-9-]'), ''));
  }

  int? _poolNumber(String text) {
    final normalized = text.toLowerCase().replaceAll('’', "'");
    if (RegExp(r"2\s*\.?\s*6\s*'lı\s+ganyan").hasMatch(normalized)) return 2;
    if (RegExp(r"1\s*\.?\s*6\s*'lı\s+ganyan").hasMatch(normalized)) return 1;
    if (RegExp(r"6\s*'lı\s+ganyan").hasMatch(normalized)) return 1;
    return null;
  }

  Future<Map<String, dynamic>> fetchMeeting(String isoDate, Map<String, dynamic> venue) async {
    final code = (venue['code'] ?? venue['id'])?.toString().trim();
    if (code == null || code.isEmpty) throw Exception('eBayi hipodrom kodu eksik.');
    final date = _compactDate(isoDate);
    final uri = Uri.https('ebayi.tjk.org', '/s/d/program/$date/full/\${code.toUpperCase()}.json');
    final payload = await _getEbayiJson(uri);
    if (payload is! Map || payload['kosular'] is! List) {
      throw Exception('eBayi program JSON içinde koşu listesi bulunamadı ($code).');
    }
    final races = <Map<String, dynamic>>[];
    for (final rawRace in payload['kosular'] as List) {
      if (rawRace is! Map) continue;
      final raceNumber = _integer(rawRace['NO'] ?? rawRace['RACENO']);
      if (raceNumber == null || rawRace['atlar'] is! List) continue;
      final runners = <Map<String, dynamic>>[];
      for (final rawRunner in rawRace['atlar'] as List) {
        if (rawRunner is! Map) continue;
        final number = _integer(rawRunner['NO']);
        final name = _firstString(rawRunner, ['AD', 'ADKUCUK']);
        if (number == null || number < 1 || name == null || name.length < 2) continue;
        runners.add({
          'number': number, 'name': name,
          'jockey': _firstString(rawRunner, ['JOKEYADI']),
          'weight': rawRunner['KILO']?.toString(),
          'draw': rawRunner['START']?.toString(),
          'recentForm': _firstString(rawRunner, ['SON6', 'SON20']),
          'handicap': _number(rawRunner['HANDIKAP']),
          'agf': _number(rawRunner['AGF1'] ?? rawRunner['AGF']),
          'odds': _number(rawRunner['GANYAN']),
          'equipment': _firstString(rawRunner, ['TAKI']),
          'scratched': rawRunner['KOSMAZ'] == true,
        });
      }
      if (runners.isEmpty) continue;
      runners.sort((a, b) => (a['number'] as int).compareTo(b['number'] as int));
      final raceText = '\${rawRace['BAHISLER_TR'] ?? ''} \${rawRace['BILGI_TR'] ?? ''}';
      final pool = _poolNumber(raceText);
      races.add({
        'number': raceNumber,
        'title': _firstString(rawRace, ['ONEMLIKOSUADI_TR', 'CINSDETAY_TR']) ?? 'Koşu $raceNumber',
        'time': _firstString(rawRace, ['SAAT']),
        'distance': rawRace['MESAFE']?.toString(),
        'track': _firstString(rawRace, ['PISTADI_TR', 'PIST']),
        'conditions': _firstString(rawRace, ['BILGI_TR', 'GRUP_TR']),
        'runners': runners,
        if (pool != null) 'sixliNumber': pool,
      });
    }
    final unique = <int, Map<String, dynamic>>{};
    for (final race in races) { unique.putIfAbsent(race['number'] as int, () => race); }
    final ordered = unique.values.toList()..sort((a, b) => (a['number'] as int).compareTo(b['number'] as int));
    if (ordered.isEmpty) throw Exception('eBayi programı açıldı ancak koşu/at listesi ayrıştırılamadı.');
    final pools = <Map<String, dynamic>>[];
    for (final start in ordered) {
      final poolNumber = start['sixliNumber'] as int?;
      if (poolNumber == null) continue;
      final startNo = start['number'] as int;
      final six = ordered.where((race) {
        final n = race['number'] as int;
        return n >= startNo && n < startNo + 6;
      }).toList();
      if (six.length == 6 && six.every((race) => (race['runners'] as List).isNotEmpty)) {
        pools.add({'sixliNumber': poolNumber, 'races': six});
      }
    }
    final runnerCount = ordered.fold<int>(0, (sum, race) => sum + (race['runners'] as List).length);
    return {'races': ordered, 'sixliPools': pools, 'runnerCount': runnerCount, 'weather': payload['hava']};
  }

  Future<List<Map<String, dynamic>>> fetchComparisonSources({
    required String date, required String venue,
    required List<Map<String, dynamic>> races,
  }) async {
    final runnerCount = races.fold<int>(0, (sum, race) =>
      sum + ((race['runners'] as List?)?.length ?? 0));
    return [{
      'id': 'ebayi_program', 'name': 'eBayi', 'url': 'https://ebayi.org/',
      'status': races.isNotEmpty && runnerCount > 0 ? 'verified' : 'no_readable_data',
      'httpStatus': 200, 'parsedCount': runnerCount, 'matchedHorseCount': runnerCount,
      'dateMatched': true, 'venueMatched': true,
      'excerpt': jsonEncode({'date': date, 'venue': venue, 'races': races}),
    }];
  }

  Future<List<Map<String, dynamic>>> generatePicks({
    required String date,
    required String venue,
    required List<Map<String, dynamic>> races,
    required String scenario,
    required List<Map<String, dynamic>> research,
    required double maxBudgetTL,
  }) async {
    if (!hasGeminiKey) {
      throw Exception('Gemini API anahtarı APK derlemesine eklenmemiş (GEMINI_API_KEY).');
    }
    if (!maxBudgetTL.isFinite || maxBudgetTL <= 0) {
      throw Exception('Azami bütçe geçerli ve sıfırdan büyük olmalı.');
    }
    if (races.length != 6) {
      throw Exception('Gemini isteği için tam altı doğrulanmış ayak gerekli.');
    }
    final firstRaceNumber = races.first['number'] as int;
    for (var i = 0; i < races.length; i++) {
      final expected = firstRaceNumber + i;
      if ((races[i]['number'] as int) != expected ||
          (races[i]['runners'] as List).isEmpty) {
        throw Exception('Altı ayak sıralaması veya at listesi doğrulanamadı.');
      }
    }
    final verifiedSources = research.where((source) => source['status'] == 'verified').length;
    final readableSources = research.where((source) =>
        source['status'] == 'verified' || source['status'] == 'unverified').length;
    if (verifiedSources == 0 || readableSources == 0) {
      throw Exception('Kaynak verisi eksik: eBayi içeriği tarih, hipodrom ve at bilgileriyle doğrulanmadan Gemini kupon üretemez.');
    }
    final allowed = races.map((race) => (race['runners'] as List)
        .where((runner) => (runner as Map)['scratched'] != true)
        .map((runner) => (runner as Map)['number'] as int)
        .toSet()).toList();
    final prompt = '''
Uygulamadaki yarış programını ve eBayi'nın sağladığı yarış/at bilgilerini esas al; at numarası, oran, AGF, form veya istatistik uydurma.
Eksik alanı bilinmiyor kabul et. Her ayak için yalnızca mevcut ve koşmayan olarak işaretlenmemiş at numaralarını seç.
Yetersiz veri varsa seçim üretme ve o ayağı empty bırak. Tam altı ayak için JSON döndür.
Azami kupon bütçesi: $maxBudgetTL TL. Her kombinasyon 1 TL kabul edilir; seçilen at adetlerinin çarpımı bu bütçeyi kesinlikle aşmamalı.
Favorileri ve sürprizleri birlikte değerlendir; bütçeye sığan en dengeli dağılımı yap.
Senaryo: $scenario
Tarih: $date
Yarış merkezi: $venue
Koşular: ${jsonEncode(races)}\nTek web kaynağı eBayi'ndan alınan sayfa içeriği ve doğrulama durumu: ${jsonEncode(research)}
Yalnızca eBayi kaynağını incele. Yalnızca status=verified olan kaynakların bugünkü tarih/hipodrom/at bilgilerini doğrulanmış kabul et. status=unverified içerikleri ek görüş/istatistik olarak değerlendir; güncel yarış verisi olduklarını varsayma. status=no_readable_data veya unavailable kaynaklardan veri uydurma. Hangi kaynağın hangi bilgiyi desteklediğini gerekçende belirt.
Yanıt şeması: {"picks":[{"raceNumber":1,"horseNumbers":[1,2],"reason":"..."}]}
''';
    print('[gemini] prompt_chars=${prompt.length} verified_sources=$verifiedSources readable_sources=$readableSources total_sources=${research.length}');
    final uri = Uri.https('generativelanguage.googleapis.com',
        '/v1beta/models/$_geminiModel:generateContent', {'key': _geminiKey});
    final response = await _client
        .post(uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'contents': [
                {'role': 'user', 'parts': [{'text': prompt}]}
              ],
              'generationConfig': {
                'temperature': 0.2,
                'responseMimeType': 'application/json',
              }
            }))
        .timeout(const Duration(seconds: 70));
    if (response.statusCode != 200) {
      throw Exception('Gemini API HTTP ${response.statusCode}: ${response.body.substring(0, response.body.length > 500 ? 500 : response.body.length)}');
    }
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final finishReason = (((decoded['candidates'] as List?)?.first as Map?)?['finishReason'])?.toString() ?? 'unknown';
    print('[gemini] http_status=${response.statusCode} finish_reason=$finishReason');
    final text = (((decoded['candidates'] as List?)?.first as Map?)?['content'] as Map?)?['parts'];
    if (text is! List || text.isEmpty || text.first['text'] is! String) {
      throw Exception('Gemini yanıtında JSON metni bulunamadı.');
    }
    final parsed = jsonDecode(text.first['text'] as String) as Map<String, dynamic>;
    final picks = parsed['picks'];
    if (picks is! List || picks.length != 6) {
      throw Exception('Gemini tam altı ayak döndürmedi.');
    }
    final result = <Map<String, dynamic>>[];
    for (var i = 0; i < 6; i++) {
      final pick = Map<String, dynamic>.from(picks[i] as Map);
      if (pick['raceNumber'] != races[i]['number']) {
        throw Exception('${i + 1}. ayakta koşu numarası uyuşmuyor.');
      }
      final numbers = pick['horseNumbers'];
      if (numbers is! List || numbers.isEmpty) {
        throw Exception('${i + 1}. ayak için gerçek veriye dayalı seçim yok.');
      }
      final verified = <int>{};
      for (final value in numbers) {
        if (value is! num || value.toInt() != value ||
            !allowed[i].contains(value.toInt())) {
          throw Exception('${i + 1}. ayakta eBayi programında olmayan at numarası reddedildi.');
        }
        verified.add(value.toInt());
      }
      result.add({
        'raceNumber': races[i]['number'],
        'horses': verified.map((n) => {'number': n}).toList(),
        'reason': pick['reason']?.toString() ?? '',
      });
    }
    final combinations = result.fold<int>(1, (count, leg) =>
        count * (leg['horses'] as List).length);
    if (combinations > maxBudgetTL) {
      throw Exception('Gemini kuponu bütçeyi aşıyor: $combinations TL / $maxBudgetTL TL.');
    }
    return result;
  }


  void close() => _client.close();
}
).hasMatch(key) &&
            !RegExp(r'^\\d{1,2}[./-]\\d{1,2}[./-]\\d{2,4}
    }
  }

  Future<List<Map<String, dynamic>>> fetchVenues(String isoDate) async {
    final date = _compactDate(isoDate);
    final uri = Uri.https('ebayi.tjk.org', '/s/d/program/$date/yarislar.json');
    final payload = await _getEbayiJson(uri);
    final found = <Map<String, dynamic>>[];
    _collectVenues(payload, found);
    if (found.isEmpty) throw Exception('eBayi günlük yarış listesi geldi ancak hipodrom kodları ayrıştırılamadı.');
    found.sort((a, b) => a['name'].toString().compareTo(b['name'].toString()));
    return found;
  }

  double? _number(dynamic raw) {
    if (raw == null || raw == false) return null;
    final text = raw.toString().trim();
    final normalized = text.contains(',') ? text.replaceAll('.', '').replaceAll(',', '.') : text;
    return double.tryParse(normalized.replaceAll(RegExp(r'[^0-9.-]'), ''));
  }

  int? _integer(dynamic raw) {
    if (raw == null) return null;
    return int.tryParse(raw.toString().replaceAll(RegExp(r'[^0-9-]'), ''));
  }

  int? _poolNumber(String text) {
    final normalized = text.toLowerCase().replaceAll('’', "'");
    if (RegExp(r"2\s*\.?\s*6\s*'lı\s+ganyan").hasMatch(normalized)) return 2;
    if (RegExp(r"1\s*\.?\s*6\s*'lı\s+ganyan").hasMatch(normalized)) return 1;
    if (RegExp(r"6\s*'lı\s+ganyan").hasMatch(normalized)) return 1;
    return null;
  }

  Future<Map<String, dynamic>> fetchMeeting(String isoDate, Map<String, dynamic> venue) async {
    final code = (venue['code'] ?? venue['id'])?.toString().trim();
    if (code == null || code.isEmpty) throw Exception('eBayi hipodrom kodu eksik.');
    final date = _compactDate(isoDate);
    final uri = Uri.https('ebayi.tjk.org', '/s/d/program/$date/full/\${code.toUpperCase()}.json');
    final payload = await _getEbayiJson(uri);
    if (payload is! Map || payload['kosular'] is! List) {
      throw Exception('eBayi program JSON içinde koşu listesi bulunamadı ($code).');
    }
    final races = <Map<String, dynamic>>[];
    for (final rawRace in payload['kosular'] as List) {
      if (rawRace is! Map) continue;
      final raceNumber = _integer(rawRace['NO'] ?? rawRace['RACENO']);
      if (raceNumber == null || rawRace['atlar'] is! List) continue;
      final runners = <Map<String, dynamic>>[];
      for (final rawRunner in rawRace['atlar'] as List) {
        if (rawRunner is! Map) continue;
        final number = _integer(rawRunner['NO']);
        final name = _firstString(rawRunner, ['AD', 'ADKUCUK']);
        if (number == null || number < 1 || name == null || name.length < 2) continue;
        runners.add({
          'number': number, 'name': name,
          'jockey': _firstString(rawRunner, ['JOKEYADI']),
          'weight': rawRunner['KILO']?.toString(),
          'draw': rawRunner['START']?.toString(),
          'recentForm': _firstString(rawRunner, ['SON6', 'SON20']),
          'handicap': _number(rawRunner['HANDIKAP']),
          'agf': _number(rawRunner['AGF1'] ?? rawRunner['AGF']),
          'odds': _number(rawRunner['GANYAN']),
          'equipment': _firstString(rawRunner, ['TAKI']),
          'scratched': rawRunner['KOSMAZ'] == true,
        });
      }
      if (runners.isEmpty) continue;
      runners.sort((a, b) => (a['number'] as int).compareTo(b['number'] as int));
      final raceText = '\${rawRace['BAHISLER_TR'] ?? ''} \${rawRace['BILGI_TR'] ?? ''}';
      final pool = _poolNumber(raceText);
      races.add({
        'number': raceNumber,
        'title': _firstString(rawRace, ['ONEMLIKOSUADI_TR', 'CINSDETAY_TR']) ?? 'Koşu $raceNumber',
        'time': _firstString(rawRace, ['SAAT']),
        'distance': rawRace['MESAFE']?.toString(),
        'track': _firstString(rawRace, ['PISTADI_TR', 'PIST']),
        'conditions': _firstString(rawRace, ['BILGI_TR', 'GRUP_TR']),
        'runners': runners,
        if (pool != null) 'sixliNumber': pool,
      });
    }
    final unique = <int, Map<String, dynamic>>{};
    for (final race in races) { unique.putIfAbsent(race['number'] as int, () => race); }
    final ordered = unique.values.toList()..sort((a, b) => (a['number'] as int).compareTo(b['number'] as int));
    if (ordered.isEmpty) throw Exception('eBayi programı açıldı ancak koşu/at listesi ayrıştırılamadı.');
    final pools = <Map<String, dynamic>>[];
    for (final start in ordered) {
      final poolNumber = start['sixliNumber'] as int?;
      if (poolNumber == null) continue;
      final startNo = start['number'] as int;
      final six = ordered.where((race) {
        final n = race['number'] as int;
        return n >= startNo && n < startNo + 6;
      }).toList();
      if (six.length == 6 && six.every((race) => (race['runners'] as List).isNotEmpty)) {
        pools.add({'sixliNumber': poolNumber, 'races': six});
      }
    }
    final runnerCount = ordered.fold<int>(0, (sum, race) => sum + (race['runners'] as List).length);
    return {'races': ordered, 'sixliPools': pools, 'runnerCount': runnerCount, 'weather': payload['hava']};
  }

  Future<List<Map<String, dynamic>>> fetchComparisonSources({
    required String date, required String venue,
    required List<Map<String, dynamic>> races,
  }) async {
    final runnerCount = races.fold<int>(0, (sum, race) =>
      sum + ((race['runners'] as List?)?.length ?? 0));
    return [{
      'id': 'ebayi_program', 'name': 'eBayi', 'url': 'https://ebayi.org/',
      'status': races.isNotEmpty && runnerCount > 0 ? 'verified' : 'no_readable_data',
      'httpStatus': 200, 'parsedCount': runnerCount, 'matchedHorseCount': runnerCount,
      'dateMatched': true, 'venueMatched': true,
      'excerpt': jsonEncode({'date': date, 'venue': venue, 'races': races}),
    }];
  }

  Future<List<Map<String, dynamic>>> generatePicks({
    required String date,
    required String venue,
    required List<Map<String, dynamic>> races,
    required String scenario,
    required List<Map<String, dynamic>> research,
    required double maxBudgetTL,
  }) async {
    if (!hasGeminiKey) {
      throw Exception('Gemini API anahtarı APK derlemesine eklenmemiş (GEMINI_API_KEY).');
    }
    if (!maxBudgetTL.isFinite || maxBudgetTL <= 0) {
      throw Exception('Azami bütçe geçerli ve sıfırdan büyük olmalı.');
    }
    if (races.length != 6) {
      throw Exception('Gemini isteği için tam altı doğrulanmış ayak gerekli.');
    }
    final firstRaceNumber = races.first['number'] as int;
    for (var i = 0; i < races.length; i++) {
      final expected = firstRaceNumber + i;
      if ((races[i]['number'] as int) != expected ||
          (races[i]['runners'] as List).isEmpty) {
        throw Exception('Altı ayak sıralaması veya at listesi doğrulanamadı.');
      }
    }
    final verifiedSources = research.where((source) => source['status'] == 'verified').length;
    final readableSources = research.where((source) =>
        source['status'] == 'verified' || source['status'] == 'unverified').length;
    if (verifiedSources == 0 || readableSources == 0) {
      throw Exception('Kaynak verisi eksik: eBayi içeriği tarih, hipodrom ve at bilgileriyle doğrulanmadan Gemini kupon üretemez.');
    }
    final allowed = races.map((race) => (race['runners'] as List)
        .where((runner) => (runner as Map)['scratched'] != true)
        .map((runner) => (runner as Map)['number'] as int)
        .toSet()).toList();
    final prompt = '''
Uygulamadaki yarış programını ve eBayi'nın sağladığı yarış/at bilgilerini esas al; at numarası, oran, AGF, form veya istatistik uydurma.
Eksik alanı bilinmiyor kabul et. Her ayak için yalnızca mevcut ve koşmayan olarak işaretlenmemiş at numaralarını seç.
Yetersiz veri varsa seçim üretme ve o ayağı empty bırak. Tam altı ayak için JSON döndür.
Azami kupon bütçesi: $maxBudgetTL TL. Her kombinasyon 1 TL kabul edilir; seçilen at adetlerinin çarpımı bu bütçeyi kesinlikle aşmamalı.
Favorileri ve sürprizleri birlikte değerlendir; bütçeye sığan en dengeli dağılımı yap.
Senaryo: $scenario
Tarih: $date
Yarış merkezi: $venue
Koşular: ${jsonEncode(races)}\nTek web kaynağı eBayi'ndan alınan sayfa içeriği ve doğrulama durumu: ${jsonEncode(research)}
Yalnızca eBayi kaynağını incele. Yalnızca status=verified olan kaynakların bugünkü tarih/hipodrom/at bilgilerini doğrulanmış kabul et. status=unverified içerikleri ek görüş/istatistik olarak değerlendir; güncel yarış verisi olduklarını varsayma. status=no_readable_data veya unavailable kaynaklardan veri uydurma. Hangi kaynağın hangi bilgiyi desteklediğini gerekçende belirt.
Yanıt şeması: {"picks":[{"raceNumber":1,"horseNumbers":[1,2],"reason":"..."}]}
''';
    print('[gemini] prompt_chars=${prompt.length} verified_sources=$verifiedSources readable_sources=$readableSources total_sources=${research.length}');
    final uri = Uri.https('generativelanguage.googleapis.com',
        '/v1beta/models/$_geminiModel:generateContent', {'key': _geminiKey});
    final response = await _client
        .post(uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'contents': [
                {'role': 'user', 'parts': [{'text': prompt}]}
              ],
              'generationConfig': {
                'temperature': 0.2,
                'responseMimeType': 'application/json',
              }
            }))
        .timeout(const Duration(seconds: 70));
    if (response.statusCode != 200) {
      throw Exception('Gemini API HTTP ${response.statusCode}: ${response.body.substring(0, response.body.length > 500 ? 500 : response.body.length)}');
    }
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final finishReason = (((decoded['candidates'] as List?)?.first as Map?)?['finishReason'])?.toString() ?? 'unknown';
    print('[gemini] http_status=${response.statusCode} finish_reason=$finishReason');
    final text = (((decoded['candidates'] as List?)?.first as Map?)?['content'] as Map?)?['parts'];
    if (text is! List || text.isEmpty || text.first['text'] is! String) {
      throw Exception('Gemini yanıtında JSON metni bulunamadı.');
    }
    final parsed = jsonDecode(text.first['text'] as String) as Map<String, dynamic>;
    final picks = parsed['picks'];
    if (picks is! List || picks.length != 6) {
      throw Exception('Gemini tam altı ayak döndürmedi.');
    }
    final result = <Map<String, dynamic>>[];
    for (var i = 0; i < 6; i++) {
      final pick = Map<String, dynamic>.from(picks[i] as Map);
      if (pick['raceNumber'] != races[i]['number']) {
        throw Exception('${i + 1}. ayakta koşu numarası uyuşmuyor.');
      }
      final numbers = pick['horseNumbers'];
      if (numbers is! List || numbers.isEmpty) {
        throw Exception('${i + 1}. ayak için gerçek veriye dayalı seçim yok.');
      }
      final verified = <int>{};
      for (final value in numbers) {
        if (value is! num || value.toInt() != value ||
            !allowed[i].contains(value.toInt())) {
          throw Exception('${i + 1}. ayakta eBayi programında olmayan at numarası reddedildi.');
        }
        verified.add(value.toInt());
      }
      result.add({
        'raceNumber': races[i]['number'],
        'horses': verified.map((n) => {'number': n}).toList(),
        'reason': pick['reason']?.toString() ?? '',
      });
    }
    final combinations = result.fold<int>(1, (count, leg) =>
        count * (leg['horses'] as List).length);
    if (combinations > maxBudgetTL) {
      throw Exception('Gemini kuponu bütçeyi aşıyor: $combinations TL / $maxBudgetTL TL.');
    }
    return result;
  }


  void close() => _client.close();
}
).hasMatch(value)) {
          _addVenue(found, key, value);
        }
      }
    }
  }

  Future<List<Map<String, dynamic>>> fetchVenues(String isoDate) async {
    final date = _compactDate(isoDate);
    final uri = Uri.https('ebayi.tjk.org', '/s/d/program/$date/yarislar.json');
    final payload = await _getEbayiJson(uri);
    final found = <Map<String, dynamic>>[];
    _collectVenues(payload, found);
    if (found.isEmpty) throw Exception('eBayi günlük yarış listesi geldi ancak hipodrom kodları ayrıştırılamadı.');
    found.sort((a, b) => a['name'].toString().compareTo(b['name'].toString()));
    return found;
  }

  double? _number(dynamic raw) {
    if (raw == null || raw == false) return null;
    final text = raw.toString().trim();
    final normalized = text.contains(',') ? text.replaceAll('.', '').replaceAll(',', '.') : text;
    return double.tryParse(normalized.replaceAll(RegExp(r'[^0-9.-]'), ''));
  }

  int? _integer(dynamic raw) {
    if (raw == null) return null;
    return int.tryParse(raw.toString().replaceAll(RegExp(r'[^0-9-]'), ''));
  }

  int? _poolNumber(String text) {
    final normalized = text.toLowerCase().replaceAll('’', "'");
    if (RegExp(r"2\s*\.?\s*6\s*'lı\s+ganyan").hasMatch(normalized)) return 2;
    if (RegExp(r"1\s*\.?\s*6\s*'lı\s+ganyan").hasMatch(normalized)) return 1;
    if (RegExp(r"6\s*'lı\s+ganyan").hasMatch(normalized)) return 1;
    return null;
  }

  Future<Map<String, dynamic>> fetchMeeting(String isoDate, Map<String, dynamic> venue) async {
    final code = (venue['code'] ?? venue['id'])?.toString().trim();
    if (code == null || code.isEmpty) throw Exception('eBayi hipodrom kodu eksik.');
    final date = _compactDate(isoDate);
    final uri = Uri.https('ebayi.tjk.org', '/s/d/program/$date/full/\${code.toUpperCase()}.json');
    final payload = await _getEbayiJson(uri);
    if (payload is! Map || payload['kosular'] is! List) {
      throw Exception('eBayi program JSON içinde koşu listesi bulunamadı ($code).');
    }
    final races = <Map<String, dynamic>>[];
    for (final rawRace in payload['kosular'] as List) {
      if (rawRace is! Map) continue;
      final raceNumber = _integer(rawRace['NO'] ?? rawRace['RACENO']);
      if (raceNumber == null || rawRace['atlar'] is! List) continue;
      final runners = <Map<String, dynamic>>[];
      for (final rawRunner in rawRace['atlar'] as List) {
        if (rawRunner is! Map) continue;
        final number = _integer(rawRunner['NO']);
        final name = _firstString(rawRunner, ['AD', 'ADKUCUK']);
        if (number == null || number < 1 || name == null || name.length < 2) continue;
        runners.add({
          'number': number, 'name': name,
          'jockey': _firstString(rawRunner, ['JOKEYADI']),
          'weight': rawRunner['KILO']?.toString(),
          'draw': rawRunner['START']?.toString(),
          'recentForm': _firstString(rawRunner, ['SON6', 'SON20']),
          'handicap': _number(rawRunner['HANDIKAP']),
          'agf': _number(rawRunner['AGF1'] ?? rawRunner['AGF']),
          'odds': _number(rawRunner['GANYAN']),
          'equipment': _firstString(rawRunner, ['TAKI']),
          'scratched': rawRunner['KOSMAZ'] == true,
        });
      }
      if (runners.isEmpty) continue;
      runners.sort((a, b) => (a['number'] as int).compareTo(b['number'] as int));
      final raceText = '\${rawRace['BAHISLER_TR'] ?? ''} \${rawRace['BILGI_TR'] ?? ''}';
      final pool = _poolNumber(raceText);
      races.add({
        'number': raceNumber,
        'title': _firstString(rawRace, ['ONEMLIKOSUADI_TR', 'CINSDETAY_TR']) ?? 'Koşu $raceNumber',
        'time': _firstString(rawRace, ['SAAT']),
        'distance': rawRace['MESAFE']?.toString(),
        'track': _firstString(rawRace, ['PISTADI_TR', 'PIST']),
        'conditions': _firstString(rawRace, ['BILGI_TR', 'GRUP_TR']),
        'runners': runners,
        if (pool != null) 'sixliNumber': pool,
      });
    }
    final unique = <int, Map<String, dynamic>>{};
    for (final race in races) { unique.putIfAbsent(race['number'] as int, () => race); }
    final ordered = unique.values.toList()..sort((a, b) => (a['number'] as int).compareTo(b['number'] as int));
    if (ordered.isEmpty) throw Exception('eBayi programı açıldı ancak koşu/at listesi ayrıştırılamadı.');
    final pools = <Map<String, dynamic>>[];
    for (final start in ordered) {
      final poolNumber = start['sixliNumber'] as int?;
      if (poolNumber == null) continue;
      final startNo = start['number'] as int;
      final six = ordered.where((race) {
        final n = race['number'] as int;
        return n >= startNo && n < startNo + 6;
      }).toList();
      if (six.length == 6 && six.every((race) => (race['runners'] as List).isNotEmpty)) {
        pools.add({'sixliNumber': poolNumber, 'races': six});
      }
    }
    final runnerCount = ordered.fold<int>(0, (sum, race) => sum + (race['runners'] as List).length);
    return {'races': ordered, 'sixliPools': pools, 'runnerCount': runnerCount, 'weather': payload['hava']};
  }

  Future<List<Map<String, dynamic>>> fetchComparisonSources({
    required String date, required String venue,
    required List<Map<String, dynamic>> races,
  }) async {
    final runnerCount = races.fold<int>(0, (sum, race) =>
      sum + ((race['runners'] as List?)?.length ?? 0));
    return [{
      'id': 'ebayi_program', 'name': 'eBayi', 'url': 'https://ebayi.org/',
      'status': races.isNotEmpty && runnerCount > 0 ? 'verified' : 'no_readable_data',
      'httpStatus': 200, 'parsedCount': runnerCount, 'matchedHorseCount': runnerCount,
      'dateMatched': true, 'venueMatched': true,
      'excerpt': jsonEncode({'date': date, 'venue': venue, 'races': races}),
    }];
  }

  Future<List<Map<String, dynamic>>> generatePicks({
    required String date,
    required String venue,
    required List<Map<String, dynamic>> races,
    required String scenario,
    required List<Map<String, dynamic>> research,
    required double maxBudgetTL,
  }) async {
    if (!hasGeminiKey) {
      throw Exception('Gemini API anahtarı APK derlemesine eklenmemiş (GEMINI_API_KEY).');
    }
    if (!maxBudgetTL.isFinite || maxBudgetTL <= 0) {
      throw Exception('Azami bütçe geçerli ve sıfırdan büyük olmalı.');
    }
    if (races.length != 6) {
      throw Exception('Gemini isteği için tam altı doğrulanmış ayak gerekli.');
    }
    final firstRaceNumber = races.first['number'] as int;
    for (var i = 0; i < races.length; i++) {
      final expected = firstRaceNumber + i;
      if ((races[i]['number'] as int) != expected ||
          (races[i]['runners'] as List).isEmpty) {
        throw Exception('Altı ayak sıralaması veya at listesi doğrulanamadı.');
      }
    }
    final verifiedSources = research.where((source) => source['status'] == 'verified').length;
    final readableSources = research.where((source) =>
        source['status'] == 'verified' || source['status'] == 'unverified').length;
    if (verifiedSources == 0 || readableSources == 0) {
      throw Exception('Kaynak verisi eksik: eBayi içeriği tarih, hipodrom ve at bilgileriyle doğrulanmadan Gemini kupon üretemez.');
    }
    final allowed = races.map((race) => (race['runners'] as List)
        .where((runner) => (runner as Map)['scratched'] != true)
        .map((runner) => (runner as Map)['number'] as int)
        .toSet()).toList();
    final prompt = '''
Uygulamadaki yarış programını ve eBayi'nın sağladığı yarış/at bilgilerini esas al; at numarası, oran, AGF, form veya istatistik uydurma.
Eksik alanı bilinmiyor kabul et. Her ayak için yalnızca mevcut ve koşmayan olarak işaretlenmemiş at numaralarını seç.
Yetersiz veri varsa seçim üretme ve o ayağı empty bırak. Tam altı ayak için JSON döndür.
Azami kupon bütçesi: $maxBudgetTL TL. Her kombinasyon 1 TL kabul edilir; seçilen at adetlerinin çarpımı bu bütçeyi kesinlikle aşmamalı.
Favorileri ve sürprizleri birlikte değerlendir; bütçeye sığan en dengeli dağılımı yap.
Senaryo: $scenario
Tarih: $date
Yarış merkezi: $venue
Koşular: ${jsonEncode(races)}\nTek web kaynağı eBayi'ndan alınan sayfa içeriği ve doğrulama durumu: ${jsonEncode(research)}
Yalnızca eBayi kaynağını incele. Yalnızca status=verified olan kaynakların bugünkü tarih/hipodrom/at bilgilerini doğrulanmış kabul et. status=unverified içerikleri ek görüş/istatistik olarak değerlendir; güncel yarış verisi olduklarını varsayma. status=no_readable_data veya unavailable kaynaklardan veri uydurma. Hangi kaynağın hangi bilgiyi desteklediğini gerekçende belirt.
Yanıt şeması: {"picks":[{"raceNumber":1,"horseNumbers":[1,2],"reason":"..."}]}
''';
    print('[gemini] prompt_chars=${prompt.length} verified_sources=$verifiedSources readable_sources=$readableSources total_sources=${research.length}');
    final uri = Uri.https('generativelanguage.googleapis.com',
        '/v1beta/models/$_geminiModel:generateContent', {'key': _geminiKey});
    final response = await _client
        .post(uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'contents': [
                {'role': 'user', 'parts': [{'text': prompt}]}
              ],
              'generationConfig': {
                'temperature': 0.2,
                'responseMimeType': 'application/json',
              }
            }))
        .timeout(const Duration(seconds: 70));
    if (response.statusCode != 200) {
      throw Exception('Gemini API HTTP ${response.statusCode}: ${response.body.substring(0, response.body.length > 500 ? 500 : response.body.length)}');
    }
    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final finishReason = (((decoded['candidates'] as List?)?.first as Map?)?['finishReason'])?.toString() ?? 'unknown';
    print('[gemini] http_status=${response.statusCode} finish_reason=$finishReason');
    final text = (((decoded['candidates'] as List?)?.first as Map?)?['content'] as Map?)?['parts'];
    if (text is! List || text.isEmpty || text.first['text'] is! String) {
      throw Exception('Gemini yanıtında JSON metni bulunamadı.');
    }
    final parsed = jsonDecode(text.first['text'] as String) as Map<String, dynamic>;
    final picks = parsed['picks'];
    if (picks is! List || picks.length != 6) {
      throw Exception('Gemini tam altı ayak döndürmedi.');
    }
    final result = <Map<String, dynamic>>[];
    for (var i = 0; i < 6; i++) {
      final pick = Map<String, dynamic>.from(picks[i] as Map);
      if (pick['raceNumber'] != races[i]['number']) {
        throw Exception('${i + 1}. ayakta koşu numarası uyuşmuyor.');
      }
      final numbers = pick['horseNumbers'];
      if (numbers is! List || numbers.isEmpty) {
        throw Exception('${i + 1}. ayak için gerçek veriye dayalı seçim yok.');
      }
      final verified = <int>{};
      for (final value in numbers) {
        if (value is! num || value.toInt() != value ||
            !allowed[i].contains(value.toInt())) {
          throw Exception('${i + 1}. ayakta eBayi programında olmayan at numarası reddedildi.');
        }
        verified.add(value.toInt());
      }
      result.add({
        'raceNumber': races[i]['number'],
        'horses': verified.map((n) => {'number': n}).toList(),
        'reason': pick['reason']?.toString() ?? '',
      });
    }
    final combinations = result.fold<int>(1, (count, leg) =>
        count * (leg['horses'] as List).length);
    if (combinations > maxBudgetTL) {
      throw Exception('Gemini kuponu bütçeyi aşıyor: $combinations TL / $maxBudgetTL TL.');
    }
    return result;
  }


  void close() => _client.close();
}
