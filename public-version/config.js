// New project's public URL & publishable key ONLY. Never use a service-role key.
// enabled controls initial connection; signupEnabled separately controls the public signup UI.
// Login-only testing: server-side signup is disabled and the deployment rechecks it before publishing.
// Do not enable signup until actual two-account and email tests pass.
window.KHEZENTY_PUBLIC_CONFIG = Object.freeze({
  enabled: true,
  signupEnabled: false,
  url: 'https://ulkajxnkjtmjsqetmhlx.supabase.co',
  publishableKey: 'sb_publishable_aDPAYumU7N3JvmQ7Rb8F-A_7j8e1fhc'
});
