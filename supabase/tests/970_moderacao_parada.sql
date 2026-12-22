-- 970_moderacao_parada.sql
--
-- A chave da moderação de fotos (20261223100000): nasce parada; parada ou ilegível, nem o cron nem o gatilho chamam a
-- Edge Function; fila sem mensagem visível também não chama, e a foto recém-enfileirada já conta como visível; três
-- falhas seguidas param com um aviso só; parada não gasta reserva; o teste conta no teto do mês; e só gente religa,
-- com motivo e teste do provedor de até 15 minutos. A corrida fica em scripts/corrida-parada-moderacao.sh.
-- Massa sintética; o arquivo desfaz tudo no rollback.

begin;
select plan(68);

insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
set local "frila.agora" = '2026-12-23 12:00:00+00';
set local frila.agendador_secret = 'segredo-de-teste-970';
set local frila.moderar_midia_function_url = 'http://127.0.0.1:54321/functions/v1/moderar-midia?teste=970';

delete from pgmq.q_moderacao_midia;
delete from pgmq.q_email;
delete from privado.alerta_emitido where codigo like 'moderacao_parada_%';

create function pg_temp.chamadas() returns integer language sql as $$
  select count(*)::int from net.http_request_queue
   where url = current_setting('frila.moderar_midia_function_url') $$;
create function pg_temp.avisos() returns integer language sql as $$
  select count(*)::int from pgmq.q_email where message->>'codigo' like 'moderacao_parada_%' $$;
create function pg_temp.falhar() returns text language sql as $$
  select parada || '/' || avisar from privado.registrar_falha_moderacao() $$;
create function pg_temp.ligar() returns void language sql as $$
  update privado.moderacao_controle set parada = false, falhas_seguidas = 0, teste_ok_em = null $$;

-- ── 1. Estado inicial e fechamento ────────────────────────────────────────────
select is((select count(*)::int from privado.moderacao_controle), 1, 'a chave tem uma linha');
select is((select parada from privado.moderacao_controle), true, 'a moderação nasce parada');
select is((select parada_motivo from privado.moderacao_controle), 'estado_inicial', 'o motivo da parada inicial está gravado');
select throws_ok($$ insert into privado.moderacao_controle (unica) values (false) $$, '23514', null,
  'moderacao_controle_unica: não existe segunda linha');
select throws_ok($$ update privado.moderacao_controle set parada_motivo = 'qualquer' $$, '23514', null,
  'moderacao_controle_motivo: motivo fora da lista é recusado');
select throws_ok($$ update privado.moderacao_controle set teste_provedor = 'qualquer' $$, '23514', null,
  'moderacao_controle_teste_provedor: provedor fora da lista é recusado');
select ok(not has_table_privilege('service_role', 'privado.moderacao_controle', 'update'),
  'service_role não liga a chave por update direto');

select ok(has_function_privilege('service_role', f, 'execute'), 'service_role executa ' || f)
  from unnest(array['privado.parar_moderacao(text)', 'privado.registrar_falha_moderacao()',
    'privado.registrar_sucesso_moderacao()',
    'privado.reservar_chamada_se_ligada(uuid,text,text,integer,integer,integer)', 'privado.testar_moderacao()',
    'privado.reservar_teste_moderacao(text,text,integer)', 'privado.registrar_teste_moderacao(text,boolean)',
    'privado.religar_moderacao(text)']) f;
select ok(not has_function_privilege('authenticated', f, 'execute') and not has_function_privilege('anon', f, 'execute'),
  'o app não executa ' || f)
  from unnest(array['privado.parar_moderacao(text)', 'privado.registrar_falha_moderacao()',
    'privado.registrar_sucesso_moderacao()',
    'privado.reservar_chamada_se_ligada(uuid,text,text,integer,integer,integer)', 'privado.testar_moderacao()',
    'privado.reservar_teste_moderacao(text,text,integer)', 'privado.registrar_teste_moderacao(text,boolean)',
    'privado.religar_moderacao(text)', 'privado.chamar_moderar_midia(jsonb,integer)']) f;

-- ── 2. Parada: nem gatilho nem cron chamam ────────────────────────────────────
select lives_ok($$ select pgmq.send('moderacao_midia', '{"midia_id":"97000000-0000-4000-8000-000000000001"}'::jsonb) $$,
  'parada: a foto entra na fila');
select is(privado.disparar_moderar_midia(), null, 'parada: o cron não chama, mesmo com foto na fila');
select is(pg_temp.chamadas(), 0, 'parada: nenhuma chamada HTTP, nem pelo gatilho');
select is((select count(*)::int from pgmq.q_moderacao_midia), 1, 'parada: a foto continua na fila');

-- ── 3. Ligada: só chama com mensagem visível ──────────────────────────────────
select pg_temp.ligar();
delete from pgmq.q_moderacao_midia;
select is(privado.disparar_moderar_midia(), null, 'fila vazia não chama');
select pgmq.send('moderacao_midia', '{"midia_id":"97000000-0000-4000-8000-000000000002"}'::jsonb, 600);
select is(privado.disparar_moderar_midia(), null, 'mensagem ainda invisível não chama');
select is(pg_temp.chamadas(), 0, 'e o gatilho da mensagem adiada também não chamou');
select pgmq.send('moderacao_midia', '{"midia_id":"97000000-0000-4000-8000-000000000003"}'::jsonb);
select is(pg_temp.chamadas(), 1, 'a foto recém-enfileirada já está visível para o gatilho, na mesma transação');
select isnt(privado.disparar_moderar_midia(), null, 'com foto visível, o cron chama');
select is(pg_temp.chamadas(), 2, 'e a chamada do cron entrou na fila do pg_net');

-- ── 4. Chave ilegível ou ausente: não chama e não derruba quem enfileira ──────
alter table privado.moderacao_controle rename to moderacao_controle_970;
select is(privado.disparar_moderar_midia(), null, 'chave ilegível não chama');
select lives_ok($$ select pgmq.send('moderacao_midia', '{"midia_id":"97000000-0000-4000-8000-000000000004"}'::jsonb) $$,
  'chave ilegível não impede a foto de entrar na fila');
alter table privado.moderacao_controle_970 rename to moderacao_controle;
delete from privado.moderacao_controle;
select is(privado.disparar_moderar_midia(), null, 'chave sem linha não chama');
insert into privado.moderacao_controle default values;
select is(pg_temp.chamadas(), 2, 'nenhuma das três tentativas chamou');

-- ── 5. Falhas seguidas e aviso único ──────────────────────────────────────────
select pg_temp.ligar();
select is(pg_temp.falhar(), 'false/false', 'primeira falha não para');
select is(pg_temp.falhar(), 'false/false', 'segunda falha não para');
select privado.registrar_sucesso_moderacao();
select is((select falhas_seguidas from privado.moderacao_controle), 0, 'veredito zera a contagem');
select pg_temp.falhar();
select pg_temp.falhar();
select is(pg_temp.falhar(), 'true/true', 'terceira falha seguida para e avisa');
select is((select parada_motivo from privado.moderacao_controle), 'falhas_do_provedor', 'com o motivo gravado');
select is(pg_temp.falhar(), 'true/false', 'falha que chega depois não avisa de novo');
select is(privado.parar_moderacao('configuracao_invalida'), false, 'parar o que já está parado não avisa');
select is((select parada_motivo from privado.moderacao_controle), 'falhas_do_provedor', 'nem troca o motivo');
select is(pg_temp.avisos(), 1, 'um e-mail por parada');
select privado.registrar_sucesso_moderacao();
select is((select parada from privado.moderacao_controle), true, 'veredito atrasado não religa');
select throws_ok($$ select privado.parar_moderacao('outro') $$, '22023', 'motivo_invalido', 'motivo desconhecido é recusado');

-- ── 6. Reserva: parada não gasta; ligada segue a regra de sempre ──────────────
insert into public.usuario (id, perfil, nome, telefone, email, nascimento, termos_versao, termos_aceite_em)
values ('97000000-0000-4000-8000-0000000000aa', 'profissional', 'Conta 970', '+556199999700', 'c970@test.invalid',
        '1990-01-01', '1.0', '2026-09-20 12:00:00-03');
insert into privado.midia (id, dono_usuario_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
values ('97000000-0000-4000-8000-000000000001', '97000000-0000-4000-8000-0000000000aa', 'profissional', 'foto_perfil',
        'perfil/970.jpg', 'image/jpeg', 1000, 'em_analise');
create function pg_temp.reservar() returns text language sql as $$
  select resultado || '/' || consumo_mes from privado.reservar_chamada_se_ligada(
    '97000000-0000-4000-8000-000000000001', 'azure', '2099-07', 3, 1, 80) $$;
select is(pg_temp.reservar(), 'parada/0', 'parada: a reserva é recusada');
select is((select count(*)::int from privado.moderacao_chamada where mes = '2099-07'), 0, 'e nada é gasto');
select is((select estado from privado.midia where id = '97000000-0000-4000-8000-000000000001'), 'em_analise',
  'a foto segue em análise');

-- ── 7. Teste do provedor ──────────────────────────────────────────────────────
select isnt(privado.testar_moderacao(), null, 'o teste chama a função mesmo com a moderação parada');
select is((select convert_from(body, 'utf8')::jsonb from net.http_request_queue
            where url = current_setting('frila.moderar_midia_function_url') order by id desc limit 1),
  '{"acao":"testar"}'::jsonb, 'e pede só o teste');
select is(privado.reservar_teste_moderacao('azure', '2099-07', 1), true, 'o teste reserva uma chamada do mês');
select is(privado.reservar_teste_moderacao('azure', '2099-07', 1), false, 'e respeita o teto mensal');

-- ── 8. Retomada só com motivo e teste recente ─────────────────────────────────
select throws_ok($$ select privado.religar_moderacao('Azure voltou') $$, '55000', 'teste_ausente_ou_vencido',
  'sem teste não religa');
select privado.registrar_teste_moderacao('local', true);
select is((select teste_provedor || '/' || (teste_ok_em is not null) from privado.moderacao_controle), 'local/true',
  'o teste grava o provedor que passou');
select privado.registrar_teste_moderacao('azure', false);
select is((select teste_provedor from privado.moderacao_controle), 'local', 'teste que falha não vira provedor aprovado');
select throws_ok($$ select privado.religar_moderacao('Azure voltou') $$, '55000', 'teste_ausente_ou_vencido',
  'teste que falha apaga o anterior');
select privado.registrar_teste_moderacao('azure', true);
set local "frila.agora" = '2026-12-23 12:15:01+00';
select throws_ok($$ select privado.religar_moderacao('Azure voltou') $$, '55000', 'teste_ausente_ou_vencido',
  'teste com mais de 15 minutos não serve');
set local "frila.agora" = '2026-12-23 12:15:00+00';
select throws_ok($$ select privado.religar_moderacao('   ') $$, '22023', 'motivo_obrigatorio', 'sem motivo não religa');
select lives_ok($$ select privado.religar_moderacao(' Azure voltou ') $$, 'com motivo e teste de 15 minutos, religa');
select is((select parada || '/' || falhas_seguidas || '/' || religada_motivo || '/' ||
                  (religada_em = '2026-12-23 12:15:00+00') || '/' || (teste_ok_em is null) || '/' || teste_provedor
             from privado.moderacao_controle),
  'false/0/Azure voltou/true/true/azure', 'motivo, data e provedor gravados, contagem zerada e teste consumido');
select is(pg_temp.reservar(), 'ok/2', 'ligada: a foto reserva, e o teste já contava no mês');
select throws_ok($$ select privado.religar_moderacao('de novo') $$, '55000', 'moderacao_ja_ligada', 'não religa o que está ligado');

-- Nova parada menos de 1 h depois: é outra parada, com outro aviso, e apaga o teste.
select privado.registrar_teste_moderacao('azure', true);
select pg_temp.falhar();
select pg_temp.falhar();
select pg_temp.falhar();
select is(pg_temp.avisos(), 2, 'a segunda parada avisa, mesmo dentro da mesma hora');
select is((select teste_ok_em from privado.moderacao_controle), null, 'e o teste de antes dela não serve mais');

select * from finish();
rollback;
