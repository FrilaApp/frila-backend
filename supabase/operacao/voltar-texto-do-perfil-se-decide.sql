-- Volta de 20261225431000_texto_do_perfil_se_decide.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- O que já foi decidido continua valendo, e as anotações de quem disse ficam. Rode só se não houver texto retirado por pedaço ainda
-- por devolver: a devolução de um curso depende desta migração. Depois, apague a linha da migração em
-- supabase_migrations.schema_migrations.

set local lock_timeout = '2s';

-- As gravações ficam presas antes da conferência e até o fim: se houver alguma em curso, a volta para aqui.
lock table privado.ordem_de_autoridade in exclusive mode nowait;
lock table privado.conteudo_escondido, privado.denuncia_detalhe in share row exclusive mode nowait;

do $confere$
declare
  v_partes integer;
  v_sobras integer;
begin
  select count(*) into v_partes from privado.conteudo_escondido e
   where e.conteudo = 'texto_perfil' and e.original ? 'por_pedaco' and e.devolvido_em is null and not privado.conteudo_ja_apagado(e.id);
  if v_partes > 0 then
    raise exception 'voltar_texto_do_perfil: há % texto(s) retirado(s) por pedaço que ainda se devolve(m). Nada foi desfeito.', v_partes;
  end if;
  select count(*) into v_sobras from privado.conteudo_escondido e where e.nao_voltou ? 'antes';
  if v_sobras > 0 then
    raise exception 'voltar_texto_do_perfil: há % registro(s) com texto guardado por vencer. Nada foi desfeito.', v_sobras;
  end if;
end $confere$;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.escondido_vence_em(uuid)',
     $a$  select coalesce((e.nao_voltou -> 'antes' ->> 'ate')::timestamptz, case
           when e.nao_voltou is not null or e.decisao = 'retirar' and e.devolvido_em is null
             then privado.vence_o_original(e.decisao::text, e.decidido_em)
         end)
    from$a$,
     $b$  select case
           when e.nao_voltou is not null or e.decisao = 'retirar' and e.devolvido_em is null
             then privado.vence_o_original(e.decisao::text, e.decidido_em)
         end
    from$b$),
    ('privado.trechos_do_texto(jsonb)',
     $a$where s.value ->> c is not null
  union all
  -- O que sobrou de uma escolha ou de uma liberação, guardado com prazo próprio.
  select t.caminho, t.texto from (select p_texto -> 'antes' -> 'texto' as x where p_texto ? 'antes') a
   cross join lateral privado.trechos_do_texto(a.x) t$a$,
     $b$where s.value ->> c is not null$b$),
    ('privado.travar_ordens_para_apagar()',
     $a$     or exists (select 1 from privado.conteudo_escondido c where c.nao_voltou ? 'antes')
     -- A decisão de 5 anos vencida também, mesmo sem original.$a$,
     $b$     -- A decisão de 5 anos vencida também, mesmo sem original.$b$),
    ('privado.apagar_conteudo_retirado_vencido()',
     $a$  update privado.conteudo_escondido c set nao_voltou = nullif(c.nao_voltou - 'antes', '{}')
   where c.nao_voltou ? 'antes' and (c.nao_voltou -> 'antes' ->> 'ate')::timestamptz <= privado.agora() and not privado.retirada_ainda_presa(c.id)
     and not privado.ordem_sobre_o_registro(c.id);
  return v_n;$a$,
     $b$  return v_n;$b$),
    ('privado.devolver_retirado(uuid,text,uuid,text)',
     $a$       set copia_sob_ordem = coalesce(c.copia_sob_ordem, jsonb_strip_nulls(jsonb_build_object('original', c.original, 'copiada_em', v_agora,
             'vagas', (select jsonb_agg(to_jsonb(t)) from privado.texto_da_vaga_ocultado t
                        where c.conteudo = 'texto_vaga' and t.vaga_id in (select privado.vagas_do_registro(c.id))),
             'enderecos', (select jsonb_agg(to_jsonb(a)) from privado.endereco_da_vaga_ocultado a
                            where c.conteudo = 'texto_vaga' and a.vaga_id in (select privado.vagas_do_registro(c.id))))))
     where c.id = v_e.id;$a$,
     $b$       set copia_sob_ordem = jsonb_strip_nulls(jsonb_build_object('original', c.original, 'copiada_em', v_agora,
             'vagas', (select jsonb_agg(to_jsonb(t)) from privado.texto_da_vaga_ocultado t
                        where c.conteudo = 'texto_vaga' and t.vaga_id in (select privado.vagas_do_registro(c.id))),
             'enderecos', (select jsonb_agg(to_jsonb(a)) from privado.endereco_da_vaga_ocultado a
                            where c.conteudo = 'texto_vaga' and a.vaga_id in (select privado.vagas_do_registro(c.id)))))
     where c.id = v_e.id;$b$),
    ('public.definir_servicos(jsonb)',
     $a$perform privado.marcar_servicos_refeitos(v_prof.id, servicos);
 delete from public.profissional_servico where profissional_id = v_prof.id;$a$,
     $b$delete from public.profissional_servico where profissional_id = v_prof.id;$b$),
    ('public.atualizar_apresentacao_profissional(jsonb)',
     $a$ perform privado.marcar_texto_refeito(v_prof.id, v_c);
 begin
  update public.profissional p set$a$,
     $b$ begin
  update public.profissional p set$b$),
    ('public.atualizar_apresentacao_profissional(jsonb)',
     $a$return privado.perfil_com_servicos$a$,
     $b$perform privado.marcar_texto_apagado(v_prof.id, campos.vazios)
    from (select array_agg(k) as vazios from jsonb_each(v_c) c (k, v)
           where k in ('apresentacao', 'onde_trabalhei', 'cursos') and v in ('null', '""', '[]')) campos
   where campos.vazios is not null and not exists (select 1 from jsonb_each(v_c) c (k, v) where k in ('apresentacao', 'onde_trabalhei', 'cursos') and v not in ('null', '""', '[]'));
 return privado.perfil_com_servicos$b$),
    ('privado.devolver_e_guardar(uuid)',
     $a$'cursos',         (select jsonb_agg(c.x order by c.n) from jsonb_array_elements_text(coalesce(e.original -> 'cursos', '[]'))
                                   with ordinality c (x, n) where c.x <> all (coalesce(p.cursos, '{}')) and not ('curso:' || c.x) = any (e.apagado)),$a$,
     $b$'cursos',         case when e.original -> 'cursos' is distinct from to_jsonb(p.cursos) then e.original -> 'cursos' end,$b$),
    ('privado.devolver_retirado(uuid,text,uuid,text)',
     $a$                and x.decisao = 'retirar' and x.devolvido_em is null and privado.retiradas_se_cruzam(v_e.original, x.original)) then$a$,
     $b$                and x.decisao = 'retirar' and x.devolvido_em is null) then$b$),
    ('privado.dados_do_email_da_decisao(text,uuid)',
     $a$'para', v_email, 'protocolo', p_id, 'motivo', v_e.decisao_motivo)
           || case when v_e.decisao = 'retirar' and v_e.original ? 'parte' then jsonb_build_object('parte', true) else '{}'::jsonb end;$a$,
     $b$'para', v_email, 'protocolo', p_id, 'motivo', v_e.decisao_motivo);$b$),
    ('privado.dados_do_email_da_decisao(text,uuid)',
     $a$then jsonb_build_object('motivo', v_e.decisao_motivo) else '{}'::jsonb end
         || case when v_modelo = 'retirado' and v_e.original ? 'por_pedaco'
                 then jsonb_build_object('pedacos', privado.o_que_saiu_do_perfil(v_e.original)) else '{}'::jsonb end$a$,
     $b$then jsonb_build_object('motivo', v_e.decisao_motivo) else '{}'::jsonb end$b$),
    ('privado.peca_no_ar(jsonb)',
     $a$when 'onde_trabalhei' then f.onde_trabalhei
                                                         when 'curso' then case when p ->> 'valor' = any (f.cursos) then p ->> 'valor' end
$a$,
     $b$when 'onde_trabalhei' then f.onde_trabalhei
$b$),
    ('privado.pecas_do_registro(uuid)',
     $a$('cursos', case when not e.original ? 'por_pedaco' then e.original ->> 'cursos' end)) k (campo, valor)
     where e.conteudo = 'texto_perfil'
    union all
    select 'perfil', e.referencia, null, 'curso', c.x
      from e cross join lateral jsonb_array_elements_text(coalesce(e.original -> 'cursos', '[]')) c (x)
     where e.conteudo = 'texto_perfil' and e.original ? 'por_pedaco'
$a$,
     $b$('cursos', e.original ->> 'cursos')) k (campo, valor)
     where e.conteudo = 'texto_perfil'
$b$),
    ('privado.conteudo_no_ar(privado.conteudo_escondido)',
     $a$or to_jsonb(p.cursos) = p_antes.original -> 'cursos'
              or (p_antes.original ? 'por_pedaco'
                  and p.cursos && array(select jsonb_array_elements_text(coalesce(p_antes.original -> 'cursos', '[]'))))
$a$,
     $b$or to_jsonb(p.cursos) = p_antes.original -> 'cursos'
$b$),
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
     $a$  v_motivo := privado.conferir_motivo_da_decisao(aplicar_decisao.motivo, v_todas);
  if current_setting('frila.volta_travada', true) is not distinct from v_id::text then
    perform public.erro(409, 'marque_antes', 'pedacos');
  end if;
  if v_decisao = 'retirar' and v_e.decisao is null then
    perform privado.ficar_com_os_pedacos(v_id, v_e.id);
    select * into v_e from privado.conteudo_escondido e where e.id = v_e.id;
  end if;
$a$,
     $b$  v_motivo := privado.conferir_motivo_da_decisao(aplicar_decisao.motivo, v_todas);
$b$),
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
     $a$     or (v_decisao = 'fora_do_frila' and not privado.motivo_urgente(privado.motivo_do_caso(v_id))) then
    perform public.erro(422, 'campo_invalido', 'ocorrencia_id');
  end if;
  perform privado.conferir_decisao_do_texto(v_id, v_decisao);
  perform privado.conferir_o_que_volta(v_id, v_decisao);
$a$,
     $b$     or (v_decisao = 'fora_do_frila' and not privado.motivo_urgente(privado.motivo_do_caso(v_id))) then
    perform public.erro(422, 'campo_invalido', 'ocorrencia_id');
  end if;
$b$),
    ('privado.denuncia_se_decide(uuid)',
     $a$or d.automatico is not null
         or (d.conteudo = 'texto_perfil' and (select c.ligada from privado.denuncia_urgente_chave c where c.unica))
$a$,
     $b$or d.automatico is not null
$b$),
    ('privado.esconder_conteudo(uuid)',
     $a$      from public.profissional p
     where p.usuario_id = v_o.usuario_id;
    v_original := nullif(privado.o_que_sai_do_perfil(p_ocorrencia, v_original), '{}');
    if v_original is not null then
      update public.profissional p
         set apresentacao = case when v_original ? 'apresentacao' then null else p.apresentacao end,
             onde_trabalhei = case when v_original ? 'onde_trabalhei' then null else p.onde_trabalhei end,
             cursos = case when not v_original ? 'cursos' then p.cursos
                      else nullif(array(select u.c from unnest(p.cursos) with ordinality u (c, n) where not (v_original -> 'cursos') ? u.c order by u.n), '{}') end
       where p.id = v_ref;
      update public.profissional_servico s
         set descricao_pacote = case when coalesce(v_original -> 'servicos' -> s.funcao_id::text ? 'descricao_pacote', false) then null else s.descricao_pacote end,
             inclui = case when coalesce(v_original -> 'servicos' -> s.funcao_id::text ? 'inclui', false) then null else s.inclui end
       where s.profissional_id = v_ref and coalesce(v_original -> 'servicos' ? s.funcao_id::text, false);
    end if;$a$,
     $b$      from public.profissional p
     where p.usuario_id = v_o.usuario_id;
    if v_original is not null then
      update public.profissional p set apresentacao = null, onde_trabalhei = null, cursos = null where p.id = v_ref;
      update public.profissional_servico s set descricao_pacote = null, inclui = null
       where s.profissional_id = v_ref and (s.descricao_pacote is not null or s.inclui is not null);
    end if;$b$),
    ('privado.devolver_e_guardar(uuid)',
     $a$set nao_voltou = jsonb_strip_nulls(jsonb_build_object('antes', c.nao_voltou -> 'antes')) || v_fica where c.id = p_id;$a$,
     $b$set nao_voltou = v_fica where c.id = p_id;$b$),
    ('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)',
     $a$      if v_e.conteudo <> 'texto_perfil' then
        perform privado.devolver_conteudo(v_e.id);
      else
        perform privado.liberar_texto_do_perfil(v_e.referencia);
      end if;$a$,
     $b$      perform privado.devolver_conteudo(v_e.id);$b$),
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
     $a$    perform set_config('frila.recem_escondido', '', true);
    v_alvo := privado.esconder_conteudo(v_id);
    if v_decisao <> 'manter' then
      perform set_config('frila.recem_escondido', '', true);
    end if;
$a$,
     $b$    v_alvo := privado.esconder_conteudo(v_id);
$b$),
    ('privado.esconder_conteudo(uuid)',
     $a$returning id into v_id;
    perform set_config('frila.recem_escondido', v_id::text, true);$a$,
     $b$returning id into v_id;$b$),
    ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)',
     $a$      v_e.original := privado.sem_o_apagado(v_e.original, v_e.apagado);$a$,
     $b$      v_e.original := v_e.original - v_e.apagado;$b$),
    ('privado.devolver_conteudo(uuid)',
     $a$v_e.original := privado.sem_o_apagado(v_e.original, v_e.apagado);$a$,
     $b$v_e.original := v_e.original - v_e.apagado;$b$),
    ('privado.devolver_conteudo(uuid)',
     $a$      if current_setting('frila.recem_escondido', true) is distinct from v_e.id::text and privado.suspeita_de_menor_no_texto(v_e.id) then
        perform public.erro(409, 'marque_antes', 'pedacos');
      end if;
      perform privado.repor_texto(v_e.referencia, v_e.original, v_e.apagado);
$a$,
     $b$      update public.profissional p
         set apresentacao   = coalesce(p.apresentacao, v_e.original ->> 'apresentacao'),
             onde_trabalhei = coalesce(p.onde_trabalhei, v_e.original ->> 'onde_trabalhei'),
             cursos         = coalesce(p.cursos, (select array_agg(c.x order by c.n)
                                                    from jsonb_array_elements_text(v_e.original -> 'cursos') with ordinality c (x, n)))
       where p.id = v_e.referencia;
      update public.profissional_servico s
         set descricao_pacote = coalesce(s.descricao_pacote, v_e.original -> 'servicos' -> s.funcao_id::text ->> 'descricao_pacote'),
             inclui           = coalesce(s.inclui, v_e.original -> 'servicos' -> s.funcao_id::text ->> 'inclui')
       where s.profissional_id = v_e.referencia and v_e.original -> 'servicos' ? s.funcao_id::text;
$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception '%: o trecho esperado não está uma vez só', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

drop trigger profissional_funcao_marca_texto on public.profissional_funcao;
drop function privado.sem_o_apagado(jsonb, text[]), privado.repor_texto(uuid, jsonb, text[]), privado.marcar_funcao_tirada(), privado.liberar_texto_do_perfil(uuid),
  privado.pedacos_do_perfil(jsonb), privado.decide_por_pedaco(uuid), privado.pode_escolher_pedaco(uuid),
  privado.ficar_com_os_pedacos(uuid, uuid), privado.o_que_sai_do_perfil(uuid, jsonb), privado.o_que_saiu_do_perfil(jsonb),
  privado.suspeita_de_menor_no_texto(uuid), privado.mesmo_texto(jsonb, jsonb), privado.conferir_o_que_volta(uuid, text), privado.retiradas_se_cruzam(jsonb, jsonb),
  privado.o_que_nao_voltou_do_perfil(uuid, jsonb, jsonb), privado.marcar_texto_refeito(uuid, jsonb), privado.marcar_servicos_refeitos(uuid, jsonb),
  privado.conferir_decisao_do_texto(uuid, text), privado.operacao_dizer_que_e_o_texto(uuid, uuid), privado.operacao_ver_texto_do_perfil(uuid, uuid);
