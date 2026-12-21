-- =====================================================================
-- Ski-Fantasy · Update 21.12.2026
-- 1) Status-Update Verletzte/Rücktritte  2) Transferzeit-Ausnahmen
-- Einmal im SQL Editor ausführen. Gefahrlos mehrfach ausführbar.
-- =====================================================================

-- ---------- 1) Status ----------
-- Zurück im Weltcup: Markierung entfernen
update athletes set status = null, status_note = null
 where id in ('sofia-goggia', 'lauren-macuga', 'cyprien-sarrazin', 'marcel-hirscher');

update athletes set status = 'retired', status_note = 'Rücktritt (Nov. 2026)' where id = 'federica-brignone';

update athletes set status = 'out', status_note = v.note
from (values
  ('malorie-blanc',        'Saison-Aus: Kreuzbandriss (Training Copper Mountain, Anfang Dez.)'),
  ('timon-haugan',         'Saison-Aus: Kreuzband/Meniskus (Val d''Isère, 12.12.)'),
  ('patrick-feurstein',    'Saison-Aus: Kreuzbandriss (Val d''Isère, 12.12.)'),
  ('tommaso-sala',         'Saison-Aus: Kreuzbandriss (Training Gurgl, Nov.)'),
  ('melanie-meillard',     'Saison-Aus: Kreuzband/Meniskus (Training Levi)'),
  ('romane-miradoli',      'Saison-Aus: Schienbeinbruch (Beaver Creek, 13.12.)'),
  ('martina-peterlini',    'Saison-Aus: Kreuzband/Meniskus (Training, Dez.)'),
  ('eirik-hystad-solberg', 'Kreuzbandriss (Training Aspen, Anfang Dez.) – Saison-Aus erwartet'),
  ('alessio-miggiano',     'Saison-Aus: Schienbeinkopfbruch (Training Beaver Creek)'),
  ('estelle-alphand',      'Saison-Aus: Kreuzbandriss (Europacup St. Moritz, 9.12.)')
) as v(id, note)
where athletes.id = v.id;

update athletes set status = 'doubt', status_note = 'Brustmuskel-OP (Anfang Dez.) – Rückkehr offen, WM-Start fraglich'
 where id = 'sara-hector';

-- Ausgefallene/zurückgetretene von allen Draft-Wunschlisten entfernen (falls noch vorhanden)
update draft_wish w set list = (select coalesce(array_agg(x order by o), '{}') from unnest(w.list) with ordinality as t(x, o)
  where x not in (select id from athletes where status in ('retired', 'out')));

-- ---------- 2) Transferzeit-Ausnahmen ----------
-- Normal: Montag 12:00. Gibt es am Montag ein Rennen vor 12:00, laufen die Transfers vor dem ersten Start.
create table if not exists transfer_times (
  week date primary key,            -- Montag der Woche
  run_at timestamptz not null,
  note text
);
alter table transfer_times enable row level security;

insert into transfer_times (week, run_at, note) values
  ('2026-12-28', '2026-12-28 09:30:00 Europe/Zurich', 'Dachstein RS Frauen 10:00, Bormio Abfahrt Männer 11:30')
on conflict (week) do update set run_at = excluded.run_at, note = excluded.note;

create or replace view v_transfer_times as select week, run_at, note from transfer_times;
grant select on v_transfer_times to anon, authenticated;

create or replace function tick() returns void
language plpgsql security definer set search_path = public as $$
declare s settings; wk timestamptz; wd date;
begin
  select * into s from settings where id = 1;
  if not s.order_drawn and now() >= s.order_draw_at then perform do_draw_order(); end if;
  select * into s from settings where id = 1;
  if s.order_drawn and not s.draft_done and now() >= s.draft_at then perform do_draft(); end if;
  select * into s from settings where id = 1;
  wd := date_trunc('week', now() at time zone 'Europe/Zurich')::date;
  wk := coalesce((select run_at from transfer_times where week = wd),
                 ((wd::timestamp + interval '12 hours') at time zone 'Europe/Zurich'));
  if s.draft_done and now() >= wk and wk > s.draft_at and (s.last_transfer_run is null or s.last_transfer_run < wk) then
    perform do_transfers();
  end if;
  begin perform ingest_poll();
  exception when others then
    update settings set last_ingest_status = 'Fehler: ' || left(sqlerrm, 200) where id = 1;
  end;
end $$;
revoke execute on function tick() from public;
do $$ begin revoke execute on function tick() from anon, authenticated;
exception when undefined_object then null; end $$;

select 'Update 21.12. ok' as status,
  (select count(*) filter (where status = 'out') from athletes) as saison_aus,
  (select count(*) filter (where status = 'doubt') from athletes) as fraglich,
  (select count(*) filter (where status = 'retired') from athletes) as ruecktritt,
  (select string_agg(to_char(run_at at time zone 'Europe/Zurich', 'DD.MM. HH24:MI'), ', ') from transfer_times) as transfer_ausnahmen;
