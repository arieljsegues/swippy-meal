create or replace function public.queue_push_test(device_endpoint text)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  insert into swippy_push.queue (device_id, event_key, payload)
  select id, 'test:' || (extract(epoch from now())::bigint / 60),
    jsonb_build_object('title', 'Swippy Meal', 'body', 'Los avisos funcionan en este dispositivo.', 'section', 'menu')
  from swippy_push.devices where endpoint = device_endpoint and user_id = auth.uid()
  on conflict do nothing;
  if not exists (
    select 1 from swippy_push.devices where endpoint = device_endpoint and user_id = auth.uid()
  ) then
    raise exception 'Push device not registered';
  end if;
end;
$$;
