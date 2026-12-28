-- Taawun Dai BDI SPS PHM — skema Supabase. Jalankan sekali di SQL Editor (project baru).
-- Sebelum live: Authentication > Sign In / Providers: MATIKAN "Allow new users to sign up".
-- Login dengan No. WA memerlukan provider Phone aktif; login email langsung bisa.

create table public.core_users (
  id uuid primary key default gen_random_uuid(),
  auth_id uuid unique,
  nama_asli text not null default 'Belum diisi',
  email text unique,
  no_wa text unique,
  roles text[] not null default '{donatur}'
    check (roles <@ array['admin','bendahara','dewan_syuro','pengurus_inti','donatur']),
  kode_alias text unique,
  komitmen_bulanan bigint not null default 100000,
  status_aktif boolean not null default true
);
create table public.taawun_programs (
  id uuid primary key default gen_random_uuid(),
  nama_program text not null,
  nama_santri text not null,
  lembaga_pendidikan text,
  semester_aktif int not null default 1,
  bank text not null,
  nomor_va text not null,
  nama_rekening text not null,
  komitmen_standar bigint not null default 100000,
  mulai_periode text,
  status_program text not null default 'Aktif' check (status_program in ('Aktif','Lulus'))
);
create table public.taawun_program_members (
  program_id uuid references public.taawun_programs on delete cascade,
  user_id uuid references public.core_users on delete cascade,
  primary key (program_id, user_id)
);
create table public.taawun_donations (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references public.core_users,
  program_id uuid not null references public.taawun_programs,
  jenis text not null default 'rutin' check (jenis in ('rutin','khusus')),
  periode_bulan text[] not null default '{}',
  nominal bigint not null check (nominal > 0),
  tanggal_transfer date,
  bukti_url text,
  status text not null default 'MENUNGGU_VALIDASI' check (status in ('MENUNGGU_VALIDASI','APPROVED','DITOLAK')),
  catatan_donatur text,
  catatan_bendahara text,
  approved_by uuid references public.core_users,
  approved_at timestamptz
);
create table public.taawun_expenses (
  id uuid primary key default gen_random_uuid(),
  program_id uuid not null references public.taawun_programs,
  tanggal date not null,
  kategori text not null,
  nominal bigint not null check (nominal > 0),
  keterangan text,
  penerima text,
  status_talangan text not null default 'LANGSUNG' check (status_talangan in ('LANGSUNG','TALANGAN_BDI','REIMBURSED')),
  bukti_url text
);
create table public.taawun_academic_updates (
  id uuid primary key default gen_random_uuid(),
  program_id uuid not null references public.taawun_programs,
  semester int,
  judul text not null,
  isi_laporan text not null,
  file_transkrip_url text,
  tanggal_update date not null default current_date,
  created_by uuid default auth.uid()
);
create table public.core_audit_logs (
  id bigint generated always as identity primary key,
  "timestamp" timestamptz not null default now(),
  actor_id uuid,
  modul text,
  aksi text,
  detail text
);

-- ---------- Fungsi bantu hak akses ----------
create function public.core_me() returns uuid language sql stable security definer set search_path = public as
$$ select id from core_users where auth_id = auth.uid() and status_aktif $$;

create function public.core_has_role(variadic r text[]) returns boolean language sql stable security definer set search_path = public as
$$ select exists (select 1 from core_users where auth_id = auth.uid() and status_aktif and roles && r) $$;

-- Nama & kontak asli hanya untuk Admin/Bendahara atau pemiliknya sendiri
create function public.core_direktori()
returns table (id uuid, is_me boolean, nama_asli text, email text, no_wa text, roles text[], kode_alias text, komitmen_bulanan bigint, status_aktif boolean)
language sql stable security definer set search_path = public as $$
  select u.id, coalesce(u.auth_id = auth.uid(), false),
    case when s.ok then u.nama_asli end, case when s.ok then u.email end, case when s.ok then u.no_wa end,
    case when s.ok then u.roles else '{donatur}'::text[] end,
    u.kode_alias, u.komitmen_bulanan, u.status_aktif
  from core_users u
  cross join lateral (select coalesce(core_has_role('admin','bendahara') or u.auth_id = auth.uid(), false) as ok) s
  where u.auth_id = auth.uid() or (core_me() is not null and (s.ok or u.kode_alias is not null))
$$;

create function public.taawun_peserta() returns setof taawun_program_members language sql stable security definer set search_path = public as
$$ select * from taawun_program_members where core_me() is not null $$;

create function public.taawun_ledger()
returns table (id uuid, user_id uuid, program_id uuid, jenis text, periode_bulan text[], nominal bigint, tanggal_transfer date, status text, catatan_donatur text, bukti_url text)
language sql stable security definer set search_path = public as $$
  select d.id, d.user_id, d.program_id, d.jenis, d.periode_bulan, d.nominal, d.tanggal_transfer, d.status,
    case when core_has_role('admin','bendahara') or d.user_id = core_me() then d.catatan_donatur end,
    case when core_has_role('admin','bendahara') or d.user_id = core_me() then d.bukti_url end
  from taawun_donations d
  where core_me() is not null and (d.status = 'APPROVED' or d.user_id = core_me() or core_has_role('admin','bendahara'))
$$;

create function public.taawun_pengeluaran() returns setof taawun_expenses language sql stable security definer set search_path = public as $$
  select e.id, e.program_id, e.tanggal, e.kategori, e.nominal, e.keterangan,
    case when s.full_view then e.penerima end, e.status_talangan, case when s.full_view then e.bukti_url end
  from taawun_expenses e
  cross join (select core_has_role('admin','bendahara','dewan_syuro','pengurus_inti') as full_view) s
  where core_me() is not null
$$;

-- ---------- Row Level Security ----------
alter table public.core_users enable row level security;
alter table public.taawun_programs enable row level security;
alter table public.taawun_program_members enable row level security;
alter table public.taawun_donations enable row level security;
alter table public.taawun_expenses enable row level security;
alter table public.taawun_academic_updates enable row level security;
alter table public.core_audit_logs enable row level security;

create policy users_baca on public.core_users for select to authenticated using (core_has_role('admin','bendahara') or auth_id = auth.uid());
create policy users_admin on public.core_users for all to authenticated using (core_has_role('admin')) with check (core_has_role('admin'));
create policy prog_baca on public.taawun_programs for select to authenticated using (core_me() is not null);
create policy prog_admin on public.taawun_programs for all to authenticated using (core_has_role('admin')) with check (core_has_role('admin'));
create policy member_admin on public.taawun_program_members for all to authenticated using (core_has_role('admin')) with check (core_has_role('admin'));
create policy don_staff on public.taawun_donations for all to authenticated using (core_has_role('admin','bendahara')) with check (core_has_role('admin','bendahara'));
create policy don_baca_sendiri on public.taawun_donations for select to authenticated using (user_id = core_me());
create policy don_lapor on public.taawun_donations for insert to authenticated
  with check (user_id = core_me() and status = 'MENUNGGU_VALIDASI' and approved_by is null and approved_at is null);
create policy exp_staff on public.taawun_expenses for all to authenticated using (core_has_role('admin','bendahara')) with check (core_has_role('admin','bendahara'));
create policy akad_baca on public.taawun_academic_updates for select to authenticated using (core_me() is not null);
create policy akad_admin on public.taawun_academic_updates for all to authenticated using (core_has_role('admin')) with check (core_has_role('admin'));
create policy audit_admin on public.core_audit_logs for select to authenticated using (core_has_role('admin'));

revoke execute on function public.core_direktori(), public.taawun_peserta(), public.taawun_ledger(), public.taawun_pengeluaran() from public, anon;
grant execute on function public.core_direktori(), public.taawun_peserta(), public.taawun_ledger(), public.taawun_pengeluaran() to authenticated;

-- ---------- Audit log otomatis ----------
create function public.core_catat() returns trigger language plpgsql security definer set search_path = public as $$
declare r jsonb := to_jsonb(case when tg_op = 'DELETE' then old else new end);
begin
  insert into core_audit_logs (actor_id, modul, aksi, detail)
  values (core_me(), tg_table_name, tg_op || ' ' || tg_table_name,
    coalesce(r->>'kode_alias', r->>'nama_santri', r->>'judul', r->>'kategori', r->>'user_id', '')
    || coalesce(' peran=' || (r->>'roles'), ''));
  return null;
end $$;

-- ---------- Tautkan akun Auth ke profil ----------
create function public.core_tautkan_auth() returns trigger language plpgsql security definer set search_path = public as $$
begin
  update core_users set auth_id = new.id
  where auth_id is null and (lower(email) = lower(new.email) or regexp_replace(no_wa, '^0', '62') = new.phone);
  if not found then
    insert into core_users (auth_id, email, status_aktif) values (new.id, new.email, false);
  end if;
  return new;
end $$;
create trigger core_auth_baru after insert on auth.users for each row execute function public.core_tautkan_auth();

-- ---------- Storage bukti & transkrip (bucket privat) ----------
insert into storage.buckets (id, name, public) values ('bdi-media', 'bdi-media', false) on conflict (id) do nothing;
create policy media_unggah on storage.objects for insert to authenticated
  with check (bucket_id = 'bdi-media' and public.core_has_role('admin','bendahara'));
create policy media_baca on storage.objects for select to authenticated using (
  bucket_id = 'bdi-media' and (
    ((storage.foldername(name))[1] = 'akademik' and public.core_me() is not null)
    or public.core_has_role('admin','bendahara','dewan_syuro','pengurus_inti')));

-- ---------- Data awal: Laporan Ortu Asuh Raka, 26 Des 2026 ----------
insert into public.core_users (kode_alias, nama_asli, roles)
select 'DOA ' || n,
  'Belum diisi',
  case when n = 1 then array['donatur','dewan_syuro','pengurus_inti'] else array['donatur'] end
from generate_series(1,16) n;

insert into public.taawun_programs (nama_program, nama_santri, lembaga_pendidikan, semester_aktif, bank, nomor_va, nama_rekening, mulai_periode)
values ('Beasiswa Raka Mahendra', 'Raka Mahendra', 'Belum diisi', 3, 'BNI', '9886667866776677', 'BDISPSPHM-ORTU ASUH RAKA', '2025-11');

insert into public.taawun_program_members select p.id, u.id from public.taawun_programs p, public.core_users u;

insert into public.taawun_donations (user_id, program_id, periode_bulan, nominal, status, catatan_donatur)
select u.id, p.id, array[to_char(m, 'YYYY-MM')], 100000, 'APPROVED', 'Migrasi laporan 26 Des 2026'
from public.core_users u, public.taawun_programs p,
  generate_series(date '2025-11-01', date '2026-12-01', interval '1 month') m;

insert into public.taawun_donations (user_id, program_id, periode_bulan, nominal, status, catatan_donatur)
select u.id, p.id, array['2027-0' || m], 100000, 'APPROVED', 'Migrasi laporan 26 Des 2026'
from (values (1,6),(3,2),(9,6),(10,4),(13,2)) v(no, jumlah)
join public.core_users u on u.kode_alias = 'DOA ' || v.no
cross join public.taawun_programs p
cross join lateral generate_series(1, v.jumlah) m;

insert into public.taawun_donations (program_id, jenis, nominal, tanggal_transfer, status, catatan_donatur)
select id, 'khusus', 321850, '2026-02-02', 'APPROVED', 'Kitab Online langsung dari donatur (non-tunai)' from public.taawun_programs;

insert into public.taawun_expenses (program_id, tanggal, kategori, nominal, keterangan, status_talangan)
select p.id, v.t::date, v.k, v.n, v.ket, v.s from public.taawun_programs p, (values
  ('2025-11-29','Uang Gedung',3350000,'Ditalangi BDI SPS. Catatan laporan menyebut "uang asrama": perlu dikonfirmasi.','TALANGAN_BDI'),
  ('2026-01-26','UKT',6000000,'UKT Semester 2','LANGSUNG'),
  ('2026-02-02','Kitab',321850,'Kitab Online (senilai donasi khusus)','LANGSUNG'),
  ('2026-06-05','Uang Asrama',3350000,'Uang Asrama','LANGSUNG'),
  ('2026-07-30','UKT',6000000,'Uang Semester Gasal','LANGSUNG'),
  ('2026-09-04','Kitab',622882,'Pembelian Kitab','LANGSUNG')
) v(t,k,n,ket,s);

create trigger audit_users after insert or update or delete on public.core_users for each row execute function public.core_catat();
create trigger audit_programs after insert or update or delete on public.taawun_programs for each row execute function public.core_catat();
create trigger audit_members after insert or delete on public.taawun_program_members for each row execute function public.core_catat();
create trigger audit_expenses after insert or update or delete on public.taawun_expenses for each row execute function public.core_catat();
create trigger audit_akademik after insert or update or delete on public.taawun_academic_updates for each row execute function public.core_catat();

-- ---------- Admin pertama (ganti email, jalankan SEBELUM membuat akunnya di Authentication) ----------
-- insert into public.core_users (nama_asli, email, roles) values ('Nama Admin', 'emailadmin@contoh.com', array['admin']);

-- Taawun Dai — pembaruan Tahap 2. Jalankan SEKALI setelah supabase_schema.sql.

create table public.taawun_campaigns (
  id uuid primary key default gen_random_uuid(),
  program_id uuid not null references public.taawun_programs,
  judul text not null,
  target_dana bigint not null check (target_dana > 0),
  deadline date,
  status text not null default 'Aktif' check (status in ('Aktif','Selesai'))
);
create table public.taawun_registrations (
  id uuid primary key default gen_random_uuid(),
  nama text not null check (char_length(nama) between 3 and 80),
  no_wa text not null check (char_length(no_wa) between 8 and 20),
  program_id uuid not null references public.taawun_programs,
  komitmen_bulanan bigint not null check (komitmen_bulanan between 1000 and 100000000),
  status text not null default 'BARU' check (status in ('BARU','DIPROSES','DITOLAK')),
  created_at timestamptz not null default now()
);
alter table public.taawun_donations add column campaign_id uuid references public.taawun_campaigns;

alter table public.taawun_campaigns enable row level security;
alter table public.taawun_registrations enable row level security;
create policy camp_baca on public.taawun_campaigns for select to authenticated using (core_me() is not null);
create policy camp_staff on public.taawun_campaigns for all to authenticated using (core_has_role('admin','bendahara')) with check (core_has_role('admin','bendahara'));
-- Form publik: siapa pun boleh mendaftar, hanya Admin yang bisa membaca
create policy reg_publik on public.taawun_registrations for insert to anon, authenticated with check (status = 'BARU');
create policy reg_admin on public.taawun_registrations for all to authenticated using (core_has_role('admin')) with check (core_has_role('admin'));

create function public.taawun_program_publik() returns table (id uuid, nama_santri text)
language sql stable security definer set search_path = public as
$$ select id, nama_santri from taawun_programs where status_program = 'Aktif' order by nama_santri $$;
grant execute on function public.taawun_program_publik() to anon, authenticated;

drop function public.taawun_ledger();
create function public.taawun_ledger()
returns table (id uuid, user_id uuid, program_id uuid, jenis text, periode_bulan text[], nominal bigint, tanggal_transfer date, status text,
  campaign_id uuid, catatan_donatur text, bukti_url text, catatan_bendahara text, approved_at timestamptz)
language sql stable security definer set search_path = public as $$
  select d.id, d.user_id, d.program_id, d.jenis, d.periode_bulan, d.nominal, d.tanggal_transfer, d.status, d.campaign_id,
    case when s.ok then d.catatan_donatur end, case when s.ok then d.bukti_url end, case when s.ok then d.catatan_bendahara end,
    case when s.ok then d.approved_at end
  from taawun_donations d
  cross join lateral (select coalesce(core_has_role('admin','bendahara') or d.user_id = core_me(), false) as ok) s
  where core_me() is not null and (d.status = 'APPROVED' or s.ok)
$$;
revoke execute on function public.taawun_ledger() from public, anon;
grant execute on function public.taawun_ledger() to authenticated;

-- Waktu & pelaku validasi ditentukan server, bukan browser
create function public.taawun_stempel() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status is distinct from old.status then
    new.approved_by := core_me(); new.approved_at := now();
  end if;
  return new;
end $$;
create trigger stempel_validasi before update on public.taawun_donations for each row execute function public.taawun_stempel();

create or replace function public.core_catat() returns trigger language plpgsql security definer set search_path = public as $$
declare r jsonb := to_jsonb(case when tg_op = 'DELETE' then old else new end);
begin
  insert into core_audit_logs (actor_id, modul, aksi, detail)
  values (core_me(), tg_table_name, tg_op || ' ' || tg_table_name,
    concat_ws(' · ',
      coalesce(r->>'kode_alias', r->>'nama_santri', r->>'judul', r->>'kategori', r->>'nama',
        (select kode_alias from core_users where id = (r->>'user_id')::uuid)),
      'peran=' || (r->>'roles'), 'status=' || coalesce(r->>'status', r->>'status_aktif'), 'Rp' || (r->>'nominal')));
  return null;
end $$;
create trigger audit_donasi after insert or update or delete on public.taawun_donations for each row execute function public.core_catat();
create trigger audit_campaign after insert or update or delete on public.taawun_campaigns for each row execute function public.core_catat();
create trigger audit_daftar after insert or update or delete on public.taawun_registrations for each row execute function public.core_catat();

-- Storage: donatur mengunggah bukti ke folder miliknya; Dewan/Pengurus tidak bisa membaca bukti transfer
create policy media_bukti_unggah on storage.objects for insert to authenticated with check (
  bucket_id = 'bdi-media' and (storage.foldername(name))[1] = 'bukti-transfer' and (storage.foldername(name))[2] = public.core_me()::text);
drop policy media_baca on storage.objects;
create policy media_baca on storage.objects for select to authenticated using (
  bucket_id = 'bdi-media' and (
    ((storage.foldername(name))[1] = 'akademik' and public.core_me() is not null)
    or ((storage.foldername(name))[1] = 'pengeluaran' and public.core_has_role('dewan_syuro','pengurus_inti'))
    or ((storage.foldername(name))[1] = 'bukti-transfer' and (storage.foldername(name))[2] = public.core_me()::text)
    or public.core_has_role('admin','bendahara')));

update public.taawun_expenses set keterangan = 'Ditalangi BDI SPS' where tanggal = '2025-11-29' and status_talangan = 'TALANGAN_BDI';
insert into public.taawun_campaigns (program_id, judul, target_dana)
select p.id, v.judul, v.target from public.taawun_programs p,
  (values ('Dana UKT Semester Gasal Raka Mahendra', 6000000), ('Pengadaan Kitab Online', 500000)) v(judul, target)
where p.nama_santri = 'Raka Mahendra';
