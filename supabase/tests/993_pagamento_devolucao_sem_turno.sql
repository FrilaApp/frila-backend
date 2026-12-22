-- PR-08d: Pix recebido sem turno devolve sozinho, com condições e teto diário.

begin;
select plan(29);

insert into privado.ambiente(id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;

select set_config('frila.agora', '2026-12-22 10:00:00+00', true);

create function pg_temp.chave(n int) returns uuid language sql immutable as $$
  select ('96000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;

-- Contas reais: Casa (1), Profissional A (2/3), Profissional B (5/6), Casa Demo (7)
insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em)
values
  (pg_temp.chave(1), 'contratante',  'Casa Real',   '+5561996000001', 'c1_960@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(2), 'profissional', 'Prof A',      '+5561996000002', 'p2_960@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(5), 'profissional', 'Prof B',      '+5561996000005', 'p5_960@example.test', '1990-01-01', '2026-09-22', now());

insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em, demonstracao)
values
  (pg_temp.chave(7), 'contratante',  'Casa Demo',   '+5561996000007', 'cd_960@example.test', '1990-01-01', '2026-09-22', now(), true);

insert into public.profissional (id, usuario_id, ponto_base)
values
  (pg_temp.chave(3), pg_temp.chave(2), 'POINT(-47 -15)'),
  (pg_temp.chave(6), pg_temp.chave(5), 'POINT(-47 -15)');

insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto)
values (pg_temp.chave(4), 'Casa 960', 'TESTE960000000', 'outro', 'Local', 'POINT(-47 -15)');

insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values (pg_temp.chave(1), pg_temp.chave(4), 'operador');

insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
select pg_temp.chave(10 + i), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  now() + (i || ' days')::interval, now() + ((i + 1) || ' days')::interval, 'Teste', 'POINT(-47 -15)',
  13000, 1, false, false, false, 'Teste', 'urgencia', pg_temp.chave(10 + i), pg_temp.chave(1)
from generate_series(1, 8) i;

-- A vaga 16 tem o mesmo horário da 11: serve para provar a agenda.
update public.vaga set (inicio_em, fim_em) = (select inicio_em, fim_em from public.vaga where id = pg_temp.chave(11))
 where id = pg_temp.chave(16);

insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(20 + i), id, inicio_em, fim_em
  from generate_series(1, 8) i
  join public.vaga on id = pg_temp.chave(10 + i);

insert into privado.pagamento_configuracao (ativo, processamento_ativo, estorno_ativo, taxa_bps, pagador_taxa)
values (true, true, true, 375, 'casa')
on conflict (id) do update set ativo = true, processamento_ativo = true, estorno_ativo = true,
  taxa_bps = 375, pagador_taxa = 'casa';

-- Cobrança `n` (posição 20+n, profissional A). Total 13488, repasse 13000.
create function pg_temp.cobrar(n int) returns void language plpgsql as $$
begin
  insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
  values (pg_temp.chave(30 + n), pg_temp.chave(20 + n), pg_temp.chave(1), pg_temp.chave(3));
  insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_recebedora_id, pix_expira_em)
  values (pg_temp.chave(40 + n), pg_temp.chave(30 + n), 'asaas', 'wal_prof_a', privado.agora() + interval '10 minutes');
end $$;
-- `recebida` só existe com turno e recebimento gravado; `revisao_manual` leva só o recebimento.
-- Cancelamento com a ocorrência datada de propósito (`criada_em` usa now()).
create function pg_temp.cancelar(n_pos int, motivo text default 'vaga_cancelada', antes interval default '1 hour')
returns void language sql as $$
  update public.posicao set estado = 'cancelada' where id = pg_temp.chave(n_pos);
  insert into public.ocorrencia (tipo, posicao_id, autor_id, motivo, criada_em)
  select 'cancelamento', p.id, pg_temp.chave(1), motivo, p.inicio_em - antes
    from public.posicao p where p.id = pg_temp.chave(n_pos);
$$;
-- Recebida, o turno é cancelado antes do início, salvo pedido.
create function pg_temp.receber(n int, estado text default 'recebida', valor bigint default 13488, de_pe boolean default false)
returns void language sql as $$
  insert into public.turno (id, posicao_id, valor_acordado_centavos)
  select pg_temp.chave(80 + n), pg_temp.chave(20 + n), 13000 where estado = 'recebida';
  update privado.pagamento_cobranca
     set cobranca_estado = estado, conta_emissora_id = 'emissora', provedor_cobranca_id = 'pay_' || n,
         turno_id = case when estado = 'recebida' then pg_temp.chave(80 + n) end,
         recebimento_gravado = true, recebimento_valor_centavos = valor,
         recebimento_provedor_precisao = 'ausente', recebimento_conhecido_em = privado.agora()
   where id = pg_temp.chave(40 + n);
  select pg_temp.cancelar(20 + n) where estado = 'recebida' and not de_pe;
$$;
create function pg_temp.pedir(n int, valor bigint, repasse bigint, chave int) returns uuid language sql as $$
  select (privado.registrar_pedido_estorno(pg_temp.chave(40 + n), valor, repasse, pg_temp.chave(chave))).id
$$;
create function pg_temp.pedido(chave_n int) returns privado.pagamento_pedido_estorno language sql as $$
  select p from privado.pagamento_pedido_estorno p where p.chave = pg_temp.chave(chave_n)
$$;
create function pg_temp.intencao(chave_n int) returns text language sql as $$
  select estado from privado.pagamento_intencao_estorno where id = (pg_temp.pedido(chave_n)).intencao_id
$$;
create function pg_temp.concluir(chave_n int, resultado text) returns text language sql as $$
  select (privado.concluir_pedido_estorno((pg_temp.pedido(chave_n)).id, resultado)).estado
$$;
create function pg_temp.passar(quanto interval) returns void language sql as $$
  select set_config('frila.agora', (privado.agora() + quanto)::text, true)
$$;
create function pg_temp.confirmar(posicao int, prof int) returns text language sql as $$
  select format('update public.posicao set estado = ''confirmada'', profissional_id = %L, confirmado_em = privado.agora() where id = %L',
    pg_temp.chave(prof), pg_temp.chave(posicao))
$$;

update privado.pagamento_configuracao set estorno_margem_centavos = 0, estorno_reserva_minima_centavos = 0;
-- Reivindica o envio com o saldo lido; null quando nada é reivindicado.
create function pg_temp.enviar(saldo bigint default 1000000) returns text language sql as $$
  select acao from privado.reivindicar_envio_estorno('emissora', saldo)
$$;
create function pg_temp.alertas(c text) returns int language sql as $$
  select count(*)::int from privado.falha_execucao where origem = 'pedido_estorno' and codigo = c
$$;

-- ── 1. Acesso e teto nulo ────────────────────────────────────────────────────
select ok(not has_function_privilege(r, 'privado.processar_devolucao_sem_turno()', 'execute'), r || ' não executa')
  from unnest(array['anon', 'authenticated']) r;

create function pg_temp.linha(n int) returns privado.pagamento_devolucao_pendente language sql as $$
  select d from privado.pagamento_devolucao_pendente d where d.cobranca_id = pg_temp.chave(40 + n)
$$;
create function pg_temp.sem_turno(n int, valor bigint default 13488) returns void language sql as $$
  select pg_temp.cobrar(n);
  select pg_temp.receber(n, 'revisao_manual', valor);
$$;

select pg_temp.sem_turno(1);
select is((pg_temp.linha(1)).automatica_permitida, false, 'com o teto nulo a linha nasce só para a operação');
select is(privado.processar_devolucao_sem_turno(), false, 'e nada vira pedido');
update privado.pagamento_configuracao set devolucao_automatica_teto_centavos = 26976;
select is(privado.processar_devolucao_sem_turno(), false, 'ligar o teto depois não devolve o que já estava');

-- ── 2. Dentro do teto, valor exato ───────────────────────────────────────────
select pg_temp.sem_turno(2);
select is(privado.processar_devolucao_sem_turno(), true, 'processa');
select is((select p.estado || '/' || p.valor_centavos || '/' || p.repasse_centavos || '/' || p.automatico
             from privado.pagamento_pedido_estorno p where p.id = (pg_temp.linha(2)).pedido_id),
  'pendente/13488/13000/true', 'integral, taxa incluída');

select pg_temp.sem_turno(3, 13487);
select privado.processar_devolucao_sem_turno();
select is((pg_temp.linha(3)).motivo, 'valor_ou_divisao_divergente', 'um centavo diferente fica para a operação');

-- ── 3. Último espaço do teto, alerta por dia e virada em Brasília ────────────
select pg_temp.sem_turno(4);
select privado.processar_devolucao_sem_turno();
select is((pg_temp.linha(4)).situacao, 'processada', 'preenche o teto exatamente');
select pg_temp.sem_turno(5);
select privado.processar_devolucao_sem_turno();
select pg_temp.sem_turno(6);
select privado.processar_devolucao_sem_turno();
select is((pg_temp.linha(5)).motivo || '/' || (pg_temp.linha(6)).motivo, 'acima_do_teto/acima_do_teto', 'acima do teto');
select is(pg_temp.alertas('devolucao_acima_do_teto'), 1, 'um alerta por dia');

-- 10h UTC é 7h em Brasília: 17h depois vira o dia lá.
select pg_temp.passar('17 hours');
select is(privado.processar_devolucao_sem_turno(), false, 'o que passou do teto não sai no dia seguinte');
select pg_temp.sem_turno(7);
select privado.processar_devolucao_sem_turno();
select is((pg_temp.linha(7)).situacao, 'processada', 'o dia novo tem teto novo');

-- ── 4. Turno aparece: pagamento em dobro e reconferência no envio ────────────
select pg_temp.sem_turno(8);
insert into public.turno (id, posicao_id, valor_acordado_centavos)
values (pg_temp.chave(88), pg_temp.chave(28), 13000);
select privado.processar_devolucao_sem_turno();
select is((pg_temp.linha(8)).motivo, 'turno_encontrado', 'posição com turno: sempre operação');

insert into public.turno (id, posicao_id, valor_acordado_centavos)
values (pg_temp.chave(87), pg_temp.chave(27), 13000);
update privado.pagamento_pedido_estorno set estado = 'recusado', proxima_em = null
 where id <> (pg_temp.linha(7)).pedido_id and estado in ('pendente', 'aguardando_saldo');
select is(pg_temp.enviar(), null, 'turno apareceu depois do registro: não envia');
select is((select ultimo_motivo from privado.pagamento_pedido_estorno where id = (pg_temp.linha(7)).pedido_id),
  'turno_encontrado', 'com o motivo');

-- ── 5. Recusa do banco: a operação vê o código ───────────────────────────────
update privado.pagamento_configuracao set devolucao_automatica_teto_centavos = 1000000;
update privado.pagamento_devolucao_pendente set motivo = null where cobranca_id = pg_temp.chave(45);
create function pg_temp.recusar() returns trigger language plpgsql as $$
begin
  perform public.erro(409, 'erro_de_teste');
  return new;
end $$;
create trigger teste_recusa before insert on privado.pagamento_pedido_estorno
  for each row execute function pg_temp.recusar();
select privado.processar_devolucao_sem_turno();
select is((pg_temp.linha(5)).motivo, 'erro_de_teste', 'na lista fica o código, não o envelope');
select is((select detalhes ->> 'motivo' from privado.falha_execucao
            where origem = 'pedido_estorno' and codigo = 'devolucao_nao_registrada'), 'erro_de_teste', 'e no alerta');
drop trigger teste_recusa on privado.pagamento_pedido_estorno;

-- ── 6. Teto não negativo ─────────────────────────────────────────────────────
select throws_ok('update privado.pagamento_configuracao set devolucao_automatica_teto_centavos = -1', '23514',
  'new row for relation "pagamento_configuracao" violates check constraint "pagamento_devolucao_teto_valido"',
  'teto negativo não entra');

-- Vaga e posição `n` em dia próprio, além das oito do preparo.
create function pg_temp.nova(n int) returns void language sql as $$
  insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
    valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
    responsavel_local, modo, chave_cliente, publicado_por)
  values (pg_temp.chave(10 + n), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
    now() + (n || ' days')::interval, now() + ((n + 1) || ' days')::interval, 'Teste', 'POINT(-47 -15)',
    13000, 1, false, false, false, 'Teste', 'urgencia', pg_temp.chave(10 + n), pg_temp.chave(1));
  insert into public.posicao (id, vaga_id, inicio_em, fim_em)
  select pg_temp.chave(20 + n), id, inicio_em, fim_em from public.vaga where id = pg_temp.chave(10 + n);
$$;

select pg_temp.nova(n) from generate_series(9, 17) n;
update privado.pagamento_devolucao_pendente set motivo = 'encerrado_no_teste'
 where motivo is null and situacao = 'aguarda_operacao';
create function pg_temp.pedido_da_linha(n int) returns privado.pagamento_pedido_estorno language sql as $$
  select p from privado.pagamento_pedido_estorno p where p.id = (pg_temp.linha(n)).pedido_id
$$;

-- ── 7. Estorno já aberto bloqueia o automático (DEV-D05) ─────────────────────
select pg_temp.sem_turno(16);
select pg_temp.pedir(16, 100, 0, 216);
select privado.processar_devolucao_sem_turno();
select is((pg_temp.linha(16)).motivo || '/' || (pg_temp.linha(16)).situacao, 'ja_ha_estorno/aguarda_operacao',
  'fica para a operação');
select is((select count(*)::int from privado.pagamento_pedido_estorno
            where cobranca_id = pg_temp.chave(56) and automatico), 0, 'sem pedido automático');

-- ── 8. Desligar o teto não cancela o que já foi pedido (DEV-D01) ─────────────
update privado.pagamento_pedido_estorno set ocupa_lugar = false where ocupa_lugar;
update privado.pagamento_pedido_estorno set estado = 'recusado', proxima_em = null
 where estado not in ('concluido', 'recusado', 'revisao_manual');
select pg_temp.sem_turno(17);
select privado.processar_devolucao_sem_turno();
update privado.pagamento_configuracao set devolucao_automatica_teto_centavos = null;
select is((pg_temp.pedido_da_linha(17)).estado, 'pendente', 'o pedido segue pendente');
select is(pg_temp.enviar(), 'enviar', 'e segue enviável');
select is((pg_temp.pedido_da_linha(17)).estado, 'enviando', 'reivindicado');

-- ── 9. O que conta no teto do dia (DEV-D06) ──────────────────────────────────
select pg_temp.passar('2 days');
update privado.pagamento_configuracao set devolucao_automatica_teto_centavos = 26976;
create function pg_temp.sem_turno_em(n int, emissora text) returns void language sql as $$
  select pg_temp.cobrar(n);
  update privado.pagamento_cobranca
     set cobranca_estado = 'revisao_manual', conta_emissora_id = emissora, provedor_cobranca_id = 'pay_' || n,
         recebimento_gravado = true, recebimento_valor_centavos = 13488,
         recebimento_provedor_precisao = 'ausente', recebimento_conhecido_em = privado.agora()
   where id = pg_temp.chave(40 + n);
$$;
-- Outra emissora consome o teto dela inteiro.
select pg_temp.sem_turno_em(9, 'outra_emissora');
select privado.processar_devolucao_sem_turno();
select pg_temp.sem_turno_em(10, 'outra_emissora');
select privado.processar_devolucao_sem_turno();
select is((pg_temp.linha(9)).situacao || '/' || (pg_temp.linha(10)).situacao, 'processada/processada',
  'a outra emissora enche o teto dela');
-- Na nossa: uma devolução por cancelamento e um automático recusado sem envio.
select pg_temp.cobrar(11);
select pg_temp.receber(11);
select pg_temp.pedir(11, 13488, 13000, 211);
select is((pg_temp.pedido(211)).automatico, false, 'a de cancelamento não é automática');
select pg_temp.sem_turno(12);
select privado.processar_devolucao_sem_turno();
update privado.pagamento_pedido_estorno set estado = 'recusado', proxima_em = null
 where id = (pg_temp.linha(12)).pedido_id;
select ok((pg_temp.pedido_da_linha(12)).automatico and (pg_temp.pedido_da_linha(12)).envio_iniciado_em is null,
  'recusado sem nunca ter sido enviado');
select pg_temp.sem_turno(13);
select privado.processar_devolucao_sem_turno();
select pg_temp.sem_turno(14);
select privado.processar_devolucao_sem_turno();
select is((pg_temp.linha(13)).situacao || '/' || (pg_temp.linha(14)).situacao, 'processada/processada',
  'nada disso gasta o nosso teto: cabem as duas');
select pg_temp.sem_turno(15);
select privado.processar_devolucao_sem_turno();
select is((pg_temp.linha(15)).motivo, 'acima_do_teto', 'a terceira não');

select * from finish();
rollback;
