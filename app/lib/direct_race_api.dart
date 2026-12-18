import 'dart:convert';

import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

/// The existing Worker is the sole TJK transport; Gemini calls remain injectable.
class DirectRaceApi {
  DirectRaceApi({http.Client? client, String? geminiApiKey, String workerBaseUrl = defaultWorkerBaseUrl})
      : _client = client ?? http.Client(),
        _geminiKey = geminiApiKey ??
            const String.fromEnvironment('GEMINI_API_KEY'),
        _workerBaseUrl = workerBaseUrl;

  static const String defaultWorkerBaseUrl =
      'https://altili-ganyan-bul.iselbisecim.workers.dev';
  final String _workerBaseUrl;
  Uri _workerRacesUri(String date, [String? venueId]) =>
      Uri.parse('$_workerBaseUrl/api/races').replace(queryParameters: {
        'date': date,
        if (venueId != null) 'venueId': venueId,
      });

  final http.Client _client;
  final String _geminiKey;
  bool get hasGeminiKey => _geminiKey.isNotEmpty;
  // Production Gemini key is supplied separately at build/runtime.
  // Tests inject a fake key and intercept HTTP; no real Gemini request is sent.
  static const String _geminiModel =
      String.fromEnvironment('GEMINI_MODEL', defaultValue: 'gemini-2.5-flash');

  Map<String, String> get _headers => const {
        'Accept': 'application/json',
        'Accept-Language': 'tr-TR,tr;q=0.9,en;q=0.7',
      };

  Map<String, dynamic> _decodeWorkerResponse(http.Response response, String operation) {
    if (response.statusCode != 200) {
      String detail = 'HTTP ${response.statusCode}';
      try {
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        detail = body['message']?.toString() ?? body['error']?.toString() ?? detail;
      } catch (_) { /* Keep the bounded HTTP status detail. */ }
      throw Exception('Worker üzerinden TJK $operation alınamadı: $detail');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic> || decoded['ok'] != true) {
      throw Exception('Worker TJK $operation yanıtı doğrulanamadı.');
    }
    return decoded;
  }

  Future<List<Map<String, dynamic>>> fetchVenues(String isoDate) async {
    final response = await _client.get(_workerRacesUri(isoDate), headers: _headers)
        .timeout(const Duration(seconds: 35));
    final payload = _decodeWorkerResponse(response, 'yarış merkezi');
    final rows = payload['venues'];
    if (rows is! List || rows.isEmpty) {
      throw Exception('Worker yanıtında TJK yarış merkezi bulunamadı.');
    }
    return rows.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList();
  }

  Future<Map<String, dynamic>> fetchMeeting(
    String isoDate,
    Map<String, dynamic> venue,
  ) async {
    final venueId = venue['id']?.toString();
    if (venueId == null || venueId.isEmpty) {
      throw Exception('TJK yarış merkezi kimliği eksik.');
    }
    final response = await _client.get(_workerRacesUri(isoDate, venueId), headers: _headers)
        .timeout(const Duration(seconds: 60));
    final payload = _decodeWorkerResponse(response, 'koşu programı');
    final racesRaw = payload['races'];
    if (racesRaw is! List || racesRaw.isEmpty) {
      throw Exception('Worker TJK programında doğrulanmış koşu/at listesi bulunamadı.');
    }
    final races = racesRaw.whereType<Map>()
        .map((race) => Map<String, dynamic>.from(race))
        .toList();
    if (races.any((race) => race['runners'] is! List || (race['runners'] as List).isEmpty)) {
      throw Exception('Worker TJK programında at listesi eksik; veri kullanılmadı.');
    }
    final poolsRaw = payload['sixliPools'];
    final pools = poolsRaw is List
        ? poolsRaw.whereType<Map>().map((pool) => Map<String, dynamic>.from(pool)).toList()
        : <Map<String, dynamic>>[];
    return {
      'races': races,
      'sixliPools': pools,
      'runnerCount': payload['runnerCount'] ?? races.fold<int>(
        0, (sum, race) => sum + (race['runners'] as List).length,
      ),
    };
  }

  static const List<Map<String, String>> comparisonSources = [
    {'id':'fanatik_hipodrom','name':'Fanatik Hipodrom','url':'https://www.fanatik.com.tr/at-yarisi'},
    {'id':'puanli_altili_bulten','name':'Puanlı Altılı Bülten','url':'https://bayganyan.com/puanli-bulten'},
    {'id':'ebayi','name':'eBayi','url':'https://ebayi.org/'},
    {'id':'istinye_ganyan','name':'İstinye Ganyan','url':'https://istinyeganyan.com/ganyan/tahminler/'},
    {'id':'altili_ganyan','name':'Altılı Ganyan','url':'https://www.altiliganyan.com/'},
    {'id':'hipodrom_hazir_kuponlar','name':'Hipodrom Hazır Kuponlar','url':'https://www.hipodrom.com/'},
  ];

  Future<List<Map<String, dynamic>>> fetchComparisonSources({
    required String date,
    required String venue,
    required List<Map<String, dynamic>> races,
  }) async {
    final parts = date.split('-');
    final dateText = '${parts[2]}.${parts[1]}.${parts[0]}';
    final names = races.expand((race) => (race['runners'] as List)
        .map((runner) => (runner as Map)['name'].toString())).toSet();
    return Future.wait(comparisonSources.map((source) async {
      try {
        final response = await _client.get(Uri.parse(source['url']!), headers: _headers)
            .timeout(const Duration(seconds: 9));
        if (response.statusCode != 200) {
          return {...source, 'status':'unavailable', 'error':'HTTP ${response.statusCode}'};
        }
        final text = html_parser.parse(response.body).body?.text ?? '';
        final normalized = text.toLowerCase();
        final matched = names.where((name) => normalized.contains(name.toLowerCase())).length;
        final verified = text.contains(dateText) &&
            normalized.contains(venue.toLowerCase()) && matched >= 2;
        return {
          ...source,
          'status': verified ? 'read' : 'stale_or_unmatched',
          'matchedHorseCount': matched,
          'excerpt': verified ? text.substring(0, text.length > 3500 ? 3500 : text.length) : '',
          if (!verified) 'error':'Aynı sayfada tarih, hipodrom ve en az iki TJK atı eşleşmedi.',
        };
      } catch (error) {
        return {...source, 'status':'unavailable', 'error':error.toString()};
      }
    }));
  }

  Future<List<Map<String, dynamic>>> generatePicks({
    required String date,
    required String venue,
    required List<Map<String, dynamic>> races,
    required String scenario,
    required List<Map<String, dynamic>> research,
  }) async {
    if (!hasGeminiKey) {
      throw Exception('Gemini API anahtarı APK derlemesine eklenmemiş (GEMINI_API_KEY).');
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
    final allowed = races.map((race) => (race['runners'] as List)
        .map((runner) => (runner as Map)['number'] as int)
        .toSet()).toList();
    final prompt = '''
Yalnızca verilen resmi TJK at listesini kullan. At numarası, oran, AGF, form veya istatistik uydurma.
Eksik alanı bilinmiyor kabul et. Her ayak için yalnızca mevcut at numaralarını seç.
Yetersiz veri varsa seçim üretme ve o ayağı empty bırak. Tam altı ayak için JSON döndür.
Senaryo: $scenario
Tarih: $date
Yarış merkezi: $venue
Koşular: ${jsonEncode(races)}\nAltı bağımsız karşılaştırma kaynağından aynı tarih, hipodrom ve en az iki at adıyla doğrulanmış kayıtlar: ${jsonEncode(research)}
Yanıt şeması: {"picks":[{"raceNumber":1,"horseNumbers":[1,2],"reason":"..."}]}
''';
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
          throw Exception('${i + 1}. ayakta TJK listesinde olmayan at numarası reddedildi.');
        }
        verified.add(value.toInt());
      }
      result.add({
        'raceNumber': races[i]['number'],
        'horses': verified.map((n) => {'number': n}).toList(),
        'reason': pick['reason']?.toString() ?? '',
      });
    }
    return result;
  }

  void close() => _client.close();
}
