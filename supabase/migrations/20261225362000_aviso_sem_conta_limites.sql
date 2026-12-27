-- Aviso de quem não tem conta: quando o servidor não esconde sozinho, e como a equipe é avisada. Só vale para o aviso sem conta:
-- a denúncia de quem tem conta segue como estava.
--
--   * "O mesmo conteúdo" é uma coisa só, dita por privado.identidade_da_peca: o tipo da peça, o dono e a impressão do texto ou da
--     foto NAQUELA versão. "Está no ar agora" é privado.aviso_no_ar. Limite, decisão de manter, exceções e alerta usam as duas.
--   * Há limite diário (24 horas corridas) do que sai do ar sozinho, por origem e no total, com o total de cada motivo à parte.
--     Conta conteúdo escondido. Os valores ficam numa linha de privado.aviso_sem_conta_limite, gravada na operação; sem ela, nada
--     sai sozinho.
--   * Sem a origem assinada, nada sai sozinho.
--   * Depois de uma pessoa manter, o mesmo conteúdo não sai sozinho, com duas exceções, cada uma uma vez por conteúdo: a imagem
--     íntima avisada por quem é a vítima ou a representa, e a criança ou o adolescente quando a idade nunca foi examinada. Quem já
--     tinha avisado como vítima antes está contestando: quem decide é uma pessoa.
--   * O aviso entra sempre, com o mesmo recibo e o mesmo prazo, e a resposta não diz nada disto. Trava que demora não o perde.
--   * E-mails e alertas próprios têm teto por hora; a vítima com o conteúdo no ar tem teto seu, maior. O que passa se junta num
--     alerta só, e o da vítima sai na hora.

select set_config('lock_timeout', '2s', true);

-- ── 1. O que se guarda ────────────────────────────────────────────────────────

create table privado.aviso_sem_conta_limite (
  unica                boolean primary key default true constraint aviso_sem_conta_limite_unica check (unica),
  por_origem           integer not null constraint aviso_limite_por_origem check (por_origem >= 0),
  total_intimo         integer not null constraint aviso_limite_total_intimo check (total_intimo >= 0),
  total_violencia      integer not null constraint aviso_limite_total_violencia check (total_violencia >= 0),
  sem_origem_seguidos  integer not null constraint aviso_limite_sem_origem check (sem_origem_seguidos >= 1),
  proprios_por_hora    integer not null constraint aviso_limite_proprios check (proprios_por_hora >= 0),
  vitimas_por_hora     integer not null constraint aviso_limite_vitimas_hora check (vitimas_por_hora >= 0),
  vitimas_por_conteudo integer not null constraint aviso_limite_vitimas_conteudo check (vitimas_por_conteudo >= 0),
  operador_id          uuid not null references public.usuario (id),
  motivo               text not null,
  mudado_em            timestamptz not null default privado.agora()
);
create table privado.aviso_sem_conta_limite_historico (
  id        bigint generated always as identity primary key,
  valores   jsonb not null,
  mudado_em timestamptz not null default privado.agora()
);
alter table privado.aviso_sem_conta_limite enable row level security;
alter table privado.aviso_sem_conta_limite_historico enable row level security;
revoke all on privado.aviso_sem_conta_limite, privado.aviso_sem_conta_limite_historico from public, anon, authenticated;
comment on table privado.aviso_sem_conta_limite is
  'Limites do aviso sem conta, em linha única. Sem a linha, nada sai do ar sozinho. Só privado.mudar_limite_do_aviso grava.';
comment on table privado.aviso_sem_conta_limite_historico is 'Uma linha por mudança dos limites, com quem mudou e por quê.';

create function privado.mudar_limite_do_aviso(p_por_origem integer, p_total_intimo integer, p_total_violencia integer,
                                              p_sem_origem_seguidos integer, p_proprios_por_hora integer, p_vitimas_por_hora integer,
                                              p_vitimas_por_conteudo integer, p_operador uuid, p_motivo text)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_linha privado.aviso_sem_conta_limite%rowtype;
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe c where c.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  if nullif(btrim(p_motivo), '') is null then
    perform public.erro(422, 'campo_obrigatorio', 'motivo');
  end if;
  insert into privado.aviso_sem_conta_limite (unica, por_origem, total_intimo, total_violencia, sem_origem_seguidos,
                                              proprios_por_hora, vitimas_por_hora, vitimas_por_conteudo, operador_id, motivo)
  values (true, p_por_origem, p_total_intimo, p_total_violencia, p_sem_origem_seguidos, p_proprios_por_hora, p_vitimas_por_hora,
          p_vitimas_por_conteudo, p_operador, btrim(p_motivo))
  on conflict (unica) do update set por_origem = excluded.por_origem, total_intimo = excluded.total_intimo,
    total_violencia = excluded.total_violencia, sem_origem_seguidos = excluded.sem_origem_seguidos,
    proprios_por_hora = excluded.proprios_por_hora, vitimas_por_hora = excluded.vitimas_por_hora,
    vitimas_por_conteudo = excluded.vitimas_por_conteudo, operador_id = excluded.operador_id, motivo = excluded.motivo,
    mudado_em = privado.agora()
  returning * into v_linha;
  insert into privado.aviso_sem_conta_limite_historico (valores) values (to_jsonb(v_linha) - 'unica');
end $$;
revoke execute on function privado.mudar_limite_do_aviso(integer, integer, integer, integer, integer, integer, integer, uuid, text)
  from public, anon, authenticated;
grant  execute on function privado.mudar_limite_do_aviso(integer, integer, integer, integer, integer, integer, integer, uuid, text)
  to service_role;

-- A vez de cada exceção, por conteúdo. A ocorrência pode ser apagada no prazo dela; a vez gasta, não.
create table privado.aviso_vez (
  identidade    text not null,
  tipo          text not null constraint aviso_vez_tipo check (tipo in ('vitima', 'menor')),
  ocorrencia_id uuid references public.ocorrencia (id) on delete set null,
  usada_em      timestamptz not null default privado.agora(),
  primary key (identidade, tipo)
);
alter table privado.aviso_vez enable row level security;
revoke all on privado.aviso_vez from public, anon, authenticated;
comment on table privado.aviso_vez is
  'Exceções já usadas para esconder, sozinho, conteúdo que a equipe tinha mantido. Uma de cada tipo por conteúdo; conteúdo mudado tem outra identidade.';

create table privado.aviso_citacao (
  ocorrencia_id uuid not null references public.ocorrencia (id) on delete cascade,
  operador_id   uuid not null references public.usuario (id) on delete cascade,
  anotada_em    timestamptz not null default privado.agora(),
  primary key (ocorrencia_id, operador_id)
);
alter table privado.aviso_citacao enable row level security;
revoke all on privado.aviso_citacao from public, anon, authenticated;
comment on table privado.aviso_citacao is
  'Quem da equipe agiu num aviso que traz o e-mail da própria conta. O e-mail não é verificado: é anotação, não impedimento.';

alter table privado.aviso_sem_conta
  add column identidade     text,
  add column proprio        boolean not null default false,
  add column vitima_propria boolean not null default false,
  add column juntado        boolean not null default false,
  add column ordem          bigint generated always as identity;
create index aviso_sem_conta_por_identidade on privado.aviso_sem_conta (identidade);
create index aviso_sem_conta_por_chegada on privado.aviso_sem_conta (criado_em);
comment on column privado.aviso_sem_conta.identidade is
  'O conteúdo de que o aviso fala, na versão em que ele chegou (privado.identidade_da_peca). Sem perfil achado, o que a pessoa escreveu.';
comment on column privado.aviso_sem_conta.proprio is 'Teve e-mail ou alerta próprio à equipe.';
comment on column privado.aviso_sem_conta.juntado is 'A equipe sabe pelo alerta junto, sem e-mail nem alerta próprios.';

alter table privado.conteudo_escondido add column identidade text;
create index conteudo_escondido_por_identidade on privado.conteudo_escondido (identidade) where identidade is not null;
comment on column privado.conteudo_escondido.identidade is 'privado.identidade_da_peca no instante de esconder, antes de o texto sair da linha.';

alter table privado.denuncia_detalhe
  drop constraint denuncia_detalhe_automatico,
  add constraint denuncia_detalhe_automatico
    check (automatico in ('escondeu', 'ja_escondido', 'ja_mantido', 'limite', 'ma_fe', 'falhou', 'sem_origem', 'contestacao', 'vez_gasta'));

-- ── 2. O mesmo conteúdo, e se está no ar ──────────────────────────────────────

-- A peça como está agora. No ar: a identidade dela e verdadeiro. Fora do ar: a identidade gravada ao esconder, e falso.
create function privado.peca_agora(p_conteudo text, p_usuario uuid, p_estab uuid, p_vaga uuid, p_midia uuid)
returns table (identidade text, no_ar boolean) language plpgsql stable security definer set search_path to '' as $$
declare
  v_ref   uuid;
  v_texto jsonb;
  v_casa  uuid;
begin
  if p_conteudo = 'foto_perfil' then
    select m.id into v_ref from privado.midia m
     where m.tipo = 'foto_perfil' and m.estado = 'aprovada'
       and (m.id = p_midia or (p_midia is null and (m.estabelecimento_id = p_estab
                                or (m.estabelecimento_id is null and m.dono_usuario_id = p_usuario))))
     order by m.atualizado_em desc limit 1;
    if v_ref is not null then
      return query select 'foto|' || coalesce(p_estab, p_usuario)::text || '|' || v_ref::text, true;
    else
      return query select e.identidade, false from privado.conteudo_escondido e join privado.midia m on m.id = e.referencia
                    where e.conteudo = 'foto_perfil' and e.devolvido_em is null and e.identidade is not null
                      and (m.estabelecimento_id = p_estab or (m.estabelecimento_id is null and m.dono_usuario_id = p_usuario))
                    order by e.escondido_em desc limit 1;
    end if;
  elsif p_conteudo = 'texto_perfil' and p_usuario is not null then
    select p.id,
           nullif(jsonb_strip_nulls(jsonb_build_object(
             'apresentacao', p.apresentacao, 'onde_trabalhei', p.onde_trabalhei, 'cursos', to_jsonb(p.cursos),
             'servicos', (select jsonb_object_agg(s.funcao_id, jsonb_build_object('descricao_pacote', s.descricao_pacote, 'inclui', s.inclui))
                            from public.profissional_servico s
                           where s.profissional_id = p.id and (s.descricao_pacote is not null or s.inclui is not null)))), '{}')
      into v_ref, v_texto
      from public.profissional p where p.usuario_id = p_usuario;
    if v_texto is not null then
      return query select 'perfil|' || p_usuario::text || '|' || encode(sha256(convert_to(v_texto::text, 'UTF8')), 'hex'), true;
    else
      return query select e.identidade, false from privado.conteudo_escondido e
                    where e.conteudo = 'texto_perfil' and e.referencia = v_ref and e.devolvido_em is null and e.identidade is not null
                    order by e.escondido_em desc limit 1;
    end if;
  elsif p_conteudo = 'texto_vaga' and p_vaga is not null then
    if privado.texto_da_vaga_oculto(p_vaga) then
      return query select e.identidade, false from privado.conteudo_escondido e
                    where e.conteudo = 'texto_vaga' and e.referencia = p_vaga and e.devolvido_em is null and e.identidade is not null
                    order by e.escondido_em desc limit 1;
    else
      -- Sem o id da vaga: o mesmo texto em duas vagas da casa é o mesmo conteúdo.
      select v.estabelecimento_id, jsonb_build_array(v.responsavel_local, v.traje, v.observacoes) into v_casa, v_texto
        from public.vaga v where v.id = p_vaga;
      if v_casa is not null then
        return query select 'vaga|' || v_casa::text || '|' || encode(sha256(convert_to(v_texto::text, 'UTF8')), 'hex'), true;
      end if;
    end if;
  elsif p_conteudo = 'nome' and coalesce(p_usuario, p_estab) is not null then
    return query
      select 'nome|' || coalesce(p_usuario, p_estab)::text || '|' || encode(sha256(convert_to(n.nome, 'UTF8')), 'hex'), true
        from (select u.nome from public.usuario u where u.id = p_usuario
              union all select e.nome from public.estabelecimento e where e.id = p_estab) n
       limit 1;
  end if;
end $$;
revoke execute on function privado.peca_agora(text, uuid, uuid, uuid, uuid) from public, anon, authenticated;

create function privado.identidade_da_peca(p_conteudo text, p_usuario uuid, p_estab uuid, p_vaga uuid, p_midia uuid)
returns text language sql stable security definer set search_path to '' as $$
  select p.identidade from privado.peca_agora(p_conteudo, p_usuario, p_estab, p_vaga, p_midia) p limit 1
$$;
comment on function privado.identidade_da_peca(text, uuid, uuid, uuid, uuid) is
  'Qual é o conteúdo, na versão de agora (ou na que foi escondida): tipo, dono e impressão. A foto é a mídia: a mesma imagem enviada de novo é conteúdo novo aqui, porque quem barra o reenvio de imagem retirada é o bloqueio de reenvio (20261225190000).';
revoke execute on function privado.identidade_da_peca(text, uuid, uuid, uuid, uuid) from public, anon, authenticated;

create function privado.aviso_no_ar(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select case
           when s.conteudo = 'nenhum' then false
           -- Peça que não se confere daqui: o caso segue à vista até haver decisão.
           when (o.usuario_id is null and o.estabelecimento_id is null)
                or s.conteudo not in ('foto_perfil', 'texto_perfil', 'texto_vaga', 'nome')
                or (s.conteudo = 'texto_perfil' and o.usuario_id is null)
                or (s.conteudo = 'texto_vaga' and d.vaga_id is null) then true
           when s.conteudo = 'texto_vaga' then exists (
             select 1 from public.vaga v
              where v.estabelecimento_id = o.estabelecimento_id and (v.id = d.vaga_id or v.estado = 'publicada')
                and not privado.texto_da_vaga_oculto(v.id))
           else exists (select 1 from privado.peca_agora(s.conteudo, o.usuario_id, o.estabelecimento_id, null, null) p where p.no_ar)
         end
    from public.ocorrencia o
    join privado.aviso_sem_conta s on s.ocorrencia_id = o.id
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
   where o.id = p_ocorrencia
$$;
comment on function privado.aviso_no_ar(uuid) is
  'Para o alerta: o dono ainda tem algum conteúdo daquele tipo visível, ou a peça não se confere. Trocar o conteúdo não encerra o caso; só a decisão. Limite e exceções usam a versão exata (privado.identidade_da_peca).';
revoke execute on function privado.aviso_no_ar(uuid) from public, anon, authenticated;

-- A origem, para contar: o endereço IPv4 inteiro, ou o bloco /64 do IPv6, que é o que uma pessoa costuma receber.
create function privado.rede_de_origem(p_ip inet)
returns cidr language sql immutable set search_path to '' as $$
  select case when family(p_ip) = 6 then network(set_masklen(p_ip, 64)) else p_ip::cidr end
$$;
revoke execute on function privado.rede_de_origem(inet) from public, anon, authenticated;

-- ── 3. Esconder, ou não ───────────────────────────────────────────────────────

create function privado.esconder_pelo_aviso(p_ocorrencia uuid)
returns text language plpgsql security definer set search_path to '' as $$
declare
  v_o       public.ocorrencia%rowtype;
  v_d       privado.denuncia_detalhe%rowtype;
  v_l       privado.aviso_sem_conta_limite%rowtype;
  v_email   text;
  v_ident   text;
  v_desde   timestamptz := privado.agora() - interval '24 hours';
  v_id      uuid;
  v_manteve timestamptz;
  v_vitima  boolean;
  v_menor   boolean;
  v_vez     text;
  v_fez     text;
  v_espera  text := current_setting('lock_timeout');
begin
  select * into v_o from public.ocorrencia o where o.id = p_ocorrencia;
  select * into v_d from privado.denuncia_detalhe d where d.ocorrencia_id = p_ocorrencia;
  select lower(s.email), s.identidade into v_email, v_ident from privado.aviso_sem_conta s where s.ocorrencia_id = p_ocorrencia;

  if v_d.ip is null then
    v_fez := 'sem_origem';
  else
    -- Tudo o que pode esperar uma trava fica aqui dentro: se demorar, o aviso continua gravado, como `falhou`, e alerta.
    begin
      perform set_config('lock_timeout', '2s', true);
      -- Um aviso por vez daqui até o fim: dois no último lugar do limite não passam os dois.
      perform pg_advisory_xact_lock(hashtextextended('aviso sem conta: limite', 0));
      select * into v_l from privado.aviso_sem_conta_limite l;
      v_id := privado.esconder_conteudo(p_ocorrencia);
      if v_id is null then
        v_fez := 'falhou';
      elsif exists (select 1 from privado.denuncia_detalhe d where d.escondido_id = v_id)
         or not exists (select 1 from privado.conteudo_escondido e where e.id = v_id and not e.original ?| array['ja_oculta', 'ja_escondido']) then
        v_fez := 'ja_escondido';
      elsif (select e.identidade from privado.conteudo_escondido e where e.id = v_id) is distinct from v_ident then
        -- Já com as travas na mão, o que ia sair não é o conteúdo de que o aviso fala: mudou na espera. Quem decide é uma pessoa.
        v_fez := 'falhou';
        raise exception 'nao_esconde' using errcode = 'FR001';
      else
        select max(k.decidido_em) into v_manteve from privado.conteudo_escondido k
         where k.identidade = v_ident and k.id <> v_id and k.decisao = 'manter' and k.voltou;
        if v_manteve is not null then
          v_vitima := v_o.motivo = 'conteudo_intimo' and v_d.papel in ('vitima', 'representante');
          -- O mesmo e-mail já tinha avisado DESTE conteúdo como vítima ou representante antes de a equipe manter: é contestação.
          if v_d.papel in ('vitima', 'representante') and exists (
               select 1 from public.ocorrencia a
                 join privado.denuncia_detalhe x on x.ocorrencia_id = a.id
                 left join privado.aviso_sem_conta s on s.ocorrencia_id = a.id
                 left join public.usuario u on u.id = a.autor_id
                where a.id <> p_ocorrencia and a.tipo = 'denuncia' and a.criada_em <= v_manteve
                  and x.papel in ('vitima', 'representante') and lower(coalesce(s.email, u.email::text)) = v_email
                  and (s.identidade = v_ident
                       or x.escondido_id in (select k.id from privado.conteudo_escondido k where k.identidade = v_ident))) then
            v_fez := 'contestacao';
          else
            -- A idade, uma vez examinada em qualquer decisão sobre este conteúdo, vale para sempre.
            v_menor := v_d.parece_menor = 'sim' and not exists (
              select 1 from public.ocorrencia a
                join privado.denuncia_detalhe x on x.ocorrencia_id = a.id
                left join privado.aviso_sem_conta s on s.ocorrencia_id = a.id
               where a.id <> p_ocorrencia and a.resolvido_em is not null
                 and (x.parece_menor = 'sim' or x.separada_em is not null or x.vista_em is not null)
                 and (s.identidade = v_ident
                      or x.escondido_id in (select k.id from privado.conteudo_escondido k where k.identidade = v_ident)));
            v_vez := case
              when v_vitima and not exists (select 1 from privado.aviso_vez z where z.identidade = v_ident and z.tipo = 'vitima') then 'vitima'
              when v_menor and not exists (select 1 from privado.aviso_vez z where z.identidade = v_ident and z.tipo = 'menor') then 'menor'
            end;
            if v_vez is null then
              v_fez := case when v_vitima or v_menor then 'vez_gasta' else 'ja_mantido' end;
            end if;
          end if;
        end if;

        -- Conta conteúdo, e não aviso: o que já saiu nas últimas 24 horas não gasta de novo. As exceções também cabem no limite.
        if v_fez is null then
          if v_l.unica is null
             or (select count(distinct e.identidade) from privado.denuncia_detalhe x
                   join public.ocorrencia a on a.id = x.ocorrencia_id
                   join privado.conteudo_escondido e on e.id = x.escondido_id
                  where a.autor_id is null and x.automatico = 'escondeu' and a.criada_em > v_desde
                    and e.identidade is distinct from v_ident
                    and privado.rede_de_origem(x.ip) = privado.rede_de_origem(v_d.ip)) >= v_l.por_origem
             or (select count(distinct e.identidade) from privado.denuncia_detalhe x
                   join public.ocorrencia a on a.id = x.ocorrencia_id
                   join privado.conteudo_escondido e on e.id = x.escondido_id
                  where a.autor_id is null and x.automatico = 'escondeu' and a.criada_em > v_desde
                    and e.identidade is distinct from v_ident and a.motivo = v_o.motivo)
                >= (case v_o.motivo when 'conteudo_intimo' then v_l.total_intimo else v_l.total_violencia end) then
            v_fez := 'limite';
          else
            v_fez := 'escondeu';
            if v_vez is not null then
              insert into privado.aviso_vez (identidade, tipo, ocorrencia_id) values (v_ident, v_vez, p_ocorrencia);
            end if;
          end if;
        end if;
        if v_fez <> 'escondeu' then
          raise exception 'nao_esconde' using errcode = 'FR001';
        end if;
      end if;
      perform set_config('lock_timeout', v_espera, true);
    exception
      when sqlstate 'FR001' then
        v_id := null;
      when others then
        v_id := null;
        v_fez := 'falhou';
        raise warning 'aviso sem conta: o conteúdo não foi escondido (%)', sqlstate;
    end;
  end if;
  update privado.denuncia_detalhe d set escondido_id = v_id, automatico = v_fez where d.ocorrencia_id = p_ocorrencia;
  return v_fez;
end $$;
comment on function privado.esconder_pelo_aviso(uuid) is
  'Tira do ar o que o aviso sem conta indica, quando pode: com origem, dentro do limite e sem passar por cima de uma decisão de manter. Grava em denuncia_detalhe.automatico o que fez.';
revoke execute on function privado.esconder_pelo_aviso(uuid) from public, anon, authenticated;

-- ── 4. Avisar a equipe ────────────────────────────────────────────────────────

-- Próprio ou junto. A vítima com o conteúdo no ar passa na frente, com um teto só dela; o que passa de um teto vai no junto.
create function privado.alertar_aviso(p_ocorrencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_o        public.ocorrencia%rowtype;
  v_d        privado.denuncia_detalhe%rowtype;
  v_s        privado.aviso_sem_conta%rowtype;
  v_l        privado.aviso_sem_conta_limite%rowtype;
  v_hora     timestamptz := privado.agora() - interval '1 hour';
  v_no_ar    boolean;
  v_saiu     boolean;
  v_repetido boolean;
  v_vitima   boolean;
  v_achado   boolean;
  v_fato     boolean;
  v_proprio  boolean := false;
  v_dela     boolean := false;
  v_passou   boolean := false;
  v_n        integer;
  v_ate      timestamptz;
  v_espera   text := current_setting('lock_timeout');
  v_sem_fila boolean := false;
begin
  -- Um por vez: dois no último lugar de um teto não passam os dois. Se a fila demorar, o aviso vai no alerta junto, sem disputar
  -- teto nenhum. Vem sempre depois da fila do limite, nunca antes.
  begin
    perform set_config('lock_timeout', '2s', true);
    perform pg_advisory_xact_lock(hashtextextended('aviso sem conta: alerta', 0));
  exception when lock_not_available then
    v_sem_fila := true;
    raise warning 'aviso sem conta: alerta sem a fila';
  end;
  perform set_config('lock_timeout', v_espera, true);
  select * into v_o from public.ocorrencia o where o.id = p_ocorrencia;
  select * into v_d from privado.denuncia_detalhe d where d.ocorrencia_id = p_ocorrencia;
  select * into v_s from privado.aviso_sem_conta s where s.ocorrencia_id = p_ocorrencia;
  select * into v_l from privado.aviso_sem_conta_limite l;

  v_no_ar  := privado.aviso_no_ar(p_ocorrencia);
  v_saiu   := coalesce(v_d.automatico in ('escondeu', 'ja_escondido'), false);
  v_achado := v_o.usuario_id is not null or v_o.estabelecimento_id is not null;
  v_vitima := coalesce(v_d.papel in ('vitima', 'representante'), false) and v_no_ar;
  v_repetido := exists (select 1 from privado.aviso_sem_conta s join public.ocorrencia o on o.id = s.ocorrencia_id
                         where s.identidade = v_s.identidade and s.ocorrencia_id <> p_ocorrencia and o.resolvido_em is null);

  if v_sem_fila then
    v_passou := v_vitima;
  elsif v_vitima and v_achado then
    if (select count(*) from privado.aviso_sem_conta s where s.identidade = v_s.identidade and s.vitima_propria)
       < coalesce(v_l.vitimas_por_conteudo, 2) then
      if (select count(*) from privado.aviso_sem_conta s where s.vitima_propria and s.criado_em > v_hora)
         < coalesce(v_l.vitimas_por_hora, 20) then
        v_proprio := true;
        v_dela := true;
      else
        v_passou := true;
      end if;
    end if;
  end if;

  if not v_sem_fila and not v_proprio and not v_passou then
    -- Fato novo: a exceção que escondeu o que a equipe tinha mantido, a criança, a primeira contestação ou vez gasta do conteúdo, ou a
    -- primeira vítima a falar de algo que não se achou.
    v_fato := v_d.parece_menor is not distinct from 'sim'
      or exists (select 1 from privado.aviso_vez z where z.ocorrencia_id = p_ocorrencia)
      or (v_d.automatico in ('vez_gasta', 'contestacao') and not exists (
            select 1 from privado.aviso_sem_conta s join public.ocorrencia o on o.id = s.ocorrencia_id
              join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
             where s.identidade = v_s.identidade and s.ocorrencia_id <> p_ocorrencia and o.resolvido_em is null
               and d.automatico = v_d.automatico))
      or (v_vitima and not v_achado and not exists (
            select 1 from privado.aviso_sem_conta s join public.ocorrencia o on o.id = s.ocorrencia_id
              join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
             where s.identidade = v_s.identidade and s.ocorrencia_id <> p_ocorrencia and o.resolvido_em is null
               and d.papel in ('vitima', 'representante')));
    if (v_fato or (not v_repetido and not v_saiu))
       and (select count(*) from privado.aviso_sem_conta s where s.proprio and not s.vitima_propria and s.criado_em > v_hora)
           < coalesce(v_l.proprios_por_hora, 5) then
      v_proprio := true;
    end if;
  end if;

  update privado.aviso_sem_conta s set proprio = v_proprio, vitima_propria = v_dela, juntado = not v_proprio
   where s.ocorrencia_id = p_ocorrencia;

  if v_proprio and v_s.conteudo <> 'nenhum' then
    if v_d.parece_menor is not distinct from 'sim' then
      perform privado.avisar_caso_separado(p_ocorrencia);
    else
      perform privado.emitir_alerta(
        case when v_saiu then 'aviso_fato_novo_'
             when v_d.automatico in ('limite', 'vez_gasta', 'ja_mantido', 'contestacao', 'sem_origem', 'falhou') or v_repetido then 'aviso_segue_no_ar_'
             when v_s.achados = 1 then 'aviso_um_perfil_'
             else 'denuncia_urgente_' end || left(replace(p_ocorrencia::text, '-', ''), 8), 1);
    end if;
  end if;

  -- Vítima que passou do teto: o junto dela sai na hora, sem esperar a rotina. A conta é feita pelas colunas, de uma vez, e o prazo,
  -- só nos casos mais antigos de cada motivo: nada aqui cresce com o número de casos abertos.
  if v_passou then
    with abertas as (
      select o.id, o.criada_em, row_number() over (partition by o.motivo order by o.criada_em) as ordem
        from public.ocorrencia o
        join privado.aviso_sem_conta s on s.ocorrencia_id = o.id
        join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
       where o.resolvido_em is null and s.conteudo <> 'nenhum' and d.papel in ('vitima', 'representante')
         and coalesce(d.automatico, '') not in ('escondeu', 'ja_escondido')
    )
    select (select count(*) from abertas),
           (select min(privado.denuncia_decidir_ate(a.id)) from abertas a where a.ordem <= 20)
      into v_n, v_ate;
    begin
      perform set_config('lock_timeout', '1s', true);
      perform privado.emitir_alerta('avisos_de_vitimas', jsonb_build_object(
        'valor', v_n, 'prazo', to_char(v_ate at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI')));
    exception when lock_not_available then
      raise warning 'aviso sem conta: o alerta das vítimas ficou para a rotina';
    end;
    perform set_config('lock_timeout', v_espera, true);
  end if;
end $$;
revoke execute on function privado.alertar_aviso(uuid) from public, anon, authenticated;

-- Chamada por verificar_saude. Com conteúdo no ar, repete (no máximo um por hora) até sair ou haver decisão, inclusive o caso
-- separado, só em números. Sem nada no ar, sai só quando há caso novo que não teve alerta próprio.
create function privado.vigiar_avisos_sem_conta()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_ultimo timestamptz := (select a.ultimo_em from privado.alerta_emitido a where a.codigo = 'avisos_sem_conta');
  v_total  integer;
  v_no_ar  integer;
  v_delas  integer;
  v_novos  integer;
  v_ate    timestamptz;
begin
  select count(*), count(*) filter (where c.no_ar), count(*) filter (where c.no_ar and c.vitima),
         count(*) filter (where v_ultimo is null or c.criada_em > v_ultimo), min(c.ate)
    into v_total, v_no_ar, v_delas, v_novos, v_ate
    from (select o.criada_em, privado.denuncia_decidir_ate(o.id) as ate, privado.aviso_no_ar(o.id) as no_ar,
                 s.juntado, coalesce(d.papel in ('vitima', 'representante'), false) as vitima, privado.denuncia_espera_decisao(o.id) as escondido
            from public.ocorrencia o
            join privado.aviso_sem_conta s on s.ocorrencia_id = o.id
            join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
           where o.resolvido_em is null) c
   where c.juntado or c.escondido or c.no_ar;
  if v_total = 0 or (v_no_ar = 0 and v_novos = 0) then
    return 0;
  end if;
  return case when privado.emitir_alerta('avisos_sem_conta', jsonb_build_object(
                     'valor', v_total, 'no_ar', v_no_ar, 'vitimas', v_delas,
                     'prazo', to_char(v_ate at time zone 'America/Sao_Paulo', 'DD/MM HH24:MI'))) then 1 else 0 end;
end $$;
comment on function privado.vigiar_avisos_sem_conta() is
  'Um alerta só para os avisos sem conta que esperam uma pessoa: quantos, quantos seguem no ar, quantos de vítima e o prazo mais próximo. Só números.';
revoke execute on function privado.vigiar_avisos_sem_conta() from public, anon, authenticated;

-- ── 5. O que muda no que já estava ────────────────────────────────────────────

-- Ao esconder, por qualquer caminho, fica gravado qual era o conteúdo.
CREATE OR REPLACE FUNCTION privado.esconder_conteudo(p_ocorrencia uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c_vaga     constant text := 'Texto não disponível';
  c_evento   constant text := 'Nome do evento não disponível';
  c_motivo   constant text := 'Texto não disponível';
  v_o        public.ocorrencia%rowtype;
  v_d        privado.denuncia_detalhe%rowtype;
  v_ref      uuid;
  v_original jsonb;
  v_evento   jsonb;
  v_id       uuid;
  v_identidade text;
  v_vaga     public.vaga%rowtype;
  v_retencao text;
begin
  select * into v_o from public.ocorrencia o where o.id = p_ocorrencia;
  select * into v_d from privado.denuncia_detalhe d where d.ocorrencia_id = p_ocorrencia;

  if v_d.conteudo = 'foto_perfil' then
    perform privado.travar_dono_da_foto(coalesce(privado.dono_da_foto(v_o.midia_id), v_o.estabelecimento_id, v_o.usuario_id));
    select m.id into v_ref
      from privado.midia m
     where m.tipo = 'foto_perfil' and m.estado in ('aprovada', 'ocultada')
       and (m.id = v_o.midia_id
            or (v_o.midia_id is null
                and (m.estabelecimento_id = v_o.estabelecimento_id
                     or (m.estabelecimento_id is null and m.dono_usuario_id = v_o.usuario_id))))
     order by (m.estado = 'aprovada') desc, m.atualizado_em desc
     limit 1
       for no key update;
    v_identidade := privado.identidade_da_peca(v_d.conteudo, v_o.usuario_id, v_o.estabelecimento_id, v_d.vaga_id, v_o.midia_id);
    update privado.midia m set estado = 'ocultada', atualizado_em = privado.agora()
     where m.id = v_ref and m.estado = 'aprovada';
    if found then
      v_original := '{}';
    end if;

  elsif v_d.conteudo = 'texto_perfil' then
    -- Trava antes de ler: o texto e os serviços têm de sair do mesmo instante, depois de quem estava na frente terminar.
    perform 1 from public.profissional p where p.usuario_id = v_o.usuario_id for no key update;
    v_identidade := privado.identidade_da_peca(v_d.conteudo, v_o.usuario_id, v_o.estabelecimento_id, v_d.vaga_id, v_o.midia_id);
    select p.id,
           nullif(jsonb_strip_nulls(jsonb_build_object(
             'apresentacao', p.apresentacao, 'onde_trabalhei', p.onde_trabalhei, 'cursos', to_jsonb(p.cursos),
             'servicos', (select jsonb_object_agg(s.funcao_id, jsonb_build_object('descricao_pacote', s.descricao_pacote, 'inclui', s.inclui))
                            from public.profissional_servico s
                           where s.profissional_id = p.id and (s.descricao_pacote is not null or s.inclui is not null)))), '{}')
      into v_ref, v_original
      from public.profissional p
     where p.usuario_id = v_o.usuario_id;
    if v_original is not null then
      update public.profissional p set apresentacao = null, onde_trabalhei = null, cursos = null where p.id = v_ref;
      update public.profissional_servico s set descricao_pacote = null, inclui = null
       where s.profissional_id = v_ref and (s.descricao_pacote is not null or s.inclui is not null);
    end if;

  elsif v_d.conteudo = 'texto_vaga' then
    v_ref := v_d.vaga_id;
    select * into v_vaga from public.vaga v where v.id = v_ref for no key update;
    v_identidade := privado.identidade_da_peca(v_d.conteudo, v_o.usuario_id, v_o.estabelecimento_id, v_d.vaga_id, v_o.midia_id);
    insert into privado.texto_da_vaga_ocultado (vaga_id, ocorrencia_id, oculto_em, responsavel_local, traje, observacoes)
    values (v_ref, p_ocorrencia, privado.agora(), v_vaga.responsavel_local, v_vaga.traje, v_vaga.observacoes)
    on conflict (vaga_id) do nothing;
    if found then
      update public.vaga v set responsavel_local = c_vaga, traje = null, observacoes = null where v.id = v_ref;
      v_original := jsonb_build_object('texto', true);
    end if;
    if v_vaga.evento_id is not null then
      select jsonb_build_object('evento_id', e.id, 'evento_nome', e.nome) into v_evento
        from public.evento e where e.id = v_vaga.evento_id and e.nome <> c_evento for no key update;
      if found then
        update public.evento e set nome = c_evento where e.id = v_vaga.evento_id;
        v_original := coalesce(v_original, '{}') || v_evento;
      end if;
    end if;

  elsif v_d.conteudo = 'recado_chamada' then
    select c.id, case when c.recado is not null then jsonb_build_object('recado', c.recado) end into v_ref, v_original
      from public.chamada c where c.id = v_o.chamada_id for no key update;
    if v_original is not null then
      update public.chamada c set recado = null where c.id = v_ref;
    end if;

  elsif v_d.conteudo = 'motivo_cancelamento' then
    -- Só o que a pessoa ou a casa denunciada escreveu, e nunca o código interno que o servidor grava no lugar.
    select c.id, case when c.motivo <> c_motivo then jsonb_build_object('motivo', c.motivo) end into v_ref, v_original
      from public.ocorrencia c
      join public.turno t on t.posicao_id = c.posicao_id
     where t.id = v_o.turno_id and c.tipo = 'cancelamento'
       and c.motivo not in ('reabertura_por_atraso', 'no_show_sem_checkin', 'exclusão de conta', 'suspensão de conta', 'vaga_cancelada')
       and (c.autor_id = v_o.usuario_id
            or exists (select 1 from public.membro_estabelecimento m
                        where m.estabelecimento_id = v_o.estabelecimento_id and m.usuario_id = c.autor_id))
     order by c.criada_em desc
     limit 1
       for no key update of c;
    if v_original is not null then
      -- A ocorrência é imutável (RNF13); a passagem é a mesma da retenção, só para esta linha.
      v_retencao := coalesce(current_setting('privado.retencao', true), '');
      perform set_config('privado.retencao', 'on', true);
      update public.ocorrencia c set motivo = c_motivo where c.id = v_ref;
      perform set_config('privado.retencao', v_retencao, true);
    end if;
  end if;

  if v_original is null then
    select e.id into v_id
      from privado.conteudo_escondido e
     where e.conteudo = v_d.conteudo and e.referencia = v_ref and e.devolvido_em is null
     order by e.escondido_em desc
     limit 1;
    -- Já fora do ar por outra regra. A foto que duas denúncias comuns ocultaram volta pela decisão desta. O texto que a equipe
    -- ocultou à mão é decisão dela: registra, sem nada a devolver.
    if v_id is null and v_d.conteudo = 'foto_perfil' and v_ref is not null then
      v_original := jsonb_build_object('ja_oculta', true);
    elsif v_id is null and v_d.conteudo = 'texto_vaga' and privado.texto_da_vaga_oculto(v_ref) then
      v_original := jsonb_build_object('ja_escondido', true);
    end if;
  end if;
  if v_original is not null then
    insert into privado.conteudo_escondido (conteudo, referencia, original, regra, identidade)
    values (v_d.conteudo, v_ref, v_original, privado.motivo_do_caso(v_o.id)::public.motivo_denuncia, v_identidade)
    returning id into v_id;
    if not (v_original ? 'ja_escondido') then
      perform pgmq.send('email', jsonb_build_object('tipo', 'conteudo_escondido', 'escondido_id', v_id));
    end if;
  end if;
  return v_id;
end $function$;

-- O aviso guarda de que conteúdo fala, esconde pelo caminho dele e alerta como diz o cabeçalho.
create or replace function privado.notificar_conteudo(p_corpo jsonb, p_ip text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_chave_txt text := p_corpo ->> 'chave';
  v_chave     uuid;
  v_nome      text;
  v_email     text;
  v_papel     text;
  v_represent text;
  v_menor     text;
  v_motivo    text;
  v_conteudo  text;
  v_tipo      text;
  v_perfil    text;
  v_regiao    text;
  v_link      text;
  v_relato    text;
  v_campo     text;
  v_ip        inet := privado.endereco_de_origem(p_ip);
  v_achados   integer := 0;
  v_usuario   uuid;
  v_estab     uuid;
  v_vaga      uuid;
  v_esconde   boolean;
  v_fez       text;
  v_hoje      bigint;
  v_id        uuid;
  v_ident     text;
  v_seguidos  integer;
  v_presa     boolean := false;
  v_espera    text := current_setting('lock_timeout');
begin
  -- Todos os campos são texto. Número, lista ou objeto no lugar é campo inválido.
  select c into v_campo
    from unnest(array['chave', 'nome', 'email', 'papel', 'representacao', 'parece_menor', 'motivo', 'conteudo', 'perfil_tipo',
                      'perfil_nome', 'regiao', 'link', 'relato']) with ordinality t(c, i)
   where coalesce(jsonb_typeof(p_corpo -> c), 'null') not in ('string', 'null')
   order by i limit 1;
  if v_campo is not null then
    return jsonb_build_object('status', 422, 'code', 'campo_invalido', 'details', v_campo);
  end if;

  if nullif(btrim(v_chave_txt), '') is null then
    return jsonb_build_object('status', 422, 'code', 'campo_obrigatorio', 'details', 'chave');
  end if;
  if not pg_catalog.pg_input_is_valid(v_chave_txt, 'uuid') then
    return jsonb_build_object('status', 422, 'code', 'campo_invalido', 'details', 'chave');
  end if;
  v_chave := v_chave_txt::uuid;

  -- Uma por vez na mesma chave: o mesmo aviso em dois envios juntos não vira dois.
  perform pg_advisory_xact_lock(hashtextextended('aviso sem conta ' || v_chave, 0));
  select a.ocorrencia_id into v_id from privado.aviso_sem_conta a where a.chave = v_chave;
  if found then
    return privado.recibo_do_aviso(v_id);
  end if;

  v_nome      := nullif(btrim(p_corpo ->> 'nome'), '');
  v_email     := nullif(btrim(p_corpo ->> 'email'), '');
  v_papel     := nullif(btrim(p_corpo ->> 'papel'), '');
  v_represent := nullif(btrim(p_corpo ->> 'representacao'), '');
  v_menor     := nullif(btrim(p_corpo ->> 'parece_menor'), '');
  v_motivo    := nullif(btrim(p_corpo ->> 'motivo'), '');
  v_conteudo  := nullif(btrim(p_corpo ->> 'conteudo'), '');
  v_tipo      := nullif(btrim(p_corpo ->> 'perfil_tipo'), '');
  v_perfil    := nullif(btrim(p_corpo ->> 'perfil_nome'), '');
  v_regiao    := nullif(btrim(p_corpo ->> 'regiao'), '');
  v_link      := nullif(btrim(p_corpo ->> 'link'), '');
  v_relato    := nullif(btrim(p_corpo ->> 'relato'), '');

  select c into v_campo
    from (values (1, 'nome', v_nome), (2, 'email', v_email), (3, 'papel', v_papel), (4, 'motivo', v_motivo),
                 (5, 'conteudo', v_conteudo), (6, 'relato', v_relato),
                 (7, 'representacao', case when v_papel = 'representante' then v_represent else '-' end)) t(i, c, v)
   where v is null
   order by i limit 1;
  if v_campo is not null then
    return jsonb_build_object('status', 422, 'code', 'campo_obrigatorio', 'details', v_campo);
  end if;

  v_campo := case
    when char_length(v_nome) not between 2 and 120 then 'nome'
    when char_length(v_email) > 254 or v_email !~ '^[^@[:space:]<>,;]+@[^@[:space:]<>,;]+\.[^@[:space:]<>,;]+$' then 'email'
    when v_papel not in ('vitima', 'representante', 'outra_pessoa') then 'papel'
    when v_represent is not null and (v_papel <> 'representante'
         or v_represent not in ('advogado', 'autoridade', 'responsavel_legal', 'pessoa_autorizada')) then 'representacao'
    when v_menor not in ('sim', 'nao', 'nao_sei') then 'parece_menor'
    when v_motivo not in ('conteudo_intimo', 'violencia_mulher') then 'motivo'
    when v_conteudo not in ('foto_perfil', 'texto_perfil', 'texto_vaga', 'recado_chamada', 'motivo_cancelamento', 'nome', 'nenhum', 'nao_sei') then 'conteudo'
    when v_tipo not in ('profissional', 'estabelecimento') then 'perfil_tipo'
    when char_length(v_perfil) > 120 then 'perfil_nome'
    when char_length(v_regiao) > 60 then 'regiao'
    when char_length(v_link) > 300 then 'link'
    when char_length(v_relato) not between 10 and 2000 then 'relato'
  end;
  if v_campo is not null then
    return jsonb_build_object('status', 422, 'code', 'campo_invalido', 'details', v_campo);
  end if;

  -- "Não é algo publicado no Frila" não tem o que localizar.
  if v_conteudo <> 'nenhum' then
    select count(*), (array_agg(x.usuario_id))[1], (array_agg(x.estabelecimento_id))[1], (array_agg(x.vaga_id))[1]
      into v_achados, v_usuario, v_estab, v_vaga
      from privado.perfis_do_aviso(v_conteudo, v_tipo, v_perfil, v_regiao, v_link) x;
    if v_achados <> 1 then
      v_usuario := null;
      v_estab   := null;
      v_vaga    := null;
    end if;
  end if;

  -- O conteúdo de que o aviso fala, na versão em que chegou, antes de qualquer coisa sair do ar.
  v_ident := coalesce(
    case when v_usuario is not null or v_estab is not null then privado.identidade_da_peca(v_conteudo, v_usuario, v_estab, v_vaga, null) end,
    '?|' || coalesce(v_usuario, v_estab)::text || '|' || v_conteudo,
    '?|' || v_conteudo || '|' || coalesce(privado.normalizar(v_perfil), '') || '|' || coalesce(v_link, ''));
  v_esconde := v_achados = 1
    and (v_conteudo in ('foto_perfil', 'nome')
         or (v_conteudo = 'texto_perfil' and v_usuario is not null)
         or (v_conteudo = 'texto_vaga' and v_vaga is not null));
  -- O app trava por inteiro a conta, a casa e a vaga em várias operações, e gravar um aviso que as aponta esperaria essa trava
  -- fora do alcance do erro. Presas pela chave antes, com prazo curto: se demorar, o aviso entra sem o vínculo, com o que a pessoa
  -- escreveu, como `falhou`.
  begin
    perform set_config('lock_timeout', '2s', true);
    perform 1 from public.usuario u where u.id = v_usuario for key share;
    perform 1 from public.estabelecimento e where e.id = v_estab for key share;
    perform 1 from public.vaga v where v.id = v_vaga for key share;
  exception when lock_not_available then
    v_presa   := true;
    v_usuario := null;
    v_estab   := null;
    v_vaga    := null;
  end;
  perform set_config('lock_timeout', v_espera, true);

  insert into public.ocorrencia (tipo, usuario_id, estabelecimento_id, motivo, relato, chave_cliente, criada_em)
  values ('denuncia', v_usuario, v_estab, v_motivo, v_relato, v_chave, privado.agora())
  returning id into v_id;

  insert into privado.aviso_sem_conta (ocorrencia_id, chave, nome, email, conteudo, perfil_tipo, perfil_nome, regiao, link, achados)
  values (v_id, v_chave, v_nome, v_email, v_conteudo, v_tipo, v_perfil, v_regiao, v_link, v_achados);

  -- "Não sei" não é um conteúdo: sem ele no detalhe, o prazo é o de urgente, e nada sai do ar sozinho.
  insert into privado.denuncia_detalhe (ocorrencia_id, conteudo, vaga_id, papel, representacao, parece_menor, separada_em, ip)
  values (v_id, nullif(v_conteudo, 'nao_sei'), v_vaga, v_papel, v_represent, v_menor,
          case when v_menor = 'sim' then privado.agora() end, v_ip);
  update privado.aviso_sem_conta s set identidade = v_ident where s.ocorrencia_id = v_id;
  perform pgmq.send('email', jsonb_build_object('tipo', 'denuncia', 'ocorrencia_id', v_id));
  if v_esconde and (select c.ligada from privado.denuncia_urgente_chave c where c.unica) then
    if v_presa then
      update privado.denuncia_detalhe d set automatico = 'falhou' where d.ocorrencia_id = v_id;
    else
      v_fez := privado.esconder_pelo_aviso(v_id);
    end if;
  end if;

  perform privado.alertar_aviso(v_id);

  -- Muitos avisos seguidos sem origem podem ser defeito da página: sem ela, nada sai sozinho.
  if v_ip is null then
    select count(*) filter (where u.ip is null) into v_seguidos
      from (select d.ip from public.ocorrencia o join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
             join privado.aviso_sem_conta s on s.ocorrencia_id = o.id
             order by s.ordem desc
             limit (select l.sem_origem_seguidos from privado.aviso_sem_conta_limite l)) u;
    if v_seguidos >= (select l.sem_origem_seguidos from privado.aviso_sem_conta_limite l) then
      perform privado.emitir_alerta('aviso_possivel_defeito_na_pagina', v_seguidos);
    end if;
  end if;

  -- O volume de uma mesma origem só avisa.
  if v_ip is not null then
    select count(*) into v_hoje
      from public.ocorrencia o
      join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
     where o.tipo = 'denuncia' and o.autor_id is null and privado.rede_de_origem(d.ip) = privado.rede_de_origem(v_ip)
       and o.criada_em > privado.agora() - interval '24 hours';
    if v_hoje > 3 then
      perform privado.emitir_alerta('denuncias_urgentes_em_volume', v_hoje);
    end if;
  end if;

  return privado.recibo_do_aviso(v_id);
end $$;

-- O e-mail digitado no aviso não é verificado: não tira ninguém da decisão sozinho. Volta a valer só o impedimento da conta.
CREATE OR REPLACE FUNCTION privado.tem_relacao_com_a_denuncia(p_ocorrencia uuid, p_usuario uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (
    select 1 from public.ocorrencia o
     where o.id = p_ocorrencia
       and (p_usuario in (o.autor_id, o.usuario_id)
            or exists (
              select 1 from public.membro_estabelecimento m
               where m.usuario_id = p_usuario
                 and (m.estabelecimento_id = o.estabelecimento_id
                      or m.estabelecimento_id in (select v.estabelecimento_id from public.turno t
                                                    join public.posicao p on p.id = t.posicao_id
                                                    join public.vaga v on v.id = p.vaga_id
                                                   where t.id = o.turno_id)
                      or m.estabelecimento_id in (select c.estabelecimento_id from public.chamada c where c.id = o.chamada_id)
                      or m.estabelecimento_id in (select a.estabelecimento_id from public.membro_estabelecimento a where a.usuario_id = o.autor_id)))))
$function$;

-- Quem age num aviso que traz o próprio e-mail é avisado na tela do comando, e fica anotado.
create or replace function privado.exigir_equipe_sem_relacao(p_operador uuid, p_ocorrencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe c where c.usuario_id = p_operador)
     or privado.tem_relacao_com_a_denuncia(p_ocorrencia, p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  if exists (select 1 from privado.aviso_sem_conta s join public.usuario u on lower(u.email::text) = lower(s.email)
              where s.ocorrencia_id = p_ocorrencia and u.id = p_operador) then
    insert into privado.aviso_citacao (ocorrencia_id, operador_id) values (p_ocorrencia, p_operador) on conflict do nothing;
    raise warning 'ATENÇÃO: este aviso traz o e-mail da sua conta. O e-mail não é verificado. Se você é parte, passe o caso a outra pessoa. Anotado.';
  end if;
end $$;

-- Repetição e o que já saiu do ar não têm e-mail próprio à equipe: vão no alerta junto.
CREATE OR REPLACE FUNCTION privado.dados_do_email(p_ocorrencia_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_o      public.ocorrencia%rowtype;
  v_email  text;
  v_estado public.estado_conta;
  v_prazo  date;
  v_decidir timestamptz;
  v_automatico text;
begin
  select * into v_o from public.ocorrencia o where o.id = p_ocorrencia_id;
  if not found then
    return null;
  end if;

  select u.email::text, u.estado into v_email, v_estado
    from public.usuario u where u.id = v_o.autor_id;

  select d.automatico into v_automatico from privado.denuncia_detalhe d where d.ocorrencia_id = v_o.id;
  if v_o.tipo = 'denuncia' and (privado.motivo_urgente(v_o.motivo) or v_automatico is not null) then
    v_decidir := privado.denuncia_decidir_ate(v_o.id);
    v_prazo   := (v_decidir at time zone 'America/Sao_Paulo')::date;
  else
    v_prazo := coalesce(v_o.email_prazo_ate, privado.prazo_de_resposta(v_o.criada_em));
  end if;

  return jsonb_build_object(
    'ocorrencia_id',      v_o.id,
    'tipo',               v_o.tipo::text,
    'motivo',             v_o.motivo,
    'criada_em',          v_o.criada_em,
    'prazo_resposta_ate', v_prazo,
    -- A casa ou a pessoa, sem dizer qual: o e-mail da equipe cita o protocolo, e quem
    -- abre o protocolo vê o resto.
    'alvo_tipo',          case
                            when v_o.estabelecimento_id is not null then 'estabelecimento'
                            when v_o.usuario_id is not null         then 'profissional'
                          end,
    'equipe_pendente',    v_o.email_equipe_em is null
                            and not exists (select 1 from privado.aviso_sem_conta s where s.ocorrencia_id = v_o.id and s.juntado),
    -- Conta anonimizada perdeu o endereço (RF25): não há para onde mandar, e insistir
    -- seria retentativa infinita. `suspensa` continua recebendo — é justamente quem
    -- precisa do protocolo da contestação (RF24).
    'autor_pendente',     v_o.email_autor_em is null
                            and v_email is not null
                            and v_estado <> 'anonimizada'
                            and not exists (select 1 from privado.denuncia_detalhe d left join privado.conteudo_escondido e on e.id = d.escondido_id
                                             where d.ocorrencia_id = v_o.id and v_o.resolvido_em is not null and (e.decisao is not null or d.fora_do_frila_em is not null)),
    'autor_email',        case when v_estado <> 'anonimizada' then v_email end,
    'tentativas',         v_o.email_tentativas
  ) || case when v_decidir is null then '{}'::jsonb
            else jsonb_build_object('decidir_ate', v_decidir, 'conteudo_oculto', privado.denuncia_esconde(v_o.id)) end
    -- Em `outro`, o prazo do alerta e da fila depende da foto (`privado.denuncia_prazo_ate`).
    || case when v_o.tipo = 'denuncia' and v_o.motivo = 'outro' then jsonb_build_object('com_foto', v_o.midia_id is not null) else '{}'::jsonb end
    || case when v_automatico in ('limite', 'ma_fe') then jsonb_build_object('freio', v_automatico) else '{}'::jsonb end
    || case when privado.denuncia_separada(v_o.id) then '{"separada": true}'::jsonb
            when exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = v_o.id and privado.denuncia_espera_decisao(v_o.id) and privado.aviso_segurado(d.escondido_id))
            then '{"aviso_segurado": true}'::jsonb
            when privado.denuncia_de_conteudo_mantido(v_o.id) and v_o.resolvido_em is null
            then jsonb_build_object('mantido_antes', true, 'resposta_pronta', privado.motivo_da_resposta_pronta(v_o.id)) else '{}'::jsonb end
    -- A vaga, ou onde procurá-la: só quando o denunciado é a casa. Contra um profissional, a casa da vaga é quem denunciou.
    || coalesce(privado.vaga_da_denuncia(v_o.id), '{}'::jsonb);
end $function$;

-- A repetição do alerta urgente passa a ser, para o aviso sem conta, o alerta junto.
do $troca$
declare
  v_def text := pg_get_functiondef('privado.verificar_saude()'::regprocedure);
  c_de  constant text := E'and o.resolvido_em is null\n     and privado.motivo_urgente(o.motivo)\n     and d.conteudo <> ''nenhum''';
  c_vez constant text := 'v_alertas := v_alertas + privado.avisar_decisao_perto_do_prazo();';
begin
  if strpos(v_def, c_de) = 0 or strpos(v_def, c_vez) = 0 then
    raise exception 'verificar_saude não está como se esperava';
  end if;
  v_def := replace(v_def, c_de, E'and o.resolvido_em is null\n     and o.autor_id is not null\n     and privado.motivo_urgente(o.motivo)\n     and d.conteudo <> ''nenhum''');
  execute replace(v_def, c_vez, c_vez || E'\n  v_alertas := v_alertas + privado.vigiar_avisos_sem_conta();');
end $troca$;
