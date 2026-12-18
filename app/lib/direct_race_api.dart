import 'dart:convert';

import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;

/// Direct client adapters for the official TJK programme and Gemini.
/// No Worker endpoint is used by these methods.
class DirectRaceApi {
  DirectRaceApi({http.Client? client, String? geminiApiKey})
      : _client = client ?? http.Client(),
        _geminiKey = geminiApiKey ??
            const String.fromEnvironment('GEMINI_API_KEY');

  final http.Client _client;
  final String _geminiKey;
  bool get hasGeminiKey => _geminiKey.isNotEmpty;
  static const String _dailyData =
      'https://www.tjk.org/TR/YarisSever/Info/Data/GunlukYarisProgrami';
  // Production key is supplied at build time via --dart-define=GEMINI_API_KEY.
  // Tests inject a fake key and intercept HTTP; no real Gemini request is sent.
  static const String _geminiModel =
      String.fromEnvironment('GEMINI_MODEL', defaultValue: 'gemini-2.5-flash');

  Map<String, String> get _headers => const {
        'Accept': 'text/html,application/xhtml+xml,application/pdf;q=0.9,*/*;q=0.8',
        'Accept-Language': 'tr-TR,tr;q=0.9,en;q=0.7',
        'User-Agent':
            'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120.0 Mobile Safari/537.36',
        'Referer': 'https://www.tjk.org/',
      };

  String _tjkDate(String isoDate) {
    final parts = isoDate.split('-');
    if (parts.length != 3) throw const FormatException('Tarih YYYY-AA-GG olmalı.');
    return '${parts[2]}/${parts[1]}/${parts[0]}';
  }

  Future<List<Map<String, dynamic>>> fetchVenues(String isoDate) async {
    final uri = Uri.parse(_dailyData).replace(queryParameters: {
      'QueryParameter_Tarih': _tjkDate(isoDate),
    });
    final response = await _client.get(uri, headers: _headers).timeout(
          const Duration(seconds: 30),
        );
    if (response.statusCode != 200) {
      throw Exception('TJK yarış merkezi isteği HTTP ${response.statusCode}');
    }
    final document = html_parser.parse(response.body);
    final found = <String, Map<String, dynamic>>{};
    for (final anchor in document.querySelectorAll('a[href]')) {
      final href = anchor.attributes['href'];
      if (href == null || href.isEmpty) continue;
      final target = uri.resolve(href);
      final id = target.queryParameters['SehirId']?.trim();
      final name = (target.queryParameters['SehirAdi'] ?? anchor.text).trim();
      if (id == null || id.isEmpty || name.isEmpty) continue;
      final venueUri = target.replace(queryParameters: {
        ...target.queryParameters,
        'Era': 'today',
        'QueryParameter_Tarih': _tjkDate(isoDate),
      });
      found[id] = {'id': id, 'name': name, 'url': venueUri.toString()};
    }
    if (found.isEmpty) {
      throw Exception('TJK yanıtında tarihli yarış merkezi bağlantısı bulunamadı.');
    }
    return found.values.toList();
  }

  Future<Map<String, dynamic>> fetchMeeting(
    String isoDate,
    Map<String, dynamic> venue,
  ) async {
    final rawUrl = venue['url']?.toString();
    if (rawUrl == null || rawUrl.isEmpty) {
      throw Exception('TJK yarış merkezi adresi eksik.');
    }
    final response = await _client.get(Uri.parse(rawUrl), headers: _headers).timeout(
          const Duration(seconds: 35),
        );
    if (response.statusCode != 200) {
      throw Exception('TJK koşu programı HTTP ${response.statusCode}');
    }
    final races = _parseRaces(response.body);
    if (races.isEmpty) {
      throw Exception('TJK sayfası alındı ancak koşu/at tablosu ayrıştırılamadı.');
    }
    final pools = <Map<String, dynamic>>[];
    for (final poolNumber in [1, 2]) {
      final first = poolNumber == 1 ? 1 : 7;
      final legs = races.where((r) => r['sixliNumber'] == poolNumber).toList()
        ..sort((a, b) => (a['number'] as int).compareTo(b['number'] as int));
      if (legs.length == 6 &&
          legs.asMap().entries.every((e) =>
              e.value['number'] == first + e.key &&
              (e.value['runners'] as List).isNotEmpty)) {
        pools.add({'sixliNumber': poolNumber, 'races': legs});
      }
    }
    return {
      'races': races,
      'sixliPools': pools,
      'runnerCount': races.fold<int>(
        0,
        (sum, race) => sum + (race['runners'] as List).length,
      ),
    };
  }

  List<Map<String, dynamic>> _parseRaces(String source) {
    final doc = html_parser.parse(source);
    final headings = doc.querySelectorAll('h3.race-no');
    final output = <Map<String, dynamic>>[];
    for (var index = 0; index < headings.length; index++) {
      final heading = headings[index];
      final match = RegExp(r'(\d{1,2})\s*\.?\s*koşu', caseSensitive: false)
          .firstMatch(heading.text);
      if (match == null) continue;
      final raceNumber = int.parse(match.group(1)!);
      final config = heading.parent?.querySelector('h3.race-config')?.text.trim() ?? '';
      final next = index + 1 < headings.length ? headings[index + 1] : null;
      final table = _findRaceTable(heading, next);
      if (table == null) continue;
      final sectionText = (table.parent?.text ?? table.text).trim();
      final runners = <Map<String, dynamic>>[];
      for (final row in table.querySelectorAll('tr')) {
        final values = <String, String>{};
        for (final cell in row.querySelectorAll('td')) {
          final markup = cell.outerHtml;
          final key = RegExp(r'gunluk-GunlukYarisProgrami-([A-Za-z0-9]+)')
              .firstMatch(markup)
              ?.group(1);
          if (key != null) values[key] = cell.text.trim();
        }
        final numberText = values['SiraId'] ?? '';
        final numberMatch = RegExp(r'^\s*(\d{1,2})').firstMatch(numberText);
        final name = (values['AtAdi'] ?? '').replaceAll(RegExp(r'\s*\(\d+\)\s*'), ' ').trim();
        if (numberMatch == null || name.length < 2) continue;
        final number = int.parse(numberMatch.group(1)!);
        if (number < 1 || number > 99) continue;
        double? numeric(String? value) {
          if (value == null || value.trim().isEmpty) return null;
          final m = RegExp(r'-?\d+(?:[,.]\d+)?').firstMatch(value);
          return m == null ? null : double.tryParse(m.group(0)!.replaceAll(',', '.'));
        }
        runners.add({
          'number': number,
          'name': name,
          'jockey': values['JokeAdi'],
          'weight': values['Kilo'],
          'draw': values['StartId'],
          'recentForm': values['Son6Yaris'],
          'handicap': numeric(values['Hc']),
          'agf': numeric(values['AGFORAN']),
          'odds': numeric(values['Gny']),
        });
      }
      if (runners.isEmpty) continue;
      final marker = RegExp(r"([12])\s*\.?\s*6\s*[’']?\s*l[ıi]\s*ganyan", caseSensitive: false)
          .firstMatch(sectionText);
      final hasUnnumberedMarker = RegExp(
        r"6\s*[’']?\s*l[ıi]\s*ganyan[\s\S]{0,100}?bu\s*koşudan\s*başlar",
        caseSensitive: false,
      ).hasMatch(sectionText);
      final pool = marker == null ? (hasUnnumberedMarker ? 1 : null) : int.tryParse(marker.group(1)!);
      final time = RegExp(r'\b(?:[01]?\d|2[0-3])[:.]\d{2}\b')
          .firstMatch(heading.text + ' ' + config)
          ?.group(0);
      output.add({
        'number': raceNumber,
        'title': config.isEmpty ? 'Koşu $raceNumber' : config,
        'time': time,
        'distance': RegExp(r'\b\d{3,4}\s*m\b', caseSensitive: false)
            .firstMatch(config)?.group(0),
        'surface': RegExp('çim', caseSensitive: false).hasMatch(config)
            ? 'Çim'
            : RegExp('kum', caseSensitive: false).hasMatch(config)
                ? 'Kum'
                : null,
        'sixliStart': pool != null,
        'sixliNumber': pool,
        'runners': runners,
      });
    }
    final byNumber = <int, Map<String, dynamic>>{};
    for (final race in output) {
      byNumber.putIfAbsent(race['number'] as int, () => race);
    }
    final races = byNumber.values.toList()
      ..sort((a, b) => (a['number'] as int).compareTo(b['number'] as int));
    // If TJK omits the explicit 1./2. prefix, the second unnumbered marker
    // denotes the second pool. Never infer a pool from race numbers alone.
    final starts = races.where((r) => r['sixliStart'] == true).toList();
    if (!races.any((r) => r['sixliNumber'] == 2) && starts.length >= 2) {
      starts[1]['sixliNumber'] = 2;
    }
    // A TJK sixli marker identifies the first leg. Carry that verified pool
    // identity across the following five consecutive, non-empty official races.
    for (final start in starts) {
      final pool = start['sixliNumber'] as int?;
      if (pool == null) continue;
      final first = start['number'] as int;
      for (var offset = 0; offset < 6; offset++) {
        Map<String, dynamic>? leg;
        for (final candidate in races) {
          if (candidate['number'] == first + offset) { leg = candidate; break; }
        }
        if (leg == null || (leg['runners'] as List).isEmpty) break;
        leg['sixliNumber'] = pool;
      }
    }
    return races;
  }

  dynamic _findRaceTable(dynamic heading, dynamic nextHeading) {
    var node = heading.nextElementSibling;
    var inspected = 0;
    while (node != null && node != nextHeading && inspected++ < 40) {
      if (node.localName == 'table' &&
          (node.outerHtml.contains('gunluk-GunlukYarisProgrami-AtAdi') ||
              node.querySelector('[class*="gunluk-GunlukYarisProgrami-AtAdi"]') != null)) {
        return node;
      }
      for (final candidate in node.querySelectorAll('table')) {
        if (candidate.outerHtml.contains('gunluk-GunlukYarisProgrami-AtAdi')) {
          return candidate;
        }
      }
      node = node.nextElementSibling;
    }
    return null;
  }

  static const List<Map<String, String>> comparisonSources = [
    {'id':'puanli_bulten','name':'Puanlı Bülten','url':'https://puanlibulten.com/'},
    {'id':'beygir','name':'Beygir','url':'https://www.beygir.com/'},
    {'id':'hipodrom','name':'Hipodrom','url':'https://www.hipodrom.com/'},
    {'id':'altili_ganyan','name':'Altılı Ganyan','url':'https://www.altiliganyan.com/'},
    {'id':'bilyoner','name':'Bilyoner','url':'https://www.bilyoner.com/tjk/at-yarisi-tahminleri'},
    {'id':'tjk_bulten','name':'TJK Bülten','url':'https://tjkbulten.com/'},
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
