-- Volta de 20261225394000_guarda_do_evento_e_retirada_comum.sql.
--
-- Uso: psql -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-guarda-do-evento-e-retirada-comum.sql
-- Desfaça antes das voltas de 20261225385200 e 20261225385000. O que já foi apagado não volta.

begin;
select set_config('lock_timeout', '2s', true);

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select y.funcao, y.vezes, y.antes, y.depois from (select row_number() over () as n, x.* from (values
    -- Toda retirada decidida vence, e não só a dos motivos com prazo em lei.
    ('privado.apagar_conteudo_retirado_vencido()', 1,
     'continue when not (privado.retirada_urgente(e.id) or privado.conteudo_validado(e.id)) or privado.retirada_ainda_presa(e.id)',
     'continue when privado.retirada_ainda_presa(e.id)'),
    ('privado.retirada_vencida(uuid)', 1,
     'privado.retirada_urgente(e.id) and e.decidido_em', 'e.decidido_em'),
    ('privado.vigiar_contestacoes()', 1,
     'and privado.retirada_urgente(e.id)',
     $b$and (privado.retirada_urgente(e.id) or e.conteudo <> 'foto_perfil' or privado.original_existe(e.id))$b$),
    ('privado.foto_guardada_por_decisao(uuid)', 1,
     'and privado.retirada_urgente(e.id) and not privado.conteudo_validado(e.id)',
     'and (privado.retirada_urgente(e.id) or privado.contestacao_pendente(e.id)) and not privado.conteudo_validado(e.id)'),
    ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)', 1,
     $a$case when v_acao = 'respondida' and privado.retirada_urgente(v_e.id)$a$,
     $b$case when v_acao = 'respondida' and v_e.decisao = 'retirar'$b$),
    ('privado.aviso_do_original(uuid)', 1,
     'and privado.retirada_urgente(e.id) and privado.original_existe(e.id)', 'and privado.original_existe(e.id)'),
    -- O turno segura o endereço só sem ninguém ter apontado problema nele.
    ('privado.apagar_conteudo_retirado_vencido()', 3,
     'v_fica and privado.turno_no_prazo(t.vaga_id)', 'privado.fica_pelo_turno(t.vaga_id, v_fica)'),
    ('privado.apagar_conteudo_retirado_vencido()', 1,
     'ponto = case when v_fica or', 'ponto = case when v_fica and not privado.endereco_apontado(t.vaga_id) or'),
    ('privado.apagar_conteudo_retirado_vencido()', 2,
     'v_fica and exists (', $b$v_fica and not privado.evento_apontado((x ->> 'id')::uuid) and exists ($b$),
    ('privado.apagar_enderecos(uuid,boolean)', 2,
     'p_fica and privado.turno_no_prazo(a.vaga_id)', 'privado.fica_pelo_turno(a.vaga_id, p_fica)'),
    ('privado.apagar_enderecos(uuid,boolean)', 1,
     'ponto = case when p_fica then a.ponto end', 'ponto = case when p_fica and not privado.endereco_apontado(a.vaga_id) then a.ponto end'),
    ('privado.apagar_enderecos(uuid,boolean)', 1,
     'ponto = case when p_fica then t.ponto end', 'ponto = case when p_fica and not privado.endereco_apontado(t.vaga_id) then t.ponto end'),
    ('privado.apagar_enderecos(uuid,boolean)', 1,
     'p_fica and privado.turno_no_prazo(t.vaga_id)', 'privado.fica_pelo_turno(t.vaga_id, p_fica)'),
    ('privado.dado_segurado_por_outro(uuid,uuid,boolean)', 1,
     'not p_texto and r.endereco_no_problema is false and privado.turno_no_prazo(p_vaga)',
     'not p_texto and r.endereco_no_problema is false and privado.fica_pelo_turno(p_vaga, true)')
  ) x (funcao, vezes, antes, depois)) y order by y.n desc loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.depois, ''))) <> r.vezes * length(r.depois) then
      raise exception '%: o trecho da ida não está % vez(es)', r.funcao, r.vezes;
    end if;
    execute replace(v_def, r.depois, r.antes);
  end loop;
end $ajustes$;

CREATE OR REPLACE FUNCTION privado.evento_segurado_por_outro(p_evento uuid, p_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.vaga v where v.evento_id = p_evento
                  and (privado.dado_segurado_por_outro(v.id, p_id, true) or privado.dado_segurado_por_outro(v.id, p_id, false)))
$function$;

CREATE OR REPLACE FUNCTION privado.conteudo_ja_apagado(p_escondido uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select not privado.original_existe(p_escondido)
     and not exists (select 1 from privado.conteudo_escondido e
                      cross join lateral jsonb_array_elements(coalesce(e.original -> 'eventos', '[]')
                                                              || coalesce(e.original -> 'eventos_retidos', '[]')) x
                     where e.id = p_escondido and x ? 'nome')
$function$;

drop function privado.evento_com_pendencia(uuid), privado.evento_apontado(uuid), privado.fica_pelo_turno(uuid, boolean), privado.endereco_apontado(uuid);

commit;
