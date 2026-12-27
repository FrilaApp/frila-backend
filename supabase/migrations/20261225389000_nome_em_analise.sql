-- Nome em análise: numa denúncia sobre o nome, de motivo urgente ou em caso separado, uma pessoa da equipe troca o nome da pessoa
-- ou da casa por "Nome em análise", e devolve. Nada troca sozinho.
--   * O nome sai da linha (usuario.nome ou estabelecimento.nome), o único lugar em que ele existe: perfil, lista, vaga, chamada,
--     turno, aviso e e-mail leem dali. Vale para todos, também no turno já confirmado, e para a própria pessoa.
--   * O original fica na guarda (privado.conteudo_escondido, conteudo 'nome'). Devolvido, sai dela.
--   * Devolver e retirar só mexem no nome que este comando pôs: nome novo, ou conta excluída no meio, ficam como estão.
--   * Retirado, aparece "Nome retirado" até a equipe gravar o nome que a pessoa escolher. O original sai 6 meses depois, pela
--     rotina que já apaga o conteúdo retirado, se nada o segurar: outro caso aberto ou separado sobre o nome, ordem de
--     autoridade sobre a conta ou a casa, ou contestação em análise.
--   * Cada pessoa ou casa tem uma só troca em vigor, a última não devolvida. Devolver, retirar e gravar o nome novo só agem
--     nela: o comando de um caso mais antigo é recusado e diz o protocolo da que vale.
--   * Troca sem decisão há mais de 24 horas avisa a equipe, pelo vigia que já existe.
--
-- Precisa da 20261225385200 (contestação segura o apagamento): sem ela, para com erro.
--   * Com o nome trocado sem devolver nem retirar, o caso não se encerra.
--
-- Volta: supabase/operacao/voltar-nome-em-analise.sql.

select set_config('lock_timeout', '2s', true);

alter table privado.conteudo_escondido drop constraint conteudo_escondido_tipo;
alter table privado.conteudo_escondido add constraint conteudo_escondido_tipo check (conteudo in
  ('foto_perfil', 'texto_perfil', 'texto_vaga', 'recado_chamada', 'motivo_cancelamento', 'nome'));

create table privado.troca_de_nome (
  id            uuid primary key default gen_random_uuid(),
  ordem         bigint generated always as identity,
  escondido_id  uuid not null references privado.conteudo_escondido (id) on delete cascade,
  ocorrencia_id uuid not null,
  acao          text not null check (acao in ('trocar', 'devolver', 'retirar', 'novo')),
  operador_id   uuid not null,
  motivo        text not null,
  em            timestamptz not null default privado.agora()
);
alter table privado.troca_de_nome enable row level security;
revoke all on privado.troca_de_nome from public, anon, authenticated;
comment on table privado.troca_de_nome is 'Quem trocou, devolveu ou retirou um nome, em qual caso, quando e por quê. Nenhum papel do app lê.';

create function privado.operacao_trocar_nome(p_ocorrencia uuid, p_operador uuid, p_acao text, p_motivo text, p_nome_novo text default null)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  c_analise  constant text := 'Nome em análise';
  c_retirado constant text := 'Nome retirado';
  v_motivo   text := btrim(coalesce(p_motivo, ''));
  v_novo     text := btrim(coalesce(p_nome_novo, ''));
  v_o        public.ocorrencia%rowtype;
  v_caso     text;
  v_casa     boolean;
  v_ref      uuid;
  v_nome     text;
  v_encerrada boolean := false;
  v_e        privado.conteudo_escondido%rowtype;
  v_vai      text;
  v_turnos   integer;
  v_vigente  uuid;
  v_sem_original boolean := false;
begin
  perform privado.exigir_equipe_sem_relacao(p_operador, p_ocorrencia);
  if p_acao is null or p_acao not in ('trocar', 'devolver', 'retirar', 'novo') then
    perform public.erro(422, 'campo_invalido', 'acao');
  end if;
  if v_motivo = '' then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;
  select * into v_o from public.ocorrencia o where o.id = p_ocorrencia and o.tipo = 'denuncia';
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  v_caso := privado.motivo_do_caso(v_o.id);
  v_casa := v_o.usuario_id is null;
  v_ref  := coalesce(v_o.usuario_id, v_o.estabelecimento_id);

  -- A linha do nome primeiro: duas pessoas da equipe, ou a exclusão da conta, esperam a vez.
  if v_casa then
    select c.nome into v_nome from public.estabelecimento c where c.id = v_ref for no key update;
  else
    select u.nome, u.estado = 'anonimizada' into v_nome, v_encerrada from public.usuario u where u.id = v_ref for no key update;
  end if;
  v_encerrada := v_encerrada or v_nome is null or v_nome = 'Conta encerrada';
  -- Como na decisão, o conteúdo primeiro e o registro depois. O encerrar trava a mesma ocorrência: um espera o outro.
  select * into v_o from public.ocorrencia o where o.id = p_ocorrencia for no key update;
  -- Trocar olha o que ainda está sem decisão sobre este nome. O resto só mexe na troca deste caso, e só se for a que vale.
  select * into v_e from privado.conteudo_escondido e
   where e.conteudo = 'nome' and e.referencia = v_ref and e.devolvido_em is null
     and case when p_acao = 'trocar' then e.decisao is null else e.original ->> 'ocorrencia_id' = v_o.id::text end
   order by (select max(t.ordem) from privado.troca_de_nome t where t.escondido_id = e.id and t.acao = 'trocar') desc
   limit 1 for no key update;
  if p_acao <> 'trocar' then
    select e.id, e.original ->> 'ocorrencia_id' into v_vigente, v_caso
      from privado.conteudo_escondido e join privado.troca_de_nome t on t.escondido_id = e.id and t.acao = 'trocar'
     where e.conteudo = 'nome' and e.referencia = v_ref and e.devolvido_em is null
     order by t.ordem desc limit 1;
    if v_vigente is not null and v_vigente is distinct from v_e.id then
      perform public.erro(409, 'nome_troca_antiga', 'a troca em vigor é a do protocolo ' || v_caso);
    end if;
    v_caso := privado.motivo_do_caso(v_o.id);
  end if;

  if p_acao = 'trocar' then
    if not exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = v_o.id and d.conteudo = 'nome')
       or not (privado.motivo_urgente(v_caso) or privado.denuncia_separada(v_o.id)) then
      perform public.erro(422, 'campo_invalido', 'ocorrencia_id');
    end if;
    if v_o.resolvido_em is not null then
      perform public.erro(409, 'denuncia_encerrada');
    end if;
    if v_encerrada then
      perform public.erro(409, 'conta_encerrada');
    end if;
    if v_e.id is not null or v_nome in (c_analise, c_retirado) then
      perform public.erro(409, 'nome_ja_trocado');
    end if;
    v_vai := c_analise;
    insert into privado.conteudo_escondido (conteudo, referencia, original)
    values ('nome', v_ref, jsonb_build_object('nome', v_nome, 'casa', v_casa, 'ocorrencia_id', v_o.id))
    returning * into v_e;
  else
    if v_e.id is null then
      perform public.erro(409, 'nome_nao_trocado');
    end if;
    if p_acao = 'devolver' then
      if not v_e.original ? 'nome' then
        perform public.erro(409, 'original_apagado', 'use nome-novo');
      end if;
      if not v_encerrada and v_nome in (c_analise, c_retirado) then
        v_vai := v_e.original ->> 'nome';
      end if;
      update privado.conteudo_escondido e
         set devolvido_em = privado.agora(), original = e.original - 'nome', decisao = 'manter', decisao_motivo = v_motivo,
             regra_aplicada = null, decidido_em = privado.agora(), decidido_por = p_operador
       where e.id = v_e.id;
    elsif p_acao = 'retirar' then
      if v_e.decisao is not null then
        perform public.erro(409, 'conteudo_ja_decidido');
      end if;
      if not v_encerrada and v_nome = c_analise then
        v_vai := c_retirado;
      end if;
      update privado.conteudo_escondido e
         set decisao = 'retirar', decisao_motivo = v_motivo, decidido_em = privado.agora(), decidido_por = p_operador,
             regra = v_caso::public.motivo_denuncia,
             regra_aplicada = case v_caso when 'conteudo_intimo' then 'conteudo_intimo' when 'violencia_mulher' then 'violencia' else 'ofensa' end
       where e.id = v_e.id;
    else
      if v_e.decisao is distinct from 'retirar' or v_encerrada or v_nome <> c_retirado then
        perform public.erro(409, 'nome_nao_retirado');
      end if;
      v_sem_original := not v_e.original ? 'nome';
      if v_novo = '' or v_novo in (c_analise, c_retirado) or v_novo = coalesce(v_e.original ->> 'nome', '') then
        perform public.erro(422, 'campo_invalido', 'nome');
      end if;
      v_vai := v_novo;
    end if;
  end if;

  if v_vai is not null then
    if v_casa then
      update public.estabelecimento c set nome = v_vai where c.id = v_ref;
    else
      update public.usuario u set nome = v_vai where u.id = v_ref;
    end if;
  end if;
  insert into privado.troca_de_nome (escondido_id, ocorrencia_id, acao, operador_id, motivo)
  values (v_e.id, v_o.id, p_acao, p_operador, v_motivo);
  -- A troca vale também para o turno confirmado: quem opera avisa os dois lados.
  select count(*) into v_turnos
    from public.posicao p join public.vaga v on v.id = p.vaga_id
    left join public.profissional f on f.id = p.profissional_id
   where p.estado = 'confirmada' and p.fim_em > privado.agora() and p.inicio_em < privado.agora() + interval '48 hours'
     and case when v_casa then v.estabelecimento_id = v_ref else f.usuario_id = v_ref end;
  -- Sem o nome original na resposta: ela vai para a tela de quem opera.
  return jsonb_build_object('ocorrencia_id', v_o.id, 'acao', p_acao, 'de', case when v_casa then 'casa' else 'pessoa' end,
                            'nome_mudou', v_vai is not null,
                            'turnos_confirmados_48h', v_turnos)
         -- Apagado aos 6 meses, não há como comparar o nome novo com o retirado.
         || case when v_sem_original then '{"sem_original_para_comparar": true}'::jsonb else '{}'::jsonb end;
end $$;
comment on function privado.operacao_trocar_nome(uuid, uuid, text, text, text) is
  'Troca o nome denunciado por "Nome em análise" (trocar), devolve (devolver), confirma a retirada (retirar) ou grava o nome que a pessoa escolheu (novo). Só a equipe sem relação com o caso, com motivo.';
revoke execute on function privado.operacao_trocar_nome(uuid, uuid, text, text, text) from public, anon, authenticated;
grant execute on function privado.operacao_trocar_nome(uuid, uuid, text, text, text) to service_role;

create function privado.vigiar_nomes_em_analise()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_total integer := 0;
  v_c     record;
begin
  for v_c in
    select 'nome_sem_decisao_' || left(replace(e.original ->> 'ocorrencia_id', '-', ''), 8) as codigo
      from privado.conteudo_escondido e
     where e.conteudo = 'nome' and e.devolvido_em is null and e.decisao is null
       and e.escondido_em <= privado.agora() - interval '24 hours'
  loop
    if not exists (select 1 from privado.alerta_emitido a
                    where a.codigo = v_c.codigo and a.ultimo_em > privado.agora() - interval '24 hours') then
      v_total := v_total + privado.emitir_alerta(v_c.codigo, jsonb_build_object('valor', 1))::int;
    end if;
  end loop;
  return v_total;
end $$;
revoke execute on function privado.vigiar_nomes_em_analise() from public, anon, authenticated;

-- O nome curto ("Maria L.") não abrevia as duas frases.
do $ajustes$
declare
  r     record;
  v_def text;
begin
  for r in select * from (values
    ('privado.nome_curto(text)',
     'select case when n.partes is null',
     $b$select case when p_nome in ('Nome em análise', 'Nome retirado') then p_nome
              when n.partes is null$b$),
    -- Os 6 meses: o nome retirado, de qualquer motivo, sai da guarda junto com os textos.
    ('privado.retirada_urgente(uuid)',
     'and (e.regra::text in',
     $b$and (e.conteudo = 'nome' or e.regra::text in$b$),
    ('privado.apagar_conteudo_retirado_vencido()',
     $a$'recado', 'motivo']$a$,
     $b$'recado', 'motivo', 'nome']$b$),
    -- O nome conta como original guardado: sem isso a contestação o daria por apagado.
    ('privado.original_existe(uuid)',
     $a$'motivo', 'evento_nome']$a$,
     $b$'motivo', 'evento_nome', 'nome']$b$),
    -- Segura: caso aberto ou separado sobre o mesmo nome, também um aberto depois, e ordem sobre a conta ou a casa. O trecho é
    -- o fim da função, que as outras condições não mudam.
    ('privado.retirada_ainda_presa(uuid)',
     'else false',
     $b$when 'nome' then exists (
             select 1 from public.ocorrencia o join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
              where d.conteudo = 'nome' and coalesce(o.usuario_id, o.estabelecimento_id) = e.referencia
                and (o.resolvido_em is null
                     or d.separada_em is not null and exists (
                          select 1 from privado.guarda_menor g where g.ocorrencia_id = o.id
                             and (g.marca = 'indicio' and g.validado_em is null
                                  or g.marca = 'sem_indicio' and g.aviso_decisao is null))))
           or exists (
             select 1 from privado.ordem_de_autoridade m
              where m.alvo = case when (e.original ->> 'casa')::boolean then 'estabelecimento' else 'conta' end
                and m.alvo_id = e.referencia and m.encerrada_em is null
                and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date))
           else false$b$),
    ('privado.operacao_encerrar_denuncia(uuid,text,uuid)',
     'update public.ocorrencia o',
     $b$if exists (
    select 1 from privado.conteudo_escondido e join privado.denuncia_detalhe d on d.ocorrencia_id = v_d.id and d.conteudo = 'nome'
     where e.conteudo = 'nome' and e.referencia = coalesce(v_d.usuario_id, v_d.estabelecimento_id)
       and e.devolvido_em is null and e.decisao is null) then
    perform public.erro(409, 'nome_em_analise', 'falta nome-devolver ou nome-retirar no protocolo ' || (
      select e.original ->> 'ocorrencia_id' from privado.conteudo_escondido e
       where e.conteudo = 'nome' and e.referencia = coalesce(v_d.usuario_id, v_d.estabelecimento_id)
         and e.devolvido_em is null and e.decisao is null limit 1));
  end if;

  update public.ocorrencia o$b$)
    ,
    ('privado.verificar_saude()',
     E'\n  begin\n    perform privado.tocar();',
     E'\n  begin\n    v_alertas := v_alertas + privado.vigiar_nomes_em_analise();\n  exception when others then\n    raise warning ''conferência dos nomes em análise falhou (%)'', sqlstate;\n  end;\n  begin\n    perform privado.tocar();'),
    -- A contestação em análise vale também para o nome, que não se liga à denúncia pelo conteúdo escondido. Nunca em caso
    -- separado ou com criança, conferido pelo protocolo.
    ('privado.operacao_marcar_contestacao(uuid,text,text,uuid)',
     'where d.ocorrencia_id = v_id for no key update of e;',
     $b$where d.ocorrencia_id = v_id for no key update of e;
  if not found then
    select e.* into v_e from privado.conteudo_escondido e
     where e.conteudo = 'nome' and e.original ->> 'ocorrencia_id' = v_id::text
     order by e.escondido_em desc limit 1 for no key update;
    if found and v_acao = 'em_analise' and (privado.denuncia_separada(v_id)
         or exists (select 1 from privado.guarda_menor g where g.ocorrencia_id = v_id and g.marca in ('indicio', 'sem_indicio'))) then
      perform public.erro(409, 'caso_separado');
    end if;
  end if;$b$)
  ) x (funcao, antes, depois) loop
    if to_regprocedure(r.funcao) is null then
      raise exception 'nome_em_analise: falta a função %. Aplique antes a 20261225385200.', r.funcao;
    end if;
    v_def := pg_get_functiondef(r.funcao::regprocedure);
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'nome_em_analise: trecho esperado não encontrado uma vez em %', r.funcao;
    end if;
    execute replace(v_def, r.antes, r.depois);
  end loop;
end $ajustes$;
