-- MIGRASI LOGIN ADMIN DENGAN USERNAME
-- Jalankan satu kali di Supabase SQL Editor.
-- Admin masuk menggunakan username: admin dan password Admin yang sudah berlaku.
-- Akun guru tetap menggunakan username dan password masing-masing.
-- Tidak mengubah password maupun data akun yang sudah tersimpan.

CREATE OR REPLACE FUNCTION public.uo_cek_login_akun(
  p_username text,
  p_password text
)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO public, extensions
AS $function$
DECLARE
  v_nama text;
  v_username text := lower(trim(coalesce(p_username, '')));
BEGIN
  IF v_username = 'admin' THEN
    IF public.uo_peran(p_password) = 'admin' THEN
      RETURN json_build_object(
        'ok', true,
        'peran', 'admin',
        'nama', 'Administrator'
      );
    END IF;
    RETURN json_build_object(
      'ok', false,
      'error', 'Username atau password Admin salah.'
    );
  END IF;

  IF v_username = '' THEN
    RETURN json_build_object(
      'ok', false,
      'error', 'Masukkan username Admin atau username akun Guru.'
    );
  END IF;

  IF v_username !~ '^[a-zA-Z0-9._-]{3,40}$' THEN
    RETURN json_build_object(
      'ok', false,
      'error', 'Format username tidak valid.'
    );
  END IF;

  SELECT a.nama
    INTO v_nama
  FROM public.uo_akun_guru a
  WHERE lower(a.username) = v_username
    AND a.aktif = true
    AND extensions.crypt(p_password, a.password_hash) = a.password_hash;

  IF NOT FOUND THEN
    RETURN json_build_object(
      'ok', false,
      'error', 'Username atau password Guru salah, atau akun belum aktif.'
    );
  END IF;

  RETURN json_build_object(
    'ok', true,
    'peran', 'guru',
    'nama', v_nama
  );
END
$function$;

GRANT EXECUTE ON FUNCTION public.uo_cek_login_akun(text, text) TO anon, authenticated;
