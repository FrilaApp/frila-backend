-- O que o servidor confere antes de ligar a denúncia urgente, e como os apps ficam sabendo.
--   * Até aqui cada condição era uma marca gravada por uma entrega. Agora é uma pergunta ao banco, feita na hora de ligar: o limite está
--     gravado, o agendamento está ativo, o passo está na rotina, a função respondeu há pouco. Marca nenhuma basta.
--   * A recusa diz o que falta e qual comando resolve. Para ver antes: select * from privado.condicoes_da_denuncia_urgente();
--   * Saem da lista: `nome` (trocar o nome é um comando da equipe, e não acontece sozinho) e `arquivo` (vale desde 20261224300500). De
--     `guarda` e `contestacao` sai a exigência de tela: a equipe usa comandos, e a pessoa contesta respondendo o e-mail.
--   * Entram: `equipe`, `turnos`, `codigo_da_foto` e `vigia`.
--   * Desligar vale na hora e não depende de nada: nem do motivo, nem das condições, nem de quem está publicando. Quem publica uma foto
--     deixa de travar a linha da chave: a trava que faz ligar esperar por ele agora é outra. O pedido de limpeza vai na mesma gravação,
--     e a limpeza roda depois, em outra transação.
--   * Com a chave ligada, as mesmas perguntas se repetem, e a equipe é avisada se alguma deixar de valer. Nada desliga sozinho.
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
returns table (codigo text, cumprida boolean, falta text, como_resolver text, so_para_ligar boolean)
language sql stable security definer set search_path to '' as $$
  -- so_para_ligar: a prova com prazo. Ligada, uma função que ninguém precisou chamar pode ficar dias sem rodar, e isso não é defeito.
  select c.codigo, coalesce(c.cumprida, false), c.falta, c.como_resolver, c.so_para_ligar
    from (
      select 'equipe', exists (select 1 from privado.conta_equipe e join public.usuario u on u.id = e.usuario_id
                                where u.estado = 'ativa' and not u.demonstracao and not privado.eh_conta_demonstracao_auth(u.id)),
             'nenhuma conta ativa na lista da equipe',
             'ponha a conta na lista (supabase/operacao/equipe-frila.md, seção 5)', false
      union all
      select 'decisao', (select d.cumprida_em > privado.agora() - interval '24 hours' from privado.denuncia_urgente_condicao d where d.codigo = 'decisao'),
             'a função enviar-email desta versão não rodou nas últimas 24 horas',
             'publique a enviar-email, rode select privado.emitir_alerta(''conferencia_do_correio'', 1); e espere 2 minutos', true
      union all
      select 'reenvio', exists (select 1 from privado.reenvio_limite l where l.texto_minimo is not null),
             'os limites da foto e do texto não estão gravados',
             'grave privado.reenvio_limite (supabase/operacao/religar-moderacao.md)', false
      union all
      -- Desligar esquece a resposta de antes: a função pode ter voltado a uma versão anterior nesse meio-tempo.
      select 'codigo_da_foto', (select d.cumprida_em > privado.agora() - interval '1 hour'
                                       and d.cumprida_em >= coalesce((select k.mudada_em from privado.denuncia_urgente_chave k where not k.ligada), '-infinity')
                                  from privado.denuncia_urgente_condicao d where d.codigo = 'codigo_da_foto'),
             'a função moderar-midia desta versão não respondeu na última hora, ou não respondeu desde que a chave foi desligada',
             'publique a moderar-midia, rode select privado.conferir_codigo_da_foto(); e espere 1 minuto', true
      union all
      select 'sem_conta', exists (select 1 from privado.aviso_sem_conta_limite l where least(l.por_origem, l.total_intimo, l.total_violencia) > 0),
             'os limites do aviso de quem não tem conta não estão gravados, ou há um em zero',
             'rode privado.mudar_limite_do_aviso com os valores combinados', false
      union all
      -- `least` ignora nulo: cada um tem de estar gravado.
      select 'sem_conta', exists (select 1 from privado.aviso_sem_conta_limite l
                                   where l.recibos_por_endereco > 0 and l.recibos_por_origem > 0 and l.recibos_por_hora > 0),
             'os limites do recibo de quem não tem conta não estão gravados, ou há um em zero',
             'rode privado.mudar_limite_do_recibo com os valores combinados', false
      union all
      select a.codigo, privado.agendamento_ativo(a.nome, a.funcao),
             'o agendamento ' || a.nome || ' não está ativo',
             'rode select cron.alter_job((select jobid from cron.job where jobname = ''' || a.nome || '''), active := true);', false
        from (values
          ('decisao',        'processar_fila_email',      'disparar_email'),
          ('codigo_da_foto', 'calcular_codigo_da_foto',   'disparar_codigo_da_foto'),
          ('guarda',         'retencao_e_limpeza_diaria', 'executar_retencao_diaria'),
          ('guarda',         'expurgar_midias_horario',   'disparar_expurgo_midias'),
          ('crianca',        'verificar_saude',           'verificar_saude'),
          ('vigia',          'vigiar_denuncia_urgente',   'vigiar_denuncia_urgente')) a (codigo, nome, funcao)
      union all
      select f.codigo, privado.funcao_existe(f.nome, f.chama),
             'o servidor não tem ' || case when f.chama is null then 'privado.' || f.nome
                                           else 'privado.' || f.chama || ' dentro de privado.' || f.nome end,
             'aplique as migrações que faltam', false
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
    ) c (codigo, cumprida, falta, como_resolver, so_para_ligar)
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

alter table privado.denuncia_urgente_chave add column limpeza_pedida_em timestamptz;
comment on column privado.denuncia_urgente_chave.limpeza_pedida_em is
  'Quem desligou pede aqui a limpeza, na mesma gravação. privado.limpar_depois_de_desligar a faz em outra transação e apaga o pedido.';

-- A trava que ordena ligar e publicar. Quem publica a divide; ligar e limpar a pegam inteira. Desligar não passa por ela.
create function privado.trava_da_denuncia_urgente()
returns bigint language sql immutable set search_path to '' as $$ select hashtextextended('denuncia_urgente', 0) $$;

-- Lida sob trava por quem publica ou adia: ligar espera quem já começou, e quem começa depois lê o valor novo. A linha da chave fica livre.
create or replace function privado.reenvio_ligado_travado()
returns boolean language plpgsql security definer set search_path to '' as $$
begin
  perform pg_advisory_xact_lock_shared(privado.trava_da_denuncia_urgente());
  return (select c.ligada from privado.denuncia_urgente_chave c where c.unica);
end $$;

-- Uma gravação só. A linha só fica ocupada pelo instante final de quem liga ou limpa: 200 milissegundos, cinco vezes, bastam.
create function privado.desligar_denuncia_urgente(p_motivo text)
returns void language plpgsql security definer set search_path to '' set lock_timeout to '200ms' as $$
begin
  for v_vez in 1 .. 5 loop
    begin
      update privado.denuncia_urgente_chave
         set ligada = false, mudada_em = privado.agora(), limpeza_pedida_em = privado.agora(),
             motivo = left(coalesce(nullif(btrim(p_motivo), ''), 'Desligada sem motivo escrito.'), 200)
       where unica;
      return;
    exception when lock_not_available then
      raise notice 'denúncia urgente: a chave está ocupada, tentativa % de 5', v_vez;
    end;
  end loop;
  raise exception 'chave_ocupada' using errcode = '55P03',
    hint = 'A chave continua ligada. Rode de novo; se insistir, siga a saída de emergência de supabase/operacao/ligar-denuncia-urgente.md.';
end $$;

-- Solta as fotos que esperavam pela comparação e esquece a confirmação da função. Espera quem publicava com a chave ligada, e segura quem
-- quer ligar. A linha da chave só é tocada no fim.
create function privado.limpar_depois_de_desligar()
returns boolean language plpgsql security definer set search_path to '' set lock_timeout to '2s' as $$
begin
  if not exists (select 1 from privado.denuncia_urgente_chave c where not c.ligada and c.limpeza_pedida_em is not null) then
    return false;
  end if;
  perform pg_advisory_xact_lock(privado.trava_da_denuncia_urgente());
  if not exists (select 1 from privado.denuncia_urgente_chave c where not c.ligada and c.limpeza_pedida_em is not null) then
    return false;
  end if;
  perform privado.zerar_reenvio();
  update privado.denuncia_urgente_chave set limpeza_pedida_em = null where unica;
  return true;
end $$;
comment on function privado.limpar_depois_de_desligar() is
  'A limpeza de quem desligou a denúncia urgente. O agendamento calcular_codigo_da_foto a chama a cada minuto; se falhar, o pedido fica e ela tenta de novo.';

revoke all on function privado.trava_da_denuncia_urgente(), privado.desligar_denuncia_urgente(text), privado.limpar_depois_de_desligar()
  from public, anon, authenticated, service_role;

do $chave$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    -- As condições só se conferem para ligar: uma conferência com defeito não pode impedir de desligar.
    ('v_falta text[] := privado.falta_para_ligar_denuncia_urgente();', E'v_falta text[];\n  v_antes xid;'),
    (E'begin\n  if p_ligar is null or p_motivo is null',
     E'begin\n  if p_ligar is false then\n    perform privado.desligar_denuncia_urgente(p_motivo);\n    return false;\n  end if;\n  v_antes := (select c.xmin from privado.denuncia_urgente_chave c where c.unica);\n  if p_ligar is null or p_motivo is null'),
    ('if p_ligar and cardinality(v_falta) > 0 then', E'v_falta := privado.falta_para_ligar_denuncia_urgente();\n  if cardinality(v_falta) > 0 then'),
    ('detail = array_to_string(v_falta, '', ''),',
     E'detail = (select string_agg(c.codigo || '': '' || c.falta || ''. Para resolver: '' || c.como_resolver, E''\\n'')\n                  from privado.condicoes_da_denuncia_urgente() c where not c.cumprida),'),
    ('hint = ''Desenho da denúncia urgente, seção 8. Desligar é sempre possível.'';',
     'hint = ''Para rever: select * from privado.condicoes_da_denuncia_urgente(); Desligar é sempre possível.'';'),
    -- Ligar espera quem está publicando antes de tocar na linha da chave, para não segurá-la enquanto espera.
    (E'  update privado.denuncia_urgente_chave\n', E'  perform pg_advisory_xact_lock(privado.trava_da_denuncia_urgente());\n  update privado.denuncia_urgente_chave\n'),
    ('motivo = btrim(p_motivo)', 'motivo = btrim(p_motivo), limpeza_pedida_em = null'),
    -- Quem desligou enquanto este esperava tem a última palavra. O xmin é a transação que gravou a linha: muda em toda gravação, também na
    -- feita à mão, e não depende do relógio.
    ('where unica;', E'where unica and xmin = v_antes;\n  if not found then\n    raise exception ''chave_mudou'' using errcode = ''55000'',\n      hint = ''Enquanto este comando esperava, alguém ligou ou desligou, ou a limpeza rodou. Confira a chave e rode de novo se ainda for o caso.'';\n  end if;'),
    (E'perform privado.repor_preparo();\n  else\n    perform privado.zerar_reenvio();\n  end if;', E'perform privado.repor_preparo();\n  end if;')
  ) x (antes, depois) loop
    v_def := pg_get_functiondef('privado.mudar_denuncia_urgente(boolean,text)'::regprocedure);
    if length(v_def) - length(replace(v_def, r.antes, '')) <> length(r.antes) then
      raise exception 'mudar_denuncia_urgente mudou: confira o trecho "%"', left(r.antes, 60);
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $chave$;
comment on function privado.mudar_denuncia_urgente(boolean, text) is
  'Liga ou desliga o esconder na hora da denúncia urgente. Ligar pede o motivo e todas as condições de privado.condicoes_da_denuncia_urgente, conferidas na hora. Desligar não confere nada, nem o motivo, e não espera quem está publicando. Desligar não devolve o que já saiu do ar. Só o service_role executa.';

-- ── 3b. Ligada, as perguntas se repetem ───────────────────────────────────────
-- Quem chama é o agendamento vigiar_denuncia_urgente (20261225388500).

create function privado.vigiar_condicoes_da_denuncia()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_c      record;
  v_avisos integer := 0;
begin
  if privado.reenvio_ligado() is not true then
    if exists (select 1 from privado.denuncia_urgente_chave k where not k.ligada and k.limpeza_pedida_em <= privado.agora() - interval '15 minutes')
       and privado.emitir_alerta('denuncia_urgente_limpeza_atrasada', 1) then
      v_avisos := 1;
    end if;
    return v_avisos;
  end if;
  for v_c in select c.codigo, count(*) as quantas from privado.condicoes_da_denuncia_urgente() c
              where not c.cumprida and not c.so_para_ligar group by c.codigo order by c.codigo loop
    if privado.emitir_alerta('denuncia_urgente_falta_' || v_c.codigo, v_c.quantas) then
      v_avisos := v_avisos + 1;
    end if;
  end loop;
  return v_avisos;
end $$;
comment on function privado.vigiar_condicoes_da_denuncia() is
  'Com a denúncia urgente ligada, um alerta por condição que deixou de valer, no máximo um por hora de cada. Só avisa: quem desliga é uma pessoa.';
revoke all on function privado.vigiar_condicoes_da_denuncia() from public, anon, authenticated, service_role;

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
