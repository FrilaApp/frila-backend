-- Volta de 20261225200000 (reenvio de texto).
--
--   psql -X -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-reenvio-de-texto.sql
--
-- RECUSA se há código de texto (não se refaz, e o que foi retirado voltaria a ser escrito) ou liberação registrada. Desliga a chave
-- da denúncia urgente: sem a parte de texto, a condição do reenvio deixa de estar cumprida. Para só parar de comparar, sem tirar
-- nada, desligue a chave: privado.mudar_denuncia_urgente(false, '<motivo>').
begin;
set local lock_timeout = '2s';
lock table privado.conteudo_escondido in share row exclusive mode;
-- O que se confere antes de apagar fica travado até o fim: o que confirma no meio é visto, ou espera a volta.
lock table privado.codigo_de_texto, privado.liberacao_de_texto in access exclusive mode;

do $guarda$
begin
  if exists (select 1 from privado.codigo_de_texto) then
    raise exception 'voltar_reenvio_de_texto: há código de texto guardado';
  end if;
  if exists (select 1 from privado.liberacao_de_texto) then
    raise exception 'voltar_reenvio_de_texto: há liberação de texto registrada';
  end if;
end $guarda$;

select privado.mudar_denuncia_urgente(false, 'volta do reenvio de texto')
  from privado.denuncia_urgente_chave where ligada;
delete from privado.reenvio_confirmacao where parte = 'texto';
update privado.denuncia_urgente_condicao set cumprida_em = null where codigo = 'reenvio';

drop trigger conteudo_escondido_solta_codigo_de_texto on privado.conteudo_escondido;
drop trigger conteudo_escondido_decide_codigo_de_texto on privado.conteudo_escondido;

do $troca$
declare
  v_alvo  record;
  v_antes text;
begin
  for v_alvo in
    select * from (values
      ('public.cancelar_vaga(uuid, text)'::regprocedure,
$a$  if not privado.motivo_sem_contato(v_motivo) or privado.texto_retirado(v_motivo, v.estabelecimento_id) then
    perform public.erro(422, 'campo_invalido', 'motivo');
  end if;
  perform 1 from public.vaga g where g.id = cancelar_vaga.vaga_id for no key update;$a$,
$b$  perform 1 from public.vaga g where g.id = cancelar_vaga.vaga_id for no key update;$b$),
      ('public.cancelar_posicao(uuid, text)'::regprocedure,
$a$  if not privado.motivo_sem_contato(v_motivo) or privado.texto_retirado(v_motivo, case when not v_eh_prof then v_estab end) then
    perform public.erro(422, 'campo_invalido', 'motivo');
  end if;
  return privado.cancelar_uma_posicao(cancelar_posicao.posicao_id, v_uid, v_motivo, true);$a$,
$b$  return privado.cancelar_uma_posicao(cancelar_posicao.posicao_id, v_uid, v_motivo, true);$b$),
      ('public.atualizar_apresentacao_profissional(jsonb)'::regprocedure,
$a$where not (privado.texto_aceitavel(c) and privado.texto_sem_contato_ou_pix(c)
        and not (c <> all (coalesce(v_prof.cursos, '{}')) and privado.texto_retirado(c)))) then$a$,
$b$where not (privado.texto_aceitavel(c) and privado.texto_sem_contato_ou_pix(c))) then$b$),
      ('public.atualizar_apresentacao_profissional(jsonb)'::regprocedure,
$a$not (privado.texto_aceitavel(v_txt) and privado.texto_sem_contato_ou_pix(v_txt)
       and not (v_txt is distinct from to_jsonb(v_prof) ->> v_campo and privado.texto_retirado(v_txt))) then$a$,
$b$not (privado.texto_aceitavel(v_txt) and privado.texto_sem_contato_ou_pix(v_txt)) then$b$),
      ('public.definir_servicos(jsonb)'::regprocedure,
$a$'inclui',v_item->>'inclui'), null, v_antigos);$a$,
$b$'inclui',v_item->>'inclui'));$b$),
      ('public.definir_servicos(jsonb)'::regprocedure,
$a$ select coalesce(array_agg(t.x), '{}') into v_antigos from public.profissional_servico s
   cross join lateral (values (s.descricao_pacote), (s.inclui)) t (x) where s.profissional_id = v_prof.id and t.x is not null;
 delete from public.profissional_servico where profissional_id = v_prof.id;$a$,
$b$ delete from public.profissional_servico where profissional_id = v_prof.id;$b$),
      ('public.definir_servicos(jsonb)'::regprocedure,
$a$v_vistos uuid[] := '{}'::uuid[]; v_antigos text[];$a$,
$b$v_vistos uuid[] := '{}'::uuid[];$b$),
      ('public.chamar_profissional(uuid, uuid, uuid, uuid, uuid, timestamptz, timestamptz, text, text, jsonb, bigint, boolean, boolean, boolean, text, text, boolean, integer)'::regprocedure,
$a$jsonb_build_object('recado', v_recado), v_estab);$a$,
$b$jsonb_build_object('recado', v_recado));$b$),
      ('public.chamar_profissional(uuid, uuid, uuid, uuid, uuid, timestamptz, timestamptz, text, text, jsonb, bigint, boolean, boolean, boolean, text, text, boolean, integer)'::regprocedure,
$a$'responsavel_local', btrim(chamar_profissional.responsavel_local)), v_estab);$a$,
$b$'responsavel_local', btrim(chamar_profissional.responsavel_local)));$b$),
      ('public.publicar_escala(uuid, jsonb, jsonb, uuid)'::regprocedure,
$a$jsonb_build_object('evento.nome', v_nome), publicar_escala.estabelecimento_id);$a$,
$b$jsonb_build_object('evento.nome', v_nome));$b$),
      ('privado.validar_nova_vaga(text, integer, uuid, boolean, uuid, timestamptz, timestamptz, text, jsonb, bigint, integer, boolean, boolean, boolean, text, public.modo_preenchimento, uuid, text, boolean, text, integer, text)'::regprocedure,
$a$    v_pre || 'regiao_administrativa', v_regiao), p_estabelecimento_id);$a$,
$b$    v_pre || 'regiao_administrativa', v_regiao));$b$)
    ) t (funcao, trecho, novo)
  loop
    v_antes := pg_get_functiondef(v_alvo.funcao);
    if length(v_antes) - length(replace(v_antes, v_alvo.trecho, '')) <> length(v_alvo.trecho) then
      raise exception '%: o trecho não está como esperado: %', v_alvo.funcao, v_alvo.trecho;
    end if;
    execute replace(v_antes, v_alvo.trecho, v_alvo.novo);
  end loop;
end $troca$;

do $decidir$
declare
  v_antes text := pg_get_functiondef('privado.operacao_decidir_denuncia(uuid, text, text, uuid, uuid[], text, boolean, text, text[])'::regprocedure);
  v_alvo  record;
begin
  for v_alvo in
    select * from (values
      (1, $a$    if v_r ->> 'decisao' = 'retirar' then
      v_r := v_r || coalesce((
        select jsonb_build_object('codigo_de_texto', case
                 when coalesce(cardinality(operacao_decidir_denuncia.campos), 0) > 0 then privado.marcar_codigo_de_texto(e.id, operacao_decidir_denuncia.campos)
                 else jsonb_build_object('aviso', 'Nenhum campo marcado: a retirada vale como antes, e nenhum código nasce.', 'campos', to_jsonb(privado.campos_do_texto(e.conteudo)))
               end)
          from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
         where d.ocorrencia_id = operacao_decidir_denuncia.ocorrencia_id and privado.campos_do_texto(e.conteudo) is not null), '{}');
    end if;
    v_codigo := left(md5((v_r - 'decidida_em')::text), 8);$a$,
$b$    v_codigo := left(md5((v_r - 'decidida_em')::text), 8);$b$),
      (2, $a$regra text DEFAULT NULL::text, campos text[] DEFAULT NULL::text[])$a$, $b$regra text DEFAULT NULL::text)$b$)
    ) t (ordem, trecho, novo) order by ordem
  loop
    if length(v_antes) - length(replace(v_antes, v_alvo.trecho, '')) <> length(v_alvo.trecho) then
      raise exception 'operacao_decidir_denuncia: o trecho não está como esperado: %', v_alvo.trecho;
    end if;
    v_antes := replace(v_antes, v_alvo.trecho, v_alvo.novo);
  end loop;
  drop function privado.operacao_decidir_denuncia(uuid, text, text, uuid, uuid[], text, boolean, text, text[]);
  execute v_antes;
end $decidir$;
comment on function privado.operacao_decidir_denuncia(uuid, text, text, uuid, uuid[], text, boolean, text) is 'A Equipe Frila decide o conteúdo de uma denúncia urgente, ou a foto de perfil denunciada por qualquer motivo: retirar ou manter, com o motivo concreto que vai aos dois lados, ou fora_do_frila, só nos motivos com prazo em lei, quando não há o que esconder (aí o motivo é só a justificativa interna). Exige operador da equipe sem relação com o caso. outras_ids são as outras denúncias abertas do mesmo conteúdo que a decisão também responde; se faltar alguma, recusa e diz quais. motivo_publico, ao manter: quem decide conferiu que o motivo pode ser lido por quem denunciar o mesmo depois. regra, obrigatória ao retirar: o item da seção 1 das Regras da Comunidade que o conteúdo descumpre, escolhido por quem decide; vai a quem publicou. A regra crianca só depois de o caso ser liberado por privado.operacao_separar_denuncia. Sem confirmacao, nada muda: a resposta traz os e-mails que sairiam e o código que confirma aquele resultado. Com ele, encerra as denúncias e enfileira os e-mails. Repetir não muda nada.';
revoke all on function privado.operacao_decidir_denuncia(uuid, text, text, uuid, uuid[], text, boolean, text) from public, anon, authenticated;
grant execute on function privado.operacao_decidir_denuncia(uuid, text, text, uuid, uuid[], text, boolean, text) to service_role;

drop function privado.exigir_texto_aceitavel(jsonb, uuid, text[]);
CREATE OR REPLACE FUNCTION privado.exigir_texto_aceitavel(campos jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $$
declare
  k text;
  v text;
begin
  for k in select jsonb_object_keys(campos) loop
    v := campos->>k;
    if not privado.texto_aceitavel(v) then
      perform public.erro(422, 'campo_invalido', k);
    end if;
    if privado.contem_contato_ou_link(v) then
      perform public.erro(422, 'campo_invalido', k);
    end if;
  end loop;
end $$
;
comment on function privado.exigir_texto_aceitavel(jsonb) is 'Recusa com 422 campo_invalido o primeiro campo cujo texto contenha termo bloqueado (diretriz 1.2) ou dados de contato/links (RN10, decisão J5). A chave do jsonb é o nome que vai em details.';
revoke all on function privado.exigir_texto_aceitavel(jsonb) from public, anon, authenticated;
grant execute on function privado.exigir_texto_aceitavel(jsonb) to service_role;

create or replace function privado.cumprir_condicao_do_reenvio()
returns void language plpgsql security definer set search_path to '' as $$
begin
  update privado.denuncia_urgente_condicao c set cumprida_em = privado.agora()
   where c.codigo = 'reenvio' and c.cumprida_em is null
     and (select count(*) from privado.reenvio_confirmacao) = 2 and exists (select 1 from privado.reenvio_limite);
end $$;
drop trigger reenvio_limite_com_valor on privado.reenvio_limite;
create trigger reenvio_limite_com_valor after insert on privado.reenvio_limite
  for each statement execute function privado.reenvio_ganhou_limite();
create or replace function privado.vigiar_reenvio()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_agora  timestamptz := privado.agora();
  v_avisos int := 0;
  v_n      int;
begin
  -- Passado o teto, o conteúdo sem código não segura mais ninguém: uma pessoa confere.
  if privado.reenvio_ligado() then
    select count(*) into v_n from privado.conteudo_escondido e
     where e.conteudo = 'foto_perfil' and e.devolvido_em is null and (e.decisao = 'retirar' or privado.conteudo_separado(e.id))
       and (e.codigo_falhou or (e.codigo_em is null and e.escondido_em <= v_agora - privado.teto_do_codigo()));
    if v_n > 0 and privado.emitir_alerta('reenvio_sem_codigo', v_n) then
      v_avisos := v_avisos + 1;
    end if;
  end if;
  -- Passadas 72 horas, o arquivo não pode mais existir, tenha a rotina pedido o apagamento ou não.
  select count(*) into v_n from privado.midia m
   where m.motivo_codigo = 'conteudo_retirado' and m.estado in ('recusada', 'expurgada') and not m.guardada_pelo_caso
     and m.recusada_em <= v_agora - interval '72 hours' and not privado.foto_presa_a_caso(m.id)
     and (m.estado = 'recusada' or exists (select 1 from storage.objects o where o.bucket_id = 'midia-perfil'
                                              and o.name in (m.storage_path, replace(m.storage_path, '.jpg', '_thumb.jpg'))));
  if v_n > 0 and privado.emitir_alerta('foto_barrada_sem_apagar', v_n) then
    v_avisos := v_avisos + 1;
  end if;
  -- Antes de fazer um ano, e o aviso uma vez por dia até alguém rever.
  select count(*) into v_n from privado.codigo_de_reenvio c where coalesce(c.revisto_em, c.criado_em) <= v_agora - interval '11 months';
  if v_n > 0 and not exists (select 1 from privado.alerta_emitido a where a.codigo = 'codigos_de_reenvio_para_rever' and a.ultimo_em > v_agora - interval '24 hours')
     and privado.emitir_alerta('codigos_de_reenvio_para_rever', v_n) then
    v_avisos := v_avisos + 1;
  end if;
  return v_avisos;
end $$;

drop function privado.codigo_do_texto(text), privado.autor_do_escondido(uuid), privado.texto_retirado(text, uuid), privado.campos_do_texto(text), privado.textos_retirados(uuid, text), privado.mesmo_autor(uuid, uuid, uuid, uuid), privado.textos_no_ar(text, uuid), privado.usos_do_texto(text), privado.outros_usos_do_texto(text, text, uuid, uuid), privado.travar_codigos(text[]), privado.ajustar_alcance(text, text), privado.ajustar_codigos_do_caso(uuid), privado.ajustar_codigos_do_devolvido(text, uuid), privado.marcar_codigo_de_texto(uuid, text[]), privado.exigir_equipe_do_texto(uuid, uuid), privado.operacao_marcar_texto(uuid, text[], uuid), privado.textos_para_marcar(), privado.operacao_revisar_texto(text, uuid, boolean), privado.acompanhar_codigo_de_texto(), privado.motivo_sem_contato(text);
drop table privado.chave_do_texto, privado.codigo_de_texto, privado.liberacao_de_texto;
alter table privado.conteudo_escondido drop column texto_marcado_em;
alter table privado.reenvio_limite drop column texto_minimo;
commit;
