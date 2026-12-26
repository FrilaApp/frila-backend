-- O documento de um estabelecimento sem ninguém na equipe passa para um cadastro novo.
--
-- A regra: `cadastrar_estabelecimento` com o CNPJ ou CPF de um estabelecimento sem nenhum membro tira o número do antigo, na mesma
-- transação, e cria um novo, vazio. Nada do antigo passa: turnos, avaliações, vagas, convites, foto e equipe ficam nele.
-- Não passa, com o mesmo 409 de quem tem equipe, enquanto houver:
--   suspensão em vigor de quem estava na equipe (conta excluída suspensa: por 5 anos a contar da suspensão);
--   denúncia em aberto contra o estabelecimento ou contra quem estava na equipe. A que eles fizeram não segura, e a contestação
--   de uma suspensão também não: quem segura é a suspensão.
--
-- CONDIÇÃO DE PUBLICAÇÃO: o estabelecimento que já estava sem ninguém antes desta migração não tem a marca de saída e fica preso
-- até a equipe conferir (`moderar.sh <banco> conferir-casa`). A equipe confere todos no dia da publicação, antes de os 15 dias da
-- limpeza correrem; onde houver suspensão, marca com supabase/operacao/marcar-suspensao-na-casa.sql em vez de conferir.
-- A chave `documento_pepper` tem de estar no Vault: sem ela, a casa com CPF e trava não é anonimizada, e a falha é registrada.
--
-- Cadastro recusado passa a contar: 5 por hora por conta, depois 429 limite_excedido. A recusa sai por response.status, sem
-- exceção, para a contagem não ser desfeita junto (como em 20261224280000). O corpo é o mesmo de antes.
--
-- Duas decisões que ficam: o estabelecimento ainda não conferido não segura a limpeza dos 15 dias, porque a equipe confere todos no
-- dia da publicação; e o limite é por conta, não por rede, porque nem todo cliente repassa o endereço de quem chama, e um limite
-- por rede travaria todos juntos.
--
-- Volta: supabase/operacao/voltar-documento-de-casa-sem-ninguem.sql.

select set_config('lock_timeout', '2s', true);

-- ── 1. O que o estabelecimento antigo passa a guardar ────────────────────────

alter table public.estabelecimento
  add column documento_liberado_em timestamptz,
  add column documento_liberado_tipo text;

alter table public.estabelecimento drop constraint estabelecimento_anonimizacao_coerente;
alter table public.estabelecimento add constraint estabelecimento_anonimizacao_coerente check (
  (anonimizado_em is null and ponto is not null and (documento is null) = (documento_liberado_em is not null))
  or (anonimizado_em is not null and sem_membros_em is not null and documento is null and ponto is null)
) not valid;
alter table public.estabelecimento validate constraint estabelecimento_anonimizacao_coerente;

alter table public.estabelecimento add constraint estabelecimento_documento_liberado_coerente check (
  (documento_liberado_em is null and documento_liberado_tipo is null)
  or (documento_liberado_em is not null and documento_liberado_tipo is not null and documento_liberado_tipo in ('cpf', 'cnpj')
      and documento is null and sem_membros_em is not null)
) not valid;
alter table public.estabelecimento validate constraint estabelecimento_documento_liberado_coerente;

comment on column public.estabelecimento.documento_liberado_em is
  'Quando o documento saiu deste estabelecimento, sem ninguém na equipe, para um cadastro novo. O documento fica nulo.';
comment on column public.estabelecimento.documento_liberado_tipo is 'cpf ou cnpj: o tipo do documento que saiu.';

-- ── 2. Tabelas privadas ──────────────────────────────────────────────────────

create table privado.casa_saida (
  estabelecimento_id uuid not null references public.estabelecimento(id) on delete cascade,
  usuario_id         uuid not null references public.usuario(id) on delete cascade,
  saiu_em            timestamptz not null default privado.agora(),
  suspensa_em        timestamptz,
  primary key (estabelecimento_id, usuario_id)
);
comment on table privado.casa_saida is
  'Quem saiu da equipe de cada estabelecimento. suspensa_em só quando a conta foi excluída suspensa: é a marca que a exclusão deixaria de ter. A linha sai quando já não pode travar nada, no máximo em 5 anos; a de conta suspensa fica enquanto a suspensão valer.';

create table privado.casa_com_saida (
  estabelecimento_id uuid primary key references public.estabelecimento(id) on delete cascade
);
comment on table privado.casa_com_saida is
  'Estabelecimentos cuja saída de equipe o banco viu acontecer. Sem dado de pessoa: fica depois que a linha de casa_saida sai.';

create table privado.troca_de_documento (
  casa_nova   uuid primary key references public.estabelecimento(id) on delete cascade,
  casa_antiga uuid not null references public.estabelecimento(id) on delete cascade,
  em          timestamptz not null
);
comment on table privado.troca_de_documento is
  'Qual estabelecimento novo recebeu o documento de qual antigo, sem o número. É o que permite desfazer uma troca indevida. Sai em 5 anos.';

create table privado.casa_conferida (
  estabelecimento_id uuid primary key references public.estabelecimento(id) on delete cascade,
  conferida_em       timestamptz not null,
  conferida_por      uuid not null references public.usuario(id),
  justificativa      text not null
);
comment on table privado.casa_conferida is
  'Estabelecimento sem ninguém que a equipe conferiu: passa a liberar o documento. Suspensão anterior à conferência deixa de segurar.';

create table privado.trava_de_documento (
  estabelecimento_id uuid primary key references public.estabelecimento(id) on delete cascade,
  documento_hmac     bytea not null
);
comment on table privado.trava_de_documento is
  'CPF embaralhado de estabelecimento sem ninguém que foi anonimizado com suspensão em vigor ou denúncia em aberto. Sai quando isso termina; sem suspensão vigente, no máximo 5 anos depois da suspensão ou da denúncia.';
create index trava_de_documento_por_hmac on privado.trava_de_documento (documento_hmac);

create table privado.documento_retirado (
  estabelecimento_id uuid primary key references public.estabelecimento(id) on delete cascade,
  documento          text not null,
  retirado_em        timestamptz not null,
  apagar_em          date not null,
  constraint documento_retirado_so_cnpj check (documento ~ '^[0-9A-Z]{12}[0-9]{2}$')
);
comment on table privado.documento_retirado is
  'Registro fechado do CNPJ que saiu de um estabelecimento com turno feito: identifica quem contratou e permite corrigir troca indevida. Apagado 5 anos após o fim do último turno. CPF não entra.';

create table privado.recusa_de_cadastro (
  usuario_id uuid not null,
  em         timestamptz not null
);
comment on table privado.recusa_de_cadastro is
  'Cadastros de estabelecimento recusados por documento, para o limite por hora. Só a referência da conta e a hora.';
create index recusa_de_cadastro_por_conta on privado.recusa_de_cadastro (usuario_id, em);

alter table privado.casa_saida enable row level security;
alter table privado.casa_conferida enable row level security;
alter table privado.trava_de_documento enable row level security;
alter table privado.documento_retirado enable row level security;
alter table privado.recusa_de_cadastro enable row level security;
alter table privado.casa_com_saida enable row level security;
alter table privado.troca_de_documento enable row level security;
revoke all on table privado.casa_com_saida, privado.troca_de_documento, privado.casa_saida, privado.casa_conferida, privado.trava_de_documento, privado.documento_retirado,
  privado.recusa_de_cadastro from public, anon, authenticated;

-- ── 3. A marca na saída ──────────────────────────────────────────────────────

create function privado.registrar_saida_da_casa()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into privado.casa_saida (estabelecimento_id, usuario_id, saiu_em)
  values (old.estabelecimento_id, old.usuario_id, privado.agora())
  on conflict (estabelecimento_id, usuario_id) do update set saiu_em = excluded.saiu_em;
  insert into privado.casa_com_saida (estabelecimento_id) values (old.estabelecimento_id) on conflict do nothing;
  return null;
end $$;
create trigger membro_estabelecimento_registra_saida
  after delete on public.membro_estabelecimento
  for each row execute function privado.registrar_saida_da_casa();

-- A exclusão tira os vínculos antes de mudar o estado da conta: aqui a marca pega as saídas de agora e as antigas.
create function privado.marcar_suspensao_na_saida()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update privado.casa_saida
     set suspensa_em = coalesce((select max(o.criada_em) from public.ocorrencia o where o.tipo = 'suspensao' and o.usuario_id = new.id),
                                privado.agora())
   where usuario_id = new.id;
  return null;
end $$;
create trigger usuario_suspenso_excluido_marca_a_casa
  after update of estado on public.usuario
  for each row when (old.estado = 'suspensa' and new.estado = 'anonimizada')
  execute function privado.marcar_suspensao_na_saida();

-- O cadastro que acabou de soltar um número diz de qual estabelecimento ele veio, e o novo grava ao nascer.
create function privado.registrar_troca_de_documento()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_antiga text := nullif(current_setting('frila.troca_de_documento', true), '');
begin
  if v_antiga is not null then
    insert into privado.troca_de_documento (casa_nova, casa_antiga, em) values (new.id, v_antiga::uuid, privado.agora());
    perform set_config('frila.troca_de_documento', '', true);
  end if;
  return null;
end $$;
create trigger estabelecimento_registra_troca_de_documento
  after insert on public.estabelecimento
  for each row execute function privado.registrar_troca_de_documento();

-- ── 4. Quando o documento pode sair ──────────────────────────────────────────

create function privado.casa_com_denuncia_aberta(p_casa uuid)
returns boolean language sql security definer set search_path = '' as $$
  select exists (
    select 1 from public.ocorrencia o
     where o.tipo = 'denuncia' and o.resolvido_em is null
       and (o.estabelecimento_id = p_casa
            or o.usuario_id in (select s.usuario_id from privado.casa_saida s where s.estabelecimento_id = p_casa)))
$$;

-- Até quando algo segura o documento deste estabelecimento; nulo: nada segura. É a única fonte: a casa travada e o CPF guardado
-- perguntam aqui, e é calculado na hora, então uma suspensão posterior já entra.
--   Suspensão vigente não vence. Conta excluída suspensa: 5 anos da suspensão.
--   Denúncia aberta: com o número ainda no cadastro, segura enquanto estiver aberta. Só o CPF guardado embaralhado tem o teto de
--   5 anos a contar da denúncia: o que já passou dele sai na limpeza sem trava.
--   A conferência da equipe solta a suspensão que veio antes dela. A conta suspensa sem registro de suspensão conta da saída da
--   equipe: uma data que não anda, para a conferência valer depois.
create function privado.trava_vence_em(p_casa uuid, p_embaralhado boolean default null)
returns timestamptz language sql security definer set search_path = '' as $$
  select case
    when exists (
      select 1 from privado.casa_saida s
        join public.usuario u on u.id = s.usuario_id and u.estado = 'suspensa'
       where s.estabelecimento_id = p_casa
         and coalesce((select max(o.criada_em) from public.ocorrencia o where o.tipo = 'suspensao' and o.usuario_id = u.id), s.saiu_em)
             > coalesce((select c.conferida_em from privado.casa_conferida c where c.estabelecimento_id = p_casa), '-infinity'))
      then 'infinity'::timestamptz
    when not coalesce(p_embaralhado, (select e.documento is null from public.estabelecimento e where e.id = p_casa))
         and privado.casa_com_denuncia_aberta(p_casa)
      then 'infinity'::timestamptz
    else greatest(
      (select max(s.suspensa_em) from privado.casa_saida s
         join public.usuario u on u.id = s.usuario_id and u.estado = 'anonimizada'
        where s.estabelecimento_id = p_casa
          and s.suspensa_em > coalesce((select c.conferida_em from privado.casa_conferida c where c.estabelecimento_id = p_casa), '-infinity')),
      (select max(o.criada_em) from public.ocorrencia o
        where o.tipo = 'denuncia' and o.resolvido_em is null
          and (o.estabelecimento_id = p_casa
               or o.usuario_id in (select s.usuario_id from privado.casa_saida s where s.estabelecimento_id = p_casa)))
    ) + interval '5 years'
  end
$$;

create function privado.casa_travada(p_casa uuid)
returns boolean language sql security definer set search_path = '' as $$
  select coalesce(privado.trava_vence_em(p_casa) > privado.agora(), false)
$$;

-- As três perguntas são feitas sempre, para a recusa levar o mesmo tempo por qualquer motivo.
create function privado.casa_pode_soltar_documento(p_casa uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_com_gente boolean;
  v_vista     boolean;
  v_travada   boolean;
begin
  v_com_gente := exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = p_casa);
  v_vista := exists (select 1 from privado.casa_com_saida s where s.estabelecimento_id = p_casa)
             or exists (select 1 from privado.casa_conferida c where c.estabelecimento_id = p_casa);
  v_travada := privado.casa_travada(p_casa);
  return not v_com_gente and v_vista and not v_travada;
end $$;

-- Quem chama já travou a linha e conferiu que o documento pode sair.
create function privado.soltar_documento(p_casa uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare
  v_agora timestamptz := privado.agora();
  v_tipo  text;
begin
  insert into privado.documento_retirado (estabelecimento_id, documento, retirado_em, apagar_em)
  select e.id, e.documento, v_agora, ((u.fim + interval '5 years') at time zone 'America/Sao_Paulo')::date
    from public.estabelecimento e
   cross join lateral (
     select max(p.fim_em) as fim
       from public.vaga v
       join public.posicao p on p.vaga_id = v.id
       join public.turno t on t.posicao_id = p.id and t.checkin_em is not null
      where v.estabelecimento_id = e.id) u
   where e.id = p_casa and length(e.documento) = 14 and u.fim + interval '5 years' > v_agora;

  -- Com o número ainda no lugar, o que um caso ou uma ordem prende vai para a guarda. Cópia que falha desfaz tudo: o número fica.
  perform privado.guardar_peca('estabelecimento', e.id, null, jsonb_build_object('documento', e.documento), v_agora)
     from public.estabelecimento e where e.id = p_casa;
  -- Os convites saem agora: o gatilho da guarda copia os de um caso, e só os enxerga enquanto a casa tem o número.
  delete from privado.convite_membro where estabelecimento_id = p_casa;
  if exists (select 1 from privado.convite_membro where estabelecimento_id = p_casa) then
    raise exception 'o convite não foi copiado para a guarda: o documento fica onde está';
  end if;

  update public.estabelecimento e
     set documento_liberado_tipo = case when length(e.documento) = 11 then 'cpf' else 'cnpj' end,
         documento_liberado_em   = v_agora,
         documento               = null,
         sem_membros_em          = coalesce(e.sem_membros_em, v_agora)
   where e.id = p_casa
  returning e.documento_liberado_tipo into v_tipo;
  return v_tipo;
end $$;

-- ── 5. O cadastro ────────────────────────────────────────────────────────────

-- CPF guardado embaralhado: só quando não há estabelecimento com o número.
create function privado.documento_travado(p_documento text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_hmac bytea;
begin
  if length(p_documento) <> 11 or not exists (select 1 from privado.trava_de_documento) then
    return false;
  end if;
  begin
    v_hmac := privado.documento_hmac(p_documento);
  exception when sqlstate 'P0002' then
    perform public.erro(503, 'indisponivel');
  end;
  return exists (select 1 from privado.trava_de_documento t
                  where t.documento_hmac = v_hmac and privado.trava_vence_em(t.estabelecimento_id, true) > privado.agora());
end $$;

-- Verdadeiro: recusar. Falso: o cadastro segue como sempre, com o documento já solto quando pôde.
create function privado.preparar_cadastro_de_casa(p_uid uuid, p_documento text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_casa uuid;
begin
  perform privado.exigir_resposta_inteira();
  -- Um pedido por vez por conta: sem isto, pedidos ao mesmo tempo passariam todos pelo limite.
  perform pg_advisory_xact_lock(hashtextextended('cadastro_de_casa:' || p_uid::text, 0));

  -- Repetir o cadastro do próprio estabelecimento devolve 200 e não passa pelo limite.
  if exists (select 1 from public.estabelecimento e
               join public.membro_estabelecimento m on m.estabelecimento_id = e.id and m.usuario_id = p_uid
              where e.documento = p_documento) then
    return false;
  end if;

  if (select count(*) from privado.recusa_de_cadastro r
       where r.usuario_id = p_uid and r.em > privado.agora() - interval '1 hour') >= 5 then
    perform public.erro(429, 'limite_excedido');
  end if;

  select e.id into v_casa from public.estabelecimento e where e.documento = p_documento;
  if not found then
    return privado.documento_travado(p_documento);
  end if;

  if privado.casa_pode_soltar_documento(v_casa) then
    -- Trava e confere de novo: um convite aceito ou outro cadastro pode ter chegado antes.
    select e.id into v_casa from public.estabelecimento e where e.documento = p_documento for update;
    if found and privado.casa_pode_soltar_documento(v_casa) then
      -- Se a saída falhar (a cópia para a guarda, por exemplo), nada dela fica, e quem cadastra recebe a recusa de sempre.
      begin
        perform privado.soltar_documento(v_casa);
        perform set_config('frila.troca_de_documento', v_casa::text, true);
      exception when others then
        perform privado.registrar_falha_execucao('cadastrar_estabelecimento', 'documento_nao_solto', jsonb_build_object('sqlstate', sqlstate));
        return true;
      end;
    end if;
  end if;
  return false;
end $$;

create function privado.recusar_cadastro_de_casa(p_uid uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  insert into privado.recusa_de_cadastro (usuario_id, em) values (p_uid, privado.agora());
  -- A recusa leva o mesmo tempo por qualquer motivo: completa 50 ms contados do início do comando.
  perform pg_sleep(greatest(0, 0.05 - extract(epoch from clock_timestamp() - statement_timestamp())));
  return privado.recusar_sem_desfazer(409, 'documento_ja_cadastrado');
end $$;

-- A troca é sobre a definição em vigor, e para se os trechos não estiverem lá.
do $troca$
declare
  v_funcao constant regprocedure :=
    'public.cadastrar_estabelecimento(text,text,public.tipo_estabelecimento,text,jsonb,text)'::regprocedure;
  c_busca  constant text := E'  select * into v_linha from public.estabelecimento e where e.documento = v_doc;\n';
  c_recusa constant text := 'perform public.erro(409, ''documento_ja_cadastrado'');';
  v_def    text := pg_get_functiondef(v_funcao);
begin
  if length(v_def) - length(replace(v_def, c_busca, '')) <> length(c_busca)
     or length(v_def) - length(replace(v_def, c_recusa, '')) <> 2 * length(c_recusa) then
    raise exception 'public.cadastrar_estabelecimento mudou: confira onde entra a regra do documento';
  end if;
  v_def := replace(v_def, c_busca,
    E'  if privado.preparar_cadastro_de_casa(v_uid, v_doc) then\n    return privado.recusar_cadastro_de_casa(v_uid);\n  end if;\n\n' || c_busca);
  v_def := replace(v_def, c_recusa, 'return privado.recusar_cadastro_de_casa(v_uid);');
  execute v_def;

  v_def := pg_get_functiondef('privado.exigir_resposta_inteira()'::regprocedure);
  if strpos(v_def, '(informar_documento|criar_conta))') = 0 then
    raise exception 'privado.exigir_resposta_inteira mudou: confira a lista de rotas';
  end if;
  execute replace(v_def, '(informar_documento|criar_conta))', '(informar_documento|criar_conta|cadastrar_estabelecimento))');
end $troca$;

comment on function public.cadastrar_estabelecimento(text, text, public.tipo_estabelecimento, text, jsonb, text) is
  'Cria o estabelecimento com quem chama como administrador (RF02, RF21). Só conta de contratante (RN25). Documento de estabelecimento sem ninguém na equipe passa para o novo, salvo suspensão em vigor ou denúncia em aberto; nos outros casos, 409 documento_ja_cadastrado. 5 recusas por hora por conta, depois 429.';

-- ── 6. O que já lia o documento ──────────────────────────────────────────────

-- O estabelecimento com CNPJ continua mostrando o endereço dos turnos depois que o número sai.
create or replace function privado.casa_mostra_endereco(estab uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce((select length(e.documento) = 14 or (e.documento is null and e.documento_liberado_tipo = 'cnpj')
                     from public.estabelecimento e where e.id = estab), false)
$$;

create function privado.guardar_trava_de_documento(p_casa uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_documento text;
  v_hmac      bytea;
begin
  select e.documento into v_documento from public.estabelecimento e where e.id = p_casa;
  if v_documento is null or not coalesce(privado.trava_vence_em(p_casa, true) > privado.agora(), false) then
    return true;
  end if;
  begin
    v_hmac := privado.documento_hmac(v_documento);
  exception when sqlstate 'P0002' then
    -- Sem a chave não há como guardar a trava: o estabelecimento fica para a rotina do dia seguinte.
    perform privado.registrar_falha_execucao('limpar_casas_pf_sem_membros', 'trava_de_documento_sem_chave', '{}'::jsonb);
    return false;
  end;
  insert into privado.trava_de_documento (estabelecimento_id, documento_hmac)
  values (p_casa, v_hmac)
  on conflict (estabelecimento_id) do nothing;
  return true;
end $$;

do $troca$
declare
  v_funcao constant regprocedure := 'privado.limpar_casas_pf_sem_membros(integer)'::regprocedure;
  v_def text := pg_get_functiondef(v_funcao);
  v_par text[];
begin
  foreach v_par slice 1 in array array[
    [$antes$and e.documento ~ '^[0-9]{11}$'$antes$,
     $novo$and (e.documento ~ '^[0-9]{11}$' or e.documento_liberado_tipo = 'cpf')$novo$],
    [E'    update public.estabelecimento\n       set nome           = ''Conta encerrada'',',
     E'    if not privado.guardar_trava_de_documento(v_estab.id) then\n      continue;\n    end if;\n\n'
     || E'    update public.estabelecimento\n       set nome           = ''Conta encerrada'',']]
  loop
    if length(v_def) - length(replace(v_def, v_par[1], '')) <> length(v_par[1]) then
      raise exception 'privado.limpar_casas_pf_sem_membros mudou: não achei uma vez só %', v_par[1];
    end if;
    v_def := replace(v_def, v_par[1], v_par[2]);
  end loop;
  execute v_def;
end $troca$;

-- ── 7. A saída pelos prazos ──────────────────────────────────────────────────

create function privado.limpar_documentos_de_casa()
returns integer language plpgsql security definer set search_path = '' as $$
declare
  v_agora timestamptz := privado.agora();
  v_total integer := 0;
  v_n     integer;
begin
  delete from privado.documento_retirado where apagar_em <= (v_agora at time zone 'America/Sao_Paulo')::date;
  get diagnostics v_n = row_count;
  v_total := v_total + v_n;

  delete from privado.trava_de_documento t where not coalesce(privado.trava_vence_em(t.estabelecimento_id, true) > v_agora, false);
  get diagnostics v_n = row_count;
  v_total := v_total + v_n;

  delete from privado.troca_de_documento where em <= v_agora - interval '5 years';
  get diagnostics v_n = row_count;
  v_total := v_total + v_n;

  delete from privado.recusa_de_cadastro where em < v_agora - interval '1 day';
  get diagnostics v_n = row_count;
  v_total := v_total + v_n;

  -- Quem saiu da equipe fica só enquanto a linha pode travar. Suspensão vigente e denúncia aberta contra a pessoa seguram. Fora
  -- isso, conta excluída sem suspensão não trava mais; a excluída suspensa, 5 anos da suspensão; a que existe, 5 anos da saída.
  delete from privado.casa_saida s
   using public.usuario u
   where u.id = s.usuario_id and u.estado <> 'suspensa'
     and not exists (select 1 from public.ocorrencia o
                      where o.tipo = 'denuncia' and o.resolvido_em is null and o.usuario_id = s.usuario_id)
     and case when u.estado = 'anonimizada' then coalesce(s.suspensa_em <= v_agora - interval '5 years', true)
              else s.saiu_em <= v_agora - interval '5 years' end;
  get diagnostics v_n = row_count;
  v_total := v_total + v_n;

  -- Sem documento e sem trava, quem saiu da equipe já não responde pergunta nenhuma.
  delete from privado.casa_saida s
   using public.estabelecimento e
   where e.id = s.estabelecimento_id and e.documento is null
     and not exists (select 1 from privado.trava_de_documento t where t.estabelecimento_id = e.id);
  get diagnostics v_n = row_count;
  return v_total + v_n;
end $$;
comment on function privado.limpar_documentos_de_casa() is
  'Apaga o registro de CNPJ vencido, a trava que terminou, a ligação de troca de mais de 5 anos, as recusas de mais de um dia e as saídas de equipe que já não podem travar nada. Passo da rotina diária.';

do $rotina$
declare
  v_def   text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
  c_antes constant text := '[''guarda_da_apuracao_vencida'',';
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'privado.executar_retencao_diaria mudou: confira onde entra o passo';
  end if;
  execute replace(v_def, c_antes,
    E'[''documentos_de_casa_vencidos'',      ''privado.limpar_documentos_de_casa()''],\n    ' || c_antes);
end $rotina$;

-- ── 8. A equipe ──────────────────────────────────────────────────────────────

-- Sem o número: só o que ajuda a decidir.
create function privado.casas_sem_ninguem()
returns table (casa_id uuid, nome text, desde timestamptz, documento text, turnos_feitos integer, denuncia_aberta boolean,
               conta_ja_suspensa boolean, conferida_em timestamptz, situacao text)
language sql security definer set search_path = '' as $$
  select e.id, e.nome, e.sem_membros_em,
         case when e.documento is null then 'CPF embaralhado' when length(e.documento) = 11 then 'CPF' else 'CNPJ' end,
         (select count(*)::int from public.vaga v join public.posicao p on p.vaga_id = v.id
            join public.turno t on t.posicao_id = p.id and t.checkin_em is not null
           where v.estabelecimento_id = e.id),
         privado.casa_com_denuncia_aberta(e.id),
         -- Quem publicou ou chamou por lá conta mesmo sem a marca de saída.
         exists (select 1 from public.ocorrencia o
                  where o.tipo = 'suspensao'
                    and o.usuario_id in (select v.publicado_por from public.vaga v where v.estabelecimento_id = e.id
                                         union all select c.criada_por from public.chamada c where c.estabelecimento_id = e.id
                                         union all select s.usuario_id from privado.casa_saida s where s.estabelecimento_id = e.id)),
         k.conferida_em,
         case when privado.casa_travada(e.id) then 'travada'
              when k.estabelecimento_id is not null or exists (select 1 from privado.casa_com_saida s where s.estabelecimento_id = e.id)
                then 'liberada'
              else 'falta conferir' end
    from public.estabelecimento e
    left join privado.casa_conferida k on k.estabelecimento_id = e.id
   where not exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = e.id)
     and (e.documento is not null or exists (select 1 from privado.trava_de_documento t where t.estabelecimento_id = e.id))
   order by k.conferida_em nulls first, e.sem_membros_em nulls first, e.id
$$;

-- O que toda operação abaixo confere antes de mexer.
create function privado.exigir_operacao_na_casa(p_casa uuid, p_justificativa text, p_operador uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare
  v_just text := btrim(p_justificativa);
begin
  if p_casa is null then
    perform public.erro(422, 'campo_obrigatorio', 'casa_id');
  end if;
  if v_just is null or v_just = '' then
    perform public.erro(422, 'campo_obrigatorio', 'justificativa');
  end if;
  if length(v_just) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  perform privado.operacao_exigir_operador(p_operador, null);
  -- Quem é ou foi da equipe do estabelecimento não opera sobre ele.
  if exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = p_casa and m.usuario_id = p_operador)
     or exists (select 1 from privado.casa_saida s where s.estabelecimento_id = p_casa and s.usuario_id = p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
  perform 1 from public.estabelecimento e where e.id = p_casa for update;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'casa_id');
  end if;
  return v_just;
end $$;

create function privado.registrar_operacao_na_casa(p_operador uuid, p_motivo text, p_resultado text)
returns void language sql security definer set search_path = '' as $$
  insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
  values ('suporte', p_operador, p_motivo, privado.agora(), privado.agora(), p_resultado)
$$;

create function privado.operacao_conferir_casa(casa_id uuid, justificativa text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_casa  uuid := operacao_conferir_casa.casa_id;
  v_op    uuid := operacao_conferir_casa.operador_id;
  v_just  text := privado.exigir_operacao_na_casa(v_casa, operacao_conferir_casa.justificativa, v_op);
begin
  if exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = v_casa) then
    perform public.erro(422, 'casa_com_equipe');
  end if;
  insert into privado.casa_conferida (estabelecimento_id, conferida_em, conferida_por, justificativa)
  values (v_casa, privado.agora(), v_op, v_just)
  on conflict (estabelecimento_id) do update
    set conferida_em = excluded.conferida_em, conferida_por = excluded.conferida_por, justificativa = excluded.justificativa;
  perform privado.registrar_operacao_na_casa(v_op, 'Conferência do estabelecimento ' || v_casa || ': ' || v_just,
                                             'Estabelecimento sem ninguém conferido pela Equipe Frila.');
  return jsonb_build_object('casa_id', v_casa,
                            'situacao', case when privado.casa_travada(v_casa) then 'travada' else 'liberada' end);
end $$;

create function privado.operacao_marcar_suspensao_na_casa(casa_id uuid, usuario_id uuid, justificativa text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_casa  uuid := operacao_marcar_suspensao_na_casa.casa_id;
  v_conta uuid := operacao_marcar_suspensao_na_casa.usuario_id;
  v_op    uuid := operacao_marcar_suspensao_na_casa.operador_id;
  v_just  text := privado.exigir_operacao_na_casa(v_casa, operacao_marcar_suspensao_na_casa.justificativa, v_op);
  v_desde timestamptz;
begin
  if exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = v_casa) then
    perform public.erro(422, 'casa_com_equipe');
  end if;
  select max(o.criada_em) into v_desde from public.ocorrencia o where o.tipo = 'suspensao' and o.usuario_id = v_conta;
  if v_desde is null then
    perform public.erro(422, 'conta_sem_suspensao');
  end if;
  insert into privado.casa_saida
  values (v_casa, v_conta, privado.agora(), v_desde)
  on conflict on constraint casa_saida_pkey do update set suspensa_em = excluded.suspensa_em;
  insert into privado.casa_com_saida values (v_casa) on conflict do nothing;
  delete from privado.casa_conferida c where c.estabelecimento_id = v_casa;
  perform privado.registrar_operacao_na_casa(v_op, 'Suspensão marcada no estabelecimento ' || v_casa || ': ' || v_just,
                                             'Suspensão anterior marcada em estabelecimento sem ninguém pela Equipe Frila.');
  return jsonb_build_object('casa_id', v_casa,
                            'situacao', case when privado.casa_travada(v_casa) then 'travada' else 'liberada' end);
end $$;

-- A troca indevida: o número sai do estabelecimento novo, para o dono cadastrar. O antigo não muda.
create function privado.operacao_desfazer_troca_de_documento(casa_id uuid, justificativa text, operador_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_casa  uuid := operacao_desfazer_troca_de_documento.casa_id;
  v_op    uuid := operacao_desfazer_troca_de_documento.operador_id;
  v_just  text := privado.exigir_operacao_na_casa(v_casa, operacao_desfazer_troca_de_documento.justificativa, v_op);
  v_n     integer;
  v_tipo  text;
  v_vagas  integer;
  v_turnos integer;
  v_ate    timestamptz;
begin
  if not exists (select 1 from public.estabelecimento e where e.id = v_casa and e.documento is not null) then
    perform public.erro(422, 'casa_sem_documento');
  end if;
  if not exists (select 1 from public.membro_estabelecimento m where m.estabelecimento_id = v_casa) then
    perform public.erro(422, 'casa_sem_equipe');
  end if;
  if not exists (select 1 from privado.troca_de_documento t where t.casa_nova = v_casa) then
    perform public.erro(422, 'sem_troca');
  end if;
  if exists (select 1 from public.membro_estabelecimento m join public.usuario u on u.id = m.usuario_id
              where m.estabelecimento_id = v_casa and u.estado <> 'suspensa') then
    perform public.erro(422, 'equipe_sem_suspensao');
  end if;
  -- Tirar a equipe com vaga ou turno vivos deixaria compromisso sem ninguém: a suspensão só cancela quando a conta é a única.
  select count(*)::int, max(v.fim_em) into v_vagas, v_ate from public.vaga v
   where v.estabelecimento_id = v_casa and v.estado in ('publicada', 'preenchida') and v.fim_em > privado.agora();
  select count(*)::int, greatest(v_ate, max(p.fim_em)) into v_turnos, v_ate from public.posicao p
    join public.vaga v on v.id = p.vaga_id
   where v.estabelecimento_id = v_casa and p.estado = 'confirmada' and p.fim_em > privado.agora();
  if v_vagas > 0 or v_turnos > 0 then
    perform public.erro(422, 'ha_vaga_ou_turno_por_acontecer',
      format('%s vaga(s) publicada(s) ou preenchida(s) e %s turno(s) confirmado(s), o último até %s', v_vagas, v_turnos,
             to_char(v_ate at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI')));
  end if;
  delete from public.membro_estabelecimento m where m.estabelecimento_id = v_casa;
  get diagnostics v_n = row_count;
  v_tipo := privado.soltar_documento(v_casa);
  perform privado.registrar_operacao_na_casa(v_op, 'Troca de documento desfeita no estabelecimento ' || v_casa || ': ' || v_just,
                                             'Documento retirado de estabelecimento pela Equipe Frila.');
  return jsonb_build_object('casa_id', v_casa, 'documento', v_tipo, 'contas_retiradas', v_n);
end $$;

comment on function privado.operacao_conferir_casa(uuid, text, uuid) is
  'A equipe conferiu um estabelecimento sem ninguém: ele passa a liberar o documento. Denúncia em aberto continua segurando. Só conta da equipe, com justificativa.';
comment on function privado.operacao_marcar_suspensao_na_casa(uuid, uuid, text, uuid) is
  'Para estabelecimento que já estava sem ninguém: marca que uma conta com suspensão era da equipe, e ele passa a segurar o documento. Desfaz a conferência.';
comment on function privado.operacao_desfazer_troca_de_documento(uuid, text, uuid) is
  'Troca indevida: tira a equipe (toda suspensa antes) e o documento do estabelecimento novo, para o dono cadastrar.';

revoke all on function
  privado.registrar_saida_da_casa(), privado.registrar_troca_de_documento(), privado.trava_vence_em(uuid, boolean), privado.marcar_suspensao_na_saida(), privado.casa_com_denuncia_aberta(uuid),
  privado.casa_travada(uuid), privado.casa_pode_soltar_documento(uuid), privado.soltar_documento(uuid),
  privado.documento_travado(text), privado.preparar_cadastro_de_casa(uuid, text), privado.recusar_cadastro_de_casa(uuid),
  privado.guardar_trava_de_documento(uuid), privado.limpar_documentos_de_casa(), privado.casas_sem_ninguem(),
  privado.exigir_operacao_na_casa(uuid, text, uuid), privado.registrar_operacao_na_casa(uuid, text, text),
  privado.operacao_conferir_casa(uuid, text, uuid), privado.operacao_marcar_suspensao_na_casa(uuid, uuid, text, uuid),
  privado.operacao_desfazer_troca_de_documento(uuid, text, uuid)
  from public, anon, authenticated;
grant execute on function
  privado.limpar_documentos_de_casa(), privado.casas_sem_ninguem(), privado.operacao_conferir_casa(uuid, text, uuid),
  privado.operacao_marcar_suspensao_na_casa(uuid, uuid, text, uuid),
  privado.operacao_desfazer_troca_de_documento(uuid, text, uuid)
  to service_role;
