// New project's public URL & publishable key ONLY. Never use a service-role key.
// enabled controls initial connection; signupEnabled separately controls the public signup UI.
// Keep both false in the deployed preview. For a login-only test, first disable server-side signup in Supabase; then deploy enabled:true, signupEnabled:false.
// Do not enable signup until actual two-account and email tests pass.
window.KHEZENTY_PUBLIC_CONFIG = Object.freeze({
  enabled: false,
  signupEnabled: false,
  url: 'https://ulkajxnkjtmjsqetmhlx.supabase.co',
  publishableKey: 'sb_publishable_aDPAYumU7N3JvmQ7Rb8F-A_7j8e1fhc'
});
