-- Volta da 20261225401000. Recusa enquanto houver original de reanálise guardado, de qualquer idade (sem a migração, o corte
-- volta a ser de 15 dias e a rotina o apagaria sem o aviso de 7 dias à equipe), ou e-mail dela na fila.
begin;
set local lock_timeout = '5s';
lock table privado.conteudo_escondido in share mode;
do $volta$
declare
  r     record;
  v_def text;
begin
  if to_regprocedure('privado.desfazer_reanalise(uuid,text,uuid,text)') is not null then
    raise exception 'rode antes voltar-reanalise-desfeita.sql';
  end if;
  if exists (select 1 from privado.conteudo_escondido c
              where c.reanalise_em is not null
                and (c.nao_voltou is not null or c.conteudo = 'nome' and c.original ? 'nome')) then
    raise exception 'há original de reanálise guardado: a volta o apagaria sem o aviso à equipe. Espere a rotina apagar';
  end if;
  if exists (select 1 from pgmq.q_email q where q.message ->> 'tipo' = 'decisao_reanalise') then
    raise exception 'há e-mail de reanálise na fila: espere sair';
  end if;
  for r in select * from (values
    ('privado.dados_do_email_da_decisao(text,uuid)',
     $a$if p_tipo = 'ma_fe' then$a$,
     $b$if p_tipo = 'decisao_reanalise' then
    return privado.reservar_email_da_reanalise(p_id);
  end if;
  if p_tipo = 'ma_fe' then$b$),
    ('privado.registrar_email_da_decisao(text,uuid)',
     $a$when 'pedido_de_dado' then null;$a$,
     $b$when 'pedido_de_dado' then null;
    when 'decisao_reanalise' then update privado.conteudo_escondido e set email_reanalise_em = coalesce(e.email_reanalise_em, privado.agora()) where e.id = p_id;$b$),
    -- O prazo passa a depender da decisão, e a retirada espera o alerta de 7 dias.
    ('privado.apagar_conteudo_retirado_vencido()',
     'continue when not privado.original_validado(e.id) and e.decidido_em > privado.agora() - privado.prazo_do_original();',
     $b$continue when not privado.original_validado(e.id)
      and not (privado.vence_o_original(e.decisao, e.decidido_em) <= privado.agora()
               and (e.decisao = 'manter' or coalesce(e.aviso_de_apagamento_em <= privado.agora() - interval '7 days', false)));$b$),
    ('privado.apagar_conteudo_retirado_vencido()',
     'and (privado.original_validado(c.id) or c.decidido_em <= privado.agora() - privado.prazo_do_original())',
     $b$and (privado.original_validado(c.id)
                   or privado.vence_o_original(c.decisao, c.decidido_em) <= privado.agora()
                      and (c.decisao = 'manter' or c.aviso_de_apagamento_em <= privado.agora() - interval '7 days'))$b$),
    ('privado.operacao_ler_original(uuid,text,uuid)',
     'v_e.decidido_em + privado.prazo_do_original(),',
     'privado.vence_o_original(v_e.decisao, v_e.decidido_em),'),
    -- A foto de motivo urgente aceita na reanálise, e depois validada, não fica presa.
    ('privado.foto_guardada_por_decisao(uuid)',
     'and not privado.conteudo_validado(e.id))',
     'and not privado.conteudo_validado(e.id) and not privado.mantido_validado(e.id))'),
    ('privado.vigiar_contestacoes()',
     'return v_total;',
     $b$for v_c in
    select e.id, 'apagamento_em_7_dias_' || left(replace(coalesce(p.id, e.id)::text, '-', ''), 8) as codigo
      from privado.conteudo_escondido e
      left join lateral (select d.ocorrencia_id as id from privado.denuncia_detalhe d join public.ocorrencia o on o.id = d.ocorrencia_id
                          where d.escondido_id = e.id order by o.criada_em, o.id limit 1) p on true
     where e.decisao = 'retirar' and e.devolvido_em is not null and e.aviso_de_apagamento_em is null
       and (e.nao_voltou is not null or e.conteudo = 'nome' and e.original ? 'nome')
       and privado.vence_o_original(e.decisao, e.decidido_em) <= v_agora + interval '7 days'
     for no key update of e skip locked
  loop
    if privado.emitir_alerta(v_c.codigo, jsonb_build_object('valor', 1)) then
      update privado.conteudo_escondido e set aviso_de_apagamento_em = v_agora where e.id = v_c.id;
      v_total := v_total + 1;
    end if;
  end loop;
  return v_total;$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.depois, ''))) <> length(r.depois) then
      raise exception 'voltar contestacao_aceita: trecho não encontrado em %', r.funcao;
    end if;
    execute replace(v_def, r.depois, r.antes);
  end loop;
end $volta$;
alter function privado.dados_do_email_da_decisao(text, uuid) stable;
drop function privado.operacao_aceitar_contestacao(uuid, text, text, uuid, text);
drop function privado.aceitar_contestacao(uuid, text, text, uuid);
drop function privado.reservar_email_da_reanalise(uuid);
drop function privado.dados_do_email_da_reanalise(uuid);
drop function privado.vence_o_original(text, timestamptz);
create or replace function privado.mantido_validado(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.original_validado(p_escondido) and not privado.pendencia_no_registro(p_escondido)
     and exists (select 1 from privado.conteudo_escondido e
                  where e.id = p_escondido and e.decisao = 'manter' and e.devolvido_em is not null)
$$;
-- O que já foi anotado fica: a lista de ações segue aceitando `contestacao_aceita`.
alter table privado.conteudo_escondido
  drop column reanalise_em,
  drop column email_reanalise_em,
  drop column email_reanalise_reservado_ate;
commit;
