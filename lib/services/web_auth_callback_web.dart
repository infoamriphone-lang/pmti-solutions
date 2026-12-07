import 'package:web/web.dart';

({String? code, bool failed})? takeWebAuthCallback() {
  final url = URL(window.location.href);
  final parameters = url.searchParams;
  final code = parameters.get('code');
  final failed = parameters.has('error') || parameters.has('error_code');
  if (code == null && !failed) return null;

  for (final name in ['code', 'error', 'error_code', 'error_description']) {
    parameters.delete(name);
  }
  window.history.replaceState(window.history.state, '', url.href);
  return (code: code, failed: failed);
}
