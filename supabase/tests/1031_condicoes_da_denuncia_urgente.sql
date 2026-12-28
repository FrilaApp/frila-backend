-- 1031_condicoes_da_denuncia_urgente.sql
--
-- O que o servidor confere antes de ligar a denúncia urgente, e como os apps ficam sabendo (20261225388000). Cada condição é desfeita
-- sozinha, com todas as outras de pé: o servidor recusa e diz qual falta. Só dados sintéticos.
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
select plan(100);
select set_config('frila.agora', '2027-02-01 12:00:00+00', true) \g /dev/null

create function pg_temp.id(n int) returns uuid language sql immutable as
  $$ select ('10310000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid $$;
insert into public.usuario (id, perfil, nome, email, nascimento, termos_versao, termos_aceite_em)
values (pg_temp.id(1), 'contratante', 'Conta sintética 1031', 'c1031-1@frila.test', '1990-01-01', '2026-11-13', '2027-01-01');
create function pg_temp.falta() returns text language sql as $$ select array_to_string(privado.falta_para_ligar_denuncia_urgente(), ',') $$;
create function pg_temp.ligar() returns boolean language sql as $$ select privado.mudar_denuncia_urgente(true, 'Teste sintético') $$;
create function pg_temp.ligada() returns boolean language sql as $$ select ligada from privado.denuncia_urgente_chave $$;
create function pg_temp.recursos(p text, v text) returns jsonb language sql as $$ select public.configuracao_do_app(p, v) -> 'recursos' $$;

-- Partida: um servidor em que nada foi preparado. As duas peças que chegam por outra entrega saem do caminho, se já estiverem aqui.
delete from privado.conta_equipe;
delete from privado.reenvio_limite;
delete from privado.aviso_sem_conta_limite;
delete from privado.toque_destino;
update privado.toque set canal = null;
update privado.denuncia_urgente_condicao set cumprida_em = null;
do $$
declare f regprocedure;
begin
  for f in select p.oid::regprocedure from pg_proc p
            where p.pronamespace = 'privado'::regnamespace and p.proname in ('operacao_marcar_contestacao', 'turnos_da_vaga_retirada') loop
    execute format('alter function %s rename to guardada_%s', f, substr(md5(f::text), 1, 8));
  end loop;
end $$;

-- ── A. Sem preparo, não liga, e diz por quê ───────────────────────────────────
select ok(not pg_temp.ligada(), 'A1 a migração não liga a chave');
select is(pg_temp.falta(), 'codigo_da_foto,contestacao,decisao,equipe,reenvio,sem_conta,toque,turnos', 'A2 falta o que depende de preparo; o que é código já está aqui');
select throws_ok('select pg_temp.ligar()', '55000', 'condicoes_em_falta', 'A3 e o servidor recusa');
select is((select string_agg(codigo, ',' order by codigo) from privado.denuncia_urgente_condicao), 'codigo_da_foto,decisao,reenvio,toque', 'A4 só fica registro do que uma função prova ao rodar');
update privado.denuncia_urgente_condicao set cumprida_em = privado.agora();
select is(pg_temp.falta(), 'contestacao,equipe,reenvio,sem_conta,toque,turnos', 'A5 as marcas todas gravadas não bastam');
update privado.denuncia_urgente_condicao set cumprida_em = null;

create temp table recusa (detalhe text, dica text);
do $$
declare d text; h text;
begin
  perform pg_temp.ligar();
exception when sqlstate '55000' then
  get stacked diagnostics d = pg_exception_detail, h = pg_exception_hint;
  insert into recusa values (d, h);
end $$;
select ok(detalhe like '%' || x.t || '%', 'A6 a recusa diz: ' || x.t) from recusa, unnest(array[
  'decisao: a função enviar-email desta versão não rodou nas últimas 24 horas. Para resolver: publique a enviar-email, rode select privado.emitir_alerta(''conferencia_do_correio'', 1);',
  'codigo_da_foto: a função moderar-midia desta versão não respondeu na última hora, ou não respondeu desde que a chave foi desligada. Para resolver: publique a moderar-midia, rode select privado.conferir_codigo_da_foto();',
  'contestacao: o servidor não tem privado.operacao_marcar_contestacao. Para resolver: aplique as migrações que faltam',
  'turnos: o servidor não tem privado.turnos_da_vaga_retirada. Para resolver: aplique as migrações que faltam',
  'equipe: nenhuma conta ativa na lista da equipe']) x (t);
select ok(detalhe not like '%guarda:%' and detalhe not like '%crianca:%', 'A7 e não cita o que já está cumprido') from recusa;
select ok(dica like '%select * from privado.condicoes_da_denuncia_urgente();%', 'A8 e como rever a lista') from recusa;
-- O comando que a recusa manda rodar existe e é aceito.
select ok(privado.emitir_alerta('conferencia_do_correio', 1), 'A9 o pedido de conferência do correio entra na fila');

-- ── B. Preparado, liga ────────────────────────────────────────────────────────
create function privado.operacao_marcar_contestacao() returns void language sql as $$ select $$;
create function privado.turnos_da_vaga_retirada() returns void language sql as $$ select $$;
insert into privado.conta_equipe (usuario_id) values (pg_temp.id(1));
insert into privado.reenvio_limite (distancia, texto_minimo) values (11, 20);
select privado.mudar_limite_do_aviso(1, 1, 1, 1, 1, 1, 1, pg_temp.id(1), 'valores de teste');
select privado.mudar_limite_do_recibo(1, 1, 1, pg_temp.id(1), 'valores de teste');
select privado.mudar_limite_dos_emails_do_aviso(1, 1, 1, 1, pg_temp.id(1), 'valores de teste');
insert into privado.toque_destino (membro) values ('U0000000001');
update privado.toque set canal = 'C0000000001';
select privado.confirmar_toque();
select privado.confirmar_correio_das_decisoes();
select privado.chave_do_codigo() \g /dev/null
select is(pg_temp.falta(), '', 'B1 com tudo de pé, nada falta');
select is((select count(*)::int from privado.condicoes_da_denuncia_urgente() where cumprida is null), 0, 'B2 toda condição responde sim ou não');

-- Desfaz uma coisa, olha o que falta e se liga, e volta atrás.
create function pg_temp.sem(p_desfaz text) returns text language plpgsql as $$
declare r text;
begin
  begin
    execute p_desfaz;
    r := pg_temp.falta();
    begin
      perform pg_temp.ligar();
      r := r || ' LIGOU';
    exception when sqlstate '55000' then null;
    end;
    raise exception 'desfaz' using errcode = 'ZZ001';
  exception when sqlstate 'ZZ001' then null;
  end;
  return r;
end $$;
create function pg_temp.pausa(job text) returns text language sql as
  $$ select format('select cron.alter_job((select jobid from cron.job where jobname = %L), active := false)', job) $$;
create function pg_temp.sem_chamar(f text, chama text) returns text language sql as $$
  select format('do $x$ begin execute replace(pg_get_functiondef(%L::regprocedure), %L, %L); end $x$', f, 'privado.' || chama || '(', 'privado.nada(')
$$;
create function pg_temp.some(f text) returns text language sql as $$
  select format('alter function %s rename to sumiu', p.oid::regprocedure) from pg_proc p where p.pronamespace = 'privado'::regnamespace and p.proname = f
$$;
select is(pg_temp.sem(x.desfaz), x.codigo, 'C ' || x.codigo || ': ' || x.nome) from (values
  ('equipe', 'ninguém na lista', 'delete from privado.conta_equipe'),
  ('equipe', 'só conta suspensa', format('update public.usuario set estado = ''suspensa'' where id = %L', pg_temp.id(1))),
  ('equipe', 'só conta de demonstração', format('update public.usuario set demonstracao = true where id = %L', pg_temp.id(1))),
  ('decisao', 'a função de e-mail nunca rodou', 'update privado.denuncia_urgente_condicao set cumprida_em = null where codigo = ''decisao'''),
  ('decisao', 'rodou há 24 horas', 'update privado.denuncia_urgente_condicao set cumprida_em = privado.agora() - interval ''24 hours'' where codigo = ''decisao'''),
  ('decisao', 'agendamento do correio parado', pg_temp.pausa('processar_fila_email')),
  ('reenvio', 'sem limites', 'delete from privado.reenvio_limite'),
  ('reenvio', 'sem o limite do texto', 'update privado.reenvio_limite set texto_minimo = null'),
  ('codigo_da_foto', 'a função nunca respondeu', 'update privado.denuncia_urgente_condicao set cumprida_em = null where codigo = ''codigo_da_foto'''),
  ('codigo_da_foto', 'respondeu há 1 hora', 'update privado.denuncia_urgente_condicao set cumprida_em = privado.agora() - interval ''1 hour'' where codigo = ''codigo_da_foto'''),
  ('codigo_da_foto', 'respondeu antes de a chave ser desligada', 'update privado.denuncia_urgente_chave set mudada_em = privado.agora() + interval ''1 second'''),
  ('codigo_da_foto', 'agendamento parado', pg_temp.pausa('calcular_codigo_da_foto')),
  ('codigo_da_foto', 'agendamento com outro comando', 'select cron.alter_job((select jobid from cron.job where jobname = ''calcular_codigo_da_foto''), command := ''select 1'')'),
  ('sem_conta', 'sem limites', 'delete from privado.aviso_sem_conta_limite'),
  ('sem_conta', 'por origem em zero', 'update privado.aviso_sem_conta_limite set por_origem = 0'),
  ('sem_conta', 'imagem íntima em zero', 'update privado.aviso_sem_conta_limite set total_intimo = 0'),
  ('sem_conta', 'violência em zero', 'update privado.aviso_sem_conta_limite set total_violencia = 0'),
  ('sem_conta', 'recibo por endereço sem valor', 'update privado.aviso_sem_conta_limite set recibos_por_endereco = null'),
  ('sem_conta', 'recibo por origem em zero', 'update privado.aviso_sem_conta_limite set recibos_por_origem = 0'),
  ('sem_conta', 'recibo por hora em zero', 'update privado.aviso_sem_conta_limite set recibos_por_hora = 0'),
  ('sem_conta', 'sem o limite diário dos e-mails', 'update privado.aviso_sem_conta_limite set emails_recibo = null, emails_comum = null, emails_vitima = null, emails_horas = null'),
  ('sem_conta', 'limite diário pela metade', 'update privado.aviso_sem_conta_limite set emails_horas = null'),
  ('toque', 'alerta sem canal', 'update privado.toque set canal = null'),
  ('toque', 'alerta sem destinatário', 'delete from privado.toque_destino'),
  ('toque', 'alerta sem a chave conferida', 'update privado.denuncia_urgente_condicao set cumprida_em = null where codigo = ''toque'''),
  ('toque', 'chave conferida há 24 horas', 'update privado.denuncia_urgente_condicao set cumprida_em = privado.agora() - interval ''24 hours'' where codigo = ''toque'''),
  ('sem_conta', 'prazo fora da rotina', pg_temp.sem_chamar('privado.executar_retencao_diaria()', 'expurgar_avisos_sem_conta')),
  ('copias', 'texto das outras vagas fica', pg_temp.sem_chamar('privado.esconder_conteudo(uuid)', 'esconder_texto_das_vagas')),
  ('copias', 'motivo repetido fica', pg_temp.sem_chamar('privado.esconder_conteudo(uuid)', 'esconder_copias_do_motivo')),
  ('guarda', 'prazo fora da rotina', pg_temp.sem_chamar('privado.executar_retencao_diaria()', 'apagar_conteudo_retirado_vencido')),
  ('guarda', 'registros sem guarda', pg_temp.sem_chamar('privado.vigiar_guarda_menor()', 'cuidar_guarda_dos_registros')),
  ('guarda', 'rotina diária parada', pg_temp.pausa('retencao_e_limpeza_diaria')),
  ('guarda', 'apagamento de arquivos parado', pg_temp.pausa('expurgar_midias_horario')),
  ('guarda', 'sem o comando de ver a foto', pg_temp.some('operacao_ver_foto_da_denuncia')),
  ('guarda', 'ponto do mapa à vista', pg_temp.some('ponto_reservado')),
  ('crianca', 'fora do vigia', pg_temp.sem_chamar('privado.verificar_saude()', 'vigiar_guarda_menor')),
  ('crianca', 'vigia parado', pg_temp.pausa('verificar_saude')),
  ('crianca', 'sem o comando da marca', pg_temp.some('operacao_marcar_menor')),
  ('crianca', 'sem o comando da comunicação', pg_temp.some('operacao_registrar_comunicacao')),
  ('crianca', 'a validação não apaga', pg_temp.sem_chamar('privado.operacao_registrar_validacao(uuid,date,uuid)', 'apagar_original_validado')),
  ('vigia', 'agendamento parado', pg_temp.pausa('vigiar_denuncia_urgente')),
  ('contestacao', 'sem o comando', pg_temp.some('operacao_marcar_contestacao')),
  ('turnos', 'sem a peça dos turnos', pg_temp.some('turnos_da_vaga_retirada'))) x (codigo, nome, desfaz);

-- ── D. Ligar e desligar ───────────────────────────────────────────────────────
select throws_ok($$ select privado.mudar_denuncia_urgente(true, 'oi') $$, '22023', 'motivo_obrigatorio', 'D1 ligar pede o motivo');
create temp table antes as select public.configuracao_do_app('web', '1.0.0') as web, public.configuracao_do_app('ios', '9.0.0') as ios;
select ok(not (web -> 'recursos' ? 'denuncia_urgente'), 'D2 desligada, o campo não vem') from antes;
select ok(pg_temp.ligar() and pg_temp.ligada(), 'D3 preparado, liga');

-- ── E. Os apps ficam sabendo ──────────────────────────────────────────────────
select is(pg_temp.recursos('web', '1.0.0') -> 'denuncia_urgente', 'true'::jsonb, 'E1 a web fica sabendo');
select is(public.configuracao_do_app('web', '1.0.0') #- '{recursos,denuncia_urgente}', (select web from antes), 'E2 e o resto da resposta não muda');
select ok(not (pg_temp.recursos('web', '0.9.9') ? 'denuncia_urgente') and not (pg_temp.recursos('web', null) ? 'denuncia_urgente'), 'E3 versão antiga ou sem versão, não');
select is(public.configuracao_do_app('ios', '9.0.0'), (select ios from antes), 'E4 o iPhone recebe a mesma resposta de antes');
select ok(not (pg_temp.recursos('android', '9.0.0') ? 'denuncia_urgente'), 'E5 o Android também');
insert into privado.recurso_versao_minima (recurso, plataforma, versao_minima) values ('denuncia_urgente', 'ios', '1.4.0');
select is(array[pg_temp.recursos('ios', '1.4.0') ? 'denuncia_urgente', pg_temp.recursos('ios', '1.3.9') ? 'denuncia_urgente'], array[true, false],
  'E6 gravar a versão mínima liga para o iPhone, daquela versão em diante');

-- ── V. Ligada, as perguntas se repetem ────────────────────────────────────────
-- Desfaz uma coisa com a chave ligada, repete a conferência, olha os alertas e volta atrás.
create function pg_temp.vigia(p_desfaz text, p_quem text default 'select privado.vigiar_condicoes_da_denuncia()') returns text language plpgsql as $$
declare r text;
begin
  begin
    delete from privado.alerta_emitido;
    delete from pgmq.q_email;
    execute p_desfaz;
    execute p_quem;
    r := coalesce((select string_agg(message ->> 'codigo', ',' order by message ->> 'codigo') from pgmq.q_email where message ->> 'codigo' like 'denuncia\_urgente\_%'), 'nada')
         || case when pg_temp.ligada() then '' else ' DESLIGOU' end;
    raise exception 'desfaz' using errcode = 'ZZ001';
  exception when sqlstate 'ZZ001' then null;
  end;
  return r;
end $$;
select is(pg_temp.vigia(x.desfaz), x.alerta, 'V ' || x.nome) from (values
  ('com tudo de pé, nada', 'select 1', 'nada'),
  ('lista da equipe vazia', 'delete from privado.conta_equipe', 'denuncia_urgente_falta_equipe'),
  ('correio parado', pg_temp.pausa('processar_fila_email'), 'denuncia_urgente_falta_decisao'),
  ('rotina diária parada', pg_temp.pausa('retencao_e_limpeza_diaria'), 'denuncia_urgente_falta_guarda'),
  ('apagamento de arquivos parado', pg_temp.pausa('expurgar_midias_horario'), 'denuncia_urgente_falta_guarda'),
  ('código da foto parado', pg_temp.pausa('calcular_codigo_da_foto'), 'denuncia_urgente_falta_codigo_da_foto'),
  ('limite do aviso zerado', 'update privado.aviso_sem_conta_limite set total_intimo = 0', 'denuncia_urgente_falta_sem_conta'),
  ('limite do reenvio apagado', 'delete from privado.reenvio_limite', 'denuncia_urgente_falta_reenvio'),
  ('duas coisas, dois alertas', 'delete from privado.conta_equipe; delete from privado.reenvio_limite', 'denuncia_urgente_falta_equipe,denuncia_urgente_falta_reenvio'),
  ('função que ninguém precisou chamar não é defeito', 'update privado.denuncia_urgente_condicao set cumprida_em = null', 'nada')) x (nome, desfaz, alerta);
select is(pg_temp.vigia('delete from privado.conta_equipe', 'select privado.vigiar_denuncia_urgente()'), 'denuncia_urgente_falta_equipe', 'V quem pergunta é o agendamento próprio');
select is(pg_temp.vigia(pg_temp.pausa('vigiar_denuncia_urgente'), 'select privado.verificar_saude()'), 'denuncia_urgente_falta_vigia', 'V e o vigia de saúde confere se ele está ativo');
select is(pg_temp.vigia('delete from privado.conta_equipe', 'select privado.verificar_saude()'), 'nada', 'V sem fazer ele mesmo a conferência');
select is(pg_temp.vigia('delete from privado.conta_equipe', 'select privado.vigiar_condicoes_da_denuncia() + privado.vigiar_condicoes_da_denuncia()'), 'denuncia_urgente_falta_equipe', 'V e não repete na mesma hora');

-- ── F. Desligar vale sempre ───────────────────────────────────────────────────
delete from privado.conta_equipe;
select ok(not privado.mudar_denuncia_urgente(false, null) and not pg_temp.ligada(), 'F1 sem motivo e com condição em falta, desliga');
select ok(not (pg_temp.recursos('web', '1.0.0') ? 'denuncia_urgente') and not (pg_temp.recursos('ios', '1.4.0') ? 'denuncia_urgente'), 'F2 e os apps deixam de ver na mesma hora');
select is(privado.vigiar_condicoes_da_denuncia(), 0, 'F3 desligada, o vigia não cobra condição');
select ok(exists (select 1 from privado.reenvio_confirmacao where parte = 'foto') and (select limpeza_pedida_em = mudada_em from privado.denuncia_urgente_chave), 'F4 a limpeza não roda junto: fica pedida na linha da chave');
select ok(privado.limpar_depois_de_desligar(), 'F5 e roda depois');
select ok(not exists (select 1 from privado.reenvio_confirmacao where parte = 'foto') and (select limpeza_pedida_em is null from privado.denuncia_urgente_chave), 'F6 uma vez só');
select ok(not privado.limpar_depois_de_desligar(), 'F7 sem pedido, não faz nada');

-- Com a conferência quebrada, a limpeza lenta e a sessão com pouco tempo.
create temp table guardada as select pg_get_functiondef('privado.soltar_fotos_que_esperam(uuid)'::regprocedure) as def;
create or replace function privado.condicoes_da_denuncia_urgente() returns table (codigo text, cumprida boolean, falta text, como_resolver text, so_para_ligar boolean)
language plpgsql stable security definer set search_path to '' as $$ begin raise exception 'conferência quebrada'; end $$;
create or replace function privado.soltar_fotos_que_esperam(p_midia uuid default null) returns void
language plpgsql security definer set search_path to '' as $$ begin perform pg_sleep(5); raise exception 'limpeza quebrada'; end $$;
update privado.denuncia_urgente_chave set ligada = true;
set local statement_timeout = '2s';
select lives_ok($$ select privado.mudar_denuncia_urgente(false, '') $$, 'F8 com a conferência e a limpeza quebradas, desliga dentro do tempo da sessão');
set local statement_timeout = 0;
select ok(not ligada and motivo = 'Desligada sem motivo escrito.', 'F9 e fica desligada, com o registro') from privado.denuncia_urgente_chave;
select throws_ok('select privado.limpar_depois_de_desligar()', 'P0001', 'limpeza quebrada', 'F10 a limpeza que falha aparece como falha');
select ok((select limpeza_pedida_em is not null from privado.denuncia_urgente_chave), 'F11 e o pedido fica para a próxima');
delete from privado.alerta_emitido;
update privado.denuncia_urgente_chave set limpeza_pedida_em = privado.agora() - interval '14 minutes';
select is(privado.vigiar_condicoes_da_denuncia(), 0, 'F12 por 15 minutos, sem alerta');
update privado.denuncia_urgente_chave set limpeza_pedida_em = privado.agora() - interval '15 minutes';
select is(privado.vigiar_condicoes_da_denuncia(), 1, 'F13 depois deles, a equipe é avisada');
do $$ begin execute (select def from guardada); end $$;
insert into privado.reenvio_confirmacao (parte) values ('foto') on conflict do nothing;
update privado.denuncia_urgente_chave set ligada = true;
select ok(not privado.limpar_depois_de_desligar(), 'F14 ligada de novo antes da limpeza, não limpa');
select ok(exists (select 1 from privado.reenvio_confirmacao where parte = 'foto'), 'F14b e a confirmação da função fica');
update privado.denuncia_urgente_chave set ligada = false;
create or replace function privado.falta_para_ligar_denuncia_urgente() returns text[] language sql stable security definer set search_path to '' as $$ select '{}'::text[] $$;
select ok(pg_temp.ligar(), 'F14c liga com o pedido ainda lá');
select ok(ligada and limpeza_pedida_em is null, 'F14d e derruba o pedido que sobrou') from privado.denuncia_urgente_chave;
-- A disputa de verdade está em scripts/corrida-desligar-denuncia-urgente.sh.
select ok('lock_timeout=200ms' = any (proconfig), 'F15 desligar não espera sem fim') from pg_proc where oid = 'privado.desligar_denuncia_urgente(text)'::regprocedure;

-- ── G. Quem pode ──────────────────────────────────────────────────────────────
select ok(not bool_or(has_function_privilege(r, f, 'execute')), 'G1 o app não executa nada disto')
  from unnest(array['anon', 'authenticated']) r,
       unnest(array['privado.condicoes_da_denuncia_urgente()', 'privado.agendamento_ativo(text,text)', 'privado.funcao_existe(text,text)',
                    'privado.desligar_denuncia_urgente(text)', 'privado.limpar_depois_de_desligar()', 'privado.vigiar_condicoes_da_denuncia()', 'privado.trava_da_denuncia_urgente()']) f;

select * from finish();
rollback;
