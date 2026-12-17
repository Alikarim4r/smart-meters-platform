import 'package:flutter_test/flutter_test.dart';
import 'package:smart_meters_core/smart_meters_core.dart';

void main() {
  const anonKey = 'publishable-test-key';
  const productionRef = 'abcdefghijklmnopqrst';

  test('missing Supabase configuration fails closed', () {
    const config = SupabaseConfig(url: '', anonKey: '');
    expect(config.validate, throwsStateError);
  });

  test('production requires an explicit Production project allowlist', () {
    const config = SupabaseConfig(
      url: 'https://abcdefghijklmnopqrst.supabase.co',
      anonKey: anonKey,
    );
    expect(() => config.validate(env: AppEnv.production), throwsStateError);
  });

  test('production rejects Smart Meters staging project', () {
    const config = SupabaseConfig(
      url: 'https://iqcxgtpcfhoapnklxdyl.supabase.co',
      anonKey: anonKey,
      productionProjectRef: productionRef,
    );
    expect(() => config.validate(env: AppEnv.production), throwsStateError);
  });

  test('production rejects uppercase Smart Meters staging host', () {
    const config = SupabaseConfig(
      url: 'https://IQCXGTPCFHOAPNKLXDYL.supabase.co',
      anonKey: anonKey,
      productionProjectRef: productionRef,
    );
    expect(() => config.validate(env: AppEnv.production), throwsStateError);
  });

  test('production rejects Daily Checklists project', () {
    const config = SupabaseConfig(
      url: 'https://xhdpyiklhouqwrtdwztn.supabase.co',
      anonKey: anonKey,
      productionProjectRef: productionRef,
    );
    expect(() => config.validate(env: AppEnv.production), throwsStateError);
  });

  test('known non-production ref cannot be allowlisted as Production', () {
    const config = SupabaseConfig(
      url: 'https://IQCXGTPCFHOAPNKLXDYL.supabase.co',
      anonKey: anonKey,
      productionProjectRef: SupabaseConfig.smartMetersStagingProjectRef,
    );
    expect(() => config.validate(env: AppEnv.production), throwsStateError);
  });

  test('staging accepts the verified Smart Meters staging project', () {
    const config = SupabaseConfig(
      url: 'https://iqcxgtpcfhoapnklxdyl.supabase.co',
      anonKey: anonKey,
    );
    expect(() => config.validate(env: AppEnv.staging), returnsNormally);
  });

  test('production accepts only the exact allowlisted project', () {
    const config = SupabaseConfig(
      url: 'https://ABCDEFGHIJKLMNOPQRST.supabase.co',
      anonKey: anonKey,
      productionProjectRef: productionRef,
    );
    expect(() => config.validate(env: AppEnv.production), returnsNormally);
  });

  test('production rejects a different configured project', () {
    const config = SupabaseConfig(
      url: 'https://qrstabcdefghijklmnop.supabase.co',
      anonKey: anonKey,
      productionProjectRef: productionRef,
    );
    expect(() => config.validate(env: AppEnv.production), throwsStateError);
  });

  test('production rejects non-canonical Supabase host', () {
    const config = SupabaseConfig(
      url: 'https://meters.example.com',
      anonKey: anonKey,
      productionProjectRef: productionRef,
    );
    expect(() => config.validate(env: AppEnv.production), throwsStateError);
  });

  group('self-hosted production allowlist', () {
    const selfHosted = 'https://meters.example.com/sb';

    test('accepts the exact allowlisted self-hosted URL', () {
      const config = SupabaseConfig(
        url: 'https://METERS.example.com/sb/',
        anonKey: anonKey,
        productionSupabaseUrl: selfHosted,
      );
      expect(() => config.validate(env: AppEnv.production), returnsNormally);
    });

    test('rejects a different host or path', () {
      for (final url in [
        'https://other.example.com/sb',
        'https://meters.example.com',
        'https://meters.example.com/sb/extra',
      ]) {
        final config = SupabaseConfig(
          url: url,
          anonKey: anonKey,
          productionSupabaseUrl: selfHosted,
        );
        expect(
          () => config.validate(env: AppEnv.production),
          throwsStateError,
          reason: url,
        );
      }
    });

    test('rejects plain HTTP, credentials, query and odd ports', () {
      for (final url in [
        'http://meters.example.com/sb',
        'https://user@meters.example.com/sb',
        'https://meters.example.com/sb?x=1',
        'https://meters.example.com:8443/sb',
      ]) {
        final config = SupabaseConfig(
          url: url,
          anonKey: anonKey,
          productionSupabaseUrl: selfHosted,
        );
        expect(
          () => config.validate(env: AppEnv.production),
          throwsStateError,
          reason: url,
        );
      }
    });

    test('cannot allowlist a hosted supabase.co project this way', () {
      const config = SupabaseConfig(
        url: 'https://abcdefghijklmnopqrst.supabase.co',
        anonKey: anonKey,
        productionSupabaseUrl: 'https://abcdefghijklmnopqrst.supabase.co',
      );
      expect(() => config.validate(env: AppEnv.production), throwsStateError);
    });

    test('an invalid allowlist value fails closed', () {
      const config = SupabaseConfig(
        url: 'http://meters.example.com/sb',
        anonKey: anonKey,
        productionSupabaseUrl: 'http://meters.example.com/sb',
      );
      expect(() => config.validate(env: AppEnv.production), throwsStateError);
    });
  });
}
