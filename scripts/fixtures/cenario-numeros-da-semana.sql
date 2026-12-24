-- Cenário de resultado conhecido para a página semanal. Só dado inventado.
--
-- O scripts/teste-contas-de-teste.sh abre a transação, roda este arquivo, lê os números com o corpo do
-- gerar-painel.sql e desfaz tudo. Os números esperados estão no teste, um por pergunta.
-- Os gatilhos ficam desligados: o cenário escreve o estado final direto, sem passar pelo ciclo do produto.
set local session_replication_role = replica;

-- Tudo o que já estava no banco vira demonstração: a página só pode ver o que vem abaixo.
update public.usuario set demonstracao = true;

create temp table s on commit drop as
select (i.ini - interval '7 days') at time zone 'America/Sao_Paulo' as de,
       i.ini at time zone 'America/Sao_Paulo'                       as ate
  from (select date_trunc('week', now() at time zone 'America/Sao_Paulo') as ini) i;

create temp table c on commit drop as
select chave, perfil, gen_random_uuid() as id, gen_random_uuid() as prof
  from (values ('novo', 'profissional'), ('ativo', 'profissional'), ('falta', 'profissional'),
               ('relampago', 'profissional'), ('saiu', 'profissional'),
               ('dona', 'contratante'), ('parada', 'contratante'), ('time', 'contratante')) v(chave, perfil);
create temp table casa on commit drop as
select chave, gen_random_uuid() as id from (values ('dona'), ('parada')) v(chave);

-- novo: chegou na semana e só terminou o cadastro. relampago: criou e excluiu em 10 minutos. saiu: conta de
-- antes, excluída na semana. time: está na lista do time e ajuda na casa da dona.
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em, criado_em,
                            estado, anonimizado_em)
select c.id, c.perfil::public.perfil_conta, 'Cenario ' || c.chave, 'cenario-' || c.chave || '@frila.test',
       '1990-01-01', '2026-09-22', s.de,
       case when c.chave in ('novo', 'relampago') then s.de + interval '1 day' else s.de - interval '3 days' end,
       (case when c.chave in ('relampago', 'saiu') then 'anonimizada' else 'ativa' end)::public.estado_conta,
       case c.chave when 'relampago' then s.de + interval '1 day 10 minutes' when 'saiu' then s.de + interval '2 days' end
  from c cross join s;

insert into public.profissional (id, usuario_id, ponto_base)
select prof, id, case when chave <> 'novo' then 'POINT(-47.8825 -15.7942)'::extensions.geography end
  from c where chave in ('novo', 'ativo', 'falta');
insert into public.profissional_funcao (profissional_id, funcao_id)
select prof, (select id from public.funcao order by id limit 1) from c where chave in ('ativo', 'falta');
insert into public.disponibilidade (id, profissional_id, dia_semana, hora_inicio, hora_fim)
select gen_random_uuid(), prof, 1, '08:00', '18:00' from c where chave = 'ativo';
insert into public.dispositivo (id, usuario_id, token_fcm, plataforma, atualizado_em)
select gen_random_uuid(), id, 'cenario-' || id, 'ios', now() from c where chave = 'ativo';
insert into public.profissional_preferencia_chamada (profissional_id, aceita_chamadas)
select prof, true from c where chave = 'ativo';

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select casa.id, 'Cenario ' || casa.chave, d.doc, 'food_service', 'Rua Inventada',
       'POINT(-47.8825 -15.7942)'::extensions.geography, 'Plano Piloto'
  from (select *, row_number() over (order by chave) as n from casa) casa
  join (select b || lpad(i::text, 2, '0') as doc, row_number() over () as n
          from (values ('990000010001'), ('990000020001')) b(b), generate_series(0, 99) i
         where privado.documento_valido(b || lpad(i::text, 2, '0'))) d on d.n = casa.n;
-- Depois da semana, para a regra da data de corte não pegar ninguém daqui.
insert into public.membro_estabelecimento (id, estabelecimento_id, usuario_id, papel, criado_em)
select gen_random_uuid(), casa.id, c.id, 'administrador', s.ate
  from casa join c on c.chave = casa.chave or (casa.chave = 'dona' and c.chave = 'time') cross join s;

-- Publicadas na sexta da semana, às 12h. "volta" é o turno feito na semana anterior: a publicação dela fica na
-- segunda seguinte só para não entrar nas contas da semana nem na data de corte.
create temp table v on commit drop as
select chave, origem, modo, posicoes, gen_random_uuid() as id,
       case when chave = 'volta' then s.ate else s.de + interval '4 days 12 hours' end as em
  from (values ('urgente', 'publicacao', 'urgencia', 2), ('escolha', 'publicacao', 'selecao', 1),
               ('direta', 'chamada_direta', 'urgencia', 1), ('volta', 'publicacao', 'urgencia', 1))
       x(chave, origem, modo, posicoes) cross join s;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, ponto_publico, mostra_endereco,
                         valor_centavos, posicoes,
                         inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, modo, estado,
                         chave_cliente, publicado_por, publicado_em, origem)
select v.id, (select id from casa where chave = 'dona'), (select id from public.funcao order by id limit 1),
       -- A seleção exige antecedência: a vaga dela é para bem depois.
       s.de + interval '5 days 12 hours' + case when v.modo = 'selecao' then interval '7 days' else interval '0' end,
       s.de + interval '5 days 18 hours' + case when v.modo = 'selecao' then interval '7 days' else interval '0' end,
       'Local inventado',
       'POINT(-47.8825 -15.7942)'::extensions.geography,
       'POINT(-47.8825 -15.7942)'::extensions.geography, true, 15000, v.posicoes, true, false, false, 'Gerente',
       v.modo::public.modo_preenchimento, 'encerrada', gen_random_uuid(), (select id from c where chave = 'dona'),
       v.em, v.origem
  from v cross join s;

-- urgente: um turno feito e uma falta. direta: feito, sem comprovação. volta: feito na semana anterior.
create temp table p on commit drop as
select x.*, gen_random_uuid() as id, gen_random_uuid() as turno
  from (values ('urgente', 'ativo', 'cumprida',  false, 2, 'verificado'),
               ('urgente', 'falta', 'cancelada', true,  4, null),
               ('direta',  'ativo', 'cumprida',  false, 1, 'nao_verificado'),
               ('volta',   'ativo', 'cumprida',  false, 1, 'verificado'),
               ('escolha', null,    'aberta',    false, null, null)) x(vaga, prof, estado, falta, horas, verificacao);
insert into public.posicao (id, vaga_id, estado, profissional_id, confirmado_em, falta, inicio_em, fim_em)
select p.id, v.id, p.estado::public.estado_posicao, c.prof, v.em + p.horas * interval '1 hour', p.falta,
       f.fim - interval '6 hours', f.fim
  from p join v on v.chave = p.vaga left join c on c.chave = p.prof cross join s
 cross join lateral (select s.de + case when p.vaga = 'volta' then interval '-4 days'
                                        when p.vaga = 'direta' then interval '6 days 18 hours'
                                        else interval '5 days 18 hours' end as fim) f;
insert into public.turno (id, posicao_id, verificacao, valor_acordado_centavos, checkin_em, checkin_tipo,
                          checkin_confirmado_em)
select p.turno, p.id, p.verificacao::public.verificacao_turno, 15000,
       case when p.verificacao = 'verificado' then q.inicio_em end,
       case when p.verificacao = 'verificado' then 'manual'::public.tipo_registro end,
       case when p.verificacao = 'verificado' then q.inicio_em end
  from p join public.posicao q on q.id = p.id where p.verificacao is not null;
insert into public.candidatura (id, posicao_id, profissional_id, criada_em, estado)
select gen_random_uuid(), p.id, c.prof, v.em + interval '1 hour', 'aceita'
  from p join c on c.chave = p.prof join v on v.chave = p.vaga where p.vaga = 'urgente';

insert into public.chamada (id, vaga_id, profissional_id, estabelecimento_id, criada_por, estado, expira_em, criada_em, chave)
select gen_random_uuid(), v.id, c.prof, (select id from casa where chave = 'dona'), (select id from c where chave = 'dona'),
       x.estado, v.em + interval '1 hour', v.em, gen_random_uuid()
  from (values ('ativo', 'aceita'), ('falta', 'recusada'), ('novo', 'expirada')) x(prof, estado)
  join c on c.chave = x.prof join v on v.chave = 'direta';

insert into public.avaliacao (id, turno_id, autor_id, alvo_tipo, alvo_id, resposta, criada_em)
select gen_random_uuid(), p.turno, a.id, x.alvo,
       case when x.alvo = 'profissional' then (select prof from c where chave = 'ativo')
            else (select id from casa where chave = 'dona') end,
       x.resposta, s.de + interval '6 days'
  from (values ('dona', 'profissional', true), ('ativo', 'estabelecimento', false)) x(autor, alvo, resposta)
  join c a on a.chave = x.autor join p on p.vaga = 'urgente' and p.prof = 'ativo' cross join s;

insert into public.evento_app (id, usuario_id, evento, vaga_id, ocorrido_em, criado_em)
select gen_random_uuid(), c.id, x.evento::public.evento_de_telemetria, v.id, s.de + interval '4 days 13 hours',
       s.de + interval '4 days 13 hours'
  from (values ('novo', 'cadastro_concluido', null), ('relampago', 'cadastro_concluido', null),
               ('falta', 'app_aberto', null), ('ativo', 'app_aberto', null), ('ativo', 'app_aberto', null),
               ('ativo', 'vaga_vista', 'urgente'), ('ativo', 'vaga_detalhe_aberto', 'urgente'),
               ('ativo', 'candidatura_enviada', 'urgente')) x(quem, evento, vaga)
  join c on c.chave = x.quem left join v on v.chave = x.vaga cross join s;
