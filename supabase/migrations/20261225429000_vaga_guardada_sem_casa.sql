-- A leitura da vaga guardada (20261225429000). A regra está no roteiro interno da equipe.
-- Vem depois de 20261225422000 e de 20261225424000, e vai ao servidor junto com elas.

set local lock_timeout = '5s';

-- ── 1. A resposta da equipe sobre a vaga ─────────────────────────────────────
create table privado.resposta_sobre_a_vaga (
  vaga_id        uuid        primary key references public.vaga (id) on delete cascade,
  sobre_o_endereco text      not null check (sobre_o_endereco in ('sim', 'nao', 'duvida')),
  sobre_quem_recebe   text        not null check (sobre_quem_recebe in ('sim', 'nao', 'duvida')),
  respondida_por uuid        not null references public.usuario (id),
  respondida_em  timestamptz not null
);
comment on table privado.resposta_sobre_a_vaga is 'Respostas da equipe sobre o endereço e o nome de quem recebe. A regra está no roteiro interno.';
alter table privado.resposta_sobre_a_vaga enable row level security;
revoke all on privado.resposta_sobre_a_vaga from public, anon, authenticated, service_role;

-- ── 2. A pergunta, num lugar só ──────────────────────────────────────────────
-- O texto de vaga classificada que ainda não saiu: na linha da vaga, guardado à parte ou no registro da retirada. Vale mesmo
-- depois de a guarda acabar, enquanto outra coisa o segurar.
create function privado.vaga_com_texto_a_sair(p_vaga uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1
      from (select o.ocorrencia_id as id from privado.vaga_ocultada o
             where o.vaga_id = p_vaga and (o.apagado_em is null or o.endereco_apagado_em is null)
            union all
            select t.ocorrencia_id from privado.texto_da_vaga_ocultado t where t.vaga_id = p_vaga and t.apagado_em is null
            union all
            select e.id from privado.conteudo_escondido e
             where e.conteudo = 'texto_vaga' and e.referencia = p_vaga and e.devolvido_em is null
               and not privado.conteudo_ja_apagado(e.id)) x
     where privado.classificado_como_crianca('texto_vaga', x.id)
        or exists (select 1 from privado.guarda_do_classificado g
                    where g.conteudo = 'texto_vaga' and g.alvo = x.id and g.desde is not null))
$$;

create function privado.vaga_com_dado_guardado(p_vaga uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.vaga_com_texto_a_sair(p_vaga)
      or privado.vaga_com_classificado_da_equipe(p_vaga)
      or exists (select 1 from privado.conteudo_escondido e
                  where e.conteudo = 'texto_vaga' and e.referencia = p_vaga
                    and privado.guarda_do_registro_vale('texto_vaga', e.id))
$$;

create function privado.vaga_guardada_sem_dono(p_vaga uuid)
returns boolean language plpgsql stable security definer set search_path to '' as $$
begin
  if not exists (
       select 1 from public.vaga v
        where v.id = p_vaga
          and (exists (select 1 from public.usuario u where u.id = v.publicado_por and u.estado = 'anonimizada')
               or not exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = v.estabelecimento_id))) then
    return false;
  end if;
  return privado.vaga_com_dado_guardado(p_vaga);
end $$;

-- A resposta só vale para a classificação que já existia quando foi dada.
create function privado.resposta_vale(p_vaga uuid, p_em timestamptz)
returns boolean language sql stable security definer set search_path to '' as $$
  select p_em >= coalesce(
           (select max(g.desde) from privado.guarda_do_classificado g
             where g.conteudo = 'texto_vaga'
               and g.alvo in (select o.ocorrencia_id from privado.vaga_ocultada o where o.vaga_id = p_vaga
                              union all select t.ocorrencia_id from privado.texto_da_vaga_ocultado t where t.vaga_id = p_vaga
                              union all select e.id from privado.conteudo_escondido e
                                         where e.conteudo = 'texto_vaga' and e.referencia = p_vaga)), p_em)
$$;
create function privado.duvida_na_vaga(p_vaga uuid, p_dado text)
returns boolean language sql stable security definer set search_path to '' as $$
  select not exists (
           select 1 from privado.resposta_sobre_a_vaga r
            where r.vaga_id = p_vaga and case p_dado when 'endereco' then r.sobre_o_endereco else r.sobre_quem_recebe end = 'nao'
              and privado.resposta_vale(p_vaga, r.respondida_em))
      or p_dado = 'endereco'
         and (exists (select 1 from privado.vaga_ocultada o where o.vaga_id = p_vaga and o.endereco_no_problema)
              or exists (select 1 from privado.conteudo_escondido e
                          where e.conteudo = 'texto_vaga' and e.referencia = p_vaga and e.endereco_no_problema))
$$;

-- O turno em que alguém ainda vai trabalhar: confirmado, sem saída registrada e dentro da janela dela.
create function privado.turno_por_terminar(p_posicao uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.posicao po join public.turno t on t.posicao_id = po.id
                  where po.id = p_posicao and po.estado = 'confirmada' and t.checkout_em is null
                    and po.fim_em + interval '60 minutes' >= privado.agora())
$$;

-- A linha da vaga como a pessoa a vê. Toda leitura que mostra a vaga passa por aqui.
create function privado.vaga_como_se_ve(p_vaga uuid, p_profissional uuid)
returns setof public.vaga language plpgsql stable security definer set search_path to '' as $$
declare
  c_marca   constant text := '[removido por exclusão de conta]';
  v         public.vaga%rowtype;
  v_inteira boolean;
  v_fez     boolean;
  v_vai     boolean;
begin
  select * into v from public.vaga g where g.id = p_vaga;
  if not found then
    return;
  end if;
  if not privado.vaga_guardada_sem_dono(p_vaga) then
    return next v;
    return;
  end if;
  v_inteira := exists (select 1 from privado.vaga_ocultada o where o.vaga_id = p_vaga);
  v_fez := exists (select 1 from public.posicao po join public.turno t on t.posicao_id = po.id
                    where po.vaga_id = p_vaga and po.profissional_id = p_profissional and t.verificacao = 'verificado'
                      and not privado.turno_cancelado_antes_do_inicio(po.id));
  v_vai := exists (select 1 from public.posicao po
                    where po.vaga_id = p_vaga and po.profissional_id = p_profissional and privado.turno_por_terminar(po.id));
  if privado.duvida_na_vaga(p_vaga, 'endereco') or v_inteira and not (v_fez or v_vai) then
    v.local         := c_marca;
    v.ponto         := privado.ponto_expurgado();
    v.ponto_publico := privado.ponto_expurgado();
  end if;
  if v_inteira then
    v.traje       := null;
    v.observacoes := null;
    if not v_vai or privado.duvida_na_vaga(p_vaga, 'nome') then
      v.responsavel_local := c_marca;
    end if;
  end if;
  return next v;
end $$;

create function privado.endereco_fora_da_tela(p_vaga uuid, p_usuario uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.vaga_guardada_sem_dono(p_vaga)
     and exists (select 1 from privado.vaga_como_se_ve(p_vaga, (select pr.id from public.profissional pr where pr.usuario_id = p_usuario)) w
                  where w.local = '[removido por exclusão de conta]')
$$;

-- ── A chegada, o código e a saída ────────────────────────────────────────────
alter table privado.checkin_codigo add column chegada_sem_medida boolean not null default false;

create function privado.turno_sem_medida(p_turno uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce((select privado.endereco_fora_da_tela(po.vaga_id, privado.usuario_do_profissional(po.profissional_id))
                     from public.turno t join public.posicao po on po.id = t.posicao_id
                    where t.id = p_turno), false)
$$;
-- A marca gravada na chegada. É o único leitor novo do estado do código.
create function privado.chegada_aceita_sem_medida(p_turno uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.checkin_codigo c where c.turno_id = p_turno and c.chegada_sem_medida)
$$;
-- O prazo da chegada, pelo relógio do servidor.
create function privado.chegada_recente(p_recebido timestamptz)
returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce(privado.agora() - p_recebido
                  <= make_interval(secs => coalesce((select r.validade_proximidade_s from privado.regra_checkin_codigo r), 900)), false)
$$;

-- ── 3. A resposta e o aviso a quem opera ─────────────────────────────────────
-- Quem responde pela vaga, por qualquer comando, não tem relação com ela.
create function privado.exigir_sem_relacao_com_a_vaga(p_vaga uuid, p_operador uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  if privado.relacao_com_a_vaga(p_vaga, p_operador)
     -- Quem publicou a vaga ou criou uma chamada dela também, mesmo já fora da casa.
     or exists (select 1 from public.vaga v where v.id = p_vaga and v.publicado_por = p_operador)
     or exists (select 1 from public.chamada c where c.vaga_id = p_vaga and c.criada_por = p_operador)
     or exists (select 1 from public.profissional pr
                 where pr.usuario_id = p_operador
                   and (exists (select 1 from public.posicao po where po.vaga_id = p_vaga and po.profissional_id = pr.id)
                        or exists (select 1 from public.candidatura c join public.posicao po on po.id = c.posicao_id
                                    where po.vaga_id = p_vaga and c.profissional_id = pr.id)
                        or exists (select 1 from public.chamada c where c.vaga_id = p_vaga and c.profissional_id = pr.id))) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
end $$;

create function privado.operacao_responder_sobre_a_vaga(p_vaga uuid, p_endereco text, p_nome text, p_operador uuid)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_vaga public.vaga%rowtype;
  v_oc   uuid;
begin
  select * into v_vaga from public.vaga v where v.id = p_vaga for no key update;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'vaga_id');
  end if;
  perform privado.operacao_exigir_operador(p_operador, v_vaga.publicado_por);
  perform privado.exigir_sem_relacao_com_a_vaga(p_vaga, p_operador);
  if p_endereco is null or p_endereco not in ('sim', 'nao', 'duvida') then
    perform public.erro(422, 'campo_invalido', 'endereco');
  end if;
  if p_nome is null or p_nome not in ('sim', 'nao', 'duvida') then
    perform public.erro(422, 'campo_invalido', 'nome');
  end if;
  if not privado.vaga_com_dado_guardado(p_vaga) then
    perform public.erro(422, 'campo_invalido', 'vaga_id');
  end if;
  insert into privado.resposta_sobre_a_vaga (vaga_id, sobre_o_endereco, sobre_quem_recebe, respondida_por, respondida_em)
  values (p_vaga, p_endereco, p_nome, p_operador, privado.agora())
  on conflict on constraint resposta_sobre_a_vaga_pkey do update
    set sobre_o_endereco = excluded.sobre_o_endereco, sobre_quem_recebe = excluded.sobre_quem_recebe, respondida_por = excluded.respondida_por, respondida_em = excluded.respondida_em;
  insert into public.ocorrencia (tipo, usuario_id, estabelecimento_id, autor_id, motivo, criada_em, resolvido_em, resultado)
  values ('suporte', v_vaga.publicado_por, v_vaga.estabelecimento_id, p_operador,
          'Resposta sobre a vaga ' || p_vaga || ': endereço ' || p_endereco || ', nome ' || p_nome,
          privado.agora(), privado.agora(), 'Registro interno da Equipe Frila.')
  returning id into v_oc;
  return jsonb_build_object('vaga_id', p_vaga, 'endereco', p_endereco, 'nome', p_nome, 'ocorrencia_id', v_oc);
end $$;

-- O que ainda espera resposta, para os comandos de classificar mostrarem.
create function privado.vagas_sem_resposta()
returns setof text language sql stable security definer set search_path to '' as $$
  select 'Falta responder sobre a vaga ' || v.id || ': ./scripts/moderar.sh <banco> responder-vaga ' || v.id
         || ' <operador> <endereço> <nome de quem recebe>, cada um sim, nao ou duvida. Veja o roteiro interno.'
    from public.vaga v
   where v.id in (select o.vaga_id from privado.vaga_ocultada o
                  union select t.vaga_id from privado.texto_da_vaga_ocultado t
                  union select e.referencia from privado.conteudo_escondido e where e.conteudo = 'texto_vaga')
     and privado.vaga_com_dado_guardado(v.id)
     and not exists (select 1 from privado.resposta_sobre_a_vaga r
                      where r.vaga_id = v.id and privado.resposta_vale(v.id, r.respondida_em))
   order by v.id
$$;

create function privado.vigiar_turno_a_resolver()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  r        record;
  v_codigo text;
  v_n      integer := 0;
begin
  for r in
    select v.id from public.vaga v
     where v.id in (select o.vaga_id from privado.vaga_ocultada o union select t.vaga_id from privado.texto_da_vaga_ocultado t)
       and exists (select 1 from public.posicao po where po.vaga_id = v.id and privado.turno_por_terminar(po.id))
       and privado.vaga_guardada_sem_dono(v.id)
       and (privado.duvida_na_vaga(v.id, 'endereco')
            or exists (select 1 from privado.vaga_ocultada o where o.vaga_id = v.id) and privado.duvida_na_vaga(v.id, 'nome'))
  loop
    v_codigo := 'turno_com_dado_a_resolver_' || left(replace(r.id::text, '-', ''), 8);
    continue when exists (select 1 from privado.alerta_emitido a
                           where a.codigo = v_codigo and a.ultimo_em > privado.agora() - interval '24 hours');
    if privado.emitir_alerta(v_codigo, 1) then
      v_n := v_n + 1;
    end if;
  end loop;
  return v_n;
end $$;

-- ── 4. As leituras ───────────────────────────────────────────────────────────
do $leituras$
declare
  r        record;
  v_funcao text;
  v_def    text;
begin
  for r in select * from (values
    ('public.detalhe_vaga',
     $a$select * into v from public.vaga g where g.id = detalhe_vaga.vaga_id;$a$,
     $b$select * into v from privado.vaga_como_se_ve(detalhe_vaga.vaga_id, privado.meu_profissional_id());$b$, 1),
    ('public.detalhe_chamada',
     $a$select * into v_v from public.vaga where id = v_c.vaga_id;$a$,
     $b$select * into v_v from privado.vaga_como_se_ve(v_c.vaga_id, privado.meu_profissional_id());$b$, 1),
    ('public.responder_chamada',
     $a$join public.vaga g on g.id = pos.vaga_id$a$,
     $b$cross join lateral privado.vaga_como_se_ve(pos.vaga_id, v_prof) g$b$, 2),
    ('privado.turno_em_json',
     $a$join public.vaga v    on v.id = p.vaga_id$a$,
     $b$cross join lateral privado.vaga_como_se_ve(p.vaga_id, (select pr.id from public.profissional pr where pr.usuario_id = autor)) v$b$, 1),
    ('privado.candidatura_em_json',
     $a$join public.vaga v    on v.id = x.vaga_id$a$,
     $b$cross join lateral privado.vaga_como_se_ve(x.vaga_id, c.profissional_id) v$b$, 1),
    ('privado.enderecos_do_arquivo',
     $a$where g.local is not null and r.sem_decisao and not r.no_problema$a$,
     $b$where g.local is not null and r.sem_decisao and not r.no_problema and not privado.endereco_fora_da_tela(g.vaga_id, p_usuario)$b$, 1),
    ('public.painel_estabelecimento',
     E'\'local\',                 v.local,',
     E'\'local\',                 (select w.local from privado.vaga_como_se_ve(v.id, null) w),', 1),
    ('public.publicar_a_partir_da_chamada',
     $a$select * into v_orig from public.vaga where id = publicar_a_partir_da_chamada.vaga_id;$a$,
     $b$select * into v_orig from privado.vaga_como_se_ve(publicar_a_partir_da_chamada.vaga_id, null);$b$, 1),
    ('public.publicar_a_partir_da_chamada',
     $a$select * into v_orig from public.vaga where id = publicar_a_partir_da_chamada.vaga_id for update;$a$,
     $b$select * into v_orig from public.vaga where id = publicar_a_partir_da_chamada.vaga_id for update;
  select * into v_orig from privado.vaga_como_se_ve(v_orig.id, null);$b$, 1),
    ('public.republicar_vaga',
     $a$if privado.vaga_oculta(v_origem.id) then$a$,
     $b$if privado.vaga_oculta(v_origem.id) or privado.vaga_guardada_sem_dono(v_origem.id) then$b$, 1),
    ('public.republicar_posicoes_restantes',
     $a$if privado.vaga_oculta(v_origem.id) then$a$,
     $b$if privado.vaga_oculta(v_origem.id) or privado.vaga_guardada_sem_dono(v_origem.id) then$b$, 1),
    ('privado.vaga_na_lista',
     $a$and not privado.bloqueado_com_estabelecimento(uid, v.estabelecimento_id)$a$,
     $b$and not privado.bloqueado_com_estabelecimento(uid, v.estabelecimento_id)
     and not privado.endereco_fora_da_tela(v.id, uid)$b$, 1),
    ('privado.elegiveis',
     $a$v_inicio_sp := (v.inicio_em at time zone 'America/Sao_Paulo');$a$,
     $b$-- Sem endereço na tela, o raio não se aplica: fica só quem não depende dele. Uma leitura por chamada.
  if privado.vaga_guardada_sem_dono(v.id) and privado.duvida_na_vaga(v.id, 'endereco') then
    v_raio_m := null;
  end if;
  v_inicio_sp := (v.inicio_em at time zone 'America/Sao_Paulo');$b$, 1),
    ('public.publicar_a_partir_da_chamada',
     $a$if v_orig.origem <> 'chamada_direta' then$a$,
     $b$if privado.vaga_guardada_sem_dono(v_orig.id) then
    perform public.erro(409, 'vaga_encerrada');
  end if;
  if v_orig.origem <> 'chamada_direta' then$b$, 1),
    ('privado.operacao_marcar_endereco_da_vaga',
     $a$perform privado.operacao_exigir_operador(v_op, v_vaga.publicado_por);$a$,
     $b$perform privado.operacao_exigir_operador(v_op, v_vaga.publicado_por);
  perform privado.exigir_sem_relacao_com_a_vaga(v_id, v_op);$b$, 1),
    ('privado.operacao_marcar_endereco_da_vaga',
     $a$update privado.vaga_ocultada x set endereco_no_problema = v_sim where x.vaga_id = v_id;$a$,
     $b$update privado.vaga_ocultada x set endereco_no_problema = v_sim where x.vaga_id = v_id;
  insert into privado.resposta_sobre_a_vaga (vaga_id, sobre_o_endereco, sobre_quem_recebe, respondida_por, respondida_em)
  values (v_id, case when v_sim then 'sim' else 'nao' end, 'duvida', v_op, privado.agora())
  on conflict on constraint resposta_sobre_a_vaga_pkey do update
    set sobre_o_endereco = excluded.sobre_o_endereco, respondida_por = excluded.respondida_por, respondida_em = excluded.respondida_em,
        sobre_quem_recebe = case when privado.resposta_vale(v_id, resposta_sobre_a_vaga.respondida_em)
                                 then resposta_sobre_a_vaga.sobre_quem_recebe else 'duvida' end;$b$, 1),
    ('public.fazer_checkin',
     $a$v_mantem       boolean := false;$a$,
     $b$v_mantem       boolean := false;
  v_sem_medida   boolean;$b$, 1),
    ('public.fazer_checkin',
     $a$v_ja_registrou := (v_t.checkin_em is not null);$a$,
     $b$v_sem_medida := privado.turno_sem_medida(v_t.id);
  if v_sem_medida then
    distancia_m := null;
  end if;

  v_ja_registrou := (v_t.checkin_em is not null);$b$, 1),
    ('public.fazer_checkin',
     $a$v_mantem  := privado.chegada_vale(v_t.checkin_distancia_m, v_t.checkin_recebido_em)
                 and not privado.chegada_vale(fazer_checkin.distancia_m, v_agora);$a$,
     $b$v_mantem  := not v_sem_medida
                 and (privado.chegada_vale(v_t.checkin_distancia_m, v_t.checkin_recebido_em)
                      or privado.chegada_aceita_sem_medida(v_t.id) and privado.chegada_recente(v_t.checkin_recebido_em))
                 and not privado.chegada_vale(fazer_checkin.distancia_m, v_agora);$b$, 1),
    ('public.fazer_checkin',
     $a$insert into privado.checkin_codigo (turno_id, codigo_exigido) values (v_t.id, true)
      on conflict (turno_id) do update set codigo_exigido = true;$a$,
     $b$insert into privado.checkin_codigo (turno_id, codigo_exigido, chegada_sem_medida) values (v_t.id, true, v_sem_medida)
      on conflict (turno_id) do update set codigo_exigido = true,
        chegada_sem_medida = case when v_mantem then checkin_codigo.chegada_sem_medida else excluded.chegada_sem_medida end;$b$, 1),
    ('public.gerar_codigo_checkin',
     $a$or v_t.checkin_distancia_m is null
     or v_t.checkin_distancia_m > v_raio_prox$a$,
     $b$or not (privado.turno_sem_medida(v_t.id) or privado.chegada_aceita_sem_medida(v_t.id))
        and (v_t.checkin_distancia_m is null or v_t.checkin_distancia_m > v_raio_prox)$b$, 1),
    ('public.validar_codigo_checkin',
     $a$v_raio          integer;$a$,
     $b$v_raio          integer;
  v_sem_medida    boolean;$b$, 1),
    ('public.validar_codigo_checkin',
     $a$v_em_vigor := v_c.codigo is not null and v_c.expira_em > v_agora;$a$,
     $b$v_sem_medida := privado.turno_sem_medida(v_t.id);
  if v_sem_medida then
    distancia_m := null;
    if not privado.chegada_recente(v_t.checkin_recebido_em) then
      perform public.erro(409, 'checkin_pendente');
    end if;
  end if;

  v_em_vigor := v_c.codigo is not null and v_c.expira_em > v_agora;$b$, 1),
    ('public.validar_codigo_checkin',
     $a$if validar_codigo_checkin.distancia_m is null or validar_codigo_checkin.distancia_m > v_raio then$a$,
     $b$if not v_sem_medida and (validar_codigo_checkin.distancia_m is null or validar_codigo_checkin.distancia_m > v_raio) then$b$, 1),
    ('privado.resposta_do_checkin',
     $a$and p_turno.checkin_distancia_m is not null
                                and p_turno.checkin_distancia_m <= coalesce((select r.raio_proximidade_m from privado.regra_checkin_codigo r), 50)$a$,
     $b$and (privado.turno_sem_medida(p_turno.id) or privado.chegada_aceita_sem_medida(p_turno.id)
                                     or p_turno.checkin_distancia_m is not null
                                        and p_turno.checkin_distancia_m <= coalesce((select r.raio_proximidade_m from privado.regra_checkin_codigo r), 50))$b$, 1),
    ('public.fazer_checkout',
     $a$update public.turno t
     set checkout_em$a$,
     $b$if privado.turno_sem_medida(v_t.id) then
    distancia_m := null;
  end if;

  update public.turno t
     set checkout_em$b$, 1),
    ('privado.vigiar_guarda_do_classificado',
     'return v_total;',
     E'v_total := v_total + privado.vigiar_turno_a_resolver();\n  return v_total;', 1)
  ) x (funcao, antes, depois, vezes) loop
    -- Os trechos de uma função vêm juntos, e ela é recriada uma vez, já inteira.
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

-- ── Três acertos nos comandos da equipe ──────────────────────────────────────
do $equipe$
declare
  v_def   text := pg_get_functiondef('privado.operacao_encerrar_repetido'::regproc::oid);
  c_antes constant text := $a$  perform privado.travar_o_caso(v_caso);
  perform privado.travar_o_caso(v_id);$a$;
begin
  if (length(v_def) - length(replace(v_def, c_antes, ''))) <> length(c_antes) then
    raise exception 'vaga_guardada: o trecho esperado não está como se esperava em operacao_encerrar_repetido';
  end if;
  execute replace(v_def, c_antes, $b$  -- Conteúdo que de certo não é o mesmo se recusa antes de travar; os dois casos se travam em ordem de id.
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
  perform privado.travar_o_caso(greatest(v_id, v_caso));$b$);
end $equipe$;

-- Quem vai registrar a comunicação é avisado, antes, de que o indício do caso foi baixado. A conferência vem primeiro.
create function privado.ver_baixa_do_indicio(p_ocorrencia uuid, p_operador uuid)
returns text language plpgsql security definer set search_path to '' as $$
declare
  v_g privado.guarda_menor%rowtype;
begin
  perform privado.exigir_equipe_sem_relacao(p_operador, p_ocorrencia);
  select * into v_g from privado.guarda_menor g where g.ocorrencia_id = p_ocorrencia;
  if v_g.marca <> 'indicio' and v_g.historico @> '[{"marca": "indicio"}]'::jsonb then
    return 'O indício deste caso foi baixado em ' || to_char(v_g.marcado_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI')
        || ' (marca atual: ' || v_g.marca || '). Registrar a comunicação volta a marca a "há indício" e separa o caso de novo.';
  end if;
  return null;
end $$;
revoke all on function privado.ver_baixa_do_indicio(uuid, uuid) from public, anon, authenticated;

-- ── 5. A leitura pela tabela ─────────────────────────────────────────────────
drop policy vaga_leitura on public.vaga;
create policy vaga_leitura on public.vaga for select to authenticated
  using (
    privado.mesma_populacao(publicado_por)
    and (
      privado.eh_membro(estabelecimento_id)
      or ((select privado.perfil_da_conta()) = 'profissional'
          and privado.tenho_turno_confirmado_na_vaga(id))
    )
    and not privado.vaga_guardada_sem_dono(id)
  );
drop policy evento_leitura on public.evento;
create policy evento_leitura on public.evento for select to authenticated
  using (
    privado.eh_membro(estabelecimento_id)
    and not exists (select 1 from unnest(vagas) x (id) where privado.vaga_guardada_sem_dono(x.id))
  );

revoke all on function privado.resposta_vale(uuid, timestamptz), privado.exigir_sem_relacao_com_a_vaga(uuid, uuid),
  privado.turno_sem_medida(uuid), privado.chegada_aceita_sem_medida(uuid), privado.chegada_recente(timestamptz)
  from public, anon, authenticated;
revoke all on function
  privado.vaga_com_texto_a_sair(uuid), privado.vaga_com_dado_guardado(uuid), privado.vaga_guardada_sem_dono(uuid), privado.duvida_na_vaga(uuid, text),
  privado.vaga_como_se_ve(uuid, uuid), privado.endereco_fora_da_tela(uuid, uuid), privado.turno_por_terminar(uuid),
  privado.operacao_responder_sobre_a_vaga(uuid, text, text, uuid), privado.vagas_sem_resposta(), privado.vigiar_turno_a_resolver()
  from public, anon, authenticated;
-- A política roda com o direito de quem lê.
grant execute on function privado.vaga_guardada_sem_dono(uuid) to authenticated, service_role;
grant execute on function privado.operacao_responder_sobre_a_vaga(uuid, text, text, uuid), privado.vagas_sem_resposta() to service_role;
