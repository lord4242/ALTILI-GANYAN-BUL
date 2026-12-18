import 'dart:convert';

String apiFailureMessage(Map<String, dynamic> data, String fallback) {
  final String code = (data['errorCode'] ?? data['error'] ?? '').toString();
  if (code == 'BLOCKED_NO_D1_BINDING') {
    return 'TJK verisi sunucuda D1 veri tabanı bağlantısı olmadığı için güvenlik amacıyla kapalı. '
        'Bu geçici bir ağ hatası değil; D1 bağlantısı ve veri senkronizasyonu tamamlanana kadar '
        'program/analiz/kupon üretilemez. (BLOCKED_NO_D1_BINDING)';
  }
  return data['message']?.toString() ?? fallback;
}

String formatApiFailure(Map<String, dynamic> data, String fallback) {
  final String message = apiFailureMessage(data, fallback);
  final dynamic diagnostics = data['diagnostics'];
  if (diagnostics is! Map) return message;
  final String formatted = const JsonEncoder.withIndent('  ').convert(diagnostics);
  return '$message\nTEKNİK TEŞHİS:\n$formatted';
}
