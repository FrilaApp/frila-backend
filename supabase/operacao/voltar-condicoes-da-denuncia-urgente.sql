-- Volta de 20261225388000 (as condições conferidas na hora de ligar e o aviso aos apps). Rode antes a de 20261225388500.
--
--   psql -X -1 -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-condicoes-da-denuncia-urgente.sql
--
-- Para só desligar, sem voltar nada: select privado.mudar_denuncia_urgente(false, '<motivo>');
-- Depois da volta a chave está desligada e não liga: quatro das condições antigas não têm quem as cumpra. Perdem-se as versões mínimas
-- de `denuncia_urgente`. Nenhum dado de pessoa muda.
-- Sem BEGIN nem COMMIT aqui: quem roda abre a transação (-1).

set local lock_timeout = '2s';

do $antes$
begin
  if to_regprocedure('privado.disparar_codigo_da_foto()') is not null then
    raise exception 'rode antes voltar-agendamento-do-codigo-da-foto.sql';
  end if;
end $antes$;

select privado.mudar_denuncia_urgente(false, 'volta das condições da denúncia urgente') from privado.denuncia_urgente_chave where ligada;

do $recurso$
declare
  c_check   constant text := E'\'denuncia_urgente\'::text, ';
  c_caso    constant text := E'             when \'denuncia_urgente\' then (select c.ligada from privado.denuncia_urgente_chave c where c.unica)\n';
  c_config  constant text := E'case when privado.recurso_na_versao(\'denuncia_urgente\', configuracao_do_app.plataforma, v_versao)\n'
    || E'                      then jsonb_build_object(\'denuncia_urgente\', true) else \'{}\'::jsonb end || ';
  v_check   text := pg_get_constraintdef((select oid from pg_constraint where conrelid = 'privado.recurso_versao_minima'::regclass and conname = 'recurso_versao_minima_recurso'));
  v_recurso text := pg_get_functiondef('privado.recurso_na_versao(text,text,text)'::regprocedure);
  v_def     text := pg_get_functiondef('public.configuracao_do_app(text,text)'::regprocedure);
begin
  if length(v_check) - length(replace(v_check, c_check, '')) is distinct from length(c_check)
     or length(v_recurso) - length(replace(v_recurso, c_caso, '')) <> length(c_caso)
     or length(v_def) - length(replace(v_def, c_config, '')) <> length(c_config) then
    raise exception 'recurso_versao_minima_recurso, recurso_na_versao ou configuracao_do_app mudou: confira o que tirar';
  end if;
  execute replace(v_def, c_config, '');
  execute replace(v_recurso, c_caso, '');
  delete from privado.recurso_versao_minima where recurso = 'denuncia_urgente';
  alter table privado.recurso_versao_minima drop constraint recurso_versao_minima_recurso;
  execute 'alter table privado.recurso_versao_minima add constraint recurso_versao_minima_recurso ' || replace(v_check, c_check, '');
end $recurso$;

-- Todos os trechos de uma vez: no meio do caminho a função não compila.
do $chave$
declare
  r     record;
  v_def text := pg_get_functiondef('privado.mudar_denuncia_urgente(boolean,text)'::regprocedure);
begin
  for r in select * from (values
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
    if length(v_def) - length(replace(v_def, r.depois, '')) <> length(r.depois) then
      raise exception 'mudar_denuncia_urgente mudou: confira o trecho "%"', left(r.depois, 60);
    end if;
    v_def := replace(v_def, r.depois, r.antes);
  end loop;
  execute v_def;
end $chave$;
comment on function privado.mudar_denuncia_urgente(boolean, text) is
  'Liga ou desliga o esconder na hora da denúncia urgente. Não liga enquanto faltar condição em privado.denuncia_urgente_condicao; desliga sempre. Desligar não devolve o que já saiu do ar. Só o service_role executa.';

create or replace function privado.falta_para_ligar_denuncia_urgente()
returns text[] language sql stable security definer set search_path to '' as $$
  select coalesce(array_agg(c.codigo order by c.codigo), '{}') from privado.denuncia_urgente_condicao c where c.cumprida_em is null
$$;

create or replace function privado.confirmar_correio_das_decisoes()
returns void language sql security definer set search_path to '' as $$
  update privado.denuncia_urgente_condicao c set cumprida_em = privado.agora() where c.codigo = 'decisao' and c.cumprida_em is null
$$;
comment on function privado.confirmar_correio_das_decisoes() is
  'Cumpre a condição `decisao` da denúncia urgente. A Edge Function enviar-email a chama ao rodar. Voltou a publicar uma versão anterior dela? Desligue a chave antes.';

-- A limpeza que ainda não rodou roda agora.
select privado.limpar_depois_de_desligar();
create or replace function privado.reenvio_ligado_travado()
returns boolean language plpgsql security definer set search_path to '' as $$
begin
  return (select c.ligada from privado.denuncia_urgente_chave c where c.unica for share);
end $$;
drop function privado.vigiar_condicoes_da_denuncia(), privado.limpar_depois_de_desligar(), privado.desligar_denuncia_urgente(text),
  privado.trava_da_denuncia_urgente();
alter table privado.denuncia_urgente_chave drop column limpeza_pedida_em;
drop function privado.condicoes_da_denuncia_urgente(), privado.funcao_existe(text, text), privado.agendamento_ativo(text, text);

delete from privado.denuncia_urgente_condicao where codigo = 'codigo_da_foto';
insert into privado.denuncia_urgente_condicao (codigo, o_que, cumprida_em) values
  ('nome',        'O nome denunciado sai do ar', null),
  ('copias',      'As cópias do mesmo texto saem junto', privado.agora()),
  ('guarda',      'O original tem prazo e acesso restrito, também com a conta excluída', null),
  ('crianca',     'O caso com criança ou adolescente segue separado', null),
  ('contestacao', 'Os dois lados acompanham e contestam', null),
  ('sem_conta',   'Quem não tem conta denuncia', privado.agora()),
  ('arquivo',     'O arquivo dos dados não deixa ver que um conteúdo está escondido', privado.agora());
comment on table privado.denuncia_urgente_condicao is
  'Condições que o servidor confere antes de ligar a denúncia urgente. As que dependem de gente (quem abre a fila, a caixa de suporte, os textos públicos) estão no desenho, seção 8.';
