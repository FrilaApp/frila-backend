-- Volta de 20261225429000_vaga_guardada_sem_casa.sql. Rodar numa transação: psql -X -1 -v ON_ERROR_STOP=1 -f.
-- As respostas se perdem; o registro delas fica. Depois, apague a linha da migração em supabase_migrations.schema_migrations.
set local lock_timeout = '5s';

-- A confirmação de presença (20261225435000) e o prazo da resposta (20261225436000) usam o que esta volta tira.
do $ordem$
begin
  if to_regprocedure('privado.operacao_confirmar_presenca(uuid,text,uuid)') is not null then
    raise exception 'voltar vaga guardada: rode antes supabase/operacao/voltar-confirmar-presenca.sql.';
  end if;
  if to_regprocedure('privado.apagar_respostas_sobre_a_vaga_vencidas()') is not null then
    raise exception 'voltar vaga guardada: rode antes supabase/operacao/voltar-prazo-da-resposta.sql.';
  end if;
end $ordem$;

drop policy vaga_leitura on public.vaga;
create policy vaga_leitura on public.vaga for select to authenticated
  using (
    privado.mesma_populacao(publicado_por)
    and (
      privado.eh_membro(estabelecimento_id)
      or ((select privado.perfil_da_conta()) = 'profissional'
          and privado.tenho_turno_confirmado_na_vaga(id))
    )
  );
drop policy evento_leitura on public.evento;
create policy evento_leitura on public.evento for select to authenticated
  using (privado.eh_membro(estabelecimento_id));

do $equipe$
declare
  v_def   text := pg_get_functiondef('privado.operacao_encerrar_repetido'::regproc::oid);
  c_antes constant text := $b$  -- Conteúdo que de certo não é o mesmo se recusa antes de travar; os dois casos se travam em ordem de id.
  if v_caso <> v_id and not privado.caso_olhado(v_id) and exists (
       select 1 from privado.denuncia_detalhe r, privado.denuncia_detalhe k, public.ocorrencia o, public.ocorrencia c
        where r.ocorrencia_id = v_id and k.ocorrencia_id = v_caso and o.id = v_id and c.id = v_caso
          and not coalesce(r.escondido_id = k.escondido_id
                or r.escondido_id is null and r.conteudo = k.conteudo and r.vaga_id is not distinct from k.vaga_id
                   and o.usuario_id is not distinct from c.usuario_id
                   and o.estabelecimento_id is not distinct from c.estabelecimento_id, false)) then
    perform public.erro(409, 'conteudo_diferente', 'caso_id');
  end if;
  perform privado.travar_o_caso(least(v_id, v_caso));
  perform privado.travar_o_caso(greatest(v_id, v_caso));$b$;
begin
  if (length(v_def) - length(replace(v_def, c_antes, ''))) <> length(c_antes) then
    raise exception 'voltar vaga guardada: o trecho esperado não está como se esperava em operacao_encerrar_repetido';
  end if;
  execute replace(v_def, c_antes, $a$  perform privado.travar_o_caso(v_caso);
  perform privado.travar_o_caso(v_id);$a$);
end $equipe$;
drop function privado.ver_baixa_do_indicio(uuid, uuid);

do $leituras$
declare
  r        record;
  v_funcao text;
  v_def    text;
begin
  for r in select * from (values
    ('public.detalhe_vaga',
     $b$select * into v from privado.vaga_como_se_ve(detalhe_vaga.vaga_id, privado.meu_profissional_id());$b$,
     $a$select * into v from public.vaga g where g.id = detalhe_vaga.vaga_id;$a$, 1),
    ('public.detalhe_chamada',
     $b$select * into v_v from privado.vaga_como_se_ve(v_c.vaga_id, privado.meu_profissional_id());$b$,
     $a$select * into v_v from public.vaga where id = v_c.vaga_id;$a$, 1),
    ('public.responder_chamada',
     $b$cross join lateral privado.vaga_como_se_ve(pos.vaga_id, v_prof) g$b$,
     $a$join public.vaga g on g.id = pos.vaga_id$a$, 2),
    ('privado.turno_em_json',
     $b$cross join lateral privado.vaga_como_se_ve(p.vaga_id, (select pr.id from public.profissional pr where pr.usuario_id = autor)) v$b$,
     $a$join public.vaga v    on v.id = p.vaga_id$a$, 1),
    ('privado.candidatura_em_json',
     $b$cross join lateral privado.vaga_como_se_ve(x.vaga_id, c.profissional_id) v$b$,
     $a$join public.vaga v    on v.id = x.vaga_id$a$, 1),
    ('privado.enderecos_do_arquivo',
     $b$where g.local is not null and r.sem_decisao and not r.no_problema and not privado.endereco_fora_da_tela(g.vaga_id, p_usuario)$b$,
     $a$where g.local is not null and r.sem_decisao and not r.no_problema$a$, 1),
    ('public.painel_estabelecimento',
     E'\'local\',                 (select w.local from privado.vaga_como_se_ve(v.id, null) w),',
     E'\'local\',                 v.local,', 1),
    ('public.publicar_a_partir_da_chamada',
     $b$select * into v_orig from privado.vaga_como_se_ve(publicar_a_partir_da_chamada.vaga_id, null);$b$,
     $a$select * into v_orig from public.vaga where id = publicar_a_partir_da_chamada.vaga_id;$a$, 1),
    ('public.publicar_a_partir_da_chamada',
     $b$select * into v_orig from public.vaga where id = publicar_a_partir_da_chamada.vaga_id for update;
  select * into v_orig from privado.vaga_como_se_ve(v_orig.id, null);$b$,
     $a$select * into v_orig from public.vaga where id = publicar_a_partir_da_chamada.vaga_id for update;$a$, 1),
    ('public.republicar_vaga',
     $b$if privado.vaga_oculta(v_origem.id) or privado.vaga_guardada_sem_dono(v_origem.id) then$b$,
     $a$if privado.vaga_oculta(v_origem.id) then$a$, 1),
    ('public.republicar_posicoes_restantes',
     $b$if privado.vaga_oculta(v_origem.id) or privado.vaga_guardada_sem_dono(v_origem.id) then$b$,
     $a$if privado.vaga_oculta(v_origem.id) then$a$, 1),
    ('privado.vaga_na_lista',
     $b$and not privado.bloqueado_com_estabelecimento(uid, v.estabelecimento_id)
     and not privado.endereco_fora_da_tela(v.id, uid)$b$,
     $a$and not privado.bloqueado_com_estabelecimento(uid, v.estabelecimento_id)$a$, 1),
    ('privado.elegiveis',
     $a$-- Sem endereço na tela, o raio não se aplica: fica só quem não depende dele. Uma leitura por chamada.
  if privado.vaga_guardada_sem_dono(v.id) and privado.duvida_na_vaga(v.id, 'endereco') then
    v_raio_m := null;
  end if;
  v_inicio_sp := (v.inicio_em at time zone 'America/Sao_Paulo');$a$,
     $b$v_inicio_sp := (v.inicio_em at time zone 'America/Sao_Paulo');$b$, 1),
    ('public.publicar_a_partir_da_chamada',
     $b$if privado.vaga_guardada_sem_dono(v_orig.id) then
    perform public.erro(409, 'vaga_encerrada');
  end if;
  if v_orig.origem <> 'chamada_direta' then$b$,
     $a$if v_orig.origem <> 'chamada_direta' then$a$, 1),
    ('privado.operacao_marcar_endereco_da_vaga',
     $b$perform privado.operacao_exigir_operador(v_op, v_vaga.publicado_por);
  perform privado.exigir_sem_relacao_com_a_vaga(v_id, v_op);$b$,
     $a$perform privado.operacao_exigir_operador(v_op, v_vaga.publicado_por);$a$, 1),
    ('privado.operacao_marcar_endereco_da_vaga',
     $b$update privado.vaga_ocultada x set endereco_no_problema = v_sim where x.vaga_id = v_id;
  insert into privado.resposta_sobre_a_vaga (vaga_id, sobre_o_endereco, sobre_quem_recebe, respondida_por, respondida_em)
  values (v_id, case when v_sim then 'sim' else 'nao' end, 'duvida', v_op, privado.agora())
  on conflict on constraint resposta_sobre_a_vaga_pkey do update
    set sobre_o_endereco = excluded.sobre_o_endereco, respondida_por = excluded.respondida_por, respondida_em = excluded.respondida_em,
        sobre_quem_recebe = case when privado.resposta_vale(v_id, resposta_sobre_a_vaga.respondida_em)
                                 then resposta_sobre_a_vaga.sobre_quem_recebe else 'duvida' end;$b$,
     $a$update privado.vaga_ocultada x set endereco_no_problema = v_sim where x.vaga_id = v_id;$a$, 1),
    ('public.fazer_checkin',
     $b$v_mantem       boolean := false;
  v_sem_medida   boolean;$b$,
     $a$v_mantem       boolean := false;$a$, 1),
    ('public.fazer_checkin',
     $b$v_sem_medida := privado.turno_sem_medida(v_t.id);
  if v_sem_medida then
    distancia_m := null;
  end if;

  v_ja_registrou := (v_t.checkin_em is not null);$b$,
     $a$v_ja_registrou := (v_t.checkin_em is not null);$a$, 1),
    ('public.fazer_checkin',
     $b$v_mantem  := not v_sem_medida
                 and (privado.chegada_vale(v_t.checkin_distancia_m, v_t.checkin_recebido_em)
                      or privado.chegada_aceita_sem_medida(v_t.id) and privado.chegada_recente(v_t.checkin_recebido_em))
                 and not privado.chegada_vale(fazer_checkin.distancia_m, v_agora);$b$,
     $a$v_mantem  := privado.chegada_vale(v_t.checkin_distancia_m, v_t.checkin_recebido_em)
                 and not privado.chegada_vale(fazer_checkin.distancia_m, v_agora);$a$, 1),
    ('public.fazer_checkin',
     $b$insert into privado.checkin_codigo (turno_id, codigo_exigido, chegada_sem_medida) values (v_t.id, true, v_sem_medida)
      on conflict (turno_id) do update set codigo_exigido = true,
        chegada_sem_medida = case when v_mantem then checkin_codigo.chegada_sem_medida else excluded.chegada_sem_medida end;$b$,
     $a$insert into privado.checkin_codigo (turno_id, codigo_exigido) values (v_t.id, true)
      on conflict (turno_id) do update set codigo_exigido = true;$a$, 1),
    ('public.gerar_codigo_checkin',
     $b$or not (privado.turno_sem_medida(v_t.id) or privado.chegada_aceita_sem_medida(v_t.id))
        and (v_t.checkin_distancia_m is null or v_t.checkin_distancia_m > v_raio_prox)$b$,
     $a$or v_t.checkin_distancia_m is null
     or v_t.checkin_distancia_m > v_raio_prox$a$, 1),
    ('public.validar_codigo_checkin',
     $b$v_raio          integer;
  v_sem_medida    boolean;$b$,
     $a$v_raio          integer;$a$, 1),
    ('public.validar_codigo_checkin',
     $b$v_sem_medida := privado.turno_sem_medida(v_t.id);
  if v_sem_medida then
    distancia_m := null;
    if not privado.chegada_recente(v_t.checkin_recebido_em) then
      perform public.erro(409, 'checkin_pendente');
    end if;
  end if;

  v_em_vigor := v_c.codigo is not null and v_c.expira_em > v_agora;$b$,
     $a$v_em_vigor := v_c.codigo is not null and v_c.expira_em > v_agora;$a$, 1),
    ('public.validar_codigo_checkin',
     $b$if not v_sem_medida and (validar_codigo_checkin.distancia_m is null or validar_codigo_checkin.distancia_m > v_raio) then$b$,
     $a$if validar_codigo_checkin.distancia_m is null or validar_codigo_checkin.distancia_m > v_raio then$a$, 1),
    ('privado.resposta_do_checkin',
     $b$and (privado.turno_sem_medida(p_turno.id) or privado.chegada_aceita_sem_medida(p_turno.id)
                                     or p_turno.checkin_distancia_m is not null
                                        and p_turno.checkin_distancia_m <= coalesce((select r.raio_proximidade_m from privado.regra_checkin_codigo r), 50))$b$,
     $a$and p_turno.checkin_distancia_m is not null
                                and p_turno.checkin_distancia_m <= coalesce((select r.raio_proximidade_m from privado.regra_checkin_codigo r), 50)$a$, 1),
    ('public.fazer_checkout',
     $b$if privado.turno_sem_medida(v_t.id) then
    distancia_m := null;
  end if;

  update public.turno t
     set checkout_em$b$,
     $a$update public.turno t
     set checkout_em$a$, 1),
    ('privado.vigiar_guarda_do_classificado',
     E'v_total := v_total + privado.vigiar_turno_a_resolver();\n  return v_total;',
     'return v_total;', 1)
  ) x (funcao, antes, depois, vezes) loop
    -- Como na ida: a função é recriada uma vez, já inteira.
    if r.funcao is distinct from v_funcao then
      if v_funcao is not null then
        execute v_def;
      end if;
      v_funcao := r.funcao;
      v_def := pg_get_functiondef(r.funcao::regproc::oid);
    end if;
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) * r.vezes then
      raise exception 'vaga_guardada: o trecho esperado não está como se esperava em %', r.funcao;
    end if;
    v_def := replace(v_def, r.antes, r.depois);
  end loop;
  execute v_def;
end $leituras$;

drop function privado.endereco_fora_da_tela(uuid, uuid), privado.vaga_como_se_ve(uuid, uuid), privado.turno_por_terminar(uuid), privado.vigiar_turno_a_resolver(),
  privado.vagas_sem_resposta(), privado.operacao_responder_sobre_a_vaga(uuid, text, text, uuid), privado.duvida_na_vaga(uuid, text),
  privado.vaga_guardada_sem_dono(uuid), privado.vaga_com_dado_guardado(uuid), privado.vaga_com_texto_a_sair(uuid),
  privado.resposta_vale(uuid, timestamptz), privado.exigir_sem_relacao_com_a_vaga(uuid, uuid),
  privado.turno_sem_medida(uuid), privado.chegada_aceita_sem_medida(uuid), privado.chegada_recente(timestamptz);
alter table privado.checkin_codigo drop column chegada_sem_medida;
drop table privado.resposta_sobre_a_vaga;
