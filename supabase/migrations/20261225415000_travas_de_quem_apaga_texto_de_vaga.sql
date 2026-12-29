-- Ordem de travas de quem apaga texto de vaga: as ordens de autoridade, depois as vagas, por id, depois o resto, por
-- transação. As condições dos passos que apagam entram em privado.travar_ordens_para_apagar (20261225413000), e as ordens
-- não são mais pedidas com a vaga já presa. Volta: supabase/operacao/voltar-travas-de-quem-apaga-texto-de-vaga.sql, antes
-- da volta da 20261225413000.
set local lock_timeout = '5s';

-- Há vaga que algum passo vá tratar: conta excluída, casa sem ninguém, texto escondido vencido e os 5 anos. A vaga
-- ocultada vencida já está em privado.travar_ordens_para_apagar (20261225413000).
create function privado.ha_vaga_a_apagar()
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.vaga g join public.usuario u on u.id = g.publicado_por
                  where u.estado = 'anonimizada' and u.anonimizado_em <= privado.agora() - interval '15 days'
                    and privado.vaga_com_texto_a_limpar(g, array['[removido por exclusão de conta]']))
      or exists (select 1 from public.vaga g
                   join public.estabelecimento e on e.id = g.estabelecimento_id
                   join public.usuario u on u.id = g.publicado_por
                  where u.estado <> 'anonimizada'
                    and not exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = e.id)
                    and (to_jsonb(e) ->> 'sem_membros_em')::timestamptz <= privado.agora() - interval '15 days'
                    and privado.vaga_com_texto_a_limpar(g, array['[removido por exclusão de conta]', 'Expurgado (LGPD)']))
      or exists (select 1 from privado.textos_escondidos_a_mao() x
                  where x.apagado_em is null
                    and (privado.quem_publicou_a_vaga_saiu(x.vaga_id) and x.oculto_em <= privado.agora() - interval '15 days'
                         or privado.texto_avisado_em(x.vaga_id) <= privado.agora() - interval '7 days'
                            and privado.texto_escondido_vence_em(x.vaga_id) <= privado.agora()))
      or exists (select 1 from public.turno t join public.posicao p on p.id = t.posicao_id
                  where p.fim_em <= privado.agora() - interval '5 years')
      -- A vaga de 5 anos que ainda tem contexto, como em privado.expurgar_vagas_antigas.
      or exists (select 1 from public.vaga v
                  where v.fim_em <= privado.agora() - interval '5 years'
                    and (v.local not in ('Expurgado (LGPD)', '[removido por exclusão de conta]')
                         or v.responsavel_local not in ('Expurgado (LGPD)', '[removido por exclusão de conta]')
                         or v.observacoes is not null
                         or v.traje is not null
                         or v.ponto::text <> privado.ponto_expurgado()::text
                         or exists (select 1 from public.chamada c where c.vaga_id = v.id)
                         or exists (select 1 from public.despacho d where d.vaga_id = v.id)
                         or exists (select 1 from privado.vaga_ocultada o where o.vaga_id = v.id)
                         or exists (select 1 from privado.texto_da_vaga_ocultado o where o.vaga_id = v.id)
                         or exists (select 1 from privado.auditoria_ciclo a where a.entidade = 'vaga' and a.entidade_id = v.id)
                         or exists (select 1 from public.posicao p
                                     where p.vaga_id = v.id and not p.falta
                                       and not exists (select 1 from public.turno t where t.posicao_id = p.id)))
                    and privado.vaga_expirada(v.id, privado.agora() - interval '5 years'))
$$;
revoke all on function privado.ha_vaga_a_apagar() from public, anon, authenticated;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.travar_ordens_para_apagar()',
     E'then\n    lock table privado.ordem_de_autoridade in share mode;',
     E'  or privado.ha_vaga_a_apagar()\n  then\n    lock table privado.ordem_de_autoridade in share mode;'),
    -- Os expurgos de 5 anos prendem turno e vaga antes de chegar à anonimização: as ordens vêm antes.
    ('privado.expurgar_turnos_antigos(integer,integer)',
     $a$v_limite_data := privado.agora() - (p_anos || ' years')::interval;$a$,
     $b$v_limite_data := privado.agora() - (p_anos || ' years')::interval;
  perform privado.travar_ordens_para_apagar();$b$),
    ('privado.expurgar_vagas_antigas(integer,integer)',
     $a$v_limite_data := privado.agora() - (p_anos || ' years')::interval;$a$,
     $b$v_limite_data := privado.agora() - (p_anos || ' years')::interval;
  perform privado.travar_ordens_para_apagar();$b$),
    -- Quem chama já travou as ordens antes da vaga (privado.travar_alcance).
    ('privado.vaga_escondida_presa(uuid)',
     E'  lock table privado.ordem_de_autoridade in share mode;\n',
     '')
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'travas_de_quem_apaga_texto_de_vaga: trecho esperado não encontrado em %', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;

-- As travas do conteúdo de privado.travar_conteudo, sem esperar nenhuma: se alguma linha está presa, levanta
-- lock_not_available. No nome, a conta e a casa.
create function privado.travar_conteudo_sem_esperar(p_conteudo text, p_referencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if p_conteudo = 'foto_perfil'
     and not pg_try_advisory_xact_lock(hashtextextended('foto ' || privado.dono_da_foto(p_referencia), 0)) then
    raise exception 'conteúdo ocupado' using errcode = 'lock_not_available';
  end if;
  case p_conteudo
    when 'foto_perfil'         then perform 1 from privado.midia m where m.id = p_referencia for no key update nowait;
    when 'texto_perfil'        then perform 1 from public.profissional p where p.id = p_referencia for no key update nowait;
    when 'texto_vaga'          then perform 1 from public.vaga v where v.id in (select privado.vagas_da_mesma_origem(p_referencia)) order by v.id for no key update nowait;
    when 'recado_chamada'      then perform 1 from public.chamada c where c.id = p_referencia for no key update nowait;
    when 'motivo_cancelamento' then perform 1 from public.ocorrencia o where o.id = p_referencia for no key update nowait;
    when 'nome'                then
      perform 1 from public.usuario u where u.id = p_referencia for no key update nowait;
      perform 1 from public.estabelecimento c where c.id = p_referencia for no key update nowait;
  end case;
end $$;
revoke all on function privado.travar_conteudo_sem_esperar(text, uuid) from public, anon, authenticated;

-- O que a saída e a limpeza do registro alcançam por gatilho e por ligação, preso antes e sem esperar, no modo que cada um
-- usa. Linha ocupada levanta lock_not_available. p_apaga: o registro vai sair; senão, só a limpeza do motivo.
create function privado.travar_ligadas_sem_esperar(p_escondido uuid, p_apaga boolean)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_retirada boolean;
  v_codigos  uuid[];
begin
  -- privado.anotar_foto_sensivel, nos dois casos.
  perform 1 from privado.retirada_de_foto_sensivel x where x.retirada = p_escondido for update nowait;
  if not p_apaga then
    return;
  end if;
  select e.decisao = 'retirar' and e.devolvido_em is null into v_retirada from privado.conteudo_escondido e where e.id = p_escondido;
  -- privado.acompanhar_escondido e, pelas ligações do código, a foto barrada.
  perform 1 from privado.codigo_do_caso k where k.escondido_id = p_escondido for update nowait;
  v_codigos := array(select k.codigo_id from privado.codigo_do_caso k where k.escondido_id = p_escondido);
  if v_retirada then
    perform 1 from privado.codigo_de_reenvio c where c.id = any (v_codigos) for no key update nowait;
  else
    perform 1 from privado.codigo_de_reenvio c where c.id = any (v_codigos) for update nowait;
    perform 1 from privado.foto_barrada b where b.codigo_id = any (v_codigos) for no key update nowait;
  end if;
  -- privado.acompanhar_codigo_de_texto.
  perform 1 from privado.codigo_de_texto t where t.escondido_id = p_escondido for update nowait;
  -- As ligações com o registro.
  perform 1 from privado.liberacao_de_texto l where l.escondido_id = p_escondido for no key update nowait;
  perform 1 from privado.contestacao_da_retirada c where c.escondido_id = p_escondido for update nowait;
  perform 1 from privado.troca_de_nome n where n.escondido_id = p_escondido for update nowait;
  perform 1 from privado.aviso_da_reanalise_desfeita a where a.escondido_id = p_escondido for update nowait;
end $$;
revoke all on function privado.travar_ligadas_sem_esperar(uuid, boolean) from public, anon, authenticated;

-- Na rotina diária as decisões vêm depois de passos que prendem vaga: aqui nada se espera. O que o passo sabe que vai tocar
-- é preso sem espera, e o teto de 1 ms cobre o resto. O item ocupado fica para a próxima vez, sem segurar trava, o limite
-- conta só o que foi tratado, e a rotina devolve quantos ficaram. As trocas entram de uma vez, porque sozinha nenhuma compila.
do $decisoes$
declare
  r     record;
  v_def text := pg_get_functiondef('privado.apagar_decisoes_vencidas(integer)'::regprocedure);
begin
  for r in select * from (values
    ($a$v_c       record;$a$,
     $b$v_c       record;
  v_espera  text := current_setting('lock_timeout');
  v_feitas  integer := 0;
  v_depois  integer := 0;
  v_limite  integer := least(greatest(coalesce(p_limite, 500), 1), 5000);$b$),
    (E'\n     limit least(greatest(coalesce(p_limite, 500), 1), 5000)\n  loop\n    -- A mesma ordem dos comandos',
     E'\n  loop\n    exit when v_feitas >= v_limite;\n    begin\n    perform set_config(''lock_timeout'', ''1ms'', true);\n    -- A mesma ordem dos comandos'),
    ($a$if v_c.conteudo = 'nome' then
      perform 1 from public.usuario u where u.id = v_c.referencia for no key update;
      perform 1 from public.estabelecimento c where c.id = v_c.referencia for no key update;
    else
      perform privado.travar_conteudo(v_c.conteudo, v_c.referencia);
    end if;$a$,
     $b$perform privado.travar_conteudo_sem_esperar(v_c.conteudo, v_c.referencia);$b$),
    (E'for update skip locked;\n    continue when not found;',
     E'for update skip locked;\n    if not found then\n      raise exception using errcode = ''lock_not_available'';\n    end if;'),
    ($a$delete from privado.conteudo_escondido e where e.id = v_c.id;$a$,
     $b$perform privado.travar_ligadas_sem_esperar(v_c.id, true);
      delete from privado.conteudo_escondido e where e.id = v_c.id;$b$),
    ($a$update privado.conteudo_escondido e
         set decisao_motivo = c_marca,$a$,
     $b$perform privado.travar_ligadas_sem_esperar(v_c.id, false);
      update privado.conteudo_escondido e
         set decisao_motivo = c_marca,$b$),
    ($a$lock table privado.ordem_de_autoridade in share mode;$a$,
     $b$lock table privado.ordem_de_autoridade in share mode nowait;$b$),
    (E'\n  end loop;\n  return v_n;',
     E'\n    v_feitas := v_feitas + 1;\n    exception when lock_not_available then\n      v_depois := v_depois + 1;\n    end;\n  end loop;\n  perform set_config(''lock_timeout'', v_espera, true);\n  perform set_config(''frila.decisoes_para_depois'', v_depois::text, true);\n  return v_n;')
  ) x (antes, depois) loop
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'travas_de_quem_apaga_texto_de_vaga: trecho esperado não encontrado em privado.apagar_decisoes_vencidas';
    end if;
    v_def := replace(v_def, r.antes, r.depois);
  end loop;
  execute v_def;

  v_def := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
  if (length(v_def) - length(replace(v_def, $a$jsonb_build_object('falhas', v_falhas)$a$, ''))) <> length($a$jsonb_build_object('falhas', v_falhas)$a$) then
    raise exception 'travas_de_quem_apaga_texto_de_vaga: o retorno da rotina diária mudou';
  end if;
  execute replace(v_def, $a$jsonb_build_object('falhas', v_falhas)$a$,
    $b$jsonb_build_object('falhas', v_falhas, 'decisoes_para_depois',
    coalesce(nullif(current_setting('frila.decisoes_para_depois', true), ''), '0')::integer)$b$);
end $decisoes$;
