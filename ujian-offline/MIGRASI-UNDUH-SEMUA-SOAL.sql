-- ============================================================
-- MIGRASI UNDUH SEMUA SOAL (sekali unduh, semua mapel)
-- Jalankan SATU KALI di Supabase SQL Editor.
-- Tidak mengubah tabel, tidak menghapus data, tidak mengubah penilaian.
-- Hanya menambah fungsi baru: uo_ambil_semua_soal(p_nis)
-- ============================================================

CREATE OR REPLACE FUNCTION public.uo_ambil_semua_soal(p_nis text)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  s public.uo_siswa%rowtype;
  n text := trim(coalesce(p_nis, ''));
  daftar json;
BEGIN
  SELECT * INTO s FROM public.uo_siswa WHERE nis = n;
  IF NOT FOUND THEN
    RETURN json_build_object('ok', false, 'error', 'NIS tidak terdaftar. Hubungi admin.');
  END IF;

  -- Hanya mapel yang AKTIF, sesuai kelas siswa, punya soal, dan belum dikerjakan siswa ini.
  -- Kunci jawaban TIDAK dikirim. Token tidak dikirim polos, hanya sidik jarinya (SHA-256)
  -- agar HP bisa mengecek token tanpa internet.
  SELECT coalesce(json_agg(
    json_build_object(
      'konfig', json_build_object(
        'id', m.id, 'ujian', m.nama, 'kelas', m.kelas, 'durasiMenit', m.durasi,
        'tokenHash', encode(sha256(convert_to(upper(trim(m.token)), 'UTF8')), 'hex')
      ),
      'soal', (
        SELECT json_agg(json_build_object(
          'id', q.no, 't', q.t, 'o', q.o,
          'jenis', q.jenis_soal, 'bentuk', q.bentuk_soal,
          'grup', q.kode_grup_stimulus, 'bobot', q.bobot_skor
        ) ORDER BY q.no)
        FROM public.uo_soal q WHERE q.mapel_id = m.id
      )
    ) ORDER BY m.id
  ), '[]'::json)
  INTO daftar
  FROM public.uo_mapel m
  WHERE m.aktif
    AND (trim(m.kelas) = '' OR upper(trim(s.kelas)) = upper(trim(m.kelas)))
    AND EXISTS (SELECT 1 FROM public.uo_soal q WHERE q.mapel_id = m.id)
    AND NOT EXISTS (SELECT 1 FROM public.uo_hasil h WHERE h.mapel_id = m.id AND h.nis = n);

  RETURN json_build_object(
    'ok', true,
    'siswa', json_build_object('nis', s.nis, 'nama', s.nama, 'kelas', s.kelas),
    'mapel', daftar
  );
END
$function$;

GRANT EXECUTE ON FUNCTION public.uo_ambil_semua_soal(text) TO anon, authenticated;
