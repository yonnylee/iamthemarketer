create table public.quiz_responses (
  id uuid primary key,
  created_at timestamptz not null default now(),
  version text not null,
  answers jsonb not null,
  profile jsonb not null,
  result_type integer check (result_type between 0 and 6),
  interest_type integer not null check (interest_type between 0 and 6)
);
create table public.coffee_preferences (
  response_id uuid primary key references public.quiz_responses(id) on delete cascade,
  created_at timestamptz not null default now(),
  career text not null,
  role text not null,
  reason text not null
);
create table public.coffee_contacts (
  response_id uuid primary key references public.coffee_preferences(response_id) on delete cascade,
  email text not null,
  consent_at timestamptz not null default now()
);
alter table public.quiz_responses enable row level security;
alter table public.coffee_preferences enable row level security;
alter table public.coffee_contacts enable row level security;
revoke all on public.quiz_responses, public.coffee_preferences, public.coffee_contacts from anon, authenticated;


create function public.submit_marketer_quiz(
  p_id uuid, p_answers jsonb, p_profile jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  mapping constant jsonb := '[[0,[0,1,2,4]],[1,[5,6,3,2]],[0,[0,3,2,6]],[1,[1,4,5,6]],[0,[0,1,3,4]],[1,[0,2,5,3]],[0,[1,3,4,5]],[1,[0,2,1,6]],[0,[6,2,0,3]],[1,[4,6,1,5]],[0,[5,4,3,1]],[1,[2,3,6,5]]]'::jsonb;
  result integer;
  interest integer;
  submission jsonb;
begin
  if jsonb_typeof(p_answers) is distinct from 'array'
     or jsonb_typeof(p_profile) is distinct from 'object'
     or length(p_profile::text) > 1800 then
    raise exception 'Invalid submission';
  end if;
  if jsonb_array_length(p_answers) <> 12 or exists (
    select 1 from jsonb_array_elements(p_answers) with ordinality as item(value, i)
    where value::text not in ('-1','0','1','2','3')
       or (value::text = '-1' and i % 2 = 0)
  ) then raise exception 'Invalid answers'; end if;

  with choices as (
    select (question->>0)::integer as axis,
           option_type::text::integer as type_id,
           ((p_answers->>(q.i::integer-1))::integer = o.i-1)::integer as hit
    from jsonb_array_elements(mapping) with ordinality q(question,i)
    cross join lateral jsonb_array_elements(question->1) with ordinality o(option_type,i)
    where (p_answers->>(q.i::integer-1))::integer >= 0
  ), ranked as (
    select distinct on (axis) axis,type_id from choices group by axis,type_id
    having sum(hit)>0
    order by axis, avg(hit) desc, sum(hit) desc, type_id
  )
  select max(type_id) filter (where axis=0), max(type_id) filter (where axis=1)
  into result, interest from ranked;

  insert into public.quiz_responses(id,version,answers,profile,result_type,interest_type)
  values (p_id,'12-v1',p_answers,p_profile,result,interest)
  on conflict (id) do nothing;
  select jsonb_build_object('result_type',result_type,'interest_type',interest_type)
  into submission from public.quiz_responses where id=p_id;
  return submission;
end;
$$;

create function public.submit_marketer_coffee(
  p_id uuid, p_career text, p_role text, p_reason text, p_email text
) returns void language plpgsql security definer set search_path = '' as $$
begin
  if length(btrim(p_career)) not between 1 and 80
     or length(btrim(p_role)) not between 1 and 120
     or length(btrim(p_reason)) not between 1 and 500
     or (p_email is not null and (length(p_email) > 254 or p_email !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$')) then
    raise exception 'Invalid coffee chat submission';
  end if;
  insert into public.coffee_preferences(response_id,career,role,reason)
  values (p_id,btrim(p_career),btrim(p_role),btrim(p_reason))
  on conflict (response_id) do nothing;
  if p_email is not null then
    insert into public.coffee_contacts(response_id,email)
    values (p_id,btrim(p_email))
    on conflict (response_id) do nothing;
  end if;
end;
$$;
revoke all on function public.submit_marketer_quiz(uuid,jsonb,jsonb) from public;
revoke all on function public.submit_marketer_coffee(uuid,text,text,text,text) from public;
grant execute on function public.submit_marketer_quiz(uuid,jsonb,jsonb) to anon;
grant execute on function public.submit_marketer_coffee(uuid,text,text,text,text) to anon;
