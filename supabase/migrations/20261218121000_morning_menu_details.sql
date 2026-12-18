-- Refine the text of the existing daily menu notification.
begin;

create or replace function swippy_push.morning_summary(menu_day date)
returns text
language sql stable security definer set search_path = ''
as $$
  with days as (
    select menu_day as meal_day, 'Hoy'::text as day_label
    union all
    select menu_day + 1, 'Mañana'
  ), meals(meal_type, meal_label, meal_order) as (
    values ('lunch', 'comida', 1), ('dinner', 'cena', 2)
  )
  select string_agg(
    days.day_label || ' ' || meals.meal_label || ': ' ||
    case
      when s.special_label = 'NO_DISPONIBLE' then 'Fuera de casa'
      else coalesce(nullif(d.name, ''), nullif(s.special_label, ''), 'Sin planificar')
    end ||
    case when d.id is not null
      and s.special_label is distinct from 'NO_DISPONIBLE'
      and s.is_for_one is true then ' para 1' else '' end ||
    case
      when d.id is not null and s.special_label is distinct from 'NO_DISPONIBLE'
        and s.needs_defrost is true then
        case when days.meal_day = menu_day then ' · 🧊 Revisar descongelado'
             else ' · 🧊 Descongelar hoy' end
      else ''
    end ||
    case when d.id is not null and s.special_label is distinct from 'NO_DISPONIBLE'
      and s.needs_shopping is true then ' · 🛒 Comprar' else '' end,
    E'\n' order by days.meal_day, meals.meal_order
  )
  from days cross join meals
  left join public.weekly_menus m
    on m.household_id = 'f6182e7d-ae8e-418c-b828-4ac925a51781'
   and m.week_start = date_trunc('week', days.meal_day::timestamp)::date
  left join public.meal_slots s
    on s.menu_id = m.id
   and s.day_of_week = extract(isodow from days.meal_day)::int - 1
   and s.meal_type::text = meals.meal_type
  left join public.dishes d on d.id = s.dish_id;
$$;

revoke all on function swippy_push.morning_summary(date) from public, anon, authenticated;

commit;
