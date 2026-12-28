-- HANYA bila supabase_setup.sql / supabase_tahap2.sql versi lama sudah terlanjur dijalankan.
drop policy media_bukti_unggah on storage.objects;
create policy media_bukti_unggah on storage.objects for insert to authenticated with check (
  bucket_id = 'bdi-media' and (storage.foldername(name))[1] = 'bukti-transfer' and (storage.foldername(name))[2] = public.core_me()::text);
drop policy media_baca on storage.objects;
create policy media_baca on storage.objects for select to authenticated using (
  bucket_id = 'bdi-media' and (
    ((storage.foldername(name))[1] = 'akademik' and public.core_me() is not null)
    or ((storage.foldername(name))[1] = 'pengeluaran' and public.core_has_role('dewan_syuro','pengurus_inti'))
    or ((storage.foldername(name))[1] = 'bukti-transfer' and (storage.foldername(name))[2] = public.core_me()::text)
    or public.core_has_role('admin','bendahara')));

