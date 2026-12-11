-- ===== قاعدة بيانات وكالة عذق على Supabase =====
-- شغّل هذا الملف كاملاً في: Supabase ← SQL Editor ← New query ← Run

-- 1) الجداول
create table if not exists public.athq_records(
  collection text not null,
  id text not null,
  data jsonb not null,
  created_at timestamptz not null default now(),
  primary key (collection, id));
create index if not exists athq_records_coll on public.athq_records(collection, created_at);

create table if not exists public.athq_staff(
  user_id uuid primary key references auth.users(id) on delete cascade,
  role text not null check (role in ('مدير','موظف مبيعات','محاسب')));

alter table public.athq_records enable row level security;
alter table public.athq_staff enable row level security;

-- 2) دالة تُرجع صلاحية المستخدم الحالي
create or replace function public.athq_role() returns text
language sql stable security definer set search_path=public as
$$ select role from public.athq_staff where user_id = auth.uid() $$;

-- 3) سياسات الأمان (RLS)
drop policy if exists staff_self on public.athq_staff;
create policy staff_self on public.athq_staff for select to authenticated using (user_id = auth.uid());

-- الزائر: يقرأ المحتوى العام والآراء المقبولة فقط
drop policy if exists pub_read on public.athq_records;
create policy pub_read on public.athq_records for select to anon, authenticated
  using (collection in ('set','dest','pkg','offer','hotel','blog','gal','faq','why')
         or (collection='rev' and data->>'st'='مقبول'));

-- الزائر: يرسل حجزاً أو رسالة أو طلب تأشيرة أو اشتراكاً أو رأياً (معلقاً) فقط، دون قراءة أو تعديل
drop policy if exists pub_insert on public.athq_records;
create policy pub_insert on public.athq_records for insert to anon, authenticated
  with check (
    data->>'id' = id
    and pg_column_size(data) < 8000
    and (
      (collection='book' and data->>'st'='جديد'
        and coalesce(trim(data->>'name'),'') <> ''
        and coalesce(trim(data->>'phone'),'') <> ''
        and coalesce(trim(data->>'pkg'),'') <> ''
        and coalesce(data->>'pp','') ~ '^[1-9][0-9]*$'
        and coalesce(data->>'total','') ~ '^[0-9]+([.][0-9]{1,2})?$')
      or (collection='visa' and data->>'st'='جديد'
        and coalesce(trim(data->>'name'),'') <> ''
        and coalesce(trim(data->>'phone'),'') <> '')
      or collection in ('msg','sub')
      or (collection='rev' and data->>'st'='معلق')
    )
  );

-- الفريق حسب الصلاحية
drop policy if exists mgr_all on public.athq_records;
create policy mgr_all on public.athq_records for all to authenticated
  using (public.athq_role()='مدير') with check (public.athq_role()='مدير');
drop policy if exists sales_all on public.athq_records;
create policy sales_all on public.athq_records for all to authenticated
  using (public.athq_role()='موظف مبيعات' and collection in ('book','cust','visa','msg','sub','hotel'))
  with check (public.athq_role()='موظف مبيعات' and collection in ('book','cust','visa','msg','sub','hotel'));
drop policy if exists acc_all on public.athq_records;
create policy acc_all on public.athq_records for all to authenticated
  using (public.athq_role()='محاسب' and collection='book')
  with check (public.athq_role()='محاسب' and collection='book');

-- 4) إنشاء سجل عميل تلقائياً عند وصول حجز جديد
create or replace function public.athq_new_customer() returns trigger
language plpgsql security definer set search_path=public as $$
declare v text;
begin
  if new.collection='book' and coalesce(new.data->>'phone','')<>''
     and not exists (select 1 from public.athq_records where collection='cust' and data->>'phone'=new.data->>'phone') then
    v := substr(md5(random()::text || clock_timestamp()::text),1,10);
    insert into public.athq_records(collection,id,data) values
      ('cust',v,jsonb_build_object('id',v,'cr',to_char(now(),'YYYY-MM-DD'),
        'name',new.data->>'name','phone',new.data->>'phone','email',new.data->>'email'));
  end if;
  return new;
end $$;
drop trigger if exists athq_cust on public.athq_records;
create trigger athq_cust after insert on public.athq_records
  for each row execute function public.athq_new_customer();

-- 5) تخزين الصور (قراءة عامة، رفع للمدير فقط)
insert into storage.buckets(id,name,public) values ('athq-media','athq-media',true) on conflict (id) do nothing;
drop policy if exists "athq media read" on storage.objects;
create policy "athq media read" on storage.objects for select using (bucket_id='athq-media');
drop policy if exists "athq media insert" on storage.objects;
create policy "athq media insert" on storage.objects for insert to authenticated
  with check (bucket_id='athq-media' and public.athq_role()='مدير');
drop policy if exists "athq media update" on storage.objects;
create policy "athq media update" on storage.objects for update to authenticated
  using (bucket_id='athq-media' and public.athq_role()='مدير');
drop policy if exists "athq media delete" on storage.objects;
create policy "athq media delete" on storage.objects for delete to authenticated
  using (bucket_id='athq-media' and public.athq_role()='مدير');

-- 6) بعد إنشاء مستخدم من Authentication ← Users، اجعله مديراً (غيّر البريد):
-- insert into public.athq_staff(user_id, role)
--   select id, 'مدير' from auth.users where email = 'YOUR_EMAIL@example.com';
-- الأدوار المتاحة: 'مدير' و 'موظف مبيعات' و 'محاسب'


-- 7) مساحة خاصة لمرفقات الحجوزات (صور العملاء والجوازات والمستندات)
-- لا تجعل هذا الـ bucket عاماً؛ الوصول للملفات يتم عبر Signed URLs قصيرة الصلاحية.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('athq-booking-private','athq-booking-private',false,5242880,
  array['image/jpeg','image/png','image/webp','application/pdf'])
on conflict (id) do update set public=false,file_size_limit=5242880,
  allowed_mime_types=array['image/jpeg','image/png','image/webp','application/pdf'];

drop policy if exists "athq booking upload intake" on storage.objects;
create policy "athq booking upload intake" on storage.objects
for insert to anon, authenticated
with check (bucket_id='athq-booking-private' and name like 'booking-inbox/%');

drop policy if exists "athq booking staff read" on storage.objects;
create policy "athq booking staff read" on storage.objects
for select to authenticated
using (bucket_id='athq-booking-private' and public.athq_role() in ('مدير','موظف مبيعات','محاسب'));

drop policy if exists "athq booking manager delete" on storage.objects;
create policy "athq booking manager delete" on storage.objects
for delete to authenticated
using (bucket_id='athq-booking-private' and public.athq_role()='مدير');

-- 8) سجل تدقيق لتغييرات الحجوزات
create table if not exists public.athq_audit(
  id bigint generated always as identity primary key,
  collection text not null,
  record_id text not null,
  action text not null check (action in ('INSERT','UPDATE','DELETE')),
  actor uuid null,
  changed_at timestamptz not null default now(),
  old_data jsonb,
  new_data jsonb
);
alter table public.athq_audit enable row level security;
drop policy if exists athq_audit_manager_read on public.athq_audit;
create policy athq_audit_manager_read on public.athq_audit
for select to authenticated using (public.athq_role()='مدير');

grant select on public.athq_audit to authenticated;
create or replace function public.athq_audit_booking() returns trigger
language plpgsql security definer set search_path=public as $$
begin
  if (tg_op='INSERT' and new.collection='book') then
    insert into public.athq_audit(collection,record_id,action,actor,new_data)
    values(new.collection,new.id,'INSERT',auth.uid(),new.data);
    return new;
  elsif (tg_op='UPDATE' and new.collection='book') then
    insert into public.athq_audit(collection,record_id,action,actor,old_data,new_data)
    values(new.collection,new.id,'UPDATE',auth.uid(),old.data,new.data);
    return new;
  elsif (tg_op='DELETE' and old.collection='book') then
    insert into public.athq_audit(collection,record_id,action,actor,old_data)
    values(old.collection,old.id,'DELETE',auth.uid(),old.data);
    return old;
  end if;
  if tg_op='DELETE' then return old; else return new; end if;
end $$;
drop trigger if exists athq_booking_audit on public.athq_records;
create trigger athq_booking_audit after insert or update or delete on public.athq_records
for each row execute function public.athq_audit_booking();


-- 9) تعيين حساب المدير الأساسي حسب البريد الذي زوّدنا به مالك المشروع.
-- يجب أن يكون الحساب موجوداً أولاً في Authentication > Users.
insert into public.athq_staff(user_id, role)
select id, 'مدير' from auth.users
where lower(email) = lower('akrmabrahymk@gmail.com')
on conflict (user_id) do update set role = excluded.role;

-- تحقق من إضافة المدير:
-- select u.email, s.role
-- from auth.users u join public.athq_staff s on s.user_id = u.id
-- where lower(u.email) = lower('akrmabrahymk@gmail.com');
