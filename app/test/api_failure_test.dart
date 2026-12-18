import 'package:flutter_test/flutter_test.dart';
import 'package:altili_ganyan_bul/api_failure.dart';

void main() {
  group('API failure presentation', () {
    test('formats D1 diagnostics with real line breaks and readable JSON', () {
      final result = formatApiFailure({
        'errorCode': 'BLOCKED_NO_D1_BINDING',
        'diagnostics': {
          'status': 'BLOCKED_NO_D1_BINDING',
          'cacheHit': false,
          'attempts': <dynamic>[],
          'd1BindingConfigured': false,
        },
      }, 'fallback');

      expect(result, contains('\nTEKNİK TEŞHİS:\n{'));
      expect(result, isNot(contains(r'\nTEKNİK TEŞHİS:\n')));
      expect(result, contains('\n  "status":'));
      expect(result, contains('"d1BindingConfigured": false'));
    });

    test('keeps BLOCKED_NO_D1_BINDING distinct from transient HTTP 503', () {
      final blocked = apiFailureMessage({
        'errorCode': 'BLOCKED_NO_D1_BINDING',
        'message': 'HTTP 503',
      }, 'fallback');
      final transient = apiFailureMessage({
        'errorCode': 'UPSTREAM_UNAVAILABLE',
        'message': 'Geçici HTTP 503 hatası',
      }, 'fallback');

      expect(blocked, contains('BLOCKED_NO_D1_BINDING'));
      expect(blocked, contains('geçici bir ağ hatası değil'));
      expect(transient, 'Geçici HTTP 503 hatası');
      expect(transient, isNot(contains('BLOCKED_NO_D1_BINDING')));
    });
  });
}
