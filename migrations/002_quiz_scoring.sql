create function public.submit_marketer_quiz_v2(
  p_id uuid, p_answers jsonb, p_profile jsonb
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  mapping constant jsonb := '[[0,[0,1,2,4]],[1,[5,6,3,2]],[0,[0,3,2,6]],[1,[1,4,5,6]],[0,[0,1,3,4]],[1,[0,2,5,3]],[0,[1,3,4,5]],[1,[0,2,1,6]],[0,[6,2,0,3]],[1,[4,6,3,2]],[0,[5,4,3,0]],[1,[0,1,5,3]]]'::jsonb;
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
  values (p_id,'12-v2',p_answers,p_profile,result,interest)
  on conflict (id) do nothing;
  select jsonb_build_object('result_type',result_type,'interest_type',interest_type)
  into submission from public.quiz_responses where id=p_id;
  return submission;
end;
$$;


revoke all on function public.submit_marketer_quiz_v2(uuid,jsonb,jsonb) from public;
grant execute on function public.submit_marketer_quiz_v2(uuid,jsonb,jsonb) to anon;
