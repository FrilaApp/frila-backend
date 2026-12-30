-- 1065_travas_de_quem_apaga_texto_de_vaga.sql
--
-- Quem apaga trava as ordens antes da primeira vaga, e só quando há o que tratar (20261225415000). A ordem entre duas
-- transações é provada por scripts/corrida-travas.sh. Ids `10650000`, só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1065';
set local frila.problema_no_endereco = 'nao';
alter table public.ocorrencia alter column criada_em set default privado.agora();
select plan(18);

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10650000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
create function pg_temp.agora(em text) returns void language sql as $$ select set_config('frila.agora', em || '+00', true) $$;
select pg_temp.agora('2027-01-11 12:00:00');

-- A base é a do teste: o que o banco local já trouxe de fora sai do caminho, só dentro desta transação. Sem gatilho nem
-- cascata, para a saída de um registro não mexer em outro.
set local session_replication_role = 'replica';
delete from privado.conteudo_escondido;
delete from privado.guarda_da_apuracao;
delete from privado.vaga_ocultada;
delete from privado.texto_da_vaga_ocultado;
delete from public.turno;
delete from public.posicao;
delete from public.vaga;
set local session_replication_role = 'origin';

-- 1 publica pela casa 21; 3 é da equipe; 5 também publica pela 21; 6 publica pela casa 22.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
select '00000000-0000-0000-0000-000000000000', pg_temp.id(n), 'authenticated', 'authenticated', 'p' || n || '@t1065.invalid', now(), now(), false, false
  from unnest(array[1, 3, 5, 6]) n;
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), 'contratante', 'Conta Sintética', 'p' || n || '@t1065.invalid', '+55619990065' || lpad(n::text, 2, '0'),
       '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 3, 5, 6]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(3));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
select pg_temp.id(n), 'Casa Sintética ' || n, '999999999999' || n, 'food_service', 'Rua Sintética 1065', 'POINT(-47.8822 -15.7942)', 'Plano Piloto'
  from unnest(array[21, 22]) n;
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
select pg_temp.id(u), pg_temp.id(c), 'administrador' from (values (1, 21), (5, 21), (6, 22)) v (u, c);
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes,
  inclui_refeicao, inclui_transporte, exige_material_proprio, responsavel_local, traje, observacoes, modo, estado, chave_cliente, publicado_por, publicado_em)
select pg_temp.id(v.id), pg_temp.id(v.casa), (select id from public.funcao where nome = 'garçom'), '2027-01-12 22:00+00', '2027-01-13 02:00+00',
       'Rua Sintética 1065, sala ' || v.id, 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false, 'Recebe ' || v.id,
       'Traje ' || v.id, 'Observação ' || v.id, 'urgencia', 'publicada', gen_random_uuid(), pg_temp.id(v.quem), '2027-01-10 12:00+00'
  from (values (31, 21, 1), (32, 21, 1), (39, 21, 5), (41, 22, 6)) v (id, casa, quem);
select pg_temp.agora('2027-02-01 12:00:00');

create function pg_temp.travadas() returns boolean language sql as $$
  select exists (select 1 from pg_locks l where l.pid = pg_backend_pid() and l.granted and l.mode = 'ShareLock'
                    and l.relation = 'privado.ordem_de_autoridade'::regclass)
$$;
-- Prepara o caso, chama e diz se as ordens ficaram travadas. Tudo é desfeito, a trava junto.
create function pg_temp.pede(p_prepara text, p_chama text default 'select privado.travar_ordens_para_apagar()')
returns boolean language plpgsql as $$
declare v boolean;
begin
  begin
    execute p_prepara;
    if pg_temp.travadas() then
      raise exception 'as ordens já estavam travadas antes da chamada';
    end if;
    execute p_chama;
    v := pg_temp.travadas();
    raise exception using errcode = 'XX999';
  exception when sqlstate 'XX999' then null;
  end;
  return v;
end $$;

select is(pg_temp.pede('select 1'), false, 'A1: sem nada a tratar, as ordens não se travam');
select is(pg_temp.pede('select 1', 'select privado.executar_retencao_diaria()'), false, 'A2: nem na rotina diária inteira');

-- ── Conta excluída ───────────────────────────────────────────────────────────
create function pg_temp.sai(dias int) returns text language sql as $$
  select format('update public.usuario set estado = ''anonimizada'', email = null, telefone = null,
                   anonimizado_em = privado.agora() - interval ''%s days'' where id = %L', dias, pg_temp.id(5))
$$;
select is(pg_temp.pede(pg_temp.sai(16)), true, 'B1: vaga de conta excluída há mais de 15 dias');
select is(pg_temp.pede(pg_temp.sai(14)), false, 'B2: antes dos 15 dias, não');
select is(pg_temp.pede(pg_temp.sai(16) || format('; update public.vaga set responsavel_local = %1$L, traje = null,
                         observacoes = null, local = %1$L where id = %2$L', '[removido por exclusão de conta]', pg_temp.id(39))),
  false, 'B3: a vaga já limpa não conta');

-- ── Casa sem ninguém ─────────────────────────────────────────────────────────
create function pg_temp.esvazia() returns text language sql as $$
  select format('delete from public.membro_estabelecimento where estabelecimento_id = %1$L;
                 update public.estabelecimento set sem_membros_em = privado.agora() - interval ''16 days'' where id = %1$L', pg_temp.id(22))
$$;
select is(pg_temp.pede(pg_temp.esvazia()), true, 'C1: vaga de casa sem ninguém há mais de 15 dias');
select is(pg_temp.pede(pg_temp.esvazia() || format('; update public.vaga set responsavel_local = %1$L, traje = null,
                         observacoes = null, local = %1$L where id = %2$L', '[removido por exclusão de conta]', pg_temp.id(41))),
  false, 'C2: a vaga já limpa não conta');

-- ── Vaga e texto escondidos ──────────────────────────────────────────────────
-- Esconde, deixa vencer, registra o aviso e passa os 7 dias.
create function pg_temp.vencido(comando text, tabela text, v int, dias int default 8) returns text language sql as $$
  select format('select privado.%s(%L, ''ocultar'', ''Motivo sintético do teste'', %L);
                 select set_config(''frila.agora'', ''2027-09-01 12:00:00+00'', true);
                 update privado.%s set aviso_de_apagamento_em = privado.agora() where vaga_id = %L;
                 select set_config(''frila.agora'', (privado.agora() + interval ''%s days'')::text, true)',
                comando, pg_temp.id(v), pg_temp.id(3), tabela, pg_temp.id(v), dias)
$$;
select is(pg_temp.pede(pg_temp.vencido('operacao_moderar_conteudo', 'vaga_ocultada', 31)), true, 'D1: vaga escondida vencida e avisada');
select is(pg_temp.pede(pg_temp.vencido('operacao_moderar_conteudo', 'vaga_ocultada', 31, 6)), false, 'D2: antes dos 7 dias, não');
select is(pg_temp.pede(pg_temp.vencido('operacao_moderar_texto', 'texto_da_vaga_ocultado', 32)), true, 'E1: texto escondido vencido e avisado');
select is(pg_temp.pede(pg_temp.vencido('operacao_moderar_texto', 'texto_da_vaga_ocultado', 32, 6)), false, 'E2: antes dos 7 dias, não');

-- ── 5 anos ───────────────────────────────────────────────────────────────────
-- A data muda na vaga, e não no relógio: os turnos da carga local ficariam com mais de 5 anos também.
select is(pg_temp.pede(format($$
  update public.vaga set inicio_em = '2021-01-12 22:00+00', fim_em = '2021-01-13 02:00+00' where id = %1$L;
  update public.posicao set inicio_em = '2021-01-12 22:00+00', fim_em = '2021-01-13 02:00+00' where vaga_id = %1$L$$, pg_temp.id(31))),
  true, 'F1: vaga com mais de 5 anos');

-- O turno de mais de 5 anos conta mesmo numa vaga que ainda não tem.
insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
values ('00000000-0000-0000-0000-000000000000', pg_temp.id(11), 'authenticated', 'authenticated', 'p11@t1065.invalid', now(), now(), false, false);
insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
values (pg_temp.id(11), 'profissional', 'Conta Sintética', 'p11@t1065.invalid', '+5561999006511', '1990-01-01', '2026-11-13', now());
insert into public.profissional (id, usuario_id, ponto_base) values (pg_temp.id(111), pg_temp.id(11), 'POINT(-47.8822 -15.7852)');
select is(pg_temp.pede(format($$
  delete from public.posicao where vaga_id = %1$L;
  insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
  values (%2$L, %1$L, '2021-01-12 22:00+00', '2021-01-13 02:00+00', 'confirmada', %3$L, '2021-01-10 13:00+00');
  insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (%4$L, %2$L, 15000, 'pendente')$$,
  pg_temp.id(31), pg_temp.id(331), pg_temp.id(111), pg_temp.id(431))), true, 'F2: turno com mais de 5 anos');

-- ── Quem prende vaga ─────────────────────────────────────────────────────────
select is(pg_temp.pede('select 1', $$select privado.travar_alcance('{}', true, false)$$), false, 'G1: a lista vazia não trava as ordens');
select is(pg_temp.pede('select 1', format('select privado.travar_alcance(array[%L::uuid], true, false)', pg_temp.id(31))), true,
  'G2: com vaga, trava');
select is(pg_temp.pede('select 1', format('select privado.travar_alcance(array[%L::uuid], false, true)', pg_temp.id(31))), false,
  'G3: quem marca não pede as ordens para si');
select is(pg_temp.pede(format('select privado.operacao_moderar_conteudo(%L, ''ocultar'', ''Motivo sintético do teste'', %L)',
                              pg_temp.id(31), pg_temp.id(3)),
                       format('select privado.vaga_escondida_presa(%L)', pg_temp.id(31))), false,
  'H1: a pergunta sobre a vaga presa não trava nada');
select is(pg_temp.pede(format('select privado.operacao_moderar_texto(%L, ''ocultar'', ''Motivo sintético do teste'', %L)',
                              pg_temp.id(32), pg_temp.id(3)),
                       format('select privado.texto_escondido_preso(%L)', pg_temp.id(32))), false,
  'H2: nem sobre o texto preso');

select * from finish();
rollback;
