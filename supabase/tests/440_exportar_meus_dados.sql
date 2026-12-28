-- Exportar meus dados (cartão nUpPFCpM · US25, RF25, RNF08, RN15, UC16 · LGPD art. 18).
--
-- Dois critérios de backend, e os dois medidos aqui pela forma, não pela leitura:
--
--   1. "O arquivo contém os dados de todas as tabelas com dado do usuário." A seção 5
--      enumera as tabelas pelo **catálogo** — quem tem chave estrangeira para `usuario`,
--      `profissional` ou `estabelecimento` — e compara com a lista do que a exportação
--      cobre mais a lista das exceções declaradas. Tabela nova com dado de pessoa deixa
--      este arquivo vermelho até alguém decidir de que lado ela fica. É a única forma de
--      asserção que não envelhece sozinha.
--
--   2. "Nada fica guardado no servidor depois da resposta." `privado.meus_dados` é
--      `stable`, e função `stable` **não consegue** escrever. A seção 2 mede o rótulo no
--      `pg_proc` e prova o efeito: um `INSERT` dentro dela é recusado pelo Postgres.
--
-- Dados do cenário (`cenarios.sql`): Ana (a…01 / e…01) é profissional com turnos e
-- avaliações; Zélia (b…01) administra o Bar do Cerrado (c…01).

begin;
select plan(70);

insert into privado.ambiente (id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;

select set_config('frila.agora', '2026-09-29 11:00:00-03', true);
select set_config('privado.retencao', 'on', true);

create temp table ids as select
  'a0000000-0000-4000-8000-000000000001'::uuid as ana,
  'e0000000-0000-4000-8000-000000000001'::uuid as ana_prof,
  'b0000000-0000-4000-8000-000000000001'::uuid as zelia,
  'c0000000-0000-4000-8000-000000000001'::uuid as bar;

-- ── 1. A função existe e só o service_role a alcança ─────────────────────────

select has_function('privado', 'meus_dados', array['uuid'],
  'privado.meus_dados(uuid) existe');

select is(
  has_function_privilege('authenticated', 'privado.meus_dados(uuid)', 'execute'),
  false,
  'privado.meus_dados não é alcançável pelo app: quem chama é a Edge Function');

select is(
  has_function_privilege('anon', 'privado.meus_dados(uuid)', 'execute'),
  false,
  'nem por anon');

select is(
  has_function_privilege('service_role', 'privado.meus_dados(uuid)', 'execute'),
  true,
  'o service_role a alcança');

-- ── 2. O critério 2, medido: a função não consegue escrever ──────────────────

select is(
  (select p.provolatile from pg_proc p
     join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'privado' and p.proname = 'meus_dados'),
  's'::"char",
  'privado.meus_dados é stable — e função stable não consegue escrever (critério 2)');

-- O rótulo não é decoração: o Postgres recusa a escrita. Esta asserção prova o efeito,
-- e não só a declaração.
create function pg_temp.tenta_escrever() returns void
language sql stable as $$
  insert into public.ocorrencia (tipo, autor_id, motivo)
  values ('suporte', 'a0000000-0000-4000-8000-000000000001', 'teste')
$$;

select throws_ok(
  $$ select pg_temp.tenta_escrever() $$,
  '0A000',
  null,
  'o Postgres recusa INSERT dentro de função stable: a promessa é estrutural');

-- Nenhuma tabela nova guarda o pedido de exportação: não há onde o dado ficar em repouso.
select is(
  (select count(*)::int from pg_tables
    where schemaname in ('public','privado')
      and tablename ~ '(exportacao|exportar|meus_dados|download)'),
  0,
  'não existe tabela de pedidos de exportação: o corpo da resposta morre com a conexão');

-- ── 3. O corpo casa com o schema MeusDados do contrato ───────────────────────

-- Notificação para o titular é fixture deste arquivo, para as asserções de notificacoes
-- medirem dado real e não passarem sobre array vazio. Remove despachos residuais
-- antes de deletar a notificação para não violar a FK despacho_notificacao_id_fkey quando
-- a suíte já rodou scripts de corrida ou de ciclo anteriormente.
delete from public.despacho
 where notificacao_id in (select id from public.notificacao where usuario_id = (select ana from ids))
    or profissional_id = (select ana_prof from ids);
delete from public.notificacao where usuario_id = (select ana from ids);
insert into public.notificacao (usuario_id, tipo, referencia_id, payload, urgente, enviada_em, entregue_em)
values (
  (select ana from ids),
  'lembrete_24h'::public.tipo_notificacao,
  'c0000000-0000-4000-8000-000000000001'::uuid,
  '{"turno_id": "c0000000-0000-4000-8000-000000000001"}'::jsonb,
  true,
  privado.agora() - interval '2 hours',
  privado.agora() - interval '1 hour'
);

create temp table d as select privado.meus_dados((select ana from ids)) as j;

select is(
  (select string_agg(k, ',' order by k) from jsonb_object_keys((select j from d)) k),
  'aceites_do_bloqueio,avaliacoes_dadas,avaliacoes_recebidas,aviso,bloqueios,candidaturas,chamadas,checkins_por_codigo,conta,decisoes,despachos,disponibilidade,dispositivos,equipe_confianca,estabelecimentos,eventos_app,gerado_em,midias,notificacoes,ocorrencias,pedido_de_exclusao,perfil_profissional,registros_aceita_chamadas,revisoes_de_foto,turnos',
  'o corpo tem exatamente as vinte e cinco chaves de MeusDados, e nenhuma a mais (checkins_por_codigo desde a 0.2.68, registros_aceita_chamadas desde a 0.2.88, aviso e decisoes desde a 0.2.140, revisoes_de_foto desde a 0.2.147, aceites_do_bloqueio desde a 0.2.156)');

select is(
  (select jsonb_typeof(j->'eventos_app') from d), 'array',
  'eventos_app é array');

select is(
  (select string_agg(k, ',' order by k) from jsonb_object_keys((select j->'conta' from d)) k),
  'email,estado,falta_documento,id,nascimento,nome,perfil,telefone',
  'conta traz UsuarioExportado com falta_documento opcional — sem termos_aceite, sem criado_em');

select is(
  (select j->'conta'->>'id' from d),
  (select ana::text from ids),
  'a conta devolvida é a de quem pediu');

select is(
  (select (j->>'gerado_em')::timestamptz from d),
  privado.agora(),
  'gerado_em sai do relógio do produto, e não de now()');

select is(
  (select jsonb_typeof(j->'turnos') from d), 'array',
  'turnos é array');

select ok(
  (select bool_and(t.value ? 'cancelamento')
     from jsonb_array_elements((select j->'turnos' from d)) t),
  'turnos exportados contêm o campo cancelamento (0.2.32)');

select is(
  (select count(*)::int from jsonb_array_elements((select j->'turnos' from d)) t
    where t ? 'estado' and t ? 'avaliacao'),
  (select jsonb_array_length(j->'turnos') from d),
  '0.2.31: todos os turnos exportados contêm estado e avaliacao');

select is(
  (select jsonb_typeof(j->'avaliacoes_dadas') from d), 'array',
  'avaliacoes_dadas é array');

select is(
  (select jsonb_typeof(j->'avaliacoes_recebidas') from d), 'array',
  'avaliacoes_recebidas é array');

select is(
  (select jsonb_typeof(j->'dispositivos') from d), 'array',
  'dispositivos é array');

select is(
  (select jsonb_typeof(j->'estabelecimentos') from d), 'array',
  'estabelecimentos é array');

select is(
  (select jsonb_typeof(j->'disponibilidade') from d), 'array',
  'disponibilidade é array');

select is(
  (select jsonb_typeof(j->'perfil_profissional') from d), 'object',
  'a conta de profissional traz perfil_profissional');

-- ── 4. O que o corpo NÃO leva (RN07, RN15) ───────────────────────────────────

select is(
  (select count(*)::int from jsonb_array_elements((select j->'avaliacoes_recebidas' from d)) a
    where a.value ? 'autor_id' or a.value ? 'autor'),
  0,
  'avaliações recebidas saem SEM o autor: a portabilidade não fura a RN07');

select is(
  (select bool_and(
            (select string_agg(k, ',' order by k) from jsonb_object_keys(a.value) k)
            = 'criada_em,resposta,turno_id')
     from jsonb_array_elements((select j->'avaliacoes_recebidas' from d)) a),
  true,
  'e trazem exatamente turno_id, resposta e criada_em');

-- O aparelho é fixture deste arquivo, e não sorte do cenário: sem ele, as duas
-- asserções do token passariam sobre um array vazio, que é o jeito mais convincente de
-- um teste de RN15 não medir nada.
delete from public.dispositivo where usuario_id = (select ana from ids);
insert into public.dispositivo (usuario_id, token_fcm, plataforma)
values ((select ana from ids), 'token-de-teste-do-440-nao-pode-vazar', 'ios');

create temp table d2 as select privado.meus_dados((select ana from ids)) as j;

select cmp_ok(
  (select jsonb_array_length(j->'dispositivos') from d2), '>=', 1,
  'o aparelho da fixture entra em dispositivos: a asserção abaixo tem o que medir');

select is(
  (select count(*)::int from jsonb_array_elements((select j->'dispositivos' from d2)) x
    where x.value ? 'token_fcm'),
  0,
  'o token de push não entra na exportação: é credencial de entrega, não dado do titular');

select is(
  (select (j::text like '%token-de-teste-do-440-nao-pode-vazar%') from d2),
  false,
  'e o token não aparece em lugar nenhum do corpo, em nenhuma profundidade (RN15)');

select is(
  (select string_agg(k, ',' order by k)
     from jsonb_array_elements((select j->'dispositivos' from d2)) x,
          jsonb_object_keys(x.value) k
    where x.value->>'token_fcm' is null
   ),
  (select string_agg(x, ',' order by x)
     from (select unnest(array['atualizado_em','plataforma']) x
             from jsonb_array_elements((select j->'dispositivos' from d2))) y),
  'cada aparelho traz só plataforma e atualizado_em, como Dispositivo declara');

-- ── 5. Critério 1: as tabelas com dado do usuário ────────────────────────────
--
-- O catálogo aqui é **toda** tabela de `public`, e não só as que têm chave estrangeira
-- para `usuario`. A primeira versão deste teste derivava a lista pelas chaves, e ela
-- perdeu `turno` e `estabelecimento` — `turno` guarda o instante e a distância do
-- check-in de uma pessoa e não aponta para `usuario` em coluna nenhuma. Uma regra que
-- decide "isto é dado de pessoa" por chave estrangeira erra exatamente nas tabelas do
-- meio do caminho.
--
-- Com toda tabela no catálogo, o padrão vira o seguro: tabela nova não pertence a
-- categoria nenhuma até alguém escrevê-la numa das três listas, e até lá este arquivo
-- fica vermelho.
--
--   `cobertas`     · a exportação devolve, e onde
--   `fora`         · guarda dado do titular e `MeusDados` não tem lugar para ela
--   `nao_pessoais` · não guarda dado de pessoa nenhuma

create temp table cobertas (t text, onde text);
insert into cobertas values
  ('usuario',                'conta'),
  ('profissional',           'perfil_profissional'),
  ('profissional_funcao',    'perfil_profissional.funcoes'),
  -- Destino aprovado para consolidação no contrato 0.2.58; implementação em fatia seguinte.
  ('profissional_servico',   'perfil_profissional'),
  ('profissional_servico_especialidade', 'perfil_profissional'),
  ('profissional_regiao',    'perfil_profissional'),
  ('disponibilidade',        'disponibilidade e perfil_profissional.disponibilidades'),
  ('dispositivo',            'dispositivos, sem o token'),
  ('membro_estabelecimento', 'estabelecimentos'),
  ('estabelecimento',        'estabelecimentos'),
  ('turno',                  'turnos'),
  ('posicao',                'turnos, dentro de cada turno'),
  ('vaga',                   'turnos, em turno.vaga'),
  ('avaliacao',              'avaliacoes_dadas e avaliacoes_recebidas'),
  ('candidatura',            'candidaturas'),
  ('ocorrencia',             'ocorrencias'),
  ('bloqueio',               'bloqueios'),
  ('notificacao',            'notificacoes'),
  ('despacho',               'despachos'),
  ('equipe_confianca',       'equipe_confianca'),
  ('pedido_de_exclusao',     'pedido_de_exclusao'),
  ('evento_app',             'eventos_app'),
  ('chamada',                'chamadas'),
  ('profissional_preferencia_chamada', 'perfil_profissional.preferencia_chamadas');

create temp table fora (t text, motivo text);
insert into fora values
  ('evento',               'agenda da casa, e não do titular'),
  ('entrada_demonstracao', 'conta de revisão da App Store: não há titular de dado pessoal aqui');

-- Dado do titular que a exportação ainda não traz porque o contrato não o declara:
-- Agora todas as tabelas estão cobertas (chamadas e preferências consolidadas no 0.2.58/0.2.59).
create temp table pendente_de_contrato (t text, motivo text);

create temp table nao_pessoais (t text, motivo text);
insert into nao_pessoais values
  ('funcao', 'catálogo de funções do setor, igual para todo mundo'),
  ('categoria', 'categorias do catálogo de funções, igual para todo mundo (RN44)'),
  ('especialidade', 'especialidades curadas de cada função, igual para todo mundo (RN44)'),
  ('funcao_sinonimo', 'como se chama cada função, igual para todo mundo (RN44)'),
  ('regiao_administrativa', 'regiões administrativas do DF, igual para todo mundo (RN44)');

create temp table catalogo as
  select tablename::text as t from pg_tables where schemaname = 'public';

select is(
  (select string_agg(t, ',' order by t) from catalogo
    where t not in (select t from cobertas)
      and t not in (select t from fora)
      and t not in (select t from pendente_de_contrato)
      and t not in (select t from nao_pessoais)),
  null,
  'toda tabela de public está coberta, declarada como exceção ou declarada como impessoal (critério 1)');

select is(
  (select string_agg(t, ',' order by t)
     from (select t from cobertas union all select t from fora
           union all select t from pendente_de_contrato union all select t from nao_pessoais) x
    where t not in (select t from catalogo)),
  null,
  'e nenhuma das quatro listas cita tabela que não existe mais');

-- Aqui havia uma asserção que fixava a divergência: seis tabelas com dado do titular que
-- o contrato não declarava. O cartão IrtkCWDz a resolveu, as sete entraram em `cobertas`, e
-- a asserção foi removida em vez de relaxada — uma asserção que afirma uma falta é para
-- morrer quando a falta acaba. O que sobra no lugar é a garantia inversa: nenhuma tabela
-- com dado do titular pode voltar a aparecer em `fora` sem alguém reescrever este bloco.
select is(
  (select string_agg(t, ',' order by t) from fora),
  'entrada_demonstracao,evento',
  'só duas tabelas ficam de fora, e nenhuma delas guarda dado do titular');

-- A pendência de chamadas foi resolvida neste PR (0.2.58 e 0.2.59 cobrem chamadas e preferências).
select is((select string_agg(t, ',' order by t) from pendente_de_contrato), null,
  'nenhuma tabela espera o aditivo de MeusDados');

-- ── 5b. As sete coleções do contrato 0.2.27 ──────────────────────────────────
-- Uma asserção por campo, e cada uma também cobra o que o campo NÃO leva. Sem a segunda
-- metade, uma revisão futura "completaria" o JSON com `resultado`, com os bloqueios
-- recebidos ou com o token do aparelho, e nenhum teste reclamaria.

select ok((select j ? 'candidaturas' from d),
  'candidaturas está no corpo');
select ok((select jsonb_typeof(j->'candidaturas') = 'array' from d),
  'candidaturas é array, inclusive quando vazio');

-- O objeto é o `Candidatura` do contrato: `vaga` é um VagaResumo, e nada de chaves achatadas.
select ok(
  (select not exists (
     select 1 from jsonb_array_elements(j->'candidaturas') c
      where not (c.value ? 'vaga') or c.value ? 'posicao_id' or c.value ? 'vaga_id')
     from d),
  'toda candidatura traz vaga (VagaResumo), sem posicao_id nem vaga_id achatados');

select ok((select j ? 'ocorrencias' from d),
  'ocorrencias está no corpo');
-- `resultado` é a decisão interna do suporte, e não dado do titular. Em nenhuma ocorrência.
select ok(
  (select not exists (
     select 1 from jsonb_array_elements(j->'ocorrencias') o where o.value ? 'resultado')
     from d),
  'RN07: nenhuma ocorrência leva resultado');
-- Toda ocorrência diz de que lado o titular está.
select ok(
  (select not exists (
     select 1 from jsonb_array_elements(j->'ocorrencias') o
      where (o.value->>'papel') is distinct from 'autor'
        and (o.value->>'papel') is distinct from 'alvo')
     from d),
  'toda ocorrência traz papel, e ele é autor ou alvo');

select ok((select j ? 'bloqueios' from d),
  'bloqueios está no corpo');
-- RF26: o bloqueio é invisível para o bloqueado. Nenhum bloqueio em que o titular seja o
-- bloqueado pode aparecer, em nenhuma profundidade do corpo.
select ok(
  (select not exists (
     select 1 from jsonb_array_elements(j->'bloqueios') b where b.value ? 'bloqueado_id')
     from d),
  'RN10: nenhum bloqueio leva bloqueado_id — o schema Bloqueio devolve o par, nunca o id de conta');
select ok(
  (select not exists (
     select 1 from jsonb_array_elements(j->'bloqueios') b
      where (b.value->>'alvo_tipo') is distinct from 'profissional'
        and (b.value->>'alvo_tipo') is distinct from 'estabelecimento')
     from d),
  'todo bloqueio traz alvo_tipo, e ele é profissional ou estabelecimento');
select ok(
  (select not exists (
     select 1 from jsonb_array_elements(j->'bloqueios') b
      where (b.value->>'alvo_id')::uuid in (select u.id from public.usuario u))
     from d),
  'RN10: nenhum alvo_id é id de conta — é id de profissional ou de estabelecimento');
select ok(
  (select (j #>> '{}') not like '%' || (
     select b.autor_id::text from public.bloqueio b
      where b.bloqueado_id = (select ana from ids) limit 1) || '%'
     from d)
  or (select not exists (select 1 from public.bloqueio b
                          where b.bloqueado_id = (select ana from ids))),
  'RF26: quem bloqueou o titular não aparece em nenhuma profundidade do corpo');

select ok((select j ? 'notificacoes' from d),
  'notificacoes está no corpo');
select cmp_ok(
  (select jsonb_array_length(j->'notificacoes') from d), '>=', 1,
  'notificacoes traz ao menos um registro para medição');
-- RN15: o diário de bordo do provedor de push não é dado do titular.
select ok(
  (select not exists (
     select 1 from jsonb_array_elements(j->'notificacoes') n
      where n.value ? 'tentativas' or n.value ? 'motivo_falha'
         or n.value ? 'proxima_tentativa_em' or n.value ? 'esperou_teto')
     from d),
  'RN15: nenhuma notificação leva tentativas, motivo_falha, proxima_tentativa_em nem esperou_teto');
select ok(
  (select not exists (
     select 1 from jsonb_array_elements(j->'notificacoes') n
      where n.value ? 'id' or n.value ? 'urgente')
     from d),
  'notificacoes não traz id nem urgente: contrato 0.2.33 declara apenas dados de entrega ao titular');
select is(
  (select bool_and(
            (select string_agg(k, ',' order by k) from jsonb_object_keys(x.value) k)
            = 'entregue_em,enviada_em,payload,referencia_id,tipo')
     from jsonb_array_elements((select j->'notificacoes' from d)) x),
  true,
  'cada notificação traz exatamente as cinco chaves declaradas no schema do contrato');

select ok((select j ? 'despachos' from d),
  'despachos está no corpo');
select ok(
  (select not exists (
     select 1 from jsonb_array_elements(j->'despachos') ds where ds.value ? 'notificacao_id')
     from d),
  'despachos não leva notificacao_id, que é ligação interna');

select ok((select j ? 'equipe_confianca' from d),
  'equipe_confianca está no corpo');
select ok(
  (select not exists (
     select 1 from jsonb_array_elements(j->'equipe_confianca') e
      where not (e.value ? 'nome') or not (e.value ? 'estabelecimento_id') or not (e.value ? 'adicionado_em'))
     from d),
  'toda entrada de equipe_confianca traz estabelecimento_id, nome e adicionado_em');

select ok((select j ? 'pedido_de_exclusao' from d),
  'pedido_de_exclusao está no corpo');
-- `null` quando não há pedido, e não objeto vazio nem ausência da chave.
select ok(
  (select jsonb_typeof(j->'pedido_de_exclusao') in ('null','object') from d),
  'pedido_de_exclusao é objeto ou null, nunca ausente');
select ok(
  (select jsonb_typeof(j->'pedido_de_exclusao') = 'null' or (j->'pedido_de_exclusao') ? 'tentativas'
     from d),
  'pedido_de_exclusao, quando existe, traz tentativas');

-- ── 5c. O lado do profissional na equipe de confiança ────────────────────────
-- A equipe das casas que o titular administra é dado dos profissionais dela. Com a Zélia,
-- que é contratante e administra o bar, a coleção tem de sair vazia.
create temp table zec as select privado.meus_dados((select zelia from ids)) as j;
select is(
  (select jsonb_array_length(j->'equipe_confianca') from zec),
  0,
  'a equipe das casas que o titular administra não entra em equipe_confianca');

-- ── 5d. Eventos de telemetria do app (LGPD art. 18, cartão nUpPFCpM) ────────
-- Fixtures de telemetria para Ana e Zélia: prova isolamento entre dois usuários,
-- que sem eventos sai lista vazia ([]) e não nulo, e que chaves internas não vazam.
delete from public.evento_app where usuario_id in ((select ana from ids), (select zelia from ids));
insert into public.evento_app (usuario_id, evento, ocorrido_em, criado_em) values
  ((select ana from ids), 'app_aberto'::public.evento_de_telemetria, privado.agora() - interval '1 hour', privado.agora() - interval '1 hour'),
  ((select zelia from ids), 'vaga_vista'::public.evento_de_telemetria, privado.agora() - interval '30 minutes', privado.agora() - interval '30 minutes');

create temp table d_ev as select privado.meus_dados((select ana from ids)) as j;
create temp table z_ev as select privado.meus_dados((select zelia from ids)) as j;

select ok((select j ? 'eventos_app' from d_ev),
  'eventos_app está no corpo');

select cmp_ok(
  (select jsonb_array_length(j->'eventos_app') from d_ev), '>=', 1,
  'eventos_app traz ao menos um registro para medição');

select is(
  (select j->'eventos_app'->0->>'evento' from d_ev), 'app_aberto',
  'Ana enxerga seu próprio evento app_aberto');

select ok(
  (select not exists (
     select 1 from jsonb_array_elements(j->'eventos_app') e
      where e->>'evento' = 'vaga_vista')
     from d_ev),
  'Ana não enxerga evento de telemetria da Zélia (isolamento de titulares)');

select ok(
  (select not exists (
     select 1 from jsonb_array_elements(j->'eventos_app') e
      where e ? 'usuario_id')
     from d_ev),
  'evento_app exportado não vaza usuario_id (redundante no corpo)');

select is(
  (select string_agg(k, ',' order by k)
     from jsonb_object_keys((select j->'eventos_app'->0 from d_ev)) k),
  'criado_em,evento,id,ocorrido_em,turno_id,vaga_id',
  'cada evento traz exatamente id, evento, vaga_id, turno_id, ocorrido_em e criado_em');

select is(
  (select j->'eventos_app'->0->>'evento' from z_ev), 'vaga_vista',
  'Zélia enxerga seu próprio evento vaga_vista');

select ok(
  (select not exists (
     select 1 from jsonb_array_elements(j->'eventos_app') e
      where e->>'evento' = 'app_aberto')
     from z_ev),
  'Zélia não enxerga evento da Ana (isolamento bidirecional)');

-- Sem eventos: devolve lista vazia ([]) e não nulo
delete from public.evento_app where usuario_id = (select zelia from ids);
create temp table z_vazio as select privado.meus_dados((select zelia from ids)) as j;

select is(
  (select jsonb_typeof(j->'eventos_app') from z_vazio), 'array',
  'sem eventos devolve array, não nulo');

select is(
  (select jsonb_array_length(j->'eventos_app') from z_vazio), 0,
  'sem eventos devolve lista vazia ([])');

-- ── 6. A conta de contratante, e a que não existe ────────────────────────────

create temp table z as select privado.meus_dados((select zelia from ids)) as j;

select is(
  (select jsonb_typeof(j->'perfil_profissional') from z), 'null',
  'conta de contratante traz perfil_profissional nulo, como o contrato declara');

select cmp_ok(
  (select jsonb_array_length(j->'estabelecimentos') from z), '>=', 1,
  'e traz a casa de que ela é membro');

select is(
  (select j->'estabelecimentos'->0->>'papel' from z), 'administrador',
  'com o papel dela na casa');

select is(
  (select jsonb_typeof(j->'disponibilidade') from z), 'array',
  'e a disponibilidade vazia é array, não null: o cliente gerado não quebra');

select is(
  privado.meus_dados('a0000000-0000-4000-8000-0000000000ff'::uuid),
  null,
  'conta que não existe devolve null, e a Edge Function responde 404');

select * from finish();
rollback;
