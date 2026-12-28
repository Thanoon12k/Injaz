/// Public Supabase client settings (publishable key — safe to ship in the app;
/// every table is protected by row-level security per signed-in user).
const supabaseUrl = 'https://axncazensmjdqpczvzwf.supabase.co';
const supabaseKey = 'sb_publishable_7hGIGHFa1mcWPMI8mEZKGw_-wgkkSYT';
const mediaBucket = 'fikra-media';

// The public Google Play build must use --dart-define-from-file=release/play.json.
// Existing private builds retain opt-in Google sign-in and sync.
const cloudSyncEnabled = bool.fromEnvironment('INJAZ_CLOUD_SYNC', defaultValue: true);
const privacyPolicyUrl = 'https://thanoon12k.github.io/app-privacy-policies/injaz/';
