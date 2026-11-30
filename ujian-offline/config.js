// Isi dua nilai ini dari Supabase: Project Settings > API (Project URL dan Publishable/anon key).
// Key ini memang boleh publik. Data tetap aman karena tabel dikunci dan hanya bisa diakses lewat fungsi.
const SUPABASE_URL = "https://kvijmgvihweswlkldcvk.supabase.co";
const SUPABASE_KEY = "sb_publishable_uJYTEDJAkv4kKZLkoZip0g_dDhMygOk";

async function rpc(fn, body) {
  const h = { 'Content-Type': 'application/json', apikey: SUPABASE_KEY };
  if (SUPABASE_KEY.startsWith('eyJ')) h.Authorization = 'Bearer ' + SUPABASE_KEY;
  const r = await fetch(SUPABASE_URL.replace(/\/$/, '') + '/rest/v1/rpc/' + fn, { method: 'POST', headers: h, body: JSON.stringify(body) });
  return r.json();
}
