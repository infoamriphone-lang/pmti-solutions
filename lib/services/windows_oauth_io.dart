import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

bool get usesWindowsOAuth => Platform.isWindows;
const windowsRedirect = 'http://127.0.0.1:43891/pmti-auth';

Future<void> signInOnWindows(SupabaseClient client) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 43891);
  final callback = Completer<String>();
  callback.future.ignore();
  final subscription = server.listen((request) async {
    if (request.method != 'GET' ||
        request.uri.path != '/pmti-auth' ||
        callback.isCompleted) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    final code = request.uri.queryParameters['code'];
    final failed = request.uri.queryParameters.containsKey('error');
    if (code == null && !failed) {
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      return;
    }
    request.response
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
      ..headers.contentType = ContentType.text
      ..write('Return to PMTI Solutions to finish signing in.');
    if (code != null) {
      callback.complete(code);
    } else {
      callback.completeError(
        StateError('Google sign-in was declined or failed.'),
      );
    }
    await request.response.close();
  });
  try {
    final response = await client.auth.getOAuthSignInUrl(
      provider: OAuthProvider.google,
      redirectTo: windowsRedirect,
      queryParams: {'prompt': 'select_account'},
    );
    final launched = await launchUrl(
      Uri.parse(response.url),
      mode: LaunchMode.externalApplication,
    );
    if (!launched) throw StateError('Could not launch the sign-in browser.');
    await client.auth.exchangeCodeForSession(
      await callback.future.timeout(const Duration(minutes: 3)),
    );
  } finally {
    await subscription.cancel();
    await server.close(force: true);
  }
}
