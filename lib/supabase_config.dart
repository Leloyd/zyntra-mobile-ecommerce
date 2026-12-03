import 'package:supabase_flutter/supabase_flutter.dart';

class ZyntraSupabaseConfig {
  const ZyntraSupabaseConfig._();

  static const String projectUrl = String.fromEnvironment('SUPABASE_URL');
  static const String anonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  static const String websiteUrl = String.fromEnvironment('WEBSITE_URL');
  static const String authCallbackScheme = String.fromEnvironment('AUTH_CALLBACK_SCHEME', defaultValue: 'com.example.zyntra');
  static const String authCallbackHost = String.fromEnvironment('AUTH_CALLBACK_HOST', defaultValue: 'login-callback');

  static bool get isConfigured => projectUrl.isNotEmpty && anonKey.isNotEmpty;

  static String? get normalizedWebsiteUrl {
    final trimmed = websiteUrl.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    return trimmed.endsWith('/') ? trimmed.substring(0, trimmed.length - 1) : trimmed;
  }

  static String get passwordResetRedirectUrl => '$authCallbackScheme://$authCallbackHost/recovery';

  static String get missingConfigurationMessage =>
      'Supabase Auth is not configured yet. Run the app with SUPABASE_URL and SUPABASE_ANON_KEY using --dart-define.';

  static Future<void> initialize() async {
    if (!isConfigured) {
      return;
    }

    await Supabase.initialize(
      url: projectUrl,
      anonKey: anonKey,
    );
  }
}
