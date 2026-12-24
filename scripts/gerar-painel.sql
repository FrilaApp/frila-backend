-- scripts/gerar-painel.sql
-- Os números da página semanal, em um JSON só, para o scripts/gerar-painel.sh.
--
-- Só leitura e só totais: nenhum nome, e-mail ou identificador de pessoa, casa, vaga ou turno sai daqui.
-- Tudo na mesma foto do banco (repeatable read), senão um cadastro no meio faria a conferência não bater.
-- Variáveis do psql: "regra" (supabase/operacao/contas-de-teste/regra.sql) e "lista" (contas do time).
--
-- As perguntas são as de frila-docs/pesquisa/2026-12-24-perguntas-dos-numeros-de-uso.md. Semana: a última
-- completa, de segunda a domingo, no horário de Brasília.
begin transaction isolation level repeatable read read only;
set local statement_timeout = '60s';

with
semana as (
  select s.ini::date - 7                                              as segunda,
         (s.ini - interval '7 days') at time zone 'America/Sao_Paulo' as de,
         s.ini at time zone 'America/Sao_Paulo'                       as ate
    from (select date_trunc('week', now() at time zone 'America/Sao_Paulo') as ini) s
),
regra as (
  :regra
),
marcadas as (
  select u.id from public.usuario u
   where coalesce(u.demonstracao, false)
      or u.id in (select ce.usuario_id from privado.conta_equipe ce)
),
-- Conta de teste que a regra acha e ninguém marcou ainda: as visões contam, a página não.
pendentes as (
  select u.id as usuario_id, u.perfil::text as perfil, u.estado::text as estado, g.motivo
    from regra g join public.usuario u on u.id = g.usuario_id
   where u.id not in (select id from marcadas)
),
reais as (
  select u.id, u.perfil::text as perfil, u.estado::text as estado, u.criado_em, u.anonimizado_em
    from public.usuario u
   where u.id not in (select id from marcadas)
     and u.id not in (select usuario_id from pendentes)
),
prof_reais as (
  select p.id, p.usuario_id, p.ponto_base
    from public.profissional p join reais r on r.id = p.usuario_id
),
vagas_reais as (
  select v.id, v.estabelecimento_id, v.origem, v.modo::text as modo, v.posicoes, v.publicado_em
    from public.vaga v where v.publicado_por in (select id from reais)
),
-- ── pergunta 1 ───────────────────────────────────────────────────────────────
usos as (
  select ea.usuario_id from public.evento_app ea, semana s
   where ea.ocorrido_em >= s.de and ea.ocorrido_em < s.ate
  union
  select v.publicado_por from public.vaga v, semana s
   where v.publicado_em >= s.de and v.publicado_em < s.ate
  union
  select ch.criada_por from public.chamada ch, semana s
   where ch.criada_em >= s.de and ch.criada_em < s.ate
  union
  select pr.usuario_id
    from public.candidatura ca
    join public.profissional pr on pr.id = ca.profissional_id
   cross join semana s
   where ca.criada_em >= s.de and ca.criada_em < s.ate
),
p1 as (
  select pf.perfil,
         count(r.id) filter (where r.estado = 'ativa')                                              as ativas,
         count(r.id) filter (where r.estado = 'ativa' and r.criado_em >= s.de)                      as chegaram,
         count(r.id) filter (where r.estado = 'ativa' and u.usuario_id is not null)                 as usaram,
         count(r.id) filter (where r.estado = 'ativa' and u.usuario_id is not null
                               and r.criado_em < s.de)                                              as voltaram,
         count(r.id) filter (where r.anonimizado_em >= s.de and r.anonimizado_em < s.ate)           as excluiram
    from (values ('profissional'), ('contratante')) pf(perfil)
   cross join semana s
    left join reais r on r.perfil = pf.perfil and r.criado_em < s.ate
    left join usos u  on u.usuario_id = r.id
   group by pf.perfil
),
chegada as (
  select g.i, (s.segunda - 7 * g.i) as segunda,
         (select count(*) from reais r
           where r.perfil = 'profissional' and r.estado = 'ativa'
             and r.criado_em >= s.de - g.i * interval '7 days'
             and r.criado_em <  s.ate - g.i * interval '7 days') as profissionais,
         (select count(*) from reais r
           where r.perfil = 'contratante' and r.estado = 'ativa'
             and r.criado_em >= s.de - g.i * interval '7 days'
             and r.criado_em <  s.ate - g.i * interval '7 days') as contratantes
    from semana s cross join generate_series(0, 7) g(i)
),
-- ── pergunta 2 ───────────────────────────────────────────────────────────────
prontidao as (
  select p.id,
         p.id is not null                                                                     as tem_perfil,
         p.ponto_base is not null                                                             as tem_ponto,
         exists (select 1 from public.profissional_funcao pf where pf.profissional_id = p.id) as tem_funcao,
         exists (select 1 from public.disponibilidade d where d.profissional_id = p.id)       as tem_horario,
         exists (select 1 from public.dispositivo di where di.usuario_id = r.id)              as tem_aparelho,
         exists (select 1 from public.profissional_preferencia_chamada pc
                  where pc.profissional_id = p.id and pc.aceita_chamadas)                     as aceita_chamadas
    from reais r left join prof_reais p on p.usuario_id = r.id
   where r.perfil = 'profissional' and r.estado = 'ativa'
),
prontos_por_funcao as (
  select f.nome as funcao, count(*) as prontos
    from prontidao p
    join public.profissional_funcao pf on pf.profissional_id = p.id
    join public.funcao f on f.id = pf.funcao_id
   where p.tem_ponto and p.tem_horario
   group by f.nome
  having count(*) >= 5
),
-- ── pergunta 3 ───────────────────────────────────────────────────────────────
passos as (
  select ea.usuario_id,
         bool_or(ea.evento::text = 'app_aberto')                               as abriu_app,
         bool_or(ea.evento::text = 'vaga_vista'          and v.id is not null) as viu_vaga,
         bool_or(ea.evento::text = 'vaga_detalhe_aberto' and v.id is not null) as abriu_detalhe,
         bool_or(ea.evento::text = 'candidatura_enviada' and v.id is not null) as candidatou
    from public.evento_app ea
    join reais r on r.id = ea.usuario_id and r.perfil = 'profissional'
   cross join semana s
    left join vagas_reais v on v.id = ea.vaga_id
   where ea.ocorrido_em >= s.de and ea.ocorrido_em < s.ate
   group by ea.usuario_id
),
-- ── pergunta 4 ───────────────────────────────────────────────────────────────
por_vaga as (
  select v.id, v.modo, v.publicado_em, v.posicoes,
         (select count(distinct ca.profissional_id)
            from public.posicao p
            join public.candidatura ca on ca.posicao_id = p.id
            join prof_reais r on r.id = ca.profissional_id
           where p.vaga_id = v.id)                                                  as candidatos,
         (select count(*)
            from public.posicao p join prof_reais r on r.id = p.profissional_id
           where p.vaga_id = v.id and p.estado::text in ('confirmada', 'cumprida')) as preenchidas,
         (select min(p.confirmado_em)
            from public.posicao p join prof_reais r on r.id = p.profissional_id
           where p.vaga_id = v.id)                                                  as primeira_confirmacao
    from vagas_reais v cross join semana s
   where v.origem = 'publicacao' and v.publicado_em >= s.de and v.publicado_em < s.ate
),
p4 as (
  select m.modo,
         count(v.id)                                                 as vagas,
         count(v.id) filter (where v.candidatos = 0)                 as sem_candidato,
         count(v.id) filter (where v.primeira_confirmacao is not null) as com_confirmado,
         coalesce(sum(v.posicoes), 0)                                as posicoes,
         coalesce(sum(least(v.preenchidas, v.posicoes)), 0)          as preenchidas,
         round((percentile_cont(0.5) within group (
           order by extract(epoch from (v.primeira_confirmacao - v.publicado_em)) / 3600.0))::numeric, 1) as horas
    from (values ('urgencia'), ('selecao')) m(modo)
    left join por_vaga v on v.modo = m.modo
   group by m.modo
),
-- ── pergunta 5 ───────────────────────────────────────────────────────────────
por_chamada as (
  select ch.vaga_id, ch.estado::text as estado,
         exists (select 1 from public.posicao p
                  where p.vaga_id = ch.vaga_id and p.profissional_id = ch.profissional_id
                    and p.confirmado_em is not null)          as combinado,
         exists (select 1 from public.posicao p join public.turno t on t.posicao_id = p.id
                  where p.vaga_id = ch.vaga_id and p.profissional_id = ch.profissional_id
                    and p.estado::text = 'cumprida' and t.verificacao::text = 'verificado') as feito
    from public.chamada ch
    join reais cc on cc.id = ch.criada_por
    join prof_reais cp on cp.id = ch.profissional_id
   cross join semana s
   where ch.criada_em >= s.de and ch.criada_em < s.ate
),
-- ── pergunta 6 ───────────────────────────────────────────────────────────────
combinados as (
  select v.origem, p.estado::text as estado, coalesce(p.falta, false) as falta,
         coalesce(t.verificacao::text = 'verificado', false) as verificado, p.fim_em
    from public.posicao p
    join vagas_reais v  on v.id = p.vaga_id
    join prof_reais pr  on pr.id = p.profissional_id
    left join public.turno t on t.posicao_id = p.id
   where p.confirmado_em is not null
),
p6 as (
  select o.origem,
         count(c.origem)                                                          as combinados,
         count(c.origem) filter (where c.estado = 'cumprida' and c.verificado)     as feitos,
         count(c.origem) filter (where c.estado = 'cumprida' and not c.verificado) as sem_comprovacao,
         count(c.origem) filter (where c.falta)                                   as faltas,
         count(c.origem) filter (where c.estado = 'cancelada' and not c.falta)     as cancelados
    from (values ('publicacao'), ('chamada_direta')) o(origem)
   cross join semana s
    left join combinados c on c.origem = o.origem and c.fim_em >= s.de and c.fim_em < s.ate
   group by o.origem
),
-- ── pergunta 7 ───────────────────────────────────────────────────────────────
casas_reais as (
  select e.id
    from public.estabelecimento e
   where exists (select 1 from public.membro_estabelecimento m join reais r on r.id = m.usuario_id
                  where m.estabelecimento_id = e.id and m.papel::text = 'administrador' and r.estado = 'ativa')
     and not exists (select 1 from public.membro_estabelecimento m
                      where m.estabelecimento_id = e.id and m.papel::text = 'administrador'
                        and m.usuario_id not in (select id from reais))
),
por_casa as (
  select ca.id,
         exists (select 1 from vagas_reais v
                  where v.estabelecimento_id = ca.id and v.publicado_em < s.ate)  as ja_pediu,
         exists (select 1 from vagas_reais v
                  where v.estabelecimento_id = ca.id
                    and v.publicado_em >= s.de and v.publicado_em < s.ate)        as pediu_na_semana,
         exists (select 1 from vagas_reais v
                   join public.posicao p on p.vaga_id = v.id
                   join public.turno t   on t.posicao_id = p.id
                   join prof_reais pr    on pr.id = p.profissional_id
                  where v.estabelecimento_id = ca.id
                    and p.estado::text = 'cumprida' and t.verificacao::text = 'verificado'
                    and p.fim_em >= s.de - interval '28 days' and p.fim_em < s.de) as teve_turno_antes
    from casas_reais ca cross join semana s
),
respostas as (
  select a.alvo_tipo, a.resposta
    from public.avaliacao a
    join reais ra on ra.id = a.autor_id
    join public.turno t   on t.id = a.turno_id
    join public.posicao p on p.id = t.posicao_id
    join vagas_reais v    on v.id = p.vaga_id
    join prof_reais pr    on pr.id = p.profissional_id
   cross join semana s
   where a.criada_em >= s.de and a.criada_em < s.ate
),
passos_da_semana as (
  select ea.evento::text as evento, count(*) as vezes, count(distinct ea.usuario_id) as pessoas
    from public.evento_app ea cross join semana s
   where ea.usuario_id in (select id from reais) and ea.ocorrido_em >= s.de and ea.ocorrido_em < s.ate
   group by ea.evento
),
desde_o_comeco as (
  select (select count(*) from vagas_reais)                                        as vagas,
         (select count(*) from public.candidatura ca
            join public.posicao p  on p.id = ca.posicao_id
            join vagas_reais v     on v.id = p.vaga_id
            join prof_reais pr     on pr.id = ca.profissional_id)                  as candidaturas,
         (select count(*) from combinados)                                         as combinados,
         (select count(*) from combinados where estado = 'cumprida' and verificado) as feitos
),
-- ── contagem à parte, direto das tabelas, para bater com as visões ────────────
-- As visões só tiram conta marcada. Aqui também, senão a comparação não valeria antes de marcar as pendentes.
sem_marca as (
  select u.id from public.usuario u where u.id not in (select id from marcadas)
),
prof_sem_marca as (
  select p.id from public.profissional p where p.usuario_id in (select id from sem_marca)
),
vagas_sem_marca as (
  select v.id, v.estabelecimento_id from public.vaga v where v.publicado_por in (select id from sem_marca)
),
mao as (
  select
    (select count(*) from vagas_sem_marca) as vagas_publicadas,
    (select count(*) from public.candidatura ca
       join public.posicao p on p.id = ca.posicao_id
      where p.vaga_id in (select id from vagas_sem_marca)
        and ca.profissional_id in (select id from prof_sem_marca)) as candidaturas,
    (select count(*) from public.posicao p
      where p.confirmado_em is not null
        and p.vaga_id in (select id from vagas_sem_marca)
        and p.profissional_id in (select id from prof_sem_marca)) as confirmacoes,
    (select count(*) from public.turno t join public.posicao p on p.id = t.posicao_id
      where t.checkin_em is not null and t.verificacao::text = 'verificado'
        and p.vaga_id in (select id from vagas_sem_marca)
        and p.profissional_id in (select id from prof_sem_marca)) as checkins,
    (select count(*) from public.avaliacao a
       join public.turno t on t.id = a.turno_id
       join public.posicao p on p.id = t.posicao_id
      where p.vaga_id in (select id from vagas_sem_marca)
        and a.autor_id in (select id from sem_marca)) as avaliacoes,
    (select count(*) from public.turno t join public.posicao p on p.id = t.posicao_id
      where p.estado::text = 'cumprida' and t.verificacao::text = 'verificado'
        and p.vaga_id in (select id from vagas_sem_marca)
        and p.profissional_id in (select id from prof_sem_marca)) as turnos_feitos,
    (select count(*) from public.evento_app ea where ea.usuario_id in (select id from sem_marca)) as eventos
)
select json_build_object(
  'lido_em', to_char(now() at time zone 'America/Sao_Paulo', 'DD/MM/YYYY" às "HH24:MI'),
  'semana_de', (select segunda from semana),
  'semana_ate', (select segunda + 6 from semana),
  'profissionais', (select count(*) from reais where perfil = 'profissional' and estado = 'ativa'),
  'contratantes', (select count(*) from reais where perfil = 'contratante' and estado = 'ativa'),
  'casas', (select count(*) from casas_reais),
  'marcas', json_build_object(
    'demonstracao', (select count(*) from public.usuario where demonstracao),
    'equipe', (select count(*) from privado.conta_equipe),
    'lista_informada', btrim(:'lista', '; ') <> '',
    'pendentes', (select count(*) from pendentes),
    'pendentes_prof_ativos', (select count(*) from pendentes where perfil = 'profissional' and estado = 'ativa'),
    'pendentes_excluidas', (select count(*) from pendentes where estado <> 'ativa'),
    'vagas_nas_visoes', (select count(*) from vagas_sem_marca)
                      - (select count(*) from vagas_reais),
    'turnos_nas_visoes', (select confirmacoes from mao) - (select count(*) from combinados)),
  'chegada', (select json_agg(c order by c.i desc) from chegada c),
  'p1', (select json_object_agg(perfil, p1) from p1),
  'p2', (select json_build_object(
           'profissionais', count(*),
           'com_perfil', count(*) filter (where tem_perfil),
           'com_ponto', count(*) filter (where tem_ponto),
           'com_funcao', count(*) filter (where tem_funcao),
           'com_horario', count(*) filter (where tem_horario),
           'prontos', count(*) filter (where tem_ponto and tem_funcao and tem_horario),
           'prontos_com_aparelho', count(*) filter (where tem_ponto and tem_funcao and tem_horario and tem_aparelho),
           'aceitam_chamadas', count(*) filter (where aceita_chamadas)) from prontidao),
  'p2_funcoes', (select coalesce(json_agg(f order by f.prontos desc, f.funcao), '[]') from prontos_por_funcao f),
  'p3', (select json_build_object(
           'abriram', count(*),
           'viram_vaga', count(*) filter (where viu_vaga),
           'abriram_detalhe', count(*) filter (where abriu_detalhe),
           'candidataram', count(*) filter (where candidatou)) from passos where abriu_app),
  'p4', (select json_object_agg(modo, p4) from p4),
  'p5', (select json_build_object(
           'chamadas', count(*),
           'combinadas', count(*) filter (where combinado),
           'recusadas', count(*) filter (where estado = 'recusada'),
           'sem_resposta', count(*) filter (where estado = 'expirada'),
           'feitas', count(*) filter (where feito),
           'trabalhos', count(distinct vaga_id),
           'trabalhos_com_aceite', count(distinct vaga_id) filter (where combinado)) from por_chamada),
  'p6', (select json_object_agg(origem, p6) from p6),
  'p7', (select json_build_object(
           'casas', count(*),
           'ja_pediram', count(*) filter (where ja_pediu),
           'pediram_na_semana', count(*) filter (where pediu_na_semana),
           'tiveram_turno', count(*) filter (where teve_turno_antes),
           'voltaram', count(*) filter (where teve_turno_antes and pediu_na_semana)) from por_casa),
  'p7_respostas', (select json_build_object(
           'casa_total', count(*) filter (where alvo_tipo = 'profissional'),
           'casa_sim', count(*) filter (where alvo_tipo = 'profissional' and resposta),
           'prof_total', count(*) filter (where alvo_tipo <> 'profissional'),
           'prof_sim', count(*) filter (where alvo_tipo <> 'profissional' and resposta)) from respostas),
  'geral', (select row_to_json(g) from metrica.funil_geral g),
  'visoes', json_build_object(
    'turnos_feitos', (select coalesce(sum(turnos_concluidos_com_presenca_verificada), 0) from metrica.north_star_semanal),
    'dia_vagas', (select coalesce(sum(vagas_publicadas), 0) from metrica.funil_por_dia),
    'casa_vagas', (select coalesce(sum(vagas_publicadas), 0) from metrica.funil_por_estabelecimento),
    'casa_vagas_de_casa_real', (select count(*) from vagas_sem_marca v
                                 where v.estabelecimento_id in (select estabelecimento_id
                                                                  from metrica.funil_por_estabelecimento)),
    'vaga_linhas', (select count(*) from metrica.funil_por_vaga),
    'confirmacoes_linhas', (select count(*) from metrica.funil_confirmacoes),
    'eventos', (select coalesce(sum(total), 0) from metrica.eventos_app_por_dia)),
  'passos', (select coalesce(json_agg(p order by p.vezes desc, p.evento), '[]') from passos_da_semana p),
  'desde_o_comeco', (select row_to_json(d) from desde_o_comeco d),
  'mao', (select row_to_json(mao) from mao)
)::text;

rollback;
