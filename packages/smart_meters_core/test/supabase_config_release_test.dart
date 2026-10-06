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
}
