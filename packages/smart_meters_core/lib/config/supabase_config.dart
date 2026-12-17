import 'app_env.dart';

/// Runtime Supabase configuration via \`--dart-define\`.
///
/// Example:
/// \`\`\`bash
/// flutter run \
///   --dart-define=SUPABASE_URL=https://project-ref.supabase.co \
///   --dart-define=SUPABASE_ANON_KEY=publishable-key
/// \`\`\`
class SupabaseConfig {
  const SupabaseConfig({
    required this.url,
    required this.anonKey,
    this.productionProjectRef = '',
    this.productionSupabaseUrl = '',
  });

  /// Verified non-production project refs that must never back a Production
  /// Smart Meters build, even if the release allowlist is misconfigured.
  static const smartMetersStagingProjectRef = 'iqcxgtpcfhoapnklxdyl';
  static const dailyChecklistsProjectRef = 'xhdpyiklhouqwrtdwztn';

  final String url;
  final String anonKey;

  /// Explicit Production allowlist entry. Production must match this exact
  /// Supabase project ref; an empty value fails closed.
  final String productionProjectRef;

  /// Explicit Production allowlist for a self-hosted Supabase API, for
  /// example `https://meters.example.com/sb`. When set, Production must use
  /// exactly this HTTPS base URL. It cannot name a hosted `*.supabase.co`
  /// project; those keep using [productionProjectRef].
  final String productionSupabaseUrl;

  static const SupabaseConfig fromEnvironment = SupabaseConfig(
    url: String.fromEnvironment('SUPABASE_URL'),
    anonKey: String.fromEnvironment('SUPABASE_ANON_KEY'),
    productionProjectRef: String.fromEnvironment(
      'SMART_METERS_PRODUCTION_PROJECT_REF',
    ),
    productionSupabaseUrl: String.fromEnvironment(
      'SMART_METERS_PRODUCTION_SUPABASE_URL',
    ),
  );

  bool get isConfigured => url.isNotEmpty && anonKey.isNotEmpty;

  String get _normalizedUrl => url.trim().toLowerCase();

  bool get pointsToSmartMetersStaging =>
      _normalizedUrl.contains(smartMetersStagingProjectRef);
  bool get pointsToDailyChecklists =>
      _normalizedUrl.contains(dailyChecklistsProjectRef);

  String? get _canonicalSupabaseProjectRef {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.query.isNotEmpty ||
        uri.fragment.isNotEmpty) {
      return null;
    }

    final host = uri.host.toLowerCase();
    const suffix = '.supabase.co';
    if (!host.endsWith(suffix)) return null;

    final projectRef = host.substring(0, host.length - suffix.length);
    if (projectRef.isEmpty || projectRef.contains('.')) return null;
    return projectRef;
  }

  void validate({AppEnv? env}) {
    if (!isConfigured) {
      throw StateError(
        'Supabase is not configured. Pass SUPABASE_URL and SUPABASE_ANON_KEY '
        'via --dart-define.',
      );
    }

    final effectiveEnv = env ?? AppEnv.current;
    if (!effectiveEnv.isProduction) return;

    if (productionSupabaseUrl.trim().isNotEmpty) {
      _validateSelfHostedProduction();
      return;
    }

    final expectedRef = productionProjectRef.trim().toLowerCase();
    final validRef = RegExp(r'^[a-z0-9]{20}$').hasMatch(expectedRef);
    if (!validRef) {
      throw StateError(
        'Production Smart Meters builds require a valid '
        'SMART_METERS_PRODUCTION_PROJECT_REF allowlist value.',
      );
    }

    if (expectedRef == smartMetersStagingProjectRef ||
        expectedRef == dailyChecklistsProjectRef) {
      throw StateError(
        'A known non-production Supabase project cannot be allowlisted '
        'for Production.',
      );
    }

    final actualRef = _canonicalSupabaseProjectRef;
    if (actualRef != expectedRef) {
      throw StateError(
        'Production Smart Meters builds must use the explicitly allowlisted '
        'Supabase Production project.',
      );
    }
  }

  static String? _canonicalSelfHostedUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.hasPort && uri.port != 443)) {
      return null;
    }
    final host = uri.host.toLowerCase();
    if (host == 'supabase.co' || host.endsWith('.supabase.co')) return null;
    var path = uri.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    return 'https://$host$path';
  }

  void _validateSelfHostedProduction() {
    final expected = _canonicalSelfHostedUrl(productionSupabaseUrl);
    if (expected == null) {
      throw StateError(
        'SMART_METERS_PRODUCTION_SUPABASE_URL must be an HTTPS self-hosted '
        'Supabase base URL.',
      );
    }
    if (pointsToSmartMetersStaging || pointsToDailyChecklists) {
      throw StateError(
        'Production Smart Meters builds must not use a known non-production '
        'Supabase project.',
      );
    }
    if (_canonicalSelfHostedUrl(url) != expected) {
      throw StateError(
        'Production Smart Meters builds must use the explicitly allowlisted '
        'self-hosted Supabase URL.',
      );
    }
  }
}
