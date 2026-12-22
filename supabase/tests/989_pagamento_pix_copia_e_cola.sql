-- 989_pagamento_pix_copia_e_cola.sql
-- PR-10: busca, guarda, apagamento e leitura do Pix copia e cola.
begin;
select plan(40);

insert into privado.ambiente (id, eh_teste) values (true, true)
on conflict (id) do update set eh_teste = true;
select set_config('frila.agora', '2026-12-22 10:00:00+00', true);

create function pg_temp.chave(n int) returns uuid language sql immutable as $$
  select ('98900000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
$$;

-- Casa (membro 1), outra Casa (membro 7), profissional (2/3), membro suspenso (9).
insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em)
values
  (pg_temp.chave(1), 'contratante',  'Casa 989',     '+5561998900001', 'c1_989@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(2), 'profissional', 'Prof 989',     '+5561998900002', 'p2_989@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(7), 'contratante',  'Outra 989',    '+5561998900007', 'c7_989@example.test', '1990-01-01', '2026-09-22', now()),
  (pg_temp.chave(9), 'contratante',  'Suspensa 989', '+5561998900009', 'c9_989@example.test', '1990-01-01', '2026-09-22', now());
insert into public.profissional (id, usuario_id, ponto_base)
values (pg_temp.chave(3), pg_temp.chave(2), 'POINT(-47 -15)');
insert into public.profissional_funcao (profissional_id, funcao_id)
values (pg_temp.chave(3), (select id from public.funcao where ativo limit 1));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto)
values
  (pg_temp.chave(4), 'Casa 989',  'TESTE989000001', 'outro', 'Local 1', 'POINT(-47 -15)'),
  (pg_temp.chave(8), 'Outra 989', 'TESTE989000002', 'outro', 'Local 2', 'POINT(-47 -15)');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel)
values
  (pg_temp.chave(1), pg_temp.chave(4), 'operador'),
  (pg_temp.chave(9), pg_temp.chave(4), 'operador'),
  (pg_temp.chave(7), pg_temp.chave(8), 'operador');
update public.usuario set estado = 'suspensa' where id = pg_temp.chave(9);

insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto,
  valor_centavos, posicoes, inclui_refeicao, inclui_transporte, exige_material_proprio,
  responsavel_local, modo, chave_cliente, publicado_por)
select pg_temp.chave(100 + i), pg_temp.chave(4), (select id from public.funcao where ativo limit 1),
  timestamptz '2026-12-24 10:00+00' + (i || ' days')::interval,
  timestamptz '2026-12-24 16:00+00' + (i || ' days')::interval, 'Local 1', 'POINT(-47 -15)',
  13000, 1, false, false, false, 'Casa 1', 'urgencia', pg_temp.chave(100 + i), pg_temp.chave(1)
from generate_series(1, 4) i;
insert into public.posicao (id, vaga_id, inicio_em, fim_em)
select pg_temp.chave(300 + i), id, inicio_em, fim_em
  from generate_series(1, 4) i join public.vaga on id = pg_temp.chave(100 + i);

insert into privado.pagamento_configuracao (id, ativo, processamento_ativo, taxa_bps, pagador_taxa, tolerancia_reserva_segundos, prazo_extra_reserva_segundos)
values (true, true, true, 375, 'casa', 300, 300)
on conflict (id) do update set ativo = true, processamento_ativo = true;

-- Cobranças 1..4, todas vencendo às 11:00; a 4 sem ID do provedor.
insert into privado.pagamento_cotacao (id, posicao_id, contratante_id, favorecido_profissional_id)
select pg_temp.chave(500 + i), pg_temp.chave(300 + i), pg_temp.chave(1), pg_temp.chave(3) from generate_series(1, 4) i;
insert into privado.pagamento_cobranca (id, cotacao_id, provedor, conta_emissora_id, conta_recebedora_id, provedor_cobranca_id, pix_expira_em)
select pg_temp.chave(600 + i), pg_temp.chave(500 + i), 'asaas', 'wal_emissora', 'wal_prof',
       case when i < 4 then 'pay_989_' || i end, timestamptz '2026-12-22 11:00+00'
  from generate_series(1, 4) i;

create temporary table busca (cobranca_id uuid, provedor_cobranca_id text, marca uuid);
create function pg_temp.reivindicar(conta text default 'wal_emissora') returns uuid language plpgsql as $$
declare r record;
begin
  select * into r from privado.reivindicar_busca_pix(conta);
  if not found then return null; end if;
  insert into busca values (r.cobranca_id, r.provedor_cobranca_id, r.marca);
  return r.cobranca_id;
end $$;
create function pg_temp.concluir(n int, codigo text, validade text default null) returns text language sql as $$
  select privado.concluir_busca_pix(pg_temp.chave(600 + n),
    (select marca from busca where cobranca_id = pg_temp.chave(600 + n) order by ctid desc limit 1), codigo, validade)
$$;
create function pg_temp.pix(n int) returns privado.pagamento_pix language sql as $$
  select * from privado.pagamento_pix where cobranca_id = pg_temp.chave(600 + n)
$$;
create function pg_temp.ler(n int, usuario int default 1) returns text language sql as $$
  select copia_e_cola from privado.ler_pix_cobranca(pg_temp.chave(600 + n), pg_temp.chave(usuario))
$$;

-- Privilégios
select ok(not has_table_privilege('anon', 'privado.pagamento_pix', 'select')
  and not has_table_privilege('authenticated', 'privado.pagamento_pix', 'select'), 'tabela sem leitura por cliente');
select ok((select relrowsecurity from pg_class where oid = 'privado.pagamento_pix'::regclass), 'RLS ligada');
select ok(not exists (
  select from unnest(array['anon','authenticated']) r, unnest(array[
    'privado.ler_pix_cobranca(uuid,uuid)', 'privado.reivindicar_busca_pix(text)',
    'privado.concluir_busca_pix(uuid,uuid,text,text,boolean)', 'privado.limpar_pix_vencidos()']) f
   where has_function_privilege(r, f, 'execute')), 'funções sem execução por cliente');

-- Reivindicação
select is(pg_temp.reivindicar('wal_de_outra_conta'), null, 'outra conta emissora não busca');
update privado.pagamento_configuracao set processamento_ativo = false;
select is(pg_temp.reivindicar(), null, 'processamento desligado não busca');
update privado.pagamento_configuracao set processamento_ativo = true;
select is(pg_temp.reivindicar(), pg_temp.chave(601), 'reivindica a primeira');
select is(pg_temp.reivindicar(), pg_temp.chave(602), 'a marca ainda válida não é reivindicada de novo');
select is(pg_temp.reivindicar(), pg_temp.chave(603), 'e passa à seguinte');
select is(pg_temp.reivindicar(), null, 'sem ID do provedor não há o que buscar');

-- Guardar: a menor validade vale, lida como Brasília
select is(pg_temp.concluir(1, 'codigo-um', '2026-12-22 07:30:00'), 'guardado', 'guarda o código');
select is((pg_temp.pix(1)).expira_em, timestamptz '2026-12-22 10:30+00', 'validade menor do provedor, em Brasília');
select is(pg_temp.concluir(2, 'codigo-dois', '2026-13-45 99:00:00'), 'guardado', 'validade ilegível não impede');
select is((pg_temp.pix(2)).expira_em, timestamptz '2026-12-22 11:00+00', 'e vale pix_expira_em');
select is(pg_temp.concluir(1, 'codigo-atrasado'), 'marca_vencida', 'marca já usada não regrava');

-- Falhas: 5, 15, 30, 60 segundos
select is(pg_temp.concluir(3, null), 'falha', 'falha registrada');
select is((pg_temp.pix(3)).proxima_tentativa_em, privado.agora() + interval '5 seconds', 'primeira espera 5 s');
create function pg_temp.falhar_de_novo() returns interval language plpgsql as $$
declare espera interval;
begin
  perform set_config('frila.agora', ((pg_temp.pix(3)).proxima_tentativa_em)::text, true);
  perform pg_temp.reivindicar();
  perform pg_temp.concluir(3, null);
  select proxima_tentativa_em - privado.agora() into espera from pg_temp.pix(3);
  return espera;
end $$;
select is(pg_temp.falhar_de_novo(), interval '15 seconds', 'segunda 15 s');
select is(pg_temp.falhar_de_novo(), interval '30 seconds', 'terceira 30 s');
select is(pg_temp.falhar_de_novo(), interval '60 seconds', 'quarta 60 s');
select is(pg_temp.falhar_de_novo(), interval '60 seconds', 'e segue em 60 s');

-- Validade já passada: não entrega e alerta uma vez
select set_config('frila.agora', ((pg_temp.pix(3)).proxima_tentativa_em)::text, true);
select pg_temp.reivindicar();
select is(pg_temp.concluir(3, 'codigo-tres', '2026-12-22 06:00:00'), 'validade_passada', 'validade passada não entrega');
select set_config('frila.agora', ((pg_temp.pix(3)).proxima_tentativa_em)::text, true);
select pg_temp.reivindicar();
select pg_temp.concluir(3, 'codigo-tres', '2026-12-22 06:00:00');
select is((select count(*)::int from privado.falha_execucao where codigo = 'pix_validade_provedor_passada'), 1, 'um alerta só');
select ok(not exists (select from privado.falha_execucao where detalhes::text like '%codigo-%'), 'alerta sem o código');

-- Leitura
select is(pg_temp.ler(1), 'codigo-um', 'membro da casa lê');
select is(pg_temp.ler(1, 7), null, 'membro de outra casa não lê');
select is(pg_temp.ler(1, 2), null, 'profissional não lê');
select is(pg_temp.ler(1, 9), null, 'conta suspensa não lê');

-- Vencimento sem limpeza: a leitura já não devolve
select set_config('frila.agora', '2026-12-22 10:31:00+00', true);
select is(pg_temp.ler(1), null, 'vencido pelo provedor não é devolvido antes da limpeza');
select privado.limpar_pix_vencidos();
select ok((pg_temp.pix(1)).cobranca_id is not null and (pg_temp.pix(1)).copia_e_cola is null,
  'validade do provedor passada: apaga o código e permite buscar outro');

-- Restrições
select throws_ok($$update privado.pagamento_pix set copia_e_cola = 'sem-validade', expira_em = null
  where cobranca_id = pg_temp.chave(602)$$, '23514', null, 'código sem validade é recusado');
select throws_ok($$update privado.pagamento_pix set falhas = -1 where cobranca_id = pg_temp.chave(602)$$,
  '23514', null, 'falhas negativas são recusadas');

-- Mudança de estado apaga, e resposta atrasada não regrava
select pg_temp.reivindicar() from generate_series(1, 3);

-- Chave recusada: só a marca atual desliga a geração
select is(privado.concluir_busca_pix(pg_temp.chave(601), gen_random_uuid(), null, null, true), 'marca_vencida',
  'recusa com marca antiga só é descartada');
select ok((select ativo from privado.pagamento_configuracao where id), 'e não desliga nada');
select is(privado.concluir_busca_pix(pg_temp.chave(601),
  (select marca from busca where cobranca_id = pg_temp.chave(601) order by ctid desc limit 1), null, null, true),
  'falha', 'recusa com a marca atual é falha');
select ok(not (select ativo from privado.pagamento_configuracao where id), 'desliga a geração');
select is((select count(*)::int from privado.falha_execucao
  where origem = 'buscar_pix' and codigo = 'credencial_provedor_recusada'), 1, 'e alerta uma vez, só pela atual');

update privado.pagamento_cobranca set cobranca_estado = 'expirada' where id = pg_temp.chave(601);
select ok((pg_temp.pix(1)).cobranca_id is null, 'cobrança solta: linha apagada na mesma transação');
select is(pg_temp.concluir(1, 'codigo-um'), 'descartado', 'resposta atrasada não grava o código de novo');
update privado.pagamento_cobranca set cobranca_estado = 'revisao_manual' where id = pg_temp.chave(602);
select ok((pg_temp.pix(2)).cobranca_id is null, 'em revisão: apagado');

-- Prazo do Pix
select set_config('frila.agora', '2026-12-22 11:00:00+00', true);
select privado.limpar_pix_vencidos();
select is((select count(*)::int from privado.pagamento_pix), 0, 'no pix_expira_em nada sobra, antes da tolerância');

select * from finish();
rollback;
