-- Ordem de travas de quem apaga texto de vaga: as ordens de autoridade, depois as vagas, por id, depois o resto, por
-- transação. As condições dos passos que apagam entram em privado.travar_ordens_para_apagar (20261225413000), e as ordens
-- não são mais pedidas com a vaga já presa. Volta: supabase/operacao/voltar-travas-de-quem-apaga-texto-de-vaga.sql, antes
-- da volta da 20261225413000.
set local lock_timeout = '5s';

-- Há vaga que algum passo vá tratar: conta excluída, casa sem ninguém, vaga ou texto escondido vencido e os 5 anos.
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
      or exists (select 1 from privado.vaga_ocultada x
                  where (x.apagado_em is null
                         or x.endereco_apagado_em is null
                            and (x.endereco_no_problema or not privado.fica_pelo_turno(x.vaga_id, true))
                            and not privado.dado_segurado_por_outro(x.vaga_id, '00000000-0000-0000-0000-000000000000', false))
                    and privado.vaga_avisada_em(x.vaga_id) <= privado.agora() - interval '7 days'
                    and privado.vaga_escondida_vence_em(x.vaga_id) <= privado.agora())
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

-- Na rotina diária as decisões vêm depois de passos que prendem vaga: o item ocupado fica para a próxima vez, em vez de ser
-- esperado. A espera curta vale só dentro do laço. As três trocas entram de uma vez, porque sozinha nenhuma compila.
do $decisoes$
declare
  r     record;
  v_def text := pg_get_functiondef('privado.apagar_decisoes_vencidas(integer)'::regprocedure);
begin
  for r in select * from (values
    ($a$v_c       record;$a$,
     $b$v_c       record;
  v_espera  text := current_setting('lock_timeout');$b$),
    (E'  loop\n    -- A mesma ordem dos comandos',
     E'  loop\n    begin\n    perform set_config(''lock_timeout'', ''1ms'', true);\n    -- A mesma ordem dos comandos'),
    (E'\n  end loop;\n  return v_n;',
     E'\n    exception when lock_not_available then\n      null;\n    end;\n  end loop;\n  perform set_config(''lock_timeout'', v_espera, true);\n  return v_n;')
  ) x (antes, depois) loop
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'travas_de_quem_apaga_texto_de_vaga: trecho esperado não encontrado em privado.apagar_decisoes_vencidas';
    end if;
    v_def := replace(v_def, r.antes, r.depois);
  end loop;
  execute v_def;
end $decisoes$;
