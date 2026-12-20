class SupabaseConfig {
  static const String url = String.fromEnvironment(
    'ROSTER_SUPABASE_URL',
    defaultValue: 'https://ahrkivleahrfvmmtujrh.supabase.co',
  );

  static const String publishableKey = String.fromEnvironment(
    'ROSTER_SUPABASE_PUBLISHABLE_KEY',
    defaultValue: 'sb_publishable_Ee1OEdKhUXoaOjQQwvbzkw_ulZ074I7',
  );
}
