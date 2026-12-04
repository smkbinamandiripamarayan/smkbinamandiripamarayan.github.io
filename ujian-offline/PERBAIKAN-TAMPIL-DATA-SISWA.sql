-- PERBAIKAN TAMPIL DATA SISWA
-- Jalankan satu kali di Supabase SQL Editor.
-- Fungsi lama hanya mengembalikan total dan jumlah per kelas.
-- Fungsi ini juga mengembalikan daftar siswa agar tampil di panel Admin.

CREATE OR REPLACE FUNCTION public.uo_admin_lihat_siswa(p_password text)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO public
AS $function$
BEGIN
  IF public.uo_peran(p_password) IS DISTINCT FROM 'admin' THEN
    RETURN json_build_object(
      'ok', false,
      'error', 'Hanya Admin yang boleh melihat data siswa.'
    );
  END IF;

  RETURN json_build_object(
    'ok', true,
    'total', (SELECT count(*) FROM public.uo_siswa),
    'kelas', coalesce((
      SELECT json_agg(json_build_object('kelas', q.kelas, 'jumlah', q.jumlah) ORDER BY q.kelas)
      FROM (
        SELECT coalesce(kelas, '') AS kelas, count(*) AS jumlah
        FROM public.uo_siswa
        GROUP BY coalesce(kelas, '')
      ) q
    ), '[]'::json),
    'siswa', coalesce((
      SELECT json_agg(
        json_build_object('nis', s.nis, 'nama', s.nama, 'kelas', s.kelas)
        ORDER BY s.kelas, s.nama
      )
      FROM public.uo_siswa s
    ), '[]'::json)
  );
END
$function$;

GRANT EXECUTE ON FUNCTION public.uo_admin_lihat_siswa(text) TO anon, authenticated;
