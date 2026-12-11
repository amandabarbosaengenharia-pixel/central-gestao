-- =========================================================
-- Central de Gestão — estrutura do banco (Supabase / Postgres)
-- Cole tudo no SQL Editor do Supabase e clique em "Run".
-- =========================================================

-- 1) Perfis (nome de cada usuário, preenchido no cadastro)
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  name text not null default '',
  email text,
  created_at timestamptz not null default now()
);

-- 2) Itens: unidades, demandas (cards), projetos e tarefas
create table if not exists public.items (
  kind text not null check (kind in ('unit','card','project','task')),
  id text not null,
  data jsonb not null,
  updated_at timestamptz not null default now(),
  updated_by uuid default auth.uid(),
  primary key (kind, id)
);

-- 3) Logs de auditoria (só inserção: ninguém edita nem apaga pelo sistema)
create table if not exists public.logs (
  id text primary key,
  by uuid not null default auth.uid() references auth.users(id),
  data jsonb not null,
  created_at timestamptz not null default now()
);
create index if not exists logs_created_at_idx on public.logs (created_at desc);
create index if not exists logs_by_idx on public.logs (by);
create index if not exists items_updated_by_idx on public.items (updated_by);

-- 4) Atualização parcial de um item (evita que duas pessoas sobrescrevam campos diferentes)
create or replace function public.patch_item(p_kind text, p_id text, p_patch jsonb)
returns void language sql security invoker set search_path = public as $$
  update public.items
     set data = data || p_patch, updated_at = now(), updated_by = auth.uid()
   where kind = p_kind and id = p_id;
$$;

-- 5) Cria o perfil automaticamente quando alguém se cadastra
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, name, email)
  values (new.id, coalesce(nullif(new.raw_user_meta_data->>'name',''), split_part(new.email,'@',1)), new.email)
  on conflict (id) do nothing;
  return new;
end $$;
revoke execute on function public.handle_new_user() from public, anon, authenticated;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- 6) Segurança (RLS): só usuários logados acessam
alter table public.profiles enable row level security;
alter table public.items    enable row level security;
alter table public.logs     enable row level security;

drop policy if exists "perfis: logados leem"        on public.profiles;
drop policy if exists "perfis: cada um edita o seu" on public.profiles;
create policy "perfis: logados leem"        on public.profiles for select to authenticated using (true);
create policy "perfis: cada um edita o seu" on public.profiles for update to authenticated using (id = (select auth.uid())) with check (id = (select auth.uid()));

drop policy if exists "itens: logados leem"    on public.items;
drop policy if exists "itens: logados criam"   on public.items;
drop policy if exists "itens: logados alteram" on public.items;
drop policy if exists "itens: logados excluem" on public.items;
create policy "itens: logados leem"    on public.items for select to authenticated using (true);
create policy "itens: logados criam"   on public.items for insert to authenticated with check (true);
create policy "itens: logados alteram" on public.items for update to authenticated using (true) with check (true);
create policy "itens: logados excluem" on public.items for delete to authenticated using (true);

drop policy if exists "logs: logados leem"            on public.logs;
drop policy if exists "logs: cada um grava como si"   on public.logs;
create policy "logs: logados leem"          on public.logs for select to authenticated using (true);
create policy "logs: cada um grava como si" on public.logs for insert to authenticated with check (by = (select auth.uid()));
-- Sem políticas de UPDATE/DELETE em logs: o log fica imutável para os usuários.

-- 6b) Permissões de tabela (projetos novos não liberam acesso automático)
grant usage on schema public to authenticated;
grant select, update on public.profiles to authenticated;
grant select, insert, update, delete on public.items to authenticated;
grant select, insert on public.logs to authenticated;
revoke all on public.profiles, public.items, public.logs from anon;
revoke execute on function public.patch_item(text,text,jsonb) from public, anon;
grant execute on function public.patch_item(text,text,jsonb) to authenticated;

-- 7) Tempo real
alter publication supabase_realtime add table public.items;
alter publication supabase_realtime add table public.logs;
alter publication supabase_realtime add table public.profiles;

-- 8) Unidades iniciais
insert into public.items (kind, id, data, updated_by) values
 ('unit','proc', '{"id":"proc","name":"Processos","icon":"⚙️","color":"#2f6fed","desc":"Padronização, POPs, melhoria contínua","order":1}', null),
 ('unit','manut','{"id":"manut","name":"Manutenção","icon":"🔧","color":"#f59e0b","desc":"Preventiva, corretiva e preditiva","order":2}', null),
 ('unit','infra','{"id":"infra","name":"Infra","icon":"🌐","color":"#13b5a3","desc":"Rede, servidores, telefonia e acessos","order":3}', null)
on conflict do nothing;

-- =========================================================
-- 9) Aprovação de cadastros (primeiro usuário vira administrador)
-- =========================================================
alter table public.profiles add column if not exists status text not null default 'pendente' check (status in ('pendente','aprovado','recusado'));
alter table public.profiles add column if not exists is_admin boolean not null default false;

create or replace function public.is_approved() returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select status = 'aprovado' from public.profiles where id = auth.uid()), false) $$;
create or replace function public.is_admin() returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select is_admin and status = 'aprovado' from public.profiles where id = auth.uid()), false) $$;
revoke execute on function public.is_approved() from public, anon;
revoke execute on function public.is_admin() from public, anon;
grant execute on function public.is_approved() to authenticated;
grant execute on function public.is_admin() to authenticated;

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
declare first_user boolean;
begin
  select not exists (select 1 from public.profiles where is_admin) into first_user;
  insert into public.profiles (id, name, email, status, is_admin)
  values (new.id, coalesce(nullif(new.raw_user_meta_data->>'name',''), split_part(new.email,'@',1)), new.email,
          case when first_user then 'aprovado' else 'pendente' end, first_user)
  on conflict (id) do nothing;
  return new;
end $$;
revoke execute on function public.handle_new_user() from public, anon, authenticated;

create or replace function public.set_user_status(p_id uuid, p_status text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Apenas administradores podem aprovar cadastros'; end if;
  if p_status not in ('pendente','aprovado','recusado') then raise exception 'Status inválido'; end if;
  if p_id = auth.uid() then raise exception 'Você não pode alterar o seu próprio cadastro'; end if;
  update public.profiles set status = p_status where id = p_id;
end $$;
create or replace function public.set_user_admin(p_id uuid, p_admin boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Apenas administradores'; end if;
  if p_id = auth.uid() then raise exception 'Você não pode alterar o seu próprio acesso de administrador'; end if;
  update public.profiles set is_admin = p_admin where id = p_id and status = 'aprovado';
end $$;
revoke execute on function public.set_user_status(uuid,text) from public, anon;
revoke execute on function public.set_user_admin(uuid,boolean) from public, anon;
grant execute on function public.set_user_status(uuid,text) to authenticated;
grant execute on function public.set_user_admin(uuid,boolean) to authenticated;

drop policy if exists "perfis: logados leem" on public.profiles;
drop policy if exists "perfis: proprio ou aprovados leem" on public.profiles;
create policy "perfis: proprio ou aprovados leem" on public.profiles for select to authenticated
  using (id = (select auth.uid()) or (select public.is_approved()));
revoke update on public.profiles from authenticated;
grant update (name) on public.profiles to authenticated;

drop policy if exists "itens: logados leem"    on public.items;
drop policy if exists "itens: logados criam"   on public.items;
drop policy if exists "itens: logados alteram" on public.items;
drop policy if exists "itens: logados excluem" on public.items;
create policy "itens: aprovados leem"    on public.items for select to authenticated using ((select public.is_approved()));
create policy "itens: aprovados criam"   on public.items for insert to authenticated with check ((select public.is_approved()));
create policy "itens: aprovados alteram" on public.items for update to authenticated using ((select public.is_approved())) with check ((select public.is_approved()));
create policy "itens: aprovados excluem" on public.items for delete to authenticated using ((select public.is_approved()));

drop policy if exists "logs: logados leem"          on public.logs;
drop policy if exists "logs: cada um grava como si" on public.logs;
create policy "logs: aprovados leem"           on public.logs for select to authenticated using ((select public.is_approved()));
create policy "logs: aprovados gravam como si" on public.logs for insert to authenticated with check (by = (select auth.uid()) and (select public.is_approved()));

-- =========================================================
-- 10) Acessos por módulo (unidades + sobreaviso) e itens do Sobreaviso
-- =========================================================
alter table public.profiles add column if not exists perms jsonb not null default '{}'::jsonb;
alter table public.items drop constraint if exists items_kind_check;
alter table public.items add constraint items_kind_check check (kind in ('unit','card','project','task','colab','shift','call'));

create or replace function public.can_access(p_module text, p_level text) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((
    select status = 'aprovado' and (
      is_admin or (p_module is not null and case when p_level = 'edit' then perms->>p_module = 'edit'
                                                  else perms->>p_module in ('view','edit') end))
    from public.profiles where id = auth.uid()), false)
$$;
create or replace function public.item_module(p_kind text, p_id text, p_data jsonb) returns text
language sql stable security definer set search_path = public as $$
  select case
    when p_kind = 'unit' then p_id
    when p_kind in ('card','project') then p_data->>'unitId'
    when p_kind = 'task' then (select i.data->>'unitId' from public.items i where i.kind = 'project' and i.id = p_data->>'projectId')
    when p_kind in ('colab','shift','call') then 'sobreaviso'
  end
$$;
create or replace function public.set_user_perms(p_id uuid, p_perms jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Apenas administradores podem definir acessos'; end if;
  update public.profiles set perms = coalesce(p_perms, '{}'::jsonb) where id = p_id;
end $$;
revoke execute on function public.can_access(text,text) from public, anon;
revoke execute on function public.item_module(text,text,jsonb) from public, anon;
revoke execute on function public.set_user_perms(uuid,jsonb) from public, anon;
grant execute on function public.can_access(text,text) to authenticated;
grant execute on function public.item_module(text,text,jsonb) to authenticated;
grant execute on function public.set_user_perms(uuid,jsonb) to authenticated;

drop policy if exists "itens: aprovados leem"    on public.items;
drop policy if exists "itens: aprovados criam"   on public.items;
drop policy if exists "itens: aprovados alteram" on public.items;
drop policy if exists "itens: aprovados excluem" on public.items;
create policy "itens: leitura por acesso" on public.items for select to authenticated
  using (public.can_access(public.item_module(kind, id, data), 'view'));
create policy "itens: criação por acesso" on public.items for insert to authenticated
  with check (case when kind = 'unit' then public.is_admin() else public.can_access(public.item_module(kind, id, data), 'edit') end);
create policy "itens: edição por acesso" on public.items for update to authenticated
  using (case when kind = 'unit' then public.is_admin() else public.can_access(public.item_module(kind, id, data), 'edit') end)
  with check (case when kind = 'unit' then public.is_admin() else public.can_access(public.item_module(kind, id, data), 'edit') end);
create policy "itens: exclusão por acesso" on public.items for delete to authenticated
  using (case when kind = 'unit' then public.is_admin() else public.can_access(public.item_module(kind, id, data), 'edit') end);

drop policy if exists "logs: aprovados leem" on public.logs;
create policy "logs: leitura por acesso" on public.logs for select to authenticated
  using ((select public.is_admin()) or public.can_access(data->>'unitId', 'view'));

-- =========================================================
-- 11) Nível "portaria" no Sobreaviso: lê só colaboradores e plantões
-- =========================================================
create or replace function public.can_access(p_module text, p_level text) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((
    select status = 'aprovado' and (
      is_admin or (p_module is not null and case
        when p_level = 'edit' then perms->>p_module = 'edit'
        when p_level = 'portaria' then perms->>p_module in ('portaria','view','edit')
        else perms->>p_module in ('view','edit') end))
    from public.profiles where id = auth.uid()), false)
$$;
drop policy if exists "itens: leitura por acesso" on public.items;
create policy "itens: leitura por acesso" on public.items for select to authenticated
  using (public.can_access(public.item_module(kind, id, data), 'view')
         or (kind in ('colab','shift') and public.can_access('sobreaviso', 'portaria')));

-- =========================================================
-- 12) Portaria opera o fluxo de ligações; plano de ação em registro separado ('plan')
-- =========================================================
alter table public.items drop constraint if exists items_kind_check;
alter table public.items add constraint items_kind_check check (kind in ('unit','card','project','task','colab','shift','call','plan'));
create or replace function public.item_module(p_kind text, p_id text, p_data jsonb) returns text
language sql stable security definer set search_path = public as $$
  select case
    when p_kind = 'unit' then p_id
    when p_kind in ('card','project') then p_data->>'unitId'
    when p_kind = 'task' then (select i.data->>'unitId' from public.items i where i.kind = 'project' and i.id = p_data->>'projectId')
    when p_kind in ('colab','shift','call','plan') then 'sobreaviso'
  end
$$;
drop policy if exists "itens: leitura por acesso" on public.items;
create policy "itens: leitura por acesso" on public.items for select to authenticated
  using (public.can_access(public.item_module(kind, id, data), 'view')
         or (kind in ('colab','shift','call') and public.can_access('sobreaviso', 'portaria')));
drop policy if exists "itens: criação por acesso" on public.items;
create policy "itens: criação por acesso" on public.items for insert to authenticated
  with check (case when kind = 'unit' then public.is_admin()
                   else public.can_access(public.item_module(kind, id, data), 'edit')
                        or (kind = 'call' and public.can_access('sobreaviso', 'portaria')) end);
drop policy if exists "itens: edição por acesso" on public.items;
create policy "itens: edição por acesso" on public.items for update to authenticated
  using (case when kind = 'unit' then public.is_admin()
              else public.can_access(public.item_module(kind, id, data), 'edit')
                   or (kind = 'call' and public.can_access('sobreaviso', 'portaria')) end)
  with check (case when kind = 'unit' then public.is_admin()
                   else public.can_access(public.item_module(kind, id, data), 'edit')
                        or (kind = 'call' and public.can_access('sobreaviso', 'portaria')) end);

-- =========================================================
-- 13) Excluir uma conta de login não apaga logs nem o nome nos logs
-- =========================================================
alter table public.logs drop constraint if exists logs_by_fkey;
alter table public.profiles drop constraint if exists profiles_id_fkey;
