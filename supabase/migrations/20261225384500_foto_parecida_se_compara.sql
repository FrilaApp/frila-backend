-- A foto barrada só por ser parecida com a de um caso separado: uma pessoa da equipe compara.
-- · Parecida não quer dizer de outra pessoa: a mesma imagem cortada ou reenviada também cai aqui. Por isso nada se apaga sozinho.
-- · "Não é do caso": desliga na hora e sai no prazo comum. "É do caso": segue o prazo do caso e sai com a validação, como a
--   idêntica. Sem resposta, a equipe é avisada às 24 horas e depois todo dia.
-- · Abre-se a barrada, com o acesso anotado, e a resposta só vale depois de o arquivo ter carregado. A foto do caso
--   separado continua sem abrir por aqui.
-- · Encerrar um repetido que solta o apagamento do original avisa quem opera.
-- Rollback: recriar os remendos sem as linhas novas, apagar as funções criadas aqui, a tabela comparacao_de_parecida e as
-- colunas comparada, comparada_em e comparada_por.

select set_config('lock_timeout', '2s', true);

alter table privado.foto_barrada
  add column comparada     text constraint foto_barrada_comparada check (comparada in ('do_caso', 'fora')),
  add column comparada_em  timestamptz,
  add column comparada_por uuid references public.usuario (id) on delete set null;
comment on column privado.foto_barrada.comparada is
  'O que uma pessoa da equipe disse da barrada só parecida com a foto de um caso: do_caso (segue o prazo do caso) ou fora (desligada dele). Nulo: ninguém comparou.';

create table privado.comparacao_de_parecida (
  id          bigint generated always as identity primary key,
  midia_id    uuid not null references privado.midia (id) on delete cascade,
  operador_id uuid references public.usuario (id) on delete set null,
  em          timestamptz not null default privado.agora(),
  acao        text not null constraint comparacao_de_parecida_acao check (acao in ('abriu', 'leu', 'do_caso', 'fora')),
  motivo      text
);
comment on table privado.comparacao_de_parecida is 'Quem abriu uma barrada parecida para comparar, se o arquivo carregou, o que disse dela e quando.';
alter table privado.comparacao_de_parecida enable row level security;
revoke all on privado.comparacao_de_parecida from public, anon, authenticated, service_role;

-- ── 1. O que espera a comparação ─────────────────────────────────────────────
create function privado.parecidas_sem_comparar()
returns table (midia_id uuid, barrada_em timestamptz, protocolo uuid) language sql stable security definer set search_path to '' as $$
  select distinct on (b.midia_id) b.midia_id, b.barrada_em, d.ocorrencia_id
    from privado.foto_barrada b
    join privado.codigo_do_caso k on k.codigo_id = b.codigo_id
    join privado.denuncia_detalhe d on d.escondido_id = k.escondido_id
   where not b.identica and b.comparada is null and privado.conteudo_separado(k.escondido_id)
     and privado.arquivo_da_foto_existe(b.midia_id)
   order by b.midia_id, d.separada_em nulls last, d.ocorrencia_id
$$;

-- Quem pode comparar: a equipe, sem relação com a conta da barrada nem com o caso.
create function privado.exigir_quem_compara(p_midia uuid, p_operador uuid)
returns uuid language plpgsql security definer set search_path to '' as $$
declare
  v_m     privado.midia%rowtype;
  v_caso  uuid;
begin
  select * into v_m from privado.midia m where m.id = p_midia for no key update;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'midia_id');
  end if;
  perform privado.exigir_equipe_da_foto(p_operador, v_m.dono_usuario_id, v_m.estabelecimento_id);
  select s.protocolo into v_caso from privado.parecidas_sem_comparar() s where s.midia_id = p_midia;
  if v_caso is null then
    perform public.erro(409, 'nao_espera_comparacao', 'midia_id');
  end if;
  perform privado.exigir_equipe_sem_relacao(p_operador, v_caso);
  return v_caso;
end $$;

create function privado.operacao_abrir_parecida(midia_id uuid, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_midia uuid := operacao_abrir_parecida.midia_id;
  v_op    uuid := operacao_abrir_parecida.operador_id;
  v_caso  uuid;
  v_token text := encode(extensions.gen_random_bytes(32), 'hex');
begin
  v_caso := privado.exigir_quem_compara(v_midia, v_op);
  insert into privado.comparacao_de_parecida (midia_id, operador_id, acao) values (v_midia, v_op, 'abriu');
  insert into privado.midia_link_leitura (token_hash, midia_id, leitor_id, expira_em, equipe)
  values (encode(sha256(convert_to(v_token, 'UTF8')), 'hex'), v_midia, v_op, privado.agora() + interval '10 minutes', true);
  return jsonb_build_object(
    'url', privado.url_ler_midia() || '?midia_id=' || v_midia || '&token=' || v_token,
    'link_ate', privado.agora() + interval '10 minutes',
    'protocolo_do_caso', v_caso,
    'como_comparar', 'Olhe só esta foto, sem baixar nem copiar. Claramente outra: nao-e. A mesma imagem, mesmo cortada ou editada: do-caso. '
                     || 'Outra que também pode mostrar menor: caso próprio. Na dúvida, não marque e chame o Jurídico.');
end $$;

-- A ler-midia chama depois de servir o arquivo de um link da equipe. Só anota o de quem abriu para comparar.
create function privado.anotar_leitura_da_equipe(p_midia uuid, p_token text)
returns void language sql security definer set search_path to '' as $$
  insert into privado.comparacao_de_parecida (midia_id, operador_id, acao)
  select l.midia_id, l.leitor_id, 'leu'
    from privado.midia_link_leitura l
   where l.token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex') and l.midia_id = p_midia and l.equipe
     and exists (select 1 from privado.comparacao_de_parecida c
                  where c.midia_id = l.midia_id and c.operador_id = l.leitor_id and c.acao = 'abriu'
                    and c.em > privado.agora() - interval '24 hours')
$$;

create function privado.operacao_comparar_parecida(midia_id uuid, resposta text, motivo text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_midia    uuid := operacao_comparar_parecida.midia_id;
  v_resposta text := btrim(operacao_comparar_parecida.resposta);
  v_motivo   text := btrim(operacao_comparar_parecida.motivo);
  v_op       uuid := operacao_comparar_parecida.operador_id;
  v_b        privado.foto_barrada%rowtype;
  v_caso     uuid;
  v_outra    boolean;
  v_o_que    text;
begin
  if v_resposta is null or v_resposta not in ('do_caso', 'fora') then
    perform public.erro(422, 'campo_invalido', 'resposta');
  end if;
  if v_motivo is null or length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  if not exists (select 1 from privado.conta_equipe c where c.usuario_id = v_op) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  select * into v_b from privado.foto_barrada b where b.midia_id = v_midia for no key update;
  if v_b.comparada is not null then
    return jsonb_build_object('midia_id', v_midia, 'ja_estava_comparada', true, 'comparada', v_b.comparada);
  end if;
  v_caso := privado.exigir_quem_compara(v_midia, v_op);
  if not exists (select 1 from privado.comparacao_de_parecida c
                  where c.midia_id = v_midia and c.operador_id = v_op and c.acao = 'leu' and c.em > privado.agora() - interval '24 hours') then
    perform public.erro(409, 'falta_abrir_a_foto', 'midia_id');
  end if;
  -- A conta da barrada é outra que não a da foto do caso?
  select not exists (select 1 from privado.denuncia_detalhe d
                       join privado.conteudo_escondido e on e.id = d.escondido_id and e.conteudo = 'foto_perfil'
                       join privado.midia c on c.id = e.referencia
                       join privado.midia m on m.id = v_midia
                      where d.ocorrencia_id = v_caso
                        and coalesce(c.estabelecimento_id, c.dono_usuario_id) = coalesce(m.estabelecimento_id, m.dono_usuario_id))
    into v_outra;
  update privado.foto_barrada b set comparada = v_resposta, comparada_em = privado.agora(), comparada_por = v_op where b.midia_id = v_midia;
  insert into privado.comparacao_de_parecida (midia_id, operador_id, acao, motivo) values (v_midia, v_op, v_resposta, v_motivo);
  if v_resposta = 'fora' then
    v_o_que := case when v_b.barrada_em > privado.agora() - interval '72 hours'
      then 'Desligada do caso: sai no prazo comum de 72 horas da recusa, respeitada a revisão.'
      else 'Desligada do caso: como já passaram 72 horas da recusa, sai na próxima limpeza, respeitada a revisão.' end;
  else
    v_o_que := 'Marcada como do caso: segue o prazo do caso e sai com a validação da autoridade.'
      || case when v_outra then ' É outra conta com a mesma imagem: fato novo. Preserve a conta e os registros dela e chame o Jurídico.' else '' end;
  end if;
  return jsonb_build_object('midia_id', v_midia, 'ja_estava_comparada', false, 'comparada', v_resposta, 'outra_conta', v_outra, 'o_que_fazer', v_o_que);
end $$;

-- ── 2. O aviso diário ────────────────────────────────────────────────────────
create function privado.vigiar_parecidas()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_p     record;
  v_total integer := 0;
  v_cod   text;
begin
  for v_p in select s.midia_id from privado.parecidas_sem_comparar() s where s.barrada_em <= privado.agora() - interval '24 hours' loop
    v_cod := 'foto_parecida_sem_comparar_' || right(v_p.midia_id::text, 8);
    if not exists (select 1 from privado.alerta_emitido a where a.codigo = v_cod and a.ultimo_em > privado.agora() - interval '23 hours') then
      v_total := v_total + privado.emitir_alerta(v_cod, 1)::int;
    end if;
  end loop;
  return v_total;
end $$;

-- ── 3. O aviso de quem encerra um repetido ───────────────────────────────────
create function privado.aviso_de_apagamento(p_ocorrencia uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_esc uuid;
begin
  select d.escondido_id into v_esc from privado.denuncia_detalhe d where d.ocorrencia_id = p_ocorrencia;
  if v_esc is null or not privado.conteudo_validado(v_esc) or not privado.original_existe(v_esc) then
    return '{}'::jsonb;
  end if;
  raise notice 'Com este encerramento, o original deste conteúdo passa a poder ser apagado. Não tem volta.';
  return jsonb_build_object('apaga_depois', true);
end $$;

revoke execute on function privado.parecidas_sem_comparar(), privado.exigir_quem_compara(uuid, uuid), privado.operacao_abrir_parecida(uuid, uuid),
  privado.operacao_comparar_parecida(uuid, text, text, uuid), privado.vigiar_parecidas(), privado.aviso_de_apagamento(uuid),
  privado.anotar_leitura_da_equipe(uuid, text) from public, anon, authenticated;
grant execute on function privado.operacao_abrir_parecida(uuid, uuid), privado.operacao_comparar_parecida(uuid, text, text, uuid),
  privado.anotar_leitura_da_equipe(uuid, text) to service_role;

-- ── 4. Os pontos que já existem ──────────────────────────────────────────────
do $troca$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    -- Desligada, deixa de seguir o caso.
    (1, 'privado.copia_de_caso_separado(uuid)',
     'privado.conteudo_separado(k.escondido_id)',
     'b.comparada is distinct from ''fora'' and privado.conteudo_separado(k.escondido_id)'),
    -- Marcada como do caso, vale como a idêntica.
    (2, 'privado.copia_sai_na_validacao(uuid,uuid)', 'and b.identica)', 'and (b.identica or b.comparada = ''do_caso''))'),
    (3, 'privado.copias_identicas(uuid)', 'and b.identica and ', 'and (b.identica or b.comparada = ''do_caso'') and '),
    (4, 'privado.operacao_encerrar_repetido(uuid,uuid,text,uuid)',
     $a$'marca', 'repetido', 'caso_id', v_caso);$a$,
     $b$'marca', 'repetido', 'caso_id', v_caso) || privado.aviso_de_apagamento(v_id);$b$),
    (5, 'privado.verificar_saude()',
     'privado.conferir_original_apagado() + privado.vigiar_ordens()',
     'privado.conferir_original_apagado() + privado.vigiar_ordens() + privado.vigiar_parecidas()'),
    -- O link de quem abriu para comparar vale pelos 10 minutos dele.
    (6, 'privado.caminho_para_a_equipe(uuid,uuid)',
     E'   limit 1',
     E'  union all\n  select ''equipe:'' || m.storage_path\n    from privado.midia m\n   where m.id = p_midia\n     and exists (select 1 from privado.conta_equipe c where c.usuario_id = p_operador)\n     and exists (select 1 from privado.comparacao_de_parecida r\n                  where r.midia_id = m.id and r.operador_id = p_operador and r.acao = ''abriu''\n                    and r.em > privado.agora() - interval ''10 minutes'')\n   limit 1')
  ) v (n, funcao, antes, depois) order by v.n
  loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if length(v_def) - length(replace(v_def, r.antes, '')) <> length(r.antes) then
      raise exception 'o trecho % de % não está como se esperava', r.n, r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $troca$;
