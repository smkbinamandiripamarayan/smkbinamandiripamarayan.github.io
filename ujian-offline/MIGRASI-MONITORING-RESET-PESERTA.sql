-- ============================================================
-- MONITORING SISWA LOGIN + RESET SESI UJIAN AKTIF
-- Jalankan SATU KALI di Supabase SQL Editor.
-- Tidak menghapus data siswa, soal, ataupun hasil ujian.
-- ============================================================

CREATE TABLE IF NOT EXISTS public.uo_sesi_aktif (
  mapel_id integer NOT NULL REFERENCES public.uo_mapel(id) ON DELETE CASCADE,
  nis text NOT NULL,
  nama text NOT NULL DEFAULT '',
  kelas text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'mengerjakan',
  soal_terakhir integer NOT NULL DEFAULT 0,
  jumlah_dijawab integer NOT NULL DEFAULT 0,
  waktu_mulai timestamptz,
  waktu_akhir timestamptz,
  heartbeat_pada timestamptz NOT NULL DEFAULT now(),
  reset_diminta_pada timestamptz,
  PRIMARY KEY (mapel_id, nis)
);

ALTER TABLE public.uo_sesi_aktif ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.uo_sesi_aktif FROM anon, authenticated;

-- Dipanggil HP siswa setiap 15 detik. Token dan NIS diverifikasi server-side.
CREATE OR REPLACE FUNCTION public.uo_siswa_heartbeat(
  p_mapel_id integer, p_nis text, p_token text, p_nama text DEFAULT '',
  p_kelas text DEFAULT '', p_status text DEFAULT 'mengerjakan',
  p_soal_terakhir integer DEFAULT 0, p_jumlah_dijawab integer DEFAULT 0,
  p_waktu_mulai timestamptz DEFAULT NULL, p_waktu_akhir timestamptz DEFAULT NULL
) RETURNS json LANGUAGE plpgsql SECURITY DEFINER SET search_path TO public AS $function$
DECLARE m public.uo_mapel%rowtype; s public.uo_siswa%rowtype; n text := trim(coalesce(p_nis,''));
BEGIN
  SELECT * INTO m FROM public.uo_mapel WHERE id=p_mapel_id;
  IF NOT FOUND OR upper(trim(coalesce(p_token,''))) <> upper(trim(m.token)) THEN
    RETURN json_build_object('ok',false,'error','Sesi tidak valid atau token berubah.');
  END IF;
  SELECT * INTO s FROM public.uo_siswa WHERE nis=n;
  IF NOT FOUND THEN RETURN json_build_object('ok',false,'error','NIS tidak terdaftar.'); END IF;
  IF EXISTS (SELECT 1 FROM public.uo_hasil WHERE mapel_id=p_mapel_id AND nis=n) THEN
    RETURN json_build_object('ok',false,'selesai',true,'error','Jawaban sudah terkirim.');
  END IF;
  INSERT INTO public.uo_sesi_aktif(mapel_id,nis,nama,kelas,status,soal_terakhir,jumlah_dijawab,waktu_mulai,waktu_akhir,heartbeat_pada)
  VALUES(p_mapel_id,n,coalesce(nullif(p_nama,''),s.nama),s.kelas,
    CASE WHEN p_status='selesai' THEN 'selesai' ELSE 'mengerjakan' END,
    greatest(coalesce(p_soal_terakhir,0),0),greatest(coalesce(p_jumlah_dijawab,0),0),p_waktu_mulai,p_waktu_akhir,now())
  ON CONFLICT(mapel_id,nis) DO UPDATE SET
    nama=excluded.nama,kelas=excluded.kelas,status=excluded.status,
    soal_terakhir=excluded.soal_terakhir,jumlah_dijawab=excluded.jumlah_dijawab,
    waktu_mulai=coalesce(public.uo_sesi_aktif.waktu_mulai,excluded.waktu_mulai),
    waktu_akhir=coalesce(public.uo_sesi_aktif.waktu_akhir,excluded.waktu_akhir),heartbeat_pada=now();
  RETURN json_build_object('ok',true);
END $function$;

-- HP siswa memeriksa apakah Admin meminta reset sesi.
CREATE OR REPLACE FUNCTION public.uo_siswa_cek_reset_sesi(p_mapel_id integer,p_nis text,p_token text)
RETURNS json LANGUAGE plpgsql SECURITY DEFINER SET search_path TO public AS $function$
DECLARE m public.uo_mapel%rowtype; v_reset boolean := false;
BEGIN
  SELECT * INTO m FROM public.uo_mapel WHERE id=p_mapel_id;
  IF NOT FOUND OR upper(trim(coalesce(p_token,''))) <> upper(trim(m.token)) THEN
    RETURN json_build_object('ok',false,'reset',false);
  END IF;
  UPDATE public.uo_sesi_aktif SET reset_diminta_pada=NULL,status='reset_dijalankan'
   WHERE mapel_id=p_mapel_id AND nis=trim(coalesce(p_nis,'')) AND reset_diminta_pada IS NOT NULL;
  v_reset := FOUND;
  RETURN json_build_object('ok',true,'reset',v_reset);
END $function$;

-- Hanya Admin yang dapat melihat siswa dengan heartbeat 90 detik terakhir.
CREATE OR REPLACE FUNCTION public.uo_admin_daftar_peserta_aktif(p_password text)
RETURNS json LANGUAGE plpgsql SECURITY DEFINER SET search_path TO public AS $function$
BEGIN
  IF public.uo_peran(p_password) IS DISTINCT FROM 'admin' THEN
    RETURN json_build_object('ok',false,'error','Hanya Admin yang boleh melihat peserta aktif.');
  END IF;
  RETURN json_build_object('ok',true,'peserta',coalesce((
    SELECT json_agg(json_build_object('mapel_id',a.mapel_id,'mapel',m.nama,'nis',a.nis,'nama',a.nama,
      'kelas',a.kelas,'status',a.status,'soal_terakhir',a.soal_terakhir,
      'jumlah_dijawab',a.jumlah_dijawab,'waktu_mulai',a.waktu_mulai,
      'waktu_akhir',a.waktu_akhir,'heartbeat_pada',a.heartbeat_pada)
      ORDER BY m.nama,a.kelas,a.nama)
    FROM public.uo_sesi_aktif a JOIN public.uo_mapel m ON m.id=a.mapel_id
    WHERE a.heartbeat_pada > now()-interval '90 seconds'
      AND a.reset_diminta_pada IS NULL
      AND NOT EXISTS(SELECT 1 FROM public.uo_hasil h WHERE h.mapel_id=a.mapel_id AND h.nis=a.nis)
  ),'[]'::json));
END $function$;

-- Reset sesi aktif tidak menghapus nilai/hasil; HP siswa akan kembali ke halaman login.
CREATE OR REPLACE FUNCTION public.uo_admin_reset_peserta_aktif(p_password text,p_mapel_id integer,p_nis text)
RETURNS json LANGUAGE plpgsql SECURITY DEFINER SET search_path TO public AS $function$
BEGIN
  IF public.uo_peran(p_password) IS DISTINCT FROM 'admin' THEN
    RETURN json_build_object('ok',false,'error','Hanya Admin yang boleh mereset peserta.');
  END IF;
  UPDATE public.uo_sesi_aktif SET reset_diminta_pada=now(),status='reset_diperlukan'
   WHERE mapel_id=p_mapel_id AND nis=trim(coalesce(p_nis,''))
     AND heartbeat_pada > now()-interval '90 seconds';
  IF NOT FOUND THEN RETURN json_build_object('ok',false,'error','Sesi siswa tidak ditemukan atau sudah tidak aktif.'); END IF;
  RETURN json_build_object('ok',true,'pesan','Reset diminta. HP siswa akan kembali ke halaman login saat terhubung.');
END $function$;

GRANT EXECUTE ON FUNCTION public.uo_siswa_heartbeat(integer,text,text,text,text,text,integer,integer,timestamptz,timestamptz) TO anon,authenticated;
GRANT EXECUTE ON FUNCTION public.uo_siswa_cek_reset_sesi(integer,text,text) TO anon,authenticated;
GRANT EXECUTE ON FUNCTION public.uo_admin_daftar_peserta_aktif(text) TO anon,authenticated;
GRANT EXECUTE ON FUNCTION public.uo_admin_reset_peserta_aktif(text,integer,text) TO anon,authenticated;
