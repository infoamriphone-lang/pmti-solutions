import 'package:supabase_flutter/supabase_flutter.dart';

bool get usesWindowsOAuth => false;

Future<void> signInOnWindows(SupabaseClient client) =>
    Future.error(UnsupportedError('Windows OAuth runs in the desktop app.'));
