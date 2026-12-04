-- ============================================================
-- MIGRASI TEMPLATE SOAL CBT SMK BINA MANDIRI
-- Mendukung: PG_Sederhana, PG_Kompleks_MCMA, PG_Kategori
-- Jalankan SATU KALI di Supabase SQL Editor sebelum mengunggah soal baru.
-- Tidak menghapus data soal/hasil yang sudah ada.
-- ============================================================

ALTER TABLE public.uo_soal
  ADD COLUMN IF NOT EXISTS jenis_soal text NOT NULL DEFAULT 'Tunggal',
  ADD COLUMN IF NOT EXISTS bentuk_soal text NOT NULL DEFAULT 'PG_Sederhana',
  ADD COLUMN IF NOT EXISTS kode_grup_stimulus text,
  ADD COLUMN IF NOT EXISTS bobot_skor numeric(8,2) NOT NULL DEFAULT 1;

-- Fungsi simpan soal: menyimpan semua metadata dan format kunci jawaban.
CREATE OR REPLACE FUNCTION public.uo_simpan_soal(
  p_password text,
  p_mapel_id integer,
  p_soal jsonb
)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF uo_peran(p_password) IS NULL THEN
    RETURN json_build_object('ok', false, 'error', 'Password salah.');
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.uo_mapel WHERE id = p_mapel_id) THEN
    RETURN json_build_object('ok', false, 'error', 'Mata pelajaran tidak ditemukan.');
  END IF;

  IF jsonb_typeof(p_soal) IS DISTINCT FROM 'array' OR jsonb_array_length(p_soal) = 0 THEN
    RETURN json_build_object('ok', false, 'error', 'Daftar soal kosong atau format tidak valid.');
  END IF;

  DELETE FROM public.uo_soal WHERE mapel_id = p_mapel_id;

  INSERT INTO public.uo_soal
    (mapel_id, no, t, o, kunci, jenis_soal, bentuk_soal, kode_grup_stimulus, bobot_skor)
  SELECT
    p_mapel_id,
    (x->>'id')::integer,
    x->>'t',
    COALESCE(x->'o', '[]'::jsonb),
    upper(trim(x->>'kunci')),
    COALESCE(NULLIF(x->>'jenis_soal',''), 'Tunggal'),
    COALESCE(NULLIF(x->>'bentuk_soal',''), 'PG_Sederhana'),
    NULLIF(x->>'kode_grup_stimulus',''),
    GREATEST(COALESCE(NULLIF(x->>'bobot_skor','')::numeric, 1), 0.01)
  FROM jsonb_array_elements(p_soal) AS x;

  RETURN json_build_object('ok', true, 'jumlah', jsonb_array_length(p_soal));
END
$function$;

-- Pengambilan soal: kirim metadata tipe soal, tetapi JANGAN kirim kunci jawaban.
CREATE OR REPLACE FUNCTION public.uo_ambil_soal(
  p_mapel_id integer,
  p_token text,
  p_nis text
)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  m public.uo_mapel%rowtype;
  s public.uo_siswa%rowtype;
  n text := trim(coalesce(p_nis, ''));
BEGIN
  SELECT * INTO m FROM public.uo_mapel WHERE id = p_mapel_id AND aktif;
  IF NOT FOUND THEN
    RETURN json_build_object('ok', false, 'error', 'Ujian tidak ditemukan atau belum dibuka.');
  END IF;

  IF upper(trim(coalesce(p_token, ''))) <> upper(trim(m.token)) THEN
    RETURN json_build_object('ok', false, 'error', 'Token salah.');
  END IF;

  SELECT * INTO s FROM public.uo_siswa WHERE nis = n;
  IF NOT FOUND THEN
    RETURN json_build_object('ok', false, 'error', 'NIS tidak terdaftar. Hubungi admin.');
  END IF;

  IF trim(m.kelas) <> '' AND upper(trim(s.kelas)) <> upper(trim(m.kelas)) THEN
    RETURN json_build_object('ok', false, 'error', 'Ujian ini untuk kelas ' || m.kelas || '.');
  END IF;

  IF EXISTS (SELECT 1 FROM public.uo_hasil WHERE mapel_id = m.id AND nis = n) THEN
    RETURN json_build_object('ok', false, 'error', 'Kamu sudah mengerjakan ujian ini.');
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.uo_soal WHERE mapel_id = m.id) THEN
    RETURN json_build_object('ok', false, 'error', 'Soal belum dikirim guru.');
  END IF;

  RETURN json_build_object(
    'ok', true,
    'konfig', json_build_object(
      'id', m.id, 'ujian', m.nama, 'kelas', m.kelas,
      'durasiMenit', m.durasi, 'token', m.token
    ),
    'siswa', json_build_object('nis', s.nis, 'nama', s.nama, 'kelas', s.kelas),
    'soal', (
      SELECT json_agg(json_build_object(
        'id', no,
        't', t,
        'o', o,
        'jenis', jenis_soal,
        'bentuk', bentuk_soal,
        'grup', kode_grup_stimulus,
        'bobot', bobot_skor
      ) ORDER BY no)
      FROM public.uo_soal WHERE mapel_id = m.id
    )
  );
END
$function$;

-- Penilaian server-side untuk ketiga bentuk soal.
-- PG Kompleks: semua pilihan benar harus cocok (exact match).
-- PG Kategori: semua pasangan P1/P2/... harus cocok.
-- Bobot nilai: jumlah bobot soal benar / jumlah seluruh bobot x 100.
CREATE OR REPLACE FUNCTION public.uo_kirim_hasil(
  p_mapel_id integer,
  p_token text,
  p_nis text,
  p_mulai timestamp with time zone,
  p_selesai timestamp with time zone,
  p_jawab jsonb
)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  m public.uo_mapel%rowtype;
  s public.uo_siswa%rowtype;
  tot integer;
  b integer;
  d integer;
  skor numeric(12,2);
  total_bobot numeric(12,2);
  n text := trim(coalesce(p_nis, ''));
BEGIN
  SELECT * INTO m FROM public.uo_mapel WHERE id = p_mapel_id;
  IF NOT FOUND OR upper(trim(coalesce(p_token, ''))) <> upper(trim(m.token)) THEN
    RETURN json_build_object('ok', false, 'error', 'Token atau ujian tidak cocok.');
  END IF;

  SELECT * INTO s FROM public.uo_siswa WHERE nis = n;
  IF NOT FOUND THEN
    RETURN json_build_object('ok', false, 'error', 'NIS tidak terdaftar.');
  END IF;

  WITH evaluasi AS (
    SELECT
      q.no,
      q.bobot_skor,
      CASE
        WHEN q.bentuk_soal = 'PG_Kompleks_MCMA' THEN
          (
            SELECT array_agg(upper(trim(a.value)) ORDER BY upper(trim(a.value)))
            FROM jsonb_array_elements_text(
              CASE
                WHEN jsonb_typeof(p_jawab -> (q.no::text)) = 'array'
                THEN p_jawab -> (q.no::text)
                ELSE '[]'::jsonb
              END
            ) AS a(value)
          ) IS NOT DISTINCT FROM (
            SELECT array_agg(upper(trim(a.value)) ORDER BY upper(trim(a.value)))
            FROM unnest(string_to_array(regexp_replace(upper(coalesce(q.kunci,'')), '\s', '', 'g'), ',')) AS a(value)
          )

        WHEN q.bentuk_soal = 'PG_Kategori' THEN
          COALESCE((
            SELECT bool_and(
              upper(coalesce((p_jawab -> (q.no::text)) ->> split_part(trim(a.pair), ':', 1), ''))
              = upper(trim(split_part(trim(a.pair), ':', 2)))
            )
            FROM regexp_split_to_table(coalesce(q.kunci,''), ',') AS a(pair)
          ), false)

        ELSE upper(trim(coalesce(p_jawab ->> (q.no::text), ''))) = upper(trim(coalesce(q.kunci,'')))
      END AS benar,
      CASE
        WHEN q.bentuk_soal = 'PG_Kompleks_MCMA' THEN
          jsonb_typeof(p_jawab -> (q.no::text)) = 'array'
          AND jsonb_array_length(CASE WHEN jsonb_typeof(p_jawab -> (q.no::text)) = 'array'
                                      THEN p_jawab -> (q.no::text) ELSE '[]'::jsonb END) > 0
        WHEN q.bentuk_soal = 'PG_Kategori' THEN
          jsonb_typeof(p_jawab -> (q.no::text)) = 'object'
          AND (p_jawab -> (q.no::text)) <> '{}'::jsonb
        ELSE coalesce(p_jawab ->> (q.no::text), '') <> ''
      END AS dijawab
    FROM public.uo_soal q
    WHERE q.mapel_id = m.id
  )
  SELECT
    count(*) FILTER (WHERE benar),
    count(*) FILTER (WHERE dijawab),
    coalesce(sum(bobot_skor) FILTER (WHERE benar), 0),
    coalesce(sum(bobot_skor), 0)
  INTO b, d, skor, total_bobot
  FROM evaluasi;

  SELECT count(*) INTO tot FROM public.uo_soal WHERE mapel_id = m.id;
  IF tot = 0 OR coalesce(total_bobot,0) <= 0 THEN
    RETURN json_build_object('ok', false, 'error', 'Soal tidak ada di server atau bobot tidak valid.');
  END IF;

  INSERT INTO public.uo_hasil
    (mapel_id, nis, nama, kelas, mulai, selesai, benar, dijawab, nilai, jawab)
  VALUES
    (m.id, s.nis, s.nama, s.kelas, p_mulai, p_selesai, b, d,
     round(skor * 100.0 / total_bobot, 2), p_jawab)
  ON CONFLICT (mapel_id, nis) DO NOTHING;

  RETURN json_build_object(
    'ok', true,
    'benar', b,
    'dijawab', d,
    'nilai', round(skor * 100.0 / total_bobot, 2)
  );
END
$function$;
