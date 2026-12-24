-- 935_minhas_chamadas_paginacao.sql
--
-- minhas_chamadas pagina por cursor: seguindo o proximo_cursor, cada chamada aparece uma vez, na ordem (mais nova primeiro;
-- no empate de criada_em, maior id primeiro). O cursor montado com o item 21, que não era devolvido, somado ao `<` da
-- página seguinte, pulava uma chamada por página, para o profissional e para a casa.
--
-- São 41 chamadas da casa X ao profissional A, com limite 20 (20 + 20 + 1). A chamada n (1 a 41) é a n-ésima da lista
-- esperada: o criada_em empata de três em três, então as duas viradas de página (20/21 e 40/41) caem dentro de um empate.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = extensions, public, pg_temp;

insert into privado.ambiente (id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;

insert into privado.recurso (chave, ligado) values ('chamada_direta', true)
on conflict (chave) do update set ligado = true;

select set_config('frila.agora', '2026-11-20 14:00:00-03', true);

select plan(9);

create function pg_temp.como(conta uuid, sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  execute 'set local role authenticated';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', conta, 'role', 'authenticated')::text, true);
  execute sql into r;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return r;
end $$;

-- O id da n-ésima chamada da lista esperada: quanto menor o n, maior o id, que é o desempate da ordem.
create function pg_temp.id_da(n int) returns uuid language sql immutable as $$
  select ('93500000-0000-4000-8000-' || lpad((1000 - n)::text, 12, '0'))::uuid
$$;

create function pg_temp.esperadas(de int, ate int) returns text[] language sql as $$
  select array_agg(pg_temp.id_da(n)::text order by n) from generate_series(de, ate) n
$$;

-- Segue o proximo_cursor até o fim, como o app. O teto de 10 voltas impede laço sem fim se o cursor não avançar.
create function pg_temp.percorrer(conta uuid, out ids text[], out paginas int[]) language plpgsql as $$
declare v_pagina jsonb; v_cursor text; v_volta int := 0;
begin
  ids := '{}';
  paginas := '{}';
  loop
    v_volta := v_volta + 1;
    v_pagina := pg_temp.como(conta, format('select public.minhas_chamadas(cursor => %L, limite => 20)', v_cursor));
    ids := ids || array(select item ->> 'id'
                          from jsonb_array_elements(v_pagina -> 'itens') with ordinality i(item, ordem)
                         order by ordem);
    paginas := paginas || jsonb_array_length(v_pagina -> 'itens');
    v_cursor := v_pagina ->> 'proximo_cursor';
    exit when v_cursor is null or v_volta = 10;
  end loop;
end $$;

-- ── Contas ───────────────────────────────────────────────────────────────────────
insert into auth.users (id, aud, role, email) values
  ('93500000-0000-4000-8000-000000000001', 'authenticated', 'authenticated', 'prof935@frila.test'),
  ('93500000-0000-4000-8000-000000000003', 'authenticated', 'authenticated', 'dono935@frila.test');

insert into public.usuario (id, perfil, nome, telefone, email, nascimento, estado, termos_versao, termos_aceite_em) values
  ('93500000-0000-4000-8000-000000000001', 'profissional', 'Profissional A', '+5561999935001', 'prof935@frila.test', '1995-05-10', 'ativa', '1.0', now()),
  ('93500000-0000-4000-8000-000000000003', 'contratante', 'Dono da X', '+5561999935003', 'dono935@frila.test', '1988-03-03', 'ativa', '1.0', now());

insert into public.profissional (id, usuario_id, ponto_base) values
  ('93500000-0000-4000-8000-000000000011', '93500000-0000-4000-8000-000000000001', 'POINT(-47.8825 -15.7942)'::extensions.geography);

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa) values
  ('93500000-0000-4000-8000-000000000021', 'Casa X', '11222333000181', 'food_service', 'CLS 201 Bloco B', 'POINT(-47.8825 -15.7942)'::extensions.geography, 'Plano Piloto');

insert into public.membro_estabelecimento (estabelecimento_id, usuario_id, papel) values
  ('93500000-0000-4000-8000-000000000021', '93500000-0000-4000-8000-000000000003', 'administrador');

-- ── 41 chamadas ──────────────────────────────────────────────────────────────────
-- Uma vaga por chamada (chamada_uma_por_vaga_e_profissional) e nenhuma aberta (chamada_uma_aberta_por_par).
do $$
declare v_vaga uuid;
begin
  for n in 1..41 loop
    insert into public.vaga (
      estabelecimento_id, funcao_id, inicio_em, fim_em, local, regiao_administrativa, ponto,
      valor_centavos, posicoes, publicado_por, modo, origem, chave_cliente,
      inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local
    )
    select '93500000-0000-4000-8000-000000000021', f.id, '2026-11-21 18:00:00-03', '2026-11-21 23:00:00-03',
           'Local', 'Plano Piloto', 'POINT(-47.8825 -15.7942)'::extensions.geography, 15000, 1,
           '93500000-0000-4000-8000-000000000003', 'urgencia', 'chamada_direta', gen_random_uuid(),
           false, false, false, 'Responsável'
      from public.funcao f
     limit 1
    returning id into v_vaga;

    insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, estado, expira_em, criada_em, chave)
    values (pg_temp.id_da(n), v_vaga, '93500000-0000-4000-8000-000000000011', '93500000-0000-4000-8000-000000000021',
            '93500000-0000-4000-8000-000000000003', 'recusada', '2026-11-20 20:00:00-03',
            timestamptz '2026-11-20 13:00:00.123456-03' - make_interval(mins => (n - 1) / 3), gen_random_uuid());
  end loop;
end $$;

-- ── Profissional ─────────────────────────────────────────────────────────────────
create temp table do_profissional as select * from pg_temp.percorrer('93500000-0000-4000-8000-000000000001');

select is((select paginas from do_profissional), array[20, 20, 1], 'profissional: três páginas, de 20, 20 e 1');
select is((select count(distinct i)::int from do_profissional, unnest(ids) i), 41,
  'profissional: as 41 chamadas aparecem');
select is((select ids from do_profissional), pg_temp.esperadas(1, 41),
  'profissional: cada uma aparece uma vez, da mais nova para a mais antiga, também no empate');

-- ── Casa ─────────────────────────────────────────────────────────────────────────
create temp table da_casa as select * from pg_temp.percorrer('93500000-0000-4000-8000-000000000003');

select is((select paginas from da_casa), array[20, 20, 1], 'casa: três páginas, de 20, 20 e 1');
select is((select count(distinct i)::int from da_casa, unnest(ids) i), 41, 'casa: as 41 chamadas aparecem');
select is((select ids from da_casa), pg_temp.esperadas(1, 41),
  'casa: cada uma aparece uma vez, da mais nova para a mais antiga, também no empate');

-- ── Cursor emitido antes do conserto ─────────────────────────────────────────────
-- Apontava para o item 21, no mesmo formato. Continua aceito e segue do 22 em diante, como na hora em que foi emitido.
create temp table antiga as
  select pg_temp.como('93500000-0000-4000-8000-000000000001', format(
           'select public.minhas_chamadas(cursor => %L, limite => 20)',
           (select encode(convert_to(criada_em::text || '#' || id::text, 'UTF8'), 'base64')
              from public.chamada where id = pg_temp.id_da(21)))) as j;

select is(
  array(select item ->> 'id' from antiga, jsonb_array_elements(j -> 'itens') with ordinality i(item, ordem) order by ordem),
  pg_temp.esperadas(22, 41),
  'cursor antigo: aceito, devolve do item 22 ao 41');
select is((select j ->> 'proximo_cursor' from antiga), null, 'cursor antigo: sem mais itens, proximo_cursor é null');

-- O cursor novo aponta para o último item entregue.
select is(
  split_part(convert_from(decode(pg_temp.como('93500000-0000-4000-8000-000000000001',
    'select public.minhas_chamadas(limite => 20)') ->> 'proximo_cursor', 'base64'), 'UTF8'), '#', 2),
  pg_temp.id_da(20)::text,
  'o proximo_cursor da primeira página aponta para o item 20, o último devolvido');

select * from finish();
rollback;
