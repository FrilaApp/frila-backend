-- PR-10: buscar e guardar o Pix copia e cola da cobrança.
-- O código é credencial de pagamento: só existe enquanto a cobrança está `aguardando_pix` e dentro
-- do prazo, só membro da Casa lê (por função) e nunca vai para log, erro ou alerta.
-- Ordem de travas: pagamento_configuracao (só com chave recusada) -> pagamento_cobranca -> pagamento_pix.

create table privado.pagamento_pix (
  cobranca_id uuid primary key references privado.pagamento_cobranca(id) on delete cascade,
  copia_e_cola text,
  expira_em timestamptz,
  falhas integer not null default 0 check (falhas >= 0),
  proxima_tentativa_em timestamptz not null default privado.agora(),
  -- Só a busca com a marca atual conclui.
  marca uuid,
  alerta_validade_emitido boolean not null default false,
  constraint pagamento_pix_codigo_e_validade check ((copia_e_cola is null) = (expira_em is null))
);

alter table privado.pagamento_pix enable row level security;
revoke all on table privado.pagamento_pix from public, anon, authenticated;

comment on table privado.pagamento_pix is
  'Pix copia e cola por cobrança (PR-10). Sem permissão para clientes; a linha some quando a cobrança deixa de aguardar o Pix.';

-- O código some junto com a mudança de estado: pago, solto, expirado, em revisão ou fechado.
create function privado.apagar_pix_sem_uso()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  delete from privado.pagamento_pix where cobranca_id = new.id;
  return null;
end $$;

create trigger pagamento_apagar_pix
  after update of cobranca_estado on privado.pagamento_cobranca
  for each row
  when (new.cobranca_estado is distinct from 'aguardando_pix')
  execute function privado.apagar_pix_sem_uso();

-- T1: reserva UMA cobrança e devolve a marca. Quem chama faz commit antes do HTTP.
create function privado.reivindicar_busca_pix(p_conta_emissora_id text)
returns table (cobranca_id uuid, provedor_cobranca_id text, marca uuid)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  v_agora timestamptz := privado.agora();
  v_c record;
  v_marca uuid;
  v_feito uuid;
begin
  if not exists (select 1 from privado.pagamento_configuracao where id and processamento_ativo) then
    return;
  end if;

  loop
    select c.id, c.provedor_cobranca_id into v_c
      from privado.pagamento_cobranca c
      left join privado.pagamento_pix x on x.cobranca_id = c.id
     where c.cobranca_estado = 'aguardando_pix'
       and c.provedor = 'asaas'
       and c.conta_emissora_id = p_conta_emissora_id
       and c.provedor_cobranca_id is not null
       and c.pix_expira_em > v_agora
       and (x.cobranca_id is null or (x.copia_e_cola is null and x.proxima_tentativa_em <= v_agora))
     order by x.proxima_tentativa_em nulls first, c.pix_expira_em, c.id
     limit 1
       for no key update of c skip locked;
    if not found then
      return;
    end if;

    v_marca := gen_random_uuid();
    v_feito := null;
    -- A marca vale 60 s: busca que morrer no meio é retomada depois disso.
    insert into privado.pagamento_pix as x (cobranca_id, marca, proxima_tentativa_em)
    values (v_c.id, v_marca, v_agora + interval '60 seconds')
    on conflict (cobranca_id) do update
       set marca = excluded.marca, proxima_tentativa_em = excluded.proxima_tentativa_em
     where x.copia_e_cola is null and x.proxima_tentativa_em <= v_agora
    returning x.cobranca_id into v_feito;

    if v_feito is not null then
      cobranca_id := v_c.id;
      provedor_cobranca_id := v_c.provedor_cobranca_id;
      marca := v_marca;
      return next;
      return;
    end if;
  end loop;
end $$;

-- T2: trava a cobrança ANTES do Pix e reconfere estado, prazo e marca.
-- `p_copia_e_cola` nulo é falha. A validade do provedor vem sem fuso: lida como Brasília.
create function privado.concluir_busca_pix(
  p_cobranca_id uuid,
  p_marca uuid,
  p_copia_e_cola text default null,
  p_validade_provedor text default null,
  p_credencial_recusada boolean default false
)
returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_agora timestamptz := privado.agora();
  v_c privado.pagamento_cobranca;
  v_x privado.pagamento_pix;
  v_validade timestamptz;
  v_resultado text;
begin
  -- A configuração é a primeira trava.
  if p_credencial_recusada then
    perform 1 from privado.pagamento_configuracao where id for update;
  end if;

  select * into v_c from privado.pagamento_cobranca where id = p_cobranca_id for no key update;
  if not found then
    return 'descartado';
  end if;

  -- Chave recusada desliga a geração, para não nascer cobrança que ninguém consegue pagar. Só com a
  -- marca atual: recusa antiga, que chega depois da troca da chave, não desliga nada.
  if p_credencial_recusada then
    perform 1 from privado.pagamento_pix
     where cobranca_id = p_cobranca_id and marca = p_marca for update;
    if found then
      update privado.pagamento_configuracao set ativo = false where id;
      perform privado.registrar_falha_execucao('buscar_pix', 'credencial_provedor_recusada',
        jsonb_build_object('cobranca_id', p_cobranca_id));
    end if;
  end if;

  if v_c.cobranca_estado <> 'aguardando_pix' or v_c.pix_expira_em <= v_agora then
    delete from privado.pagamento_pix where cobranca_id = p_cobranca_id;
    return 'descartado';
  end if;

  select * into v_x from privado.pagamento_pix where cobranca_id = p_cobranca_id for update;
  if not found or v_x.marca is distinct from p_marca or p_marca is null then
    return 'marca_vencida';
  end if;

  if p_validade_provedor ~ '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$' then
    begin
      v_validade := p_validade_provedor::timestamp at time zone 'America/Sao_Paulo';
    exception when others then
      v_validade := null;
    end;
  end if;

  -- O tamanho é conferido aqui: violação de constraint poria a linha, com o código, no log do banco.
  if p_copia_e_cola is null or length(p_copia_e_cola) not between 1 and 1024 then
    v_resultado := 'falha';
  elsif v_validade <= v_agora then
    v_resultado := 'validade_passada';
    if not v_x.alerta_validade_emitido then
      perform privado.registrar_falha_execucao('buscar_pix', 'pix_validade_provedor_passada',
        jsonb_build_object('cobranca_id', p_cobranca_id));
    end if;
  else
    update privado.pagamento_pix
       set copia_e_cola = p_copia_e_cola,
           expira_em = least(v_c.pix_expira_em, coalesce(v_validade, v_c.pix_expira_em)),
           falhas = 0,
           marca = null
     where cobranca_id = p_cobranca_id;
    return 'guardado';
  end if;

  update privado.pagamento_pix
     set falhas = falhas + 1,
         proxima_tentativa_em = v_agora + case falhas
           when 0 then interval '5 seconds'
           when 1 then interval '15 seconds'
           when 2 then interval '30 seconds'
           else interval '60 seconds'
         end,
         marca = null,
         alerta_validade_emitido = alerta_validade_emitido or v_resultado = 'validade_passada'
   where cobranca_id = p_cobranca_id;
  return v_resultado;
end $$;

-- Leitura: só membro com conta ativa da Casa dona da cobrança. Já filtra o vencido.
create function privado.ler_pix_cobranca(p_cobranca_id uuid, p_usuario_id uuid)
returns table (copia_e_cola text, expira_em timestamptz)
language sql stable security definer set search_path = '' as $$
  select x.copia_e_cola, x.expira_em
    from privado.pagamento_pix x
    join privado.pagamento_cobranca c on c.id = x.cobranca_id
    join public.posicao p on p.id = c.posicao_id
    join public.vaga v on v.id = p.vaga_id
    join public.membro_estabelecimento m
      on m.estabelecimento_id = v.estabelecimento_id and m.usuario_id = p_usuario_id
    join public.usuario u on u.id = m.usuario_id and u.estado = 'ativa'
   where x.cobranca_id = p_cobranca_id
     and c.cobranca_estado = 'aguardando_pix'
     and c.pix_expira_em > privado.agora()
     and x.expira_em > privado.agora()
$$;

-- O prazo vence sem mudar o estado. Trava a cobrança antes do Pix, como todos.
create function privado.limpar_pix_vencidos()
returns integer language plpgsql security definer set search_path = '' as $$
declare
  v_agora timestamptz := privado.agora();
  v_id uuid;
  v_n integer := 0;
begin
  for v_id in
    select c.id
      from privado.pagamento_cobranca c
      join privado.pagamento_pix x on x.cobranca_id = c.id
     where c.pix_expira_em <= v_agora or x.expira_em <= v_agora
     order by c.id
       for no key update of c skip locked
  loop
    delete from privado.pagamento_pix x
     using privado.pagamento_cobranca c
     where x.cobranca_id = v_id and c.id = v_id and c.pix_expira_em <= v_agora;
    if not found then
      -- Só a validade do provedor passou: apaga o código e deixa buscar outro.
      update privado.pagamento_pix
         set copia_e_cola = null, expira_em = null, proxima_tentativa_em = v_agora
       where cobranca_id = v_id and expira_em <= v_agora;
    end if;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

revoke all on function privado.apagar_pix_sem_uso() from public, anon, authenticated;
revoke all on function privado.reivindicar_busca_pix(text) from public, anon, authenticated;
revoke all on function privado.concluir_busca_pix(uuid, uuid, text, text, boolean) from public, anon, authenticated;
revoke all on function privado.ler_pix_cobranca(uuid, uuid) from public, anon, authenticated;
revoke all on function privado.limpar_pix_vencidos() from public, anon, authenticated;
grant execute on function privado.reivindicar_busca_pix(text) to service_role;
grant execute on function privado.concluir_busca_pix(uuid, uuid, text, text, boolean) to service_role;
grant execute on function privado.ler_pix_cobranca(uuid, uuid) to service_role;
grant execute on function privado.limpar_pix_vencidos() to service_role;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('limpar_pix_vencidos', '* * * * *', 'select privado.limpar_pix_vencidos()');
  end if;
end $$;
