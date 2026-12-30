-- A equipe vê a foto de um caso, dizendo por quê, e cada abertura fica anotada.
--   * Só operador ativo da equipe e sem relação com o caso.
--   * O motivo é obrigatório e fica no registro da equipe, com quem abriu e quando.
--   * O link vale 10 minutos e entrega a cópia sem metadados, como o da conferência de foto.
--   * Caso separado ou com criança não se abre por aqui.
--
-- Volta: supabase/operacao/voltar-ver-a-foto.sql.

select set_config('lock_timeout', '2s', true);

alter table privado.equipe_registro drop constraint equipe_registro_acao;
alter table privado.equipe_registro
  add constraint equipe_registro_acao check (acao in ('abrir', 'assumir', 'mostrar_quem_denunciou', 'ver_foto')) not valid;
alter table privado.equipe_registro validate constraint equipe_registro_acao;

-- A foto de que o caso fala: a que o registro guarda, a indicada na denúncia ou a que está no ar.
create function privado.foto_do_caso(p_ocorrencia uuid)
returns uuid language sql stable security definer set search_path to '' as $$
  select coalesce(
           case when e.conteudo = 'foto_perfil' then e.referencia end,
           o.midia_id,
           (select m.id from privado.midia m
             where d.conteudo = 'foto_perfil' and m.tipo = 'foto_perfil' and m.estado in ('aprovada', 'ocultada')
               and (m.estabelecimento_id = o.estabelecimento_id
                    or m.estabelecimento_id is null and m.dono_usuario_id = o.usuario_id)
             order by m.atualizado_em desc limit 1))
    from public.ocorrencia o
    left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
    left join privado.conteudo_escondido e on e.id = d.escondido_id
   where o.id = p_ocorrencia and o.tipo = 'denuncia'
$$;

create function privado.foto_de_acesso_restrito(p_midia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.copia_de_caso_separado(p_midia)
      or exists (select 1 from public.ocorrencia o
                   left join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
                   left join privado.conteudo_escondido e on e.id = d.escondido_id
                  where o.tipo = 'denuncia' and (o.midia_id = p_midia or e.conteudo = 'foto_perfil' and e.referencia = p_midia)
                    and (privado.denuncia_separada(o.id) or e.classificacao = 'crianca'))
$$;

create function privado.operacao_ver_foto_da_denuncia(ocorrencia_id uuid, motivo text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id     uuid := ocorrencia_id;
  v_motivo text := btrim(motivo);
  v_op     uuid := operador_id;
  v_midia  uuid;
  v_m      privado.midia%rowtype;
  v_token  text := encode(extensions.gen_random_bytes(32), 'hex');
begin
  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if v_motivo is null or length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  if not exists (select 1 from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia') then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  v_midia := privado.foto_do_caso(v_id);
  if v_midia is null then
    perform public.erro(404, 'nao_encontrado', 'midia');
  end if;
  if privado.denuncia_separada(v_id) or privado.foto_de_acesso_restrito(v_midia) then
    perform public.erro(409, 'caso_separado');
  end if;
  select * into v_m from privado.midia m where m.id = v_midia;
  if v_m.estado in ('removida', 'expurgada') and not v_m.guardada_pelo_caso then
    return jsonb_build_object('resultado', 'arquivo_ja_apagado');
  end if;
  perform privado.equipe_registrar(v_id, v_op, 'ver_foto', v_motivo);
  insert into privado.midia_link_leitura (token_hash, midia_id, leitor_id, expira_em, equipe)
  values (encode(sha256(convert_to(v_token, 'UTF8')), 'hex'), v_midia, v_op, privado.agora() + interval '10 minutes', true);
  return jsonb_build_object('url', privado.url_ler_midia() || '?midia_id=' || v_midia || '&token=' || v_token,
                            'link_ate', privado.agora() + interval '10 minutes');
end $$;
comment on function privado.operacao_ver_foto_da_denuncia(uuid, text, uuid) is
  'Link de 10 minutos para a foto de um caso, com o motivo anotado. Caso separado ou com criança recusa. Só o service_role executa.';

revoke execute on function privado.foto_do_caso(uuid), privado.foto_de_acesso_restrito(uuid),
  privado.operacao_ver_foto_da_denuncia(uuid, text, uuid) from public, anon, authenticated;
grant  execute on function privado.operacao_ver_foto_da_denuncia(uuid, text, uuid) to service_role;

-- O link da equipe passa a valer também para quem acabou de abrir a foto de um caso.
do $ajuste$
declare
  c_antes constant text := 'x.usuario_id = p_operador)';
  v_def text := pg_get_functiondef('privado.caminho_para_a_equipe(uuid,uuid)'::regprocedure);
begin
  if (length(v_def) - length(replace(v_def, c_antes, ''))) <> length(c_antes) then
    raise exception 'caminho_para_a_equipe: o trecho esperado não está uma vez só';
  end if;
  execute replace(v_def, c_antes, c_antes || $novo$
  union all
  select 'equipe:' || m.storage_path
    from privado.midia m
   where m.id = p_midia and not privado.foto_de_acesso_restrito(m.id)
     and exists (select 1 from privado.conta_equipe c where c.usuario_id = p_operador)
     and exists (select 1 from privado.equipe_registro r
                  where r.usuario_id = p_operador and r.acao = 'ver_foto' and r.em > privado.agora() - interval '10 minutes'
                    and privado.foto_do_caso(r.ocorrencia_id) = m.id)
   limit 1$novo$);
end $ajuste$;
