create extension if not exists pg_cron;
create extension if not exists pg_net;

create schema swippy_push;
revoke all on schema swippy_push from public, anon, authenticated;

-- This app currently uses a single household and allows account sign-up.
-- Only accounts enabled by the household administrator can receive its data.
create table swippy_push.members (
  user_id uuid primary key references auth.users(id) on delete cascade
);

create table swippy_push.devices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references swippy_push.members(user_id) on delete cascade,
  endpoint text not null unique,
  subscription jsonb not null,
  morning boolean not null,
  extras boolean not null
);

create table swippy_push.queue (
  id uuid primary key default gen_random_uuid(),
  device_id uuid not null references swippy_push.devices(id) on delete cascade,
  event_key text not null,
  payload jsonb not null,
  created_at timestamptz not null default now(),
  next_attempt_at timestamptz not null default now(),
  attempts integer not null default 0,
  finished_at timestamptz,
  last_status integer,
  unique (device_id, event_key)
);

create index on swippy_push.queue (next_attempt_at) where finished_at is null;

alter table swippy_push.members enable row level security;
alter table swippy_push.devices enable row level security;
alter table swippy_push.queue enable row level security;

create function public.get_push_settings(device_endpoint text)
returns jsonb language sql security definer set search_path = ''
as $$
  select jsonb_build_object(
    'public_key', (
      select decrypted_secret from vault.decrypted_secrets
      where name = 'swippy_vapid_public'
        and exists (select 1 from swippy_push.members where user_id = auth.uid())
    ),
    'device', (
      select jsonb_build_object('morning', morning, 'extras', extras)
      from swippy_push.devices where endpoint = device_endpoint and user_id = auth.uid()
    )
  );
$$;

create function public.save_push_device(subscription jsonb, morning_enabled boolean, extras_enabled boolean)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  device_endpoint text := subscription ->> 'endpoint';
  device_id_saved uuid;
begin
  if auth.uid() is null or not exists (
    select 1 from swippy_push.members where user_id = auth.uid()
  ) then
    raise exception 'Push membership required';
  end if;

  if device_endpoint is null or length(device_endpoint) > 2048
    or device_endpoint !~ '^https://(fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com|([a-z0-9-]+\.)*push\.apple\.com)/'
    or coalesce(subscription #>> '{keys,p256dh}', '') !~ '^[A-Za-z0-9_-]{87}$'
    or coalesce(subscription #>> '{keys,auth}', '') !~ '^[A-Za-z0-9_-]{22}$'
  then
    raise exception 'Unsupported push subscription';
  end if;

  insert into swippy_push.devices as d (user_id, endpoint, subscription, morning, extras)
  values (
    auth.uid(), device_endpoint,
    jsonb_build_object('endpoint', device_endpoint, 'keys', jsonb_build_object(
      'p256dh', subscription #>> '{keys,p256dh}', 'auth', subscription #>> '{keys,auth}'
    )),
    morning_enabled, extras_enabled
  )
  on conflict (endpoint) do update set
    subscription = excluded.subscription, morning = excluded.morning, extras = excluded.extras
  where d.user_id = auth.uid()
  returning id into device_id_saved;
  if device_id_saved is null then
    raise exception 'Push endpoint belongs to another account';
  end if;

  delete from swippy_push.queue
  where device_id = device_id_saved and finished_at is null
    and ((not morning_enabled and event_key like 'morning:%')
      or (not extras_enabled and event_key like 'extra:%'));
end;
$$;

create function public.remove_push_device(device_endpoint text)
returns void language sql security definer set search_path = ''
as $$
  delete from swippy_push.devices where endpoint = device_endpoint and user_id = auth.uid();
$$;

create function public.queue_push_test(device_endpoint text)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  insert into swippy_push.queue (device_id, event_key, payload)
  select id, 'test:' || (extract(epoch from now())::bigint / 60),
    jsonb_build_object('title', 'sWIPPY MEAL', 'body', 'Los avisos funcionan en este dispositivo.', 'section', 'menu')
  from swippy_push.devices where endpoint = device_endpoint and user_id = auth.uid()
  on conflict do nothing;
  if not exists (
    select 1 from swippy_push.devices where endpoint = device_endpoint and user_id = auth.uid()
  ) then
    raise exception 'Push device not registered';
  end if;
end;
$$;

create function swippy_push.on_extra()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.household_id = 'f6182e7d-ae8e-418c-b828-4ac925a51781' then
    insert into swippy_push.queue (device_id, event_key, payload)
    select id, 'extra:' || new.id,
      jsonb_build_object('title', 'Lista de la compra', 'body', 'Se ha añadido: ' || left(new.name, 160), 'section', 'shopping')
    from swippy_push.devices where extras and user_id is distinct from auth.uid()
    on conflict do nothing;
  end if;
  return new;
end;
$$;

create trigger queue_shopping_extra_push
after insert on public.shopping_extras
for each row execute function swippy_push.on_extra();

create function swippy_push.queue_morning()
returns void language plpgsql security definer set search_path = ''
as $$
declare
  madrid_now timestamp := now() at time zone 'Europe/Madrid';
  today date := madrid_now::date;
  summary text;
begin
  if madrid_now::time < time '08:00' or madrid_now::time >= time '09:00' then
    return;
  end if;
  select concat_ws(E'\n',
    'Descongelar: ' || string_agg(distinct left(d.name, 100), ', ' order by left(d.name, 100)) filter (where s.needs_defrost),
    'Comprar: ' || string_agg(distinct left(d.name, 100), ', ' order by left(d.name, 100)) filter (where s.needs_shopping))
  into summary
  from public.weekly_menus m
  join public.meal_slots s on s.menu_id = m.id
  join public.dishes d on d.id = s.dish_id
  where m.household_id = 'f6182e7d-ae8e-418c-b828-4ac925a51781'
    and m.week_start = date_trunc('week', madrid_now)::date
    and s.day_of_week = extract(isodow from today)::int - 1
    and s.special_label is distinct from 'NO_DISPONIBLE';

  if summary <> '' then
    insert into swippy_push.queue (device_id, event_key, payload)
    select id, 'morning:' || to_char(today, 'YYYY-MM-DD'),
      jsonb_build_object('title', 'Para el menú de hoy', 'body', left(summary, 380), 'section', 'menu')
    from swippy_push.devices where morning
    on conflict do nothing;
  end if;
end;
$$;

create function public.claim_push_deliveries()
returns table (id uuid, subscription jsonb, event_key text, payload jsonb, attempts integer)
language sql security definer set search_path = ''
as $$
  with pending as (
    select q.id
    from swippy_push.queue q
    where q.finished_at is null and q.attempts < 5
      and q.next_attempt_at <= now() and q.created_at > now() - interval '1 hour'
    order by q.next_attempt_at, q.id
    limit 10 for update skip locked
  ), claimed as (
    update swippy_push.queue q
    set attempts = q.attempts + 1, next_attempt_at = now() + interval '2 minutes'
    from pending where q.id = pending.id
    returning q.*
  )
  select q.id, d.subscription, q.event_key, q.payload, q.attempts
  from claimed q join swippy_push.devices d on d.id = q.device_id;
$$;

create function public.finish_push_delivery(delivery_id uuid, attempt integer, status_code integer)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if status_code in (404, 410) then
    delete from swippy_push.devices d using swippy_push.queue q
    where q.id = delivery_id and q.attempts = attempt and q.finished_at is null and q.device_id = d.id;
  else
    update swippy_push.queue q
    set last_status = status_code,
        finished_at = case
          when attempt >= 5 or (status_code between 200 and 499 and status_code not in (408, 429)) then now()
        end,
        next_attempt_at = now() + make_interval(mins => attempt)
    where q.id = delivery_id and q.attempts = attempt and q.finished_at is null;
  end if;
end;
$$;

revoke execute on function public.get_push_settings(text), public.save_push_device(jsonb, boolean, boolean),
  public.remove_push_device(text), public.queue_push_test(text) from public, anon, authenticated;
grant execute on function public.get_push_settings(text), public.save_push_device(jsonb, boolean, boolean),
  public.remove_push_device(text), public.queue_push_test(text) to authenticated;

revoke execute on function public.claim_push_deliveries(), public.finish_push_delivery(uuid, integer, integer)
  from public, anon, authenticated;
grant execute on function public.claim_push_deliveries(), public.finish_push_delivery(uuid, integer, integer)
  to service_role;

create function swippy_push.tick()
returns void language plpgsql security definer set search_path = ''
as $$
declare
  project_url text := (select decrypted_secret from vault.decrypted_secrets where name = 'swippy_project_url');
  worker_token text := (select decrypted_secret from vault.decrypted_secrets where name = 'swippy_push_worker_token');
begin
  if project_url is null or worker_token is null then
    return;
  end if;
  perform swippy_push.queue_morning();
  delete from swippy_push.queue where created_at < now() - interval '7 days';
  if exists (
    select 1 from swippy_push.queue where finished_at is null and attempts < 5
      and next_attempt_at <= now() and created_at > now() - interval '1 hour'
  ) then
    perform net.http_post(
      url := rtrim(project_url, '/') || '/functions/v1/send-push',
      headers := jsonb_build_object('Content-Type', 'application/json', 'X-Swippy-Push-Token', worker_token),
      timeout_milliseconds := 20000
    );
  end if;
end;
$$;

select cron.schedule('swippy-web-push', '* * * * *', 'select swippy_push.tick()');
