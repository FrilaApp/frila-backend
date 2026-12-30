-- Nome em análise que não se confirmou e não voltou à tela (conta excluída no meio, ou nome novo já gravado): o original sai na
-- rotina diária seguinte à decisão, sem contar 6 meses, e a resposta do comando diz que ele não voltou.
--   * Não sai enquanto o segura: outro caso aberto sobre o mesmo nome, caso separado, ordem de autoridade sobre a conta ou a
--     casa, contestação em análise (também a de quem denunciou) ou outro caso que confirmou a violação, pelo prazo dele.
--   * O próprio caso, aberto ou encerrado, não segura, salvo separado.
--   * Caso separado segura até o fim da marca, também enquanto ela não existe. Vale também para a retirada de 6 meses.
--   * A limpeza trava uma linha por vez e confere de novo antes de apagar.
--   * Depois da primeira passagem da rotina pela devolução não se abre contestação nova, mesmo que algo ainda segure o original.
--     As já abertas se renovam e se respondem.
--   * A retirada confirmada continua com os 6 meses.
--
-- Volta: supabase/operacao/voltar-nome-guarda-o-original.sql.

select set_config('lock_timeout', '2s', true);

create function privado.nome_devolvido_segurado(p_escondido uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.contestacao_pendente(e.id)
      or exists (
           select 1 from public.ocorrencia o join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
            where d.conteudo = 'nome' and coalesce(o.usuario_id, o.estabelecimento_id) = e.referencia
              and (o.resolvido_em is null and o.id::text <> e.original ->> 'ocorrencia_id'
                   or d.separada_em is not null and (o.resolvido_em is null or not exists (
                        select 1 from privado.guarda_menor g where g.ocorrencia_id = o.id
                           and not (g.marca = 'indicio' and g.validado_em is null
                                    or g.marca = 'sem_indicio' and g.aviso_decisao is null)))))
      or exists (
           select 1 from privado.ordem_de_autoridade m
            where m.alvo = case when (e.original ->> 'casa')::boolean then 'estabelecimento' else 'conta' end
              and m.alvo_id = e.referencia and m.encerrada_em is null
              and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date))
      -- Outra troca do mesmo nome, retirada depois: enquanto o original dela for guardado.
      or exists (
           select 1 from privado.conteudo_escondido r
            where r.conteudo = 'nome' and r.referencia = e.referencia and r.id <> e.id and r.decisao = 'retirar'
              and r.devolvido_em is null and r.original ? 'nome' and r.decidido_em >= e.decidido_em)
    from privado.conteudo_escondido e where e.id = p_escondido
$$;
revoke execute on function privado.nome_devolvido_segurado(uuid) from public, anon, authenticated;

do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    -- Sem repor na tela, o original fica para a rotina decidir.
    ('privado.operacao_trocar_nome(uuid,uuid,text,text,text)',
     $a$original = e.original - 'nome', decisao = 'manter'$a$,
     $b$original = case when v_vai is null then e.original else e.original - 'nome' end, decisao = 'manter'$b$),
    ('privado.operacao_trocar_nome(uuid,uuid,text,text,text)',
     '|| case when v_sem_original',
     $b$|| case when p_acao = 'devolver' and v_vai is null
                 then jsonb_build_object('nome_nao_voltou', true, 'original_guardado', true,
                                         'segurado', privado.nome_devolvido_segurado(v_e.id)) else '{}'::jsonb end
         || case when v_sem_original$b$),
    -- A linha devolvida não entra no laço da limpeza, que só olha retirada em aberto.
    ('privado.apagar_conteudo_retirado_vencido()',
     'return v_n;',
     $b$for e in select * from privado.conteudo_escondido c
            where c.conteudo = 'nome' and c.devolvido_em is not null and c.original ? 'nome'
            order by c.id for no key update skip locked loop
    -- Com a linha travada, a pergunta é feita de novo: a contestação que entrou antes já é vista.
    if privado.nome_devolvido_segurado(e.id) then
      -- A primeira passagem fica anotada no que se guarda.
      update privado.conteudo_escondido c set original = c.original || jsonb_build_object('passou_em', privado.agora())
       where c.id = e.id and not c.original ? 'passou_em';
      continue;
    end if;
    update privado.conteudo_escondido c set original = c.original - 'nome', apagado_em = coalesce(c.apagado_em, privado.agora())
     where c.id = e.id;
    v_n := v_n + 1;
  end loop;
  return v_n;$b$),
    -- Quem denunciou contesta o "não se confirmou": a marca vale para o original ainda guardado, e não há retirada a apagar.
    ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)',
     $a$if not found or v_e.decisao is distinct from 'retirar' or v_e.devolvido_em is not null then$a$,
     $b$if not found or (v_e.decisao is distinct from 'retirar' or v_e.devolvido_em is not null)
     and not (v_e.conteudo = 'nome' and v_e.devolvido_em is not null and v_e.original ? 'nome') then$b$)
    ,
    -- A retirada de 6 meses: o separado sem marca também segura.
    ('privado.retirada_ainda_presa(uuid)',
     $a$d.separada_em is not null and exists (
                          select 1 from privado.guarda_menor g where g.ocorrencia_id = o.id
                             and (g.marca = 'indicio' and g.validado_em is null
                                  or g.marca = 'sem_indicio' and g.aviso_decisao is null))$a$,
     $b$d.separada_em is not null and not exists (
                          select 1 from privado.guarda_menor g where g.ocorrencia_id = o.id
                             and not (g.marca = 'indicio' and g.validado_em is null
                                  or g.marca = 'sem_indicio' and g.aviso_decisao is null))$b$)
    ,
    ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)',
     'if privado.conteudo_ja_apagado(v_e.id) then',
     $b$if v_e.original ? 'passou_em' and not exists (
          select 1 from privado.contestacao_da_retirada c where c.escondido_id = v_e.id and c.respondida_em is null) then
      perform public.erro(409, 'prazo_de_contestar_encerrado');
    end if;
    if privado.conteudo_ja_apagado(v_e.id) then$b$)
  ) x (funcao, antes, depois) loop
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'nome_guarda_o_original: trecho esperado não encontrado uma vez em %', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;
