-- 1006_manual_da_equipe.sql
--
-- A equipe segue o manual (20261225230000): toda ação pede conta ativa na lista da equipe, `retiradas` diz do que se trata e o
-- motivo, a classificação responde como ficou, e o e-mail da equipe sabe se a denúncia de motivo `outro` tem foto.
--   Contas: 1 administra a casa 21; 8 é da equipe; 9 é uma conta ativa fora da lista; 11 denuncia e trabalha na casa;
--   12 tem a foto denunciada; 13 é suspensa; 14 tem a foto retirada. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local frila.agendador_secret = 'segredo-de-teste-1006';
set local frila.ler_midia_function_url = 'http://funcoes.invalid/functions/v1/ler-midia';
select plan(47);
alter table public.ocorrencia alter column criada_em set default privado.agora();
create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10060000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
select set_config('frila.agora', '2027-01-11 12:00:00+00', true);
create function pg_temp.como(conta int, sql text) returns jsonb language plpgsql as $$
declare r jsonb; msg text; det text;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.id(conta), 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    execute sql into r;
  exception when sqlstate 'PGRST' then
    get stacked diagnostics msg = message_text, det = pg_exception_detail;
    r := msg::jsonb || det::jsonb;
  end;
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return r;
end $$;
-- Roda o comando da equipe e diz `passou`, ou o código e o detalhe da recusa. O que rodou fica desfeito.
create function pg_temp.ensaia(sql text) returns text language plpgsql as $$
begin
  begin
    execute sql;
    raise exception 'ensaio' using errcode = 'FR999';
  exception
    when sqlstate 'FR999' then return 'passou';
    when sqlstate 'PGRST' then return (sqlerrm::jsonb ->> 'code') || ' ' || coalesce(sqlerrm::jsonb ->> 'details', '-');
  end;
end $$;

-- ── Massa ─────────────────────────────────────────────────────────────────────
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
select pg_temp.id(n), case when n < 10 then 'contratante' else 'profissional' end::public.perfil_conta, 'Conta ' || translate(n::text, '0123456789', 'abcdefghij') || 'zq',
       'c1006-' || n || '@frila.test', '1990-01-01', '2026-11-13', now()
  from unnest(array[1, 8, 9, 11, 12, 13, 14]) n;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(8));
insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
values (pg_temp.id(21), 'Casa Sintética 1006', '99999999999900', 'food_service', 'Rua Sintética 1006', 'POINT(-47.8822 -15.7942)', 'Plano Piloto');
insert into public.membro_estabelecimento (usuario_id, estabelecimento_id, papel) values (pg_temp.id(1), pg_temp.id(21), 'administrador');
insert into public.profissional (id, usuario_id, ponto_base)
select pg_temp.id(100 + n), pg_temp.id(n), 'POINT(-47.8822 -15.7852)' from unnest(array[11, 12, 13, 14]) n;
insert into public.vaga (id, estabelecimento_id, funcao_id, inicio_em, fim_em, local, ponto, regiao_administrativa, valor_centavos, posicoes, inclui_refeicao, inclui_transporte,
                         exige_material_proprio, responsavel_local, modo, chave_cliente, publicado_por, publicado_em, estado)
select pg_temp.id(v), pg_temp.id(21), f.id, '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'Rua Sintética 1006', 'POINT(-47.8822 -15.7942)', 'Plano Piloto', 15000, 1, true, false, false,
       'Recebe Sintético', 'urgencia', gen_random_uuid(), pg_temp.id(1), '2027-01-10 12:00+00', 'publicada' from public.funcao f, unnest(array[31, 32]) v where f.nome = 'garçom';
insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
values (pg_temp.id(311), pg_temp.id(31), '2027-01-12 21:00+00', '2027-01-13 02:00+00', 'confirmada', pg_temp.id(111), '2027-01-10 13:00+00');
insert into public.turno (id, posicao_id, valor_acordado_centavos, verificacao) values (pg_temp.id(411), pg_temp.id(311), 15000, 'pendente');
update privado.configuracao_app set foto_de_perfil = true;
delete from vault.secrets where name in ('storage_jwt_secret', 'ler_midia_function_url');
insert into privado.midia (id, dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
select pg_temp.id(m), pg_temp.id(dono), casa, case when casa is null then 'profissional' else 'estabelecimento' end, 'foto_perfil', 'perfil/1006-' || m || '.jpg', 'image/jpeg', 1000, 'aprovada'
  from (select 512 as m, 12 as dono, null::uuid as casa union all select 514, 14, null union all select 521, 1, pg_temp.id(21)) x;

create temp table g (k text primary key, v jsonb);
create function pg_temp.denunciar(chave text, conta int, corpo jsonb) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  r := pg_temp.como(conta, 'select public.denunciar(' ||
    (select string_agg(format('%I => %L', k, v), ', ')
       from jsonb_each_text(jsonb_build_object('relato', 'Relato exclusivo de quem denunciou zzq', 'chave', gen_random_uuid(), 'motivo', 'outro') || corpo) e (k, v)) || ')');
  insert into g values (denunciar.chave, r);
  return r;
end $$;
create function pg_temp.oc(k text) returns uuid language sql as $$ select (v ->> 'ocorrencia_id')::uuid from g where g.k = oc.k $$;

-- ── A. A denúncia de motivo `outro` diz ao e-mail da equipe se há foto ────────
-- Com o esconder desligado, o prazo de `outro` depende só da foto.
select pg_temp.denunciar('sem_foto', 11, jsonb_build_object('alvo_tipo', 'estabelecimento', 'alvo_id', pg_temp.id(21)));
select pg_temp.denunciar('com_foto', 11, jsonb_build_object('alvo_tipo', 'estabelecimento', 'alvo_id', pg_temp.id(21), 'midia_id', pg_temp.id(521), 'parece_menor', 'nao'));
select pg_temp.denunciar('assedio', 11, jsonb_build_object('alvo_tipo', 'estabelecimento', 'alvo_id', pg_temp.id(21), 'motivo', 'assedio'));
select is(privado.dados_do_email(pg_temp.oc('sem_foto')) ->> 'com_foto', 'false', 'A1 outro sem foto: o e-mail da equipe sabe que não há foto');
select is(privado.dados_do_email(pg_temp.oc('com_foto')) ->> 'com_foto', 'true', 'A2 outro com foto: sabe que há');
select is(privado.dados_do_email(pg_temp.oc('assedio')) ? 'com_foto', false, 'A3 nos outros motivos o campo não vai: o prazo não depende da foto');
select is((select (tratar_ate - criada_em) = interval '24 hours' from privado.moderacao_pendente() where ocorrencia_id = pg_temp.oc('com_foto')), true,
          'A4 a fila cobra 24 horas da de outro com foto, e é o que o e-mail passa a dizer');

-- ── B. Toda ação pede conta ativa na lista da equipe ──────────────────────────
create temp table acao (n serial, nome text, sql text);
create function pg_temp.fora(comando text) returns text language sql as $$ select pg_temp.ensaia(format(comando, pg_temp.id(9))) $$;
create function pg_temp.dentro(comando text) returns text language sql as $$ select pg_temp.ensaia(format(comando, pg_temp.id(8))) $$;
insert into acao (nome, sql) values
  ('ocultar a vaga',       format('select privado.operacao_moderar_conteudo(%L, ''ocultar'', ''Teste sintético'', %%L)', pg_temp.id(31))),
  ('ocultar o texto',      format('select privado.operacao_moderar_texto(%L, ''ocultar'', ''Teste sintético'', %%L)', pg_temp.id(31))),
  ('suspender',            format('select privado.suspender(%L, ''Descumpriu os Termos de Uso'', %%L)', pg_temp.id(13))),
  ('suspender, pela função de dentro', format('select privado.operacao_suspender_conta(%L, ''Descumpriu os Termos de Uso'', %%L)', pg_temp.id(13)));
select is(pg_temp.fora(sql), 'sem_permissao operador_id', 'B1 fora da lista não consegue ' || nome) from acao order by n;
select is(pg_temp.dentro(sql), 'passou', 'B2 quem está na lista consegue ' || nome) from acao order by n;

-- Reexibir e reativar partem de algo já feito pela equipe.
insert into g select 'vaga', privado.operacao_moderar_conteudo(pg_temp.id(32), 'ocultar', 'Vaga sintética com contato', pg_temp.id(8));
insert into g select 'texto', privado.operacao_moderar_texto(pg_temp.id(31), 'ocultar', 'Texto sintético ofensivo', pg_temp.id(8));
insert into g select 'susp', privado.suspender(pg_temp.id(13), 'Descumpriu os Termos de Uso', pg_temp.id(8));
delete from acao;
insert into acao (nome, sql) values
  ('reexibir a vaga',   format('select privado.operacao_moderar_conteudo(%L, ''reexibir'', ''Teste sintético'', %%L)', pg_temp.id(32))),
  ('reexibir o texto',  format('select privado.operacao_moderar_texto(%L, ''reexibir'', ''Teste sintético'', %%L)', pg_temp.id(31))),
  ('reativar',          format('select privado.reativar(%L, ''Contestação aceita'', %%L)', pg_temp.id(13))),
  ('classificar',       format('select privado.operacao_classificar_retirada(%L, ''ofensa'', %%L)', (select v ->> 'ocorrencia_id' from g where k = 'texto'))),
  ('gravar a regra',    format('select privado.operacao_gravar_regra(%L, ''ofensa'', %%L)', (select v ->> 'ocorrencia_id' from g where k = 'texto'))),
  ('tirar do arquivo',  format('select privado.operacao_tirar_do_arquivo(%L, %%L)', (select v ->> 'ocorrencia_id' from g where k = 'texto'))),
  ('marcar o suporte',  null);
-- O suporte que se marca é o aberto pelo app.
insert into public.ocorrencia (id, tipo, autor_id, turno_id, motivo, origem) values (pg_temp.id(901), 'suporte', pg_temp.id(11), pg_temp.id(411), 'outro', 'app');
update acao set sql = format('select privado.operacao_marcar_suporte(%L, ''pedido_de_dados'', %%L)', pg_temp.id(901)) where nome = 'marcar o suporte';
select is(pg_temp.fora(sql), 'sem_permissao operador_id', 'B3 fora da lista não consegue ' || nome) from acao order by n;
select is(pg_temp.dentro(sql), 'passou', 'B4 quem está na lista consegue ' || nome) from acao order by n;
select pg_temp.dentro(format('select privado.operacao_classificar_retirada(%L, ''ofensa'', %%L)', (select v ->> 'ocorrencia_id' from g where k = 'texto')));
select privado.operacao_classificar_retirada((select (v ->> 'ocorrencia_id')::uuid from g where k = 'vaga'), 'contato', pg_temp.id(8));
select is(pg_temp.fora(format('select privado.operacao_corrigir_classificacao(%L, ''golpe'', ''Classifiquei errado da primeira vez'', %%L)', (select v ->> 'ocorrencia_id' from g where k = 'vaga'))),
          'sem_permissao operador_id', 'B5 fora da lista não consegue corrigir a classificação');
select is(pg_temp.dentro(format('select privado.operacao_corrigir_classificacao(%L, ''golpe'', ''Classifiquei errado da primeira vez'', %%L)', (select v ->> 'ocorrencia_id' from g where k = 'vaga'))),
          'passou', 'B6 quem está na lista consegue corrigir');

-- Decidir a denúncia já pedia a lista. Fica provado junto.
update privado.denuncia_urgente_chave set ligada = true;
select pg_temp.denunciar('intimo', 11, jsonb_build_object('alvo_tipo', 'profissional', 'alvo_id', pg_temp.id(112), 'midia_id', pg_temp.id(512), 'motivo', 'conteudo_intimo', 'conteudo', 'foto_perfil', 'papel', 'outra_pessoa', 'parece_menor', 'nao'));
select is(pg_temp.fora(format('select privado.operacao_decidir_denuncia(%L, ''manter'', ''A foto mostra o salão vazio'', %%L)', pg_temp.oc('intimo'))),
          'sem_permissao operador_id', 'B7 fora da lista não consegue decidir a denúncia');
select is(pg_temp.dentro(format('select privado.operacao_decidir_denuncia(%L, ''manter'', ''A foto mostra o salão vazio'', %%L)', pg_temp.oc('intimo'))),
          'passou', 'B8 quem está na lista consegue decidir');

-- A conta precisa estar ativa, e sair da lista tira o acesso.
update public.usuario set estado = 'suspensa' where id = pg_temp.id(8);
select is(pg_temp.dentro(format('select privado.operacao_moderar_conteudo(%L, ''ocultar'', ''Teste sintético'', %%L)', pg_temp.id(31))),
          'campo_invalido operador_id', 'B9 quem está na lista com a conta suspensa não age');
update public.usuario set estado = 'ativa' where id = pg_temp.id(8);
delete from privado.conta_equipe where usuario_id = pg_temp.id(8);
select is(pg_temp.dentro(format('select privado.operacao_moderar_conteudo(%L, ''ocultar'', ''Teste sintético'', %%L)', pg_temp.id(31))),
          'sem_permissao operador_id', 'B10 quem saiu da lista não age mais');
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(8)), (pg_temp.id(1));
select is(pg_temp.ensaia(format('select privado.operacao_moderar_conteudo(%L, ''ocultar'', ''Teste sintético'', %L)', pg_temp.id(31), pg_temp.id(1))),
          'campo_invalido operador_id', 'B11 estar na lista não deixa agir na própria vaga');
delete from privado.conta_equipe where usuario_id = pg_temp.id(1);

-- ── C. `retiradas` diz do que se trata e o motivo ─────────────────────────────
-- Ficam pendentes: o texto da vaga 31 (a classificação dele foi só ensaiada), a vaga 32 ocultada de novo, a foto que a conferência
-- recusou depois de oculta, e a marca para a próxima retirada da foto da casa.
select privado.operacao_moderar_conteudo(pg_temp.id(32), 'reexibir', 'Teste sintético', pg_temp.id(8));
insert into g select 'vaga2', privado.operacao_moderar_conteudo(pg_temp.id(32), 'ocultar', 'Vaga sintética pede pagamento por fora', pg_temp.id(8));
update privado.midia set estado = 'ocultada' where id = pg_temp.id(514);
update privado.midia set estado = 'recusada', motivo_recusa = 'texto_ou_dado_pessoal' where id = pg_temp.id(514);
insert into privado.marca_da_proxima_retirada (conteudo, referencia, marcada_por) values ('foto_perfil', pg_temp.id(521), pg_temp.id(8));
create function pg_temp.linha(ref uuid) returns text language sql as
  $$ select situacao || ' | ' || sobre || ' | ' || coalesce(motivo, '-') from privado.retiradas_com_motivo() where referencia = ref $$;
select is(pg_temp.linha(pg_temp.id(31)), 'pendente | texto da vaga (garçom, 12/01/2027) | Texto sintético ofensivo', 'C1 o texto ocultado: do que se trata e o motivo, sem o prefixo');
select is(pg_temp.linha(pg_temp.id(32)), 'pendente | vaga inteira (garçom, 12/01/2027) | Vaga sintética pede pagamento por fora', 'C2 a vaga ocultada não se confunde com o texto');
select is(pg_temp.linha(pg_temp.id(514)), 'pendente | foto de perfil | foto recusada: texto ou dado pessoal na foto', 'C3 a foto recusada depois de oculta traz o motivo da recusa');
select is(pg_temp.linha(pg_temp.id(521)), 'fora na próxima retirada | foto da casa | -', 'C4 a marca para a próxima não tem motivo');
select is((select string_agg(r.retirada::text, ',' order by r.retirada) from privado.retiradas_com_motivo() r),
          (select string_agg(r.retirada::text, ',' order by r.retirada) from privado.retiradas_para_a_equipe() r), 'C5 são as mesmas linhas de antes');
select ok(not (select string_agg(r::text, ' ') from privado.retiradas_com_motivo() r) ~ ('zzq|Conta bb|c1006-11|' || pg_temp.id(11)::text || '|assedio|conteudo_intimo'),
          'C6 nada de quem denunciou: nem relato, nome, e-mail, conta ou motivo marcado');
select ok(not has_function_privilege('authenticated', 'privado.retiradas_com_motivo()', 'execute')
          and not has_function_privilege('anon', 'privado.retiradas_com_motivo()', 'execute')
          and has_function_privilege('service_role', 'privado.retiradas_com_motivo()', 'execute'), 'C7 só o service_role lê a lista');

-- ── D. A classificação responde como ficou ────────────────────────────────────
create function pg_temp.ficou(k text) returns text language sql as
  $$ select privado.como_ficou_no_arquivo((select (v ->> 'ocorrencia_id')::uuid from g where g.k = ficou.k)) $$;
create function pg_temp.n(k text) returns text language sql as $$ select v ->> 'ocorrencia_id' from g where g.k = n.k $$;
select is(pg_temp.ficou('texto'), 'Retirada ' || pg_temp.n('texto') || ' (texto da vaga (garçom, 12/01/2027)): sem classificação; ainda não entra no arquivo dos dados.', 'D1 pendente');
select privado.operacao_classificar_retirada(pg_temp.n('texto')::uuid, 'ofensa', pg_temp.id(8));
select is(pg_temp.ficou('texto'), 'Retirada ' || pg_temp.n('texto') || ' (texto da vaga (garçom, 12/01/2027)): classificação ofensa; entra no arquivo dos dados de quem publicou.', 'D2 classificada');
select privado.operacao_classificar_retirada(pg_temp.n('vaga2')::uuid, 'fora', pg_temp.id(8));
select is(pg_temp.ficou('vaga2'), 'Retirada ' || pg_temp.n('vaga2') || ' (vaga inteira (garçom, 12/01/2027)): sem classificação; fora do arquivo dos dados.'
          || E'\nOcorrência ' || pg_temp.n('vaga2') || ': fora do arquivo dos dados.', 'D3 fora');
-- `fora` não tem volta: nem a correção nem outra classificação devolvem a retirada ao arquivo.
select privado.operacao_corrigir_classificacao(pg_temp.n('vaga2')::uuid, 'golpe', 'Agora sei a regra que serve', pg_temp.id(8));
select ok(pg_temp.ficou('vaga2') like '%classificação golpe; fora do arquivo dos dados.%', 'D3b depois de `fora`, corrigir a classificação não devolve ao arquivo');
select privado.operacao_tirar_do_arquivo((pg_temp.n('susp'))::uuid, pg_temp.id(8));
select is(pg_temp.ficou('susp'), 'Ocorrência ' || pg_temp.n('susp') || ': fora do arquivo dos dados.', 'D4 a suspensão tirada do arquivo não é retirada, e responde mesmo assim');
select is(privado.como_ficou_no_arquivo(pg_temp.id(999)), 'Nenhuma retirada ligada a este número.', 'D5 número sem nada');
select ok(not has_function_privilege('authenticated', 'privado.como_ficou_no_arquivo(uuid)', 'execute')
          and not has_function_privilege('authenticated', 'privado.sobre_o_conteudo(text, uuid, uuid)', 'execute')
          and has_function_privilege('service_role', 'privado.como_ficou_no_arquivo(uuid)', 'execute'), 'D6 só o service_role');

select * from finish();
rollback;
