-- O que o servidor confere antes de ligar a denúncia urgente, e como os apps ficam sabendo.
--   * Até aqui cada condição era uma marca gravada por uma entrega. Agora é uma pergunta ao banco, feita na hora de ligar: o limite está
--     gravado, o agendamento está ativo, o passo está na rotina, a função respondeu há pouco. Marca nenhuma basta.
--   * A recusa diz o que falta e qual comando resolve. Para ver antes: select * from privado.condicoes_da_denuncia_urgente();
--   * Saem da lista: `nome` (trocar o nome é um comando da equipe, e não acontece sozinho) e `arquivo` (vale desde 20261224300500). De
--     `guarda` e `contestacao` sai a exigência de tela: a equipe usa comandos, e a pessoa contesta respondendo o e-mail.
--   * Entram: `equipe`, `turnos` e `codigo_da_foto`.
--   * Desligar vale na hora e não depende de nada: nem do motivo, nem das condições, nem da limpeza que vem depois.
--   * `configuracao_do_app` diz `recursos.denuncia_urgente` (contrato 0.2.139), lido da própria chave: não há segunda chave para esquecer.
--     Só a web tem versão mínima. Ligar para o iPhone ou o Android é gravar a dele em privado.recurso_versao_minima.
--
-- Esta migração não liga nada. Passo a passo: supabase/operacao/ligar-denuncia-urgente.md.
-- Volta: supabase/operacao/voltar-condicoes-da-denuncia-urgente.sql.

select set_config('lock_timeout', '2s', true);

-- ── 1. O que as funções de fora registram ao rodar ────────────────────────────
-- O banco não enxerga o que está publicado fora dele. Quem prova que roda é a própria função, e a prova tem prazo.

delete from privado.denuncia_urgente_condicao
 where codigo in ('nome', 'arquivo', 'sem_conta', 'copias', 'guarda', 'crianca', 'contestacao');
insert into privado.denuncia_urgente_condicao (codigo, o_que) values
  ('codigo_da_foto', 'A função moderar-midia tira só o código da foto escondida');
comment on table privado.denuncia_urgente_condicao is
  'Quando uma função de fora do banco provou que roda na versão certa. Só a própria função grava. Quem decide se a denúncia urgente pode ligar é privado.condicoes_da_denuncia_urgente.';

create or replace function privado.confirmar_correio_das_decisoes()
returns void language sql security definer set search_path to '' as $$
  update privado.denuncia_urgente_condicao c set cumprida_em = privado.agora()
   where c.codigo = 'decisao' and (c.cumprida_em is null or c.cumprida_em < privado.agora() - interval '10 minutes')
$$;
comment on function privado.confirmar_correio_das_decisoes() is
  'A Edge Function enviar-email a chama ao rodar: prova que a versão publicada sabe mandar as decisões. A prova vale 24 horas para ligar a denúncia urgente. Voltou a publicar uma versão anterior dela? Desligue a chave antes.';

-- ── 2. As condições ───────────────────────────────────────────────────────────

create function privado.agendamento_ativo(p_nome text, p_funcao text)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from cron.job j where j.jobname = p_nome and j.active and j.command = 'select privado.' || p_funcao || '()')
$$;

-- A função existe em `privado` e, com `p_chama`, o corpo dela chama aquela outra.
create function privado.funcao_existe(p_nome text, p_chama text default null)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from pg_catalog.pg_proc p
                  where p.pronamespace = 'privado'::regnamespace and p.proname = p_nome
                    and (p_chama is null or strpos(p.prosrc, 'privado.' || p_chama || '(') > 0))
$$;

create function privado.condicoes_da_denuncia_urgente()
returns table (codigo text, cumprida boolean, falta text, como_resolver text)
language sql stable security definer set search_path to '' as $$
  select c.codigo, coalesce(c.cumprida, false), c.falta, c.como_resolver
    from (
      select 'equipe', exists (select 1 from privado.conta_equipe e join public.usuario u on u.id = e.usuario_id
                                where u.estado = 'ativa' and not u.demonstracao and not privado.eh_conta_demonstracao_auth(u.id)),
             'nenhuma conta ativa na lista da equipe',
             'ponha a conta na lista (supabase/operacao/equipe-frila.md, seção 5)'
      union all
      select 'decisao', (select d.cumprida_em > privado.agora() - interval '24 hours' from privado.denuncia_urgente_condicao d where d.codigo = 'decisao'),
             'a função enviar-email desta versão não rodou nas últimas 24 horas',
             'publique a enviar-email, rode select privado.emitir_alerta(''conferencia_do_correio'', 1); e espere 2 minutos'
      union all
      select 'reenvio', exists (select 1 from privado.reenvio_limite l where l.texto_minimo is not null),
             'os limites da foto e do texto não estão gravados',
             'grave privado.reenvio_limite (supabase/operacao/religar-moderacao.md)'
      union all
      select 'codigo_da_foto', (select d.cumprida_em > privado.agora() - interval '1 hour' from privado.denuncia_urgente_condicao d where d.codigo = 'codigo_da_foto'),
             'a função moderar-midia desta versão não respondeu na última hora',
             'publique a moderar-midia, rode select privado.conferir_codigo_da_foto(); e espere 1 minuto'
      union all
      select 'sem_conta', exists (select 1 from privado.aviso_sem_conta_limite l where least(l.por_origem, l.total_intimo, l.total_violencia) > 0),
             'os limites do aviso de quem não tem conta não estão gravados, ou há um em zero',
             'rode privado.mudar_limite_do_aviso com os valores combinados'
      union all
      -- `least` ignora nulo: cada um tem de estar gravado.
      select 'sem_conta', exists (select 1 from privado.aviso_sem_conta_limite l
                                   where l.recibos_por_endereco > 0 and l.recibos_por_origem > 0 and l.recibos_por_hora > 0),
             'os limites do recibo de quem não tem conta não estão gravados, ou há um em zero',
             'rode privado.mudar_limite_do_recibo com os valores combinados'
      union all
      select a.codigo, privado.agendamento_ativo(a.nome, a.funcao),
             'o agendamento ' || a.nome || ' não está ativo',
             'rode select cron.alter_job((select jobid from cron.job where jobname = ''' || a.nome || '''), active := true);'
        from (values
          ('decisao',        'processar_fila_email',      'disparar_email'),
          ('codigo_da_foto', 'calcular_codigo_da_foto',   'disparar_codigo_da_foto'),
          ('guarda',         'retencao_e_limpeza_diaria', 'executar_retencao_diaria'),
          ('guarda',         'expurgar_midias_horario',   'disparar_expurgo_midias'),
          ('crianca',        'verificar_saude',           'verificar_saude')) a (codigo, nome, funcao)
      union all
      select f.codigo, privado.funcao_existe(f.nome, f.chama),
             'o servidor não tem ' || case when f.chama is null then 'privado.' || f.nome
                                           else 'privado.' || f.chama || ' dentro de privado.' || f.nome end,
             'aplique as migrações que faltam'
        from (values
          ('sem_conta',   'executar_retencao_diaria',     'expurgar_avisos_sem_conta'),
          ('copias',      'esconder_conteudo',            'esconder_texto_das_vagas'),
          ('copias',      'esconder_conteudo',            'esconder_copias_do_motivo'),
          ('guarda',      'executar_retencao_diaria',     'apagar_conteudo_retirado_vencido'),
          ('guarda',      'vigiar_guarda_menor',          'cuidar_guarda_dos_registros'),
          ('guarda',      'operacao_ver_foto_da_denuncia', null),
          ('guarda',      'ponto_reservado',              null),
          ('crianca',     'verificar_saude',              'vigiar_guarda_menor'),
          ('crianca',     'operacao_marcar_menor',        null),
          ('crianca',     'operacao_registrar_comunicacao', null),
          ('crianca',     'operacao_registrar_validacao', 'apagar_original_validado'),
          ('contestacao', 'operacao_marcar_contestacao',  null),
          ('turnos',      'turnos_da_vaga_retirada',      null)) f (codigo, nome, chama)
    ) c (codigo, cumprida, falta, como_resolver)
   order by 1, 3
$$;
comment on function privado.condicoes_da_denuncia_urgente() is
  'O que a denúncia urgente precisa para ligar, conferido agora: o que falta em cada condição e o comando que resolve. Só leitura.';

create or replace function privado.falta_para_ligar_denuncia_urgente()
returns text[] language sql stable security definer set search_path to '' as $$
  select coalesce(array_agg(distinct c.codigo order by c.codigo), '{}') from privado.condicoes_da_denuncia_urgente() c where not c.cumprida
$$;

revoke all on function privado.agendamento_ativo(text, text), privado.funcao_existe(text, text), privado.condicoes_da_denuncia_urgente()
  from public, anon, authenticated, service_role;
grant execute on function privado.condicoes_da_denuncia_urgente() to service_role;

-- ── 3. Ligar e desligar ───────────────────────────────────────────────────────

do $chave$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('v_falta text[] := privado.falta_para_ligar_denuncia_urgente();', 'v_falta text[];'),
    ('if p_ligar is null or p_motivo is null or length(btrim(p_motivo)) not between 5 and 200 then',
     'if p_ligar is null or (p_ligar and (p_motivo is null or length(btrim(p_motivo)) not between 5 and 200)) then'),
    -- As condições só se conferem para ligar: uma conferência com defeito não pode impedir de desligar.
    ('if p_ligar and cardinality(v_falta) > 0 then',
     E'if p_ligar then\n    v_falta := privado.falta_para_ligar_denuncia_urgente();\n  end if;\n  if p_ligar and cardinality(v_falta) > 0 then'),
    ('detail = array_to_string(v_falta, '', ''),',
     E'detail = (select string_agg(c.codigo || '': '' || c.falta || ''. Para resolver: '' || c.como_resolver, E''\\n'')\n                  from privado.condicoes_da_denuncia_urgente() c where not c.cumprida),'),
    ('hint = ''Desenho da denúncia urgente, seção 8. Desligar é sempre possível.'';',
     'hint = ''Para rever: select * from privado.condicoes_da_denuncia_urgente(); Desligar é sempre possível.'';'),
    ('motivo = btrim(p_motivo)', 'motivo = left(coalesce(nullif(btrim(p_motivo), ''''), ''Desligada sem motivo escrito.''), 200)')
  ) x (antes, depois) loop
    v_def := pg_get_functiondef('privado.mudar_denuncia_urgente(boolean,text)'::regprocedure);
    if length(v_def) - length(replace(v_def, r.antes, '')) <> length(r.antes) then
      raise exception 'mudar_denuncia_urgente mudou: confira o trecho "%"', left(r.antes, 60);
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $chave$;
comment on function privado.mudar_denuncia_urgente(boolean, text) is
  'Liga ou desliga o esconder na hora da denúncia urgente. Ligar pede o motivo e todas as condições de privado.condicoes_da_denuncia_urgente, conferidas na hora. Desligar vale sempre, mesmo sem motivo. Desligar não devolve o que já saiu do ar. Só o service_role executa.';

-- A limpeza de quem desliga: o que falhar ou demorar nela não segura a chave.
create or replace function privado.zerar_reenvio()
returns void language plpgsql security definer set search_path to '' set lock_timeout to '2s' as $$
begin
  delete from privado.reenvio_confirmacao where parte = 'foto';
  if found then
    update privado.denuncia_urgente_condicao c set cumprida_em = null where c.codigo = 'reenvio';
  end if;
  perform privado.soltar_fotos_que_esperam();
  delete from privado.foto_em_espera;
exception when others then
  raise warning 'denúncia urgente: desligada, mas a limpeza do reenvio falhou (%)', sqlstate;
end $$;

-- ── 4. Os apps ficam sabendo ──────────────────────────────────────────────────

-- Entra junto de valor_sugerido, e não no começo da lista: o resultado é o mesmo qualquer que seja a ordem em que outro recurso chegue.
do $recurso$
declare
  c_antes   constant text := E'\'valor_sugerido\'::text, ';
  c_caso    constant text := E'case p_recurso\n';
  c_config  constant text := E'case when privado.recurso_na_versao(\'valor_sugerido\', ';
  v_check   text := pg_get_constraintdef((select oid from pg_constraint where conrelid = 'privado.recurso_versao_minima'::regclass and conname = 'recurso_versao_minima_recurso'));
  v_recurso text := pg_get_functiondef('privado.recurso_na_versao(text,text,text)'::regprocedure);
  v_def     text := pg_get_functiondef('public.configuracao_do_app(text,text)'::regprocedure);
begin
  if length(v_check) - length(replace(v_check, c_antes, '')) is distinct from length(c_antes)
     or length(v_recurso) - length(replace(v_recurso, c_caso, '')) <> length(c_caso)
     or length(v_def) - length(replace(v_def, c_config, '')) <> length(c_config) then
    raise exception 'recurso_versao_minima_recurso, recurso_na_versao ou configuracao_do_app mudou: confira onde entra denuncia_urgente';
  end if;
  alter table privado.recurso_versao_minima drop constraint recurso_versao_minima_recurso;
  execute 'alter table privado.recurso_versao_minima add constraint recurso_versao_minima_recurso ' || replace(v_check, c_antes, E'\'denuncia_urgente\'::text, ' || c_antes);
  execute replace(v_recurso, c_caso, c_caso || E'             when \'denuncia_urgente\' then (select c.ligada from privado.denuncia_urgente_chave c where c.unica)\n');
  -- O campo só vem quando está ligado: desligado, a resposta é a mesma de antes, letra por letra.
  execute replace(v_def, c_config, E'case when privado.recurso_na_versao(\'denuncia_urgente\', configuracao_do_app.plataforma, v_versao)\n'
    || E'                      then jsonb_build_object(\'denuncia_urgente\', true) else \'{}\'::jsonb end || ' || c_config);
end $recurso$;

insert into privado.recurso_versao_minima (recurso, plataforma, versao_minima) values ('denuncia_urgente', 'web', '1.0.0');
