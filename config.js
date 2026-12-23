/* =====================================================================
 * Smile Food — configuration
 * ---------------------------------------------------------------------
 * Leave both values EMPTY ("") to run the site exactly as before:
 * static menu from index.html + orders sent via WhatsApp.
 *
 * To enable online orders + the admin dashboard, fill in your Supabase
 * project details (see SETUP-GUIDE.md):
 *   SUPABASE_URL      -> Project URL,          e.g. https://abcdefgh.supabase.co
 *   SUPABASE_ANON_KEY -> "anon" / "publishable" API key
 *
 * This file is public (every visitor downloads it). The anon key is
 * designed to be public — your data is protected by database rules.
 * NEVER put the "service_role" / "secret" key in this file.
 *
 * NOTE: the public site (index.html) has these two values inlined to save
 * a blocking request on first load. If you ever change URL / key here,
 * update the matching inline SMILEFOOD_CONFIG in index.html as well.
 * The admin page (admin/index.html) still loads this file.
 * ===================================================================== */
window.SMILEFOOD_CONFIG = {
  SUPABASE_URL: "https://wktiaiowiwoiuyejqwgq.supabase.co",
  SUPABASE_ANON_KEY: "sb_publishable_GitDCispBsVKYPPIljapCg_fnEehee7"
};
