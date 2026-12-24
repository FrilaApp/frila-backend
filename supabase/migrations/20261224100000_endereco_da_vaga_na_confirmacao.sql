-- Endereço da vaga antes da confirmação do turno (contrato 0.2.131).
--
-- A regra, para o profissional que não tem turno confirmado na vaga:
--   * casa com CNPJ (documento de 14 caracteres): endereço, ponto e distância;
--   * qualquer outra casa: a região administrativa, uma faixa de distância e o centro da região;
--   * quem recebe no local, em toda casa: só depois da confirmação.
-- Quem tem o turno confirmado (ou cumprido) e os membros da casa recebem tudo. Turno cancelado volta à regra acima.
--
-- `vaga.ponto_publico` é a única fonte do que se calcula para quem ainda não confirmou: ordem, filtro, distância,
-- faixa e raio dos avisos. Na casa com CNPJ é o ponto da vaga; nas outras, o centro da região, que não depende da casa.
-- `vaga.mostra_endereco` guarda qual dos dois casos vale, para a lista ter um índice por caso.

set local lock_timeout = '5s';

-- ── 1. Centro de cada região administrativa ────────────────────────────────────
-- Um ponto fixo e público por região, igual para todas as casas dela e nunca calculado a partir delas.
-- censo_2022: média dos pontos dos setores censitários da região, com o peso da população (IBGE, Censo 2022, malha de
-- setores com atributos, DF_setores_CD2022.gpkg, variável v0001). O centro da população, e não o da área, porque em
-- região com muita área rural os dois ficam a quilômetros um do outro.
-- regiao_de_origem: região criada depois da malha de 2022; vale o centro da região de que ela saiu.
create table privado.centro_da_regiao (
  regiao_id smallint primary key references public.regiao_administrativa (id),
  ponto     extensions.geography(point, 4326) not null,
  fonte     text not null constraint centro_da_regiao_fonte_check check (fonte in ('censo_2022', 'regiao_de_origem'))
);
alter table privado.centro_da_regiao enable row level security;
revoke all on privado.centro_da_regiao from public, anon, authenticated;
comment on table privado.centro_da_regiao is
  'Centro da população de cada região administrativa (IBGE, Censo 2022). É o ponto de referência da vaga de casa sem CNPJ para quem não tem o turno confirmado.';

insert into privado.centro_da_regiao (regiao_id, ponto, fonte)
select r.id, extensions.st_setsrid(extensions.st_makepoint(c.longitude, c.latitude), 4326)::extensions.geography, c.fonte
  from (values
  ('Plano Piloto', -15.782504, -47.894954, 'censo_2022'),
  ('Gama', -16.007747, -48.068407, 'censo_2022'),
  ('Taguatinga', -15.825499, -48.069223, 'censo_2022'),
  ('Brazlândia', -15.674468, -48.180938, 'censo_2022'),
  ('Sobradinho', -15.656492, -47.788584, 'censo_2022'),
  ('Planaltina', -15.628770, -47.650456, 'censo_2022'),
  ('Paranoá', -15.793448, -47.743613, 'censo_2022'),
  ('Núcleo Bandeirante', -15.872782, -47.970351, 'censo_2022'),
  ('Ceilândia', -15.815937, -48.122821, 'censo_2022'),
  ('Guará', -15.832461, -47.978489, 'censo_2022'),
  ('Cruzeiro', -15.793475, -47.938052, 'censo_2022'),
  ('Samambaia', -15.877978, -48.096192, 'censo_2022'),
  ('Santa Maria', -16.022644, -48.008500, 'censo_2022'),
  ('São Sebastião', -15.910839, -47.767026, 'censo_2022'),
  ('Recanto das Emas', -15.917786, -48.090404, 'censo_2022'),
  ('Lago Sul', -15.840850, -47.853641, 'censo_2022'),
  ('Riacho Fundo', -15.884749, -48.014045, 'censo_2022'),
  ('Lago Norte', -15.731509, -47.855310, 'censo_2022'),
  ('Candangolândia', -15.852483, -47.950801, 'censo_2022'),
  ('Águas Claras', -15.837219, -48.026216, 'censo_2022'),
  ('Riacho Fundo II', -15.911446, -48.043578, 'censo_2022'),
  ('Sudoeste/Octogonal', -15.798749, -47.929148, 'censo_2022'),
  ('Varjão', -15.709296, -47.878259, 'censo_2022'),
  ('Park Way', -15.896437, -47.964064, 'censo_2022'),
  ('SCIA', -15.779370, -47.993697, 'censo_2022'),
  ('Sobradinho II', -15.642982, -47.844339, 'censo_2022'),
  ('Jardim Botânico', -15.887981, -47.797863, 'censo_2022'),
  ('Itapoã', -15.746575, -47.765827, 'censo_2022'),
  ('SIA', -15.790010, -47.967828, 'censo_2022'),
  ('Vicente Pires', -15.801599, -48.030065, 'censo_2022'),
  ('Fercal', -15.591701, -47.875561, 'censo_2022'),
  ('Sol Nascente/Pôr do Sol', -15.828225, -48.137804, 'censo_2022'),
  ('Arniqueira', -15.862765, -48.014209, 'censo_2022'),
  ('Arapoanga', -15.628770, -47.650456, 'regiao_de_origem'),
  ('Água Quente', -15.917786, -48.090404, 'regiao_de_origem'),
  ('26 de Setembro', -15.801599, -48.030065, 'regiao_de_origem'),
  ('Ponte Alta', -16.007747, -48.068407, 'regiao_de_origem')
  ) as c (nome, latitude, longitude, fonte)
  join public.regiao_administrativa r on r.nome = c.nome;

-- ── 2. A regra, num lugar só ───────────────────────────────────────────────────
-- Textos provisórios, no lugar do que ainda não aparece. Trocar o texto é trocar só esta função.
create function privado.texto_antes_da_confirmacao(campo text)
returns text language sql immutable set search_path to '' as $$
  select case campo
    when 'local'             then 'Endereço após a confirmação'
    when 'responsavel_local' then 'Informado após a confirmação'
  end
$$;

-- Documento vazio ou de outro tamanho não mostra o endereço.
create function privado.casa_mostra_endereco(estab uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select coalesce((select length(e.documento) = 14 from public.estabelecimento e where e.id = estab), false)
$$;

create function privado.turno_confirmado_na_vaga(vaga uuid, prof uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from public.posicao p
                  where p.vaga_id = vaga
                    and p.profissional_id = prof
                    and p.estado in ('confirmada', 'cumprida'))
$$;

-- Usada pela política `vaga_leitura`: a pergunta é sempre sobre quem está na sessão.
create function privado.tenho_turno_confirmado_na_vaga(vaga uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.turno_confirmado_na_vaga(vaga, privado.meu_profissional_id())
$$;

create function privado.ponto_publico(estab uuid, regiao text, ponto extensions.geography)
returns extensions.geography language sql stable security definer set search_path to '' as $$
  select case when privado.casa_mostra_endereco(estab) then ponto
              else (select c.ponto from privado.centro_da_regiao c
                      join public.regiao_administrativa r on r.id = c.regiao_id
                     where r.nome = regiao) end
$$;

create function privado.faixa_de_distancia(metros double precision)
returns text language sql immutable set search_path to '' as $$
  select case when metros is null then null
              when metros <= 5000 then 'ate_5_km'
              when metros <= 15000 then 'de_5_a_15_km'
              else 'mais_de_15_km' end
$$;

-- ── 3. O ponto público da vaga ─────────────────────────────────────────────────
alter table public.vaga
  add column ponto_publico   extensions.geography(point, 4326),
  add column mostra_endereco boolean;
comment on column public.vaga.ponto_publico is
  'Ponto usado para quem não tem o turno confirmado: o da vaga na casa com CNPJ, o centro da região nas outras. Mantido pelo gatilho vaga_ponto_publico; não se grava à mão.';
comment on column public.vaga.mostra_endereco is
  'A casa tem CNPJ: o endereço aparece antes da confirmação do turno. Mantido pelo gatilho vaga_ponto_publico.';

create function privado.definir_ponto_publico_da_vaga()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  new.mostra_endereco := privado.casa_mostra_endereco(new.estabelecimento_id);
  new.ponto_publico := privado.ponto_publico(new.estabelecimento_id, new.regiao_administrativa, new.ponto);
  -- Região que entrou no catálogo sem centro: a vaga é recusada. O ponto da casa nunca serve de reserva.
  if new.ponto_publico is null then
    perform public.erro(422, 'campo_invalido', 'regiao_administrativa');
  end if;
  return new;
end $$;

create trigger vaga_ponto_publico
  before insert or update of estabelecimento_id, regiao_administrativa, ponto, ponto_publico, mostra_endereco on public.vaga
  for each row execute function privado.definir_ponto_publico_da_vaga();

update public.vaga set ponto_publico = ponto;  -- o gatilho calcula o valor certo de cada linha
alter table public.vaga
  alter column ponto_publico set not null,
  alter column mostra_endereco set not null;

-- O documento da casa mudou de tipo: as vagas dela passam para a regra nova na mesma transação.
create function privado.refazer_ponto_publico_da_casa()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  update public.vaga v set ponto_publico = v.ponto where v.estabelecimento_id = new.id;
  return null;
end $$;

create trigger estabelecimento_documento_refaz_vagas
  after update of documento on public.estabelecimento
  for each row when ((length(old.documento) = 14) is distinct from (length(new.documento) = 14))
  execute function privado.refazer_ponto_publico_da_casa();

-- Um índice por caso, para a ordem da lista; o do ponto da vaga perde o único leitor.
create index vaga_publicada_com_endereco on public.vaga using gist (ponto_publico) where estado = 'publicada' and mostra_endereco;
-- Sem endereço à mostra, todas as vagas da região têm o mesmo ponto: o índice por distância empataria milhares de linhas.
-- A lista ordena as regiões e, dentro de cada uma, lê por `id`.
create index vaga_publicada_sem_endereco on public.vaga (regiao_administrativa, id) where estado = 'publicada' and not mostra_endereco;
drop index public.vaga_ponto_publicada;

-- ── 4. O que cada leitor recebe ────────────────────────────────────────────────
-- `tudo`: o leitor é membro da casa ou tem o turno confirmado na vaga.
create function privado.local_da_vaga(v public.vaga, tudo boolean)
returns text language sql stable security definer set search_path to '' as $$
  select case when tudo or v.mostra_endereco then v.local
              else privado.texto_antes_da_confirmacao('local') end
$$;

create function privado.ponto_da_vaga(v public.vaga, tudo boolean)
returns extensions.geography language sql immutable set search_path to '' as $$
  select case when tudo then v.ponto else v.ponto_publico end
$$;

create function privado.responsavel_da_vaga(v public.vaga, tudo boolean)
returns text language sql stable security definer set search_path to '' as $$
  select case when tudo then v.responsavel_local
              else privado.texto_antes_da_confirmacao('responsavel_local') end
$$;

-- Com o endereço à mostra, a distância até a vaga; sem ele, a distância até o centro da região, em degraus de 5 km.
-- A medida é na esfera (`false`), a mesma do operador `<->` que o índice usa. No elipsoide o número muda até 0,5%, e a
-- página cortada pelo índice deixaria de bater com a ordem que a pessoa lê.
create function privado.distancia_da_vaga_km(v public.vaga, tudo boolean, ref extensions.geography)
returns numeric language sql stable security definer set search_path to '' as $$
  select case when tudo or v.mostra_endereco
              then round((extensions.st_distance(v.ponto, ref, false) / 1000)::numeric, 2)
              else greatest(5, ceil(extensions.st_distance(v.ponto_publico, ref, false) / 5000) * 5)::numeric end
   where ref is not null
$$;

-- O que a lista confere em cada vaga, além do estado, da função, do dia e da distância.
create function privado.vaga_na_lista(v public.vaga, uid uuid, demo boolean, agora timestamptz)
returns boolean language sql stable security definer set search_path to '' as $$
  select not privado.vaga_oculta(v.id)
     and (v.inicio_em > agora or privado.posicoes_candidataveis(v.id, agora) > 0)
     and exists (select 1 from public.usuario u where u.id = v.publicado_por and u.demonstracao = demo)
     and not privado.bloqueado_com_estabelecimento(uid, v.estabelecimento_id)
$$;

revoke all on function
  privado.refazer_ponto_publico_da_casa(), privado.vaga_na_lista(public.vaga, uuid, boolean, timestamptz),
  privado.texto_antes_da_confirmacao(text), privado.casa_mostra_endereco(uuid),
  privado.turno_confirmado_na_vaga(uuid, uuid), privado.tenho_turno_confirmado_na_vaga(uuid),
  privado.ponto_publico(uuid, text, extensions.geography), privado.faixa_de_distancia(double precision),
  privado.definir_ponto_publico_da_vaga(), privado.local_da_vaga(public.vaga, boolean),
  privado.ponto_da_vaga(public.vaga, boolean), privado.responsavel_da_vaga(public.vaga, boolean),
  privado.distancia_da_vaga_km(public.vaga, boolean, extensions.geography)
from public, anon, authenticated;
grant execute on function privado.tenho_turno_confirmado_na_vaga(uuid) to authenticated;

-- ── 5. Leitura direta da tabela: a casa e quem tem o turno confirmado ──────────
-- Quem procura turno lê por `vagas_abertas` e `detalhe_vaga`.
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
-- A política deixou de chamar estas três; quem as chama agora são só funções `security definer`.
revoke execute on function
  privado.ocupa_posicao_na_vaga(uuid), privado.candidatou_na_vaga(uuid), privado.vaga_oculta(uuid)
from authenticated;

-- ── 6. A lista ─────────────────────────────────────────────────────────────────
create or replace function public.vagas_abertas(latitude numeric DEFAULT NULL::numeric, longitude numeric DEFAULT NULL::numeric, funcao_id uuid DEFAULT NULL::uuid, data date DEFAULT NULL::date, distancia_max_km numeric DEFAULT NULL::numeric, limite integer DEFAULT 30, deslocamento integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
declare
  v_uid   uuid := (select auth.uid());
  v_prof  uuid;
  v_ref   extensions.geography;
  v_demo  boolean;
  v_raio  double precision;
  v_agora timestamptz := privado.agora();
begin
  if v_uid is null then perform public.erro(401, 'nao_autenticado'); end if;
  perform privado.exigir_perfil('profissional');
  if vagas_abertas.limite is null or vagas_abertas.limite < 1 or vagas_abertas.limite > 100 then
    perform public.erro(422, 'campo_invalido', 'limite');
  end if;
  if vagas_abertas.deslocamento is null or vagas_abertas.deslocamento < 0 then
    perform public.erro(422, 'campo_invalido', 'deslocamento');
  end if;
  if vagas_abertas.latitude is not null or vagas_abertas.longitude is not null then
    v_ref := privado.ponto_do_json(
      jsonb_build_object('latitude', vagas_abertas.latitude, 'longitude', vagas_abertas.longitude), 'latitude');
  else
    select p.ponto_base into v_ref from public.profissional p where p.usuario_id = v_uid;
    if v_ref is null then perform public.erro(422, 'campo_obrigatorio', 'latitude'); end if;
  end if;
  v_prof := privado.meu_profissional_id();
  v_demo := privado.conta_de_demonstracao();
  v_raio := case when vagas_abertas.distancia_max_km is null then null else vagas_abertas.distancia_max_km * 1000 end;

  -- A ordem é a da distância que a pessoa lê. Ela mistura metros (casa com endereço à mostra) e degraus de 5 km até o
  -- centro da região (as outras), e por isso nenhum índice sozinho a dá. Cada grupo sai do seu índice, já na ordem dele,
  -- até o fim da página pedida; juntar e reordenar esses poucos dá a mesma página que ordenar todas as vagas.
  return coalesce((
    with perto as (
      -- 1. Endereço à mostra.
      (select v.id, false as confirmado, v.ponto_publico operator(extensions.<->) v_ref as metros
         from public.vaga v
        where v.estado = 'publicada' and v.mostra_endereco
          and v.origem = 'publicacao'
          and (vagas_abertas.funcao_id is null or v.funcao_id = vagas_abertas.funcao_id)
          and (vagas_abertas.data is null or (v.inicio_em at time zone 'America/Sao_Paulo')::date = vagas_abertas.data)
          and (v_raio is null or extensions.st_dwithin(v.ponto_publico, v_ref, v_raio, false))
          and privado.vaga_na_lista(v.*, v_uid, v_demo, v_agora)
        order by v.ponto_publico operator(extensions.<->) v_ref, v.id
        limit vagas_abertas.limite + vagas_abertas.deslocamento)
      union all
      -- 2. Sem endereço à mostra: da região de centro mais perto para a mais longe, até encher a página.
      (select x.id, false, c.metros
         from (select r.nome, k.ponto operator(extensions.<->) v_ref as metros
                 from privado.centro_da_regiao k
                 join public.regiao_administrativa r on r.id = k.regiao_id
                where v_raio is null or extensions.st_dwithin(k.ponto, v_ref, v_raio, false)
                order by metros
               offset 0) c
        cross join lateral (
               select v.id
                 from public.vaga v
                where v.regiao_administrativa = c.nome
                  and v.estado = 'publicada' and not v.mostra_endereco
                  and v.origem = 'publicacao'
                  and (vagas_abertas.funcao_id is null or v.funcao_id = vagas_abertas.funcao_id)
                  and (vagas_abertas.data is null or (v.inicio_em at time zone 'America/Sao_Paulo')::date = vagas_abertas.data)
                  and not privado.turno_confirmado_na_vaga(v.id, v_prof)
                  and privado.vaga_na_lista(v.*, v_uid, v_demo, v_agora)
                order by v.id
                limit vagas_abertas.limite + vagas_abertas.deslocamento) x
        order by c.metros, x.id
        limit vagas_abertas.limite + vagas_abertas.deslocamento)
      union all
      -- 3. As deste grupo em que a pessoa já tem o turno confirmado: ela recebe a distância até a vaga.
      (select v.id, true, extensions.st_distance(v.ponto, v_ref, false)
         from public.vaga v
        where v.id in (select p.vaga_id from public.posicao p where p.profissional_id = v_prof and p.estado in ('confirmada', 'cumprida'))
          and v.estado = 'publicada' and not v.mostra_endereco
          and v.origem = 'publicacao'
          and (vagas_abertas.funcao_id is null or v.funcao_id = vagas_abertas.funcao_id)
          and (vagas_abertas.data is null or (v.inicio_em at time zone 'America/Sao_Paulo')::date = vagas_abertas.data)
          and (v_raio is null or extensions.st_dwithin(v.ponto, v_ref, v_raio, false))
          and privado.vaga_na_lista(v.*, v_uid, v_demo, v_agora))
    ), pagina as (
      select p.id, p.confirmado, d.km, row_number() over (order by d.km, p.metros, p.id) as ordem
        from perto p
        join public.vaga v on v.id = p.id
       cross join lateral (select privado.distancia_da_vaga_km(v.*, p.confirmado, v_ref) as km) d
       order by d.km, p.metros, p.id
       limit vagas_abertas.limite offset vagas_abertas.deslocamento
    )
    select jsonb_agg(jsonb_build_object(
             'id', v.id, 'funcao', privado.funcao_em_json(f.*),
             'estabelecimento', privado.estabelecimento_publico(v.estabelecimento_id),
             'inicio_em', v.inicio_em, 'fim_em', v.fim_em, 'local', privado.local_da_vaga(v.*, g.confirmado),
             'regiao_administrativa', v.regiao_administrativa,
             'distancia_km', g.km,
             'distancia_faixa', privado.faixa_de_distancia(
               extensions.st_distance(privado.ponto_da_vaga(v.*, g.confirmado), v_ref, false)),
             'endereco_liberado', g.confirmado or v.mostra_endereco,
             'valor_centavos', v.valor_centavos,
             'posicoes_abertas', privado.posicoes_candidataveis(v.id, v_agora),
             'inclusos', privado.inclusos_em_json(v.*), 'modo', v.modo) order by g.ordem)
      from pagina g
      join public.vaga v   on v.id = g.id
      join public.funcao f on f.id = v.funcao_id
  ), '[]'::jsonb);
end $function$;

-- ── 7. O detalhe ───────────────────────────────────────────────────────────────
create or replace function public.detalhe_vaga(vaga_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
declare
  v_uid  uuid := (select auth.uid());
  v_ref  extensions.geography;
  v_demo boolean;
  v_tudo boolean;
  v      public.vaga%rowtype;
  v_f    public.funcao%rowtype;
begin
  if v_uid is null then
    perform public.erro(401, 'nao_autenticado');
  end if;
  perform privado.exigir_perfil('profissional');

  if detalhe_vaga.vaga_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'vaga_id');
  end if;

  v_demo := privado.conta_de_demonstracao();

  select * into v from public.vaga g where g.id = detalhe_vaga.vaga_id;
  if not found then
    perform public.erro(404, 'nao_encontrado');
  end if;

  -- Vaga direta (0.2.55): 404 indistinguível de inexistente para quem não é da casa nem
  -- ocupa a posição. O profissional chamado, antes do aceite, lê só por detalhe_chamada.
  if v.origem = 'chamada_direta'
     and not privado.eh_membro(v.estabelecimento_id)
     and not privado.ocupa_posicao_na_vaga(v.id) then
    perform public.erro(404, 'nao_encontrado');
  end if;

  if not exists (select 1 from public.usuario u
                  where u.id = v.publicado_por and u.demonstracao = v_demo) then
    perform public.erro(404, 'nao_encontrado');
  end if;

  if privado.bloqueado_com_estabelecimento(v_uid, v.estabelecimento_id) then
    perform public.erro(404, 'nao_encontrado');
  end if;

  -- Ocultada pela Equipe Frila: some para quem procura turno. Quem já está nela (o
  -- confirmado segue confirmado, a candidatura segue pendente) ainda a abre, com
  -- `oculta: true` (contrato 0.2.23).
  if privado.vaga_oculta(v.id)
     and not privado.ocupa_posicao_na_vaga(v.id)
     and not privado.candidatou_na_vaga(v.id) then
    perform public.erro(404, 'nao_encontrado');
  end if;

  select * into v_f from public.funcao f where f.id = v.funcao_id;

  select p.ponto_base into v_ref from public.profissional p where p.usuario_id = v_uid;

  -- 0.2.131: o endereço da casa com CPF e o nome de quem recebe vêm com a confirmação do turno.
  v_tudo := privado.eh_membro(v.estabelecimento_id)
            or privado.turno_confirmado_na_vaga(v.id, privado.meu_profissional_id());

  return jsonb_build_object(
    'id',                    v.id,
    'estabelecimento',       privado.estabelecimento_publico(v.estabelecimento_id),
    'funcao',                privado.funcao_em_json(v_f.*),
    'inicio_em',             v.inicio_em,
    'fim_em',                v.fim_em,
    'local',                 privado.local_da_vaga(v, v_tudo),
    'regiao_administrativa', v.regiao_administrativa,
    'ponto',                 privado.ponto_em_json(privado.ponto_da_vaga(v, v_tudo)),
    'distancia_km',          privado.distancia_da_vaga_km(v, v_tudo, v_ref),
    'distancia_faixa',       privado.faixa_de_distancia(extensions.st_distance(privado.ponto_da_vaga(v, v_tudo), v_ref, false)),
    'endereco_liberado',     v_tudo or v.mostra_endereco,
    'valor_centavos',        v.valor_centavos,
    'posicoes',              v.posicoes,
    'posicoes_abertas',      privado.posicoes_candidataveis(v.id, privado.agora()),
    'inclusos',              privado.inclusos_em_json(v.*),
    'responsavel_local',     privado.responsavel_da_vaga(v, v_tudo),
    'traje',                 v.traje,
    'participa_rateio',      v.participa_rateio,
    'observacoes',           v.observacoes,
    'modo',                  v.modo,
    'estado',                v.estado,
    'oculta',                privado.vaga_oculta(v.id),
    'publicado_em',          v.publicado_em,
    -- 0.2.55 / 0.2.56 (Vaga.origem, Vaga.vaga_origem_id): de onde a vaga nasceu e, na vaga normal criada a partir de uma direta, o id da direta.
    'origem',                v.origem,
    'vaga_origem_id',        v.vaga_origem_id);
end $function$;

-- ── 8. Candidatura e turno ─────────────────────────────────────────────────────
create or replace function privado.candidatura_em_json(candidatura uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'id',        c.id,
    'vaga',      jsonb_build_object(
                   'id',                    v.id,
                   'funcao',                f.nome,
                   'local',                 privado.local_da_vaga(v.*, privado.turno_confirmado_na_vaga(v.id, c.profissional_id)),
                   'regiao_administrativa', v.regiao_administrativa,
                   'inicio_em',             v.inicio_em,
                   'fim_em',                v.fim_em,
                   'valor_centavos',        v.valor_centavos),
    'estado',    c.estado,
    'criada_em', c.criada_em,
    'turno_id',  case
                   when c.estado = 'aceita' then (
                     select t.id
                       from public.turno t
                      where t.posicao_id = c.posicao_id
                   )
                   else null
                 end)
    from public.candidatura c
    join public.posicao x on x.id = c.posicao_id
    join public.vaga v    on v.id = x.vaga_id
    join public.funcao f  on f.id = v.funcao_id
   where c.id = candidatura
$function$;

create or replace function privado.turno_em_json(turno uuid, autor uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'id',         t.id,
    'posicao_id', t.posicao_id,
    'confirmado_em', p.confirmado_em,
    'vaga', jsonb_build_object(
      'id',                    v.id,
      'origem',                v.origem,
      'funcao',                f.nome,
      'local',                 privado.local_da_vaga(v.*,
                                 -- A casa lê sempre; o profissional, enquanto o turno está de pé ou foi cumprido.
                                 exists (select 1 from public.membro_estabelecimento m
                                          where m.estabelecimento_id = v.estabelecimento_id and m.usuario_id = autor)
                                 or (privado.usuario_do_profissional(p.profissional_id) = autor
                                     and p.estado in ('confirmada', 'cumprida'))),
      'regiao_administrativa', v.regiao_administrativa,
      'ponto',                 case
                                 -- 1. Membro do estabelecimento da vaga: lê coordenadas da própria casa
                                 when exists (
                                   select 1 from public.membro_estabelecimento m
                                    where m.estabelecimento_id = v.estabelecimento_id
                                      and m.usuario_id = autor
                                 )
                                   and v.ponto is not null
                                   then privado.ponto_em_json(v.ponto)
                                 -- 2. Profissional alocado no turno:
                                 --    - Visível enquanto confirmado (futuro / em andamento, LGPD art. 7º, V)
                                 --    - Visível se cumprido e presença verificada (LGPD art. 7º, VI)
                                 when privado.usuario_do_profissional(p.profissional_id) = autor
                                   and (
                                     p.estado = 'confirmada'
                                     or (p.estado = 'cumprida' and t.verificacao = 'verificado')
                                   )
                                   and v.ponto is not null
                                   then privado.ponto_em_json(v.ponto)
                                 -- 3. Nos demais casos (cancelado, não verificado, ou terceiros): nulo (LGPD art. 6º, III)
                                 else null
                               end,
      'inicio_em',             v.inicio_em,
      'fim_em',                v.fim_em,
      'valor_centavos',        v.valor_centavos),
    'contraparte', case
      when privado.usuario_do_profissional(p.profissional_id) = autor
        then privado.estabelecimento_publico(v.estabelecimento_id)
        -- 0.2.89: o nome segue o leitor (`autor`), não `auth.uid()`. A exportação (`privado.meus_dados`) roda pelo
        -- service_role, sem JWT; sem isto o nome saía curto ("Maria L.") para o contratante com turno (#519).
        else privado.perfil_publico_profissional(p.profissional_id)
             || jsonb_build_object('nome', privado.nome_do_profissional_para(p.profissional_id, autor)) end,
    'contato_visivel_ate',     null,
    'a_caminho_em',            t.a_caminho_em,
    'checkin_em',              t.checkin_em,
    'checkin_tipo',            t.checkin_tipo,
    'checkin_distancia_m',     t.checkin_distancia_m,
    'checkin_confirmado_em',   t.checkin_confirmado_em,
    'checkout_em',             t.checkout_em,
    'checkout_distancia_m',    t.checkout_distancia_m,
    'verificacao',             t.verificacao,
    'valor_acordado_centavos', t.valor_acordado_centavos,
    'pode_avaliar',            privado.pode_avaliar(t.id, autor),
    'estado',                  p.estado,
    'avaliacao',               (
      select jsonb_build_object(
        'turno_id',  a.turno_id,
        'resposta',  a.resposta,
        'criada_em', a.criada_em
      )
      from public.avaliacao a
      where a.turno_id = t.id
        and a.alvo_tipo = case
          when privado.usuario_do_profissional(p.profissional_id) = autor then 'estabelecimento'
          else 'profissional'
        end
    ),
    'cancelamento',            case
                                 when p.estado = 'cancelada'
                                   then privado.cancelamento_do_turno(p.id)
                                 else null
                               end)
    from public.turno t
    join public.posicao p on p.id = t.posicao_id
    join public.vaga v    on v.id = p.vaga_id
    join public.funcao f  on f.id = v.funcao_id
   where t.id = turno
$function$;

-- ── 9. Chamada direta ──────────────────────────────────────────────────────────
create or replace function public.detalhe_chamada(chamada_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid         uuid := (select auth.uid());
  v_c           public.chamada%rowtype;
  v_v           public.vaga%rowtype;
  v_f           public.funcao%rowtype;
  v_e           public.estabelecimento%rowtype;
  v_prof        public.profissional%rowtype;
  v_eh_prof     boolean := false;
  v_eh_membro   boolean := false;
  v_tudo        boolean;
  v_faixa       text := null;
  v_conta_nova  boolean;
  v_outra_parte jsonb;
  v_res         jsonb;
  v_turno_id    uuid;
begin
  if v_uid is null then perform public.erro(401, 'nao_autenticado'); end if;
  if not coalesce((select rec.ligado from privado.recurso rec where rec.chave = 'chamada_direta'), false) then
    perform public.erro(403, 'sem_permissao', 'recurso_desligado');
  end if;
  -- Conta anonimizada (excluída) é 401 e suspensa é 403, pela mesma porta das outras RPCs (RF25,
  -- RN13). O JWT pode seguir válido depois da exclusão: a recusa tem de vir do banco.
  perform privado.exigir_conta_ativa();
  if detalhe_chamada.chamada_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'chamada_id');
  end if;

  select * into v_c from public.chamada where id = detalhe_chamada.chamada_id;
  if not found then perform public.erro(404, 'nao_encontrado'); end if;

  select * into v_v from public.vaga where id = v_c.vaga_id;
  select * into v_f from public.funcao where id = v_v.funcao_id;
  select * into v_e from public.estabelecimento where id = v_c.estabelecimento_id;
  select * into v_prof from public.profissional where id = v_c.profissional_id;

  if v_prof.usuario_id = v_uid then v_eh_prof := true; end if;
  if privado.eh_membro(v_c.estabelecimento_id) then v_eh_membro := true; end if;

  -- Apenas as partes autorizadas e sem bloqueio mútuo (RF26)
  if (not v_eh_prof and not v_eh_membro)
     or privado.bloqueado_com_estabelecimento(v_prof.usuario_id, v_c.estabelecimento_id) then
    perform public.erro(404, 'nao_encontrado');
  end if;

  v_tudo := v_eh_membro or privado.turno_confirmado_na_vaga(v_c.vaga_id, v_c.profissional_id);

  -- Conta nova se estabelecimento não tem turnos cumpridos/verificados
  v_conta_nova := not exists (
    select 1 from public.turno t
      join public.posicao pos on pos.id = t.posicao_id
      join public.vaga vg on vg.id = pos.vaga_id
     where vg.estabelecimento_id = v_c.estabelecimento_id
       and pos.estado = 'cumprida'
       and t.verificacao = 'verificado'
  );

  if v_eh_prof then
    v_outra_parte := privado.estabelecimento_publico(v_c.estabelecimento_id)
                     || privado.foto_de_perfil_projecao(null, v_c.estabelecimento_id, v_uid);
    if v_prof.ponto_base is not null and v_v.ponto is not null then
      v_faixa := privado.faixa_de_distancia(
        extensions.st_distance(v_prof.ponto_base, privado.ponto_da_vaga(v_v, v_tudo), false));
    end if;
  else
    v_outra_parte := privado.perfil_publico_profissional(v_c.profissional_id)
                     || privado.foto_de_perfil_projecao(v_c.profissional_id, null, v_uid);
  end if;

  v_res := jsonb_build_object(
    'id',                     v_c.id,
    'vaga_id',                v_c.vaga_id,
    'profissional_id',        v_c.profissional_id,
    'estabelecimento_id',     v_c.estabelecimento_id,
    'estado',                 v_c.estado,
    'recado',                 v_c.recado,
    'motivo_recusa',          v_c.motivo_recusa,
    'expira_em',              v_c.expira_em,
    'respondida_em',          v_c.respondida_em,
    'criada_em',              v_c.criada_em,
    'funcao',                 jsonb_build_object('id', v_f.id, 'nome', v_f.nome, 'categoria', v_f.categoria),
    'inicio_em',              v_v.inicio_em,
    'fim_em',                 v_v.fim_em,
    'valor_centavos',         v_v.valor_centavos,
    'outra_parte',            v_outra_parte,
    'tipo_estabelecimento',   v_e.tipo,
    'conta_nova',             v_conta_nova,
    'regiao_administrativa',  v_v.regiao_administrativa,
    'distancia_faixa',        v_faixa,
    'inclui_refeicao',        v_v.inclui_refeicao,
    'inclui_transporte',      v_v.inclui_transporte,
    'exige_material_proprio', v_v.exige_material_proprio
  );

  -- Endereço e ponto só liberados com estado = 'aceita' (RN36). Nunca telefone.
  if v_c.estado = 'aceita' then
    -- O turno que o aceite criou na posição da vaga (o mesmo `turno_id` que `responder_chamada` devolveu, 0.2.56).
    select t.id into v_turno_id
      from public.turno t
      join public.posicao pos on pos.id = t.posicao_id
     where pos.vaga_id = v_c.vaga_id and pos.profissional_id = v_c.profissional_id
     limit 1;
    v_res := v_res || jsonb_build_object(
      'local',             privado.local_da_vaga(v_v, v_tudo),
      'ponto',             privado.ponto_em_json(privado.ponto_da_vaga(v_v, v_tudo)),
      'responsavel_local', privado.responsavel_da_vaga(v_v, v_tudo)
    ) || case when v_turno_id is not null then jsonb_build_object('turno_id', v_turno_id) else '{}'::jsonb end;
  end if;

  return v_res;
end $function$;

create or replace function public.responder_chamada(chamada_id uuid DEFAULT NULL::uuid, resposta text DEFAULT NULL::text, motivo_recusa text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
declare
  v_uid       uuid := (select auth.uid());
  v_agora     timestamptz;
  v_prof      uuid;
  v_c         public.chamada%rowtype;
  v_vaga      public.vaga%rowtype;
  v_pos_id    uuid;
  v_turno_id  uuid;
  v_outra     record;
  v_local     text;
  v_ponto     extensions.geography;
  v_resp      text;
begin
  if v_uid is null then perform public.erro(401, 'nao_autenticado'); end if;

  if not coalesce((select r.ligado from privado.recurso r where r.chave = 'chamada_direta'), false) then
    perform public.erro(403, 'sem_permissao', 'recurso_desligado');
  end if;

  perform privado.exigir_perfil('profissional');

  if responder_chamada.chamada_id is null then
    perform public.erro(422, 'campo_obrigatorio', 'chamada_id');
  end if;

  if responder_chamada.resposta is null then
    perform public.erro(422, 'campo_obrigatorio', 'resposta');
  end if;

  if responder_chamada.resposta not in ('aceitar', 'recusar') then
    perform public.erro(422, 'campo_invalido', 'resposta');
  end if;

  if responder_chamada.resposta = 'recusar' and responder_chamada.motivo_recusa is not null
     and responder_chamada.motivo_recusa not in ('agenda', 'distancia', 'valor', 'tipo_de_servico', 'outro') then
    perform public.erro(422, 'campo_invalido', 'motivo_recusa');
  end if;

  select p.id into v_prof from public.profissional p where p.usuario_id = v_uid;
  if v_prof is null then
    perform public.erro(404, 'nao_encontrado');
  end if;

  select * into v_c from public.chamada c
   where c.id = responder_chamada.chamada_id and c.profissional_id = v_prof;
  if not found then
    perform public.erro(404, 'nao_encontrado');
  end if;

  v_agora := privado.agora();

  -- ── Conferências em ordem fixa (contrato 0.2.55, linhas 3460-3468) ─────────────

  -- (1) Bloqueio mútuo: 404 e a chamada aberta vira encerrada (RF26)
  if privado.bloqueado_com_estabelecimento(v_uid, v_c.estabelecimento_id) then
    if v_c.estado = 'aberta' then
      update public.chamada
         set estado = 'encerrada',
             respondida_em = coalesce(respondida_em, v_agora)
       where id = v_c.id;
    end if;
    perform public.erro(404, 'nao_encontrado');
  end if;

  -- (2) Suspensão do profissional: 403 conta_suspensa e chamada aberta vira cancelada (CD-C18)
  if exists (select 1 from public.usuario u where u.id = v_uid and u.estado = 'suspensa') then
    if v_c.estado = 'aberta' then
      update public.chamada
         set estado = 'cancelada',
             respondida_em = coalesce(respondida_em, v_agora)
       where id = v_c.id;
    end if;
    perform public.erro(403, 'sem_permissao', 'conta_suspensa');
  end if;

  -- (3) Prazo pelo relógio do servidor: agora >= expira_em → 409 expirada (CD-C08, CA8)
  if v_agora >= v_c.expira_em then
    if v_c.estado = 'aberta' then
      update public.chamada
         set estado = 'expirada',
             respondida_em = coalesce(respondida_em, v_agora)
       where id = v_c.id;
    end if;
    perform public.erro(409, 'chamada_indisponivel', 'expirada');
  end if;

  -- Idempotência e respostas repetidas
  if v_c.estado = 'aceita' and responder_chamada.resposta = 'aceitar' then
    select pos.id, t.id, privado.local_da_vaga(g.*, x.confirmado),
             privado.ponto_da_vaga(g.*, x.confirmado), privado.responsavel_da_vaga(g.*, x.confirmado)
      into v_pos_id, v_turno_id, v_local, v_ponto, v_resp
      from public.posicao pos
      join public.turno t on t.posicao_id = pos.id
      join public.vaga g on g.id = pos.vaga_id
      cross join lateral (select privado.turno_confirmado_na_vaga(g.id, v_prof) as confirmado) x
     where pos.vaga_id = v_c.vaga_id and pos.profissional_id = v_prof
     limit 1;
    return jsonb_build_object(
      'chamada', to_jsonb(v_c) - array['criada_por', 'chave', 'lembrete_em'],
      'turno_id', v_turno_id,
      'local', v_local,
      'ponto', privado.ponto_em_json(v_ponto),
      'responsavel_local', v_resp
    );
  end if;

  if v_c.estado = 'recusada' and responder_chamada.resposta = 'recusar' then
    return jsonb_build_object(
      'chamada', to_jsonb(v_c) - array['criada_por', 'chave', 'lembrete_em']
    );
  end if;

  -- Qualquer estado que não seja aberta resulta em chamada_indisponivel
  if v_c.estado <> 'aberta' then
    perform public.erro(409, 'chamada_indisponivel', v_c.estado);
  end if;

  -- ── Ramo: Recusar ────────────────────────────────────────────────────────────
  if responder_chamada.resposta = 'recusar' then
    select * into v_c from public.chamada where id = v_c.id for update;
    if v_c.estado <> 'aberta' then
      if v_c.estado = 'recusada' then
        return jsonb_build_object('chamada', to_jsonb(v_c) - array['criada_por', 'chave', 'lembrete_em']);
      end if;
      perform public.erro(409, 'chamada_indisponivel', v_c.estado);
    end if;

    update public.chamada
       set estado = 'recusada',
           motivo_recusa = responder_chamada.motivo_recusa,
           respondida_em = v_agora
     where id = v_c.id
    returning * into v_c;

    perform privado.notificar_membros(v_c.estabelecimento_id, 'chamada_recusada', v_c.id,
      jsonb_build_object('chamada_id', v_c.id, 'vaga_id', v_c.vaga_id));

    return jsonb_build_object(
      'chamada', to_jsonb(v_c) - array['criada_por', 'chave', 'lembrete_em']
    );
  end if;

  -- ── Ramo: Aceitar ────────────────────────────────────────────────────────────
  select * into v_vaga from public.vaga where id = v_c.vaga_id;

  -- (4) Função ainda marcada no perfil profissional (CD-C08)
  if not exists (select 1 from public.profissional_funcao pf
                  where pf.profissional_id = v_prof and pf.funcao_id = v_vaga.funcao_id) then
    perform public.erro(422, 'inelegivel', 'funcao_incompativel');
  end if;

  -- Serialização e trava atômica: vaga primeiro, depois chamada
  perform 1 from public.vaga where id = v_c.vaga_id for update;
  select * into v_c from public.chamada where id = v_c.id for update;

  if v_c.estado <> 'aberta' then
    if v_c.estado = 'aceita' then
      select pos.id, t.id, privado.local_da_vaga(g.*, x.confirmado),
               privado.ponto_da_vaga(g.*, x.confirmado), privado.responsavel_da_vaga(g.*, x.confirmado)
        into v_pos_id, v_turno_id, v_local, v_ponto, v_resp
        from public.posicao pos
        join public.turno t on t.posicao_id = pos.id
        join public.vaga g on g.id = pos.vaga_id
        cross join lateral (select privado.turno_confirmado_na_vaga(g.id, v_prof) as confirmado) x
       where pos.vaga_id = v_c.vaga_id and pos.profissional_id = v_prof
       limit 1;
      return jsonb_build_object(
        'chamada', to_jsonb(v_c) - array['criada_por', 'chave', 'lembrete_em'],
        'turno_id', v_turno_id,
        'local', v_local,
        'ponto', privado.ponto_em_json(v_ponto),
        'responsavel_local', v_resp
      );
    end if;
    perform public.erro(409, 'chamada_indisponivel', v_c.estado);
  end if;

  -- Se a vaga não tem posição aberta (outro aceite ganhou a corrida antes)
  if not exists (select 1 from public.posicao p where p.vaga_id = v_c.vaga_id and p.estado = 'aberta') then
    update public.chamada
       set estado = 'encerrada',
           respondida_em = coalesce(respondida_em, v_agora)
     where id = v_c.id
    returning * into v_c;
    perform public.erro(409, 'chamada_indisponivel', 'encerrada');
  end if;

  -- (5) Confirmação da posição e anti-sobreposição de agenda RN21
  begin
    update public.posicao p
       set estado = 'confirmada',
           profissional_id = v_prof,
           confirmado_em = v_agora
     where p.id = (select x.id from public.posicao x
                    where x.vaga_id = v_c.vaga_id
                      and x.estado = 'aberta'
                    order by x.id
                    limit 1)
    returning p.id into v_pos_id;
  exception when exclusion_violation then
    -- RN21: recusa com 422 inelegivel:turno_sobreposto e chamada permanece aberta até o prazo
    perform public.erro(422, 'inelegivel', 'turno_sobreposto');
  end;

  if v_pos_id is null then
    update public.chamada
       set estado = 'encerrada',
           respondida_em = coalesce(respondida_em, v_agora)
     where id = v_c.id;
    perform public.erro(409, 'chamada_indisponivel', 'encerrada');
  end if;

  -- Cria candidatura confirmada
  insert into public.candidatura (posicao_id, profissional_id, estado)
  values (v_pos_id, v_prof, 'aceita')
  on conflict (posicao_id, profissional_id) do update set estado = 'aceita';

  -- Cria o turno (RN11)
  insert into public.turno (posicao_id, valor_acordado_centavos)
  values (v_pos_id, v_vaga.valor_centavos)
  returning id into v_turno_id;

  -- Atualiza vaga para preenchida
  update public.vaga set estado = 'preenchida' where id = v_c.vaga_id;

  -- Atualiza a chamada para aceita
  update public.chamada
     set estado = 'aceita',
         respondida_em = v_agora
   where id = v_c.id
  returning * into v_c;

  -- Encerra as outras chamadas abertas da mesma vaga (CA1 / CD-C08)
  for v_outra in (
    select c.id, p.usuario_id as prof_uid
      from public.chamada c
      join public.profissional p on p.id = c.profissional_id
     where c.vaga_id = v_c.vaga_id
       and c.id <> v_c.id
       and c.estado = 'aberta'
  ) loop
    update public.chamada
       set estado = 'encerrada',
           respondida_em = coalesce(respondida_em, v_agora)
     where id = v_outra.id;
    perform privado.notificar(v_outra.prof_uid, 'chamada_encerrada', v_outra.id,
      jsonb_build_object('chamada_id', v_outra.id, 'vaga_id', v_c.vaga_id));
  end loop;

  -- Notificações de confirmação
  perform privado.notificar(v_uid, 'confirmacao', v_turno_id,
    jsonb_build_object('turno_id', v_turno_id, 'vaga_id', v_c.vaga_id));
  perform privado.notificar_membros(v_c.estabelecimento_id, 'chamada_aceita', v_c.id,
    jsonb_build_object('chamada_id', v_c.id, 'vaga_id', v_c.vaga_id, 'turno_id', v_turno_id));

  return jsonb_build_object(
    'chamada', to_jsonb(v_c) - array['criada_por', 'chave', 'lembrete_em'],
    'turno_id', v_turno_id,
    'local', v_vaga.local,
    'ponto', privado.ponto_em_json(v_vaga.ponto),
    'responsavel_local', v_vaga.responsavel_local
  );
end $function$;

-- ── 10. Raio dos avisos ────────────────────────────────────────────────────────
create or replace function privado.elegiveis(vaga_id uuid, excluir_conta uuid DEFAULT NULL::uuid)
 RETURNS TABLE(profissional_id uuid)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v           public.vaga%rowtype;
  v_demo      boolean;
  v_inicio_sp timestamp;
  v_dow       int;
  v_dow_ontem int;
  v_raio_m    integer;
begin
  -- RN05 configurável (cartão 2RsO30sX): uma leitura por chamada, antes do
  -- `return query`. Dentro do predicado da CTE isto seria uma chamada de função por
  -- linha, que é exatamente o custo que esta função foi reescrita para tirar
  -- (`privado.bloqueado_com_estabelecimento`, 28/09). O `coalesce` devolve o padrão
  -- documentado da RN05: parâmetro ausente não pode virar despacho sem ninguém.
  v_raio_m := coalesce(privado.parametro_de_despacho_metros('raio_maximo_metros'), 15000);

  select * into v from public.vaga g where g.id = elegiveis.vaga_id;
  if not found then
    return;
  end if;

  -- Só despacha vaga no estado 'publicada'
  if v.estado <> 'publicada' then
    return;
  end if;

  -- Isolamento de contas de demonstração (critério 6 do cartão):
  -- Vaga de conta de demonstração só notifica conta de demonstração,
  -- e vaga real só notifica conta real.
  select u.demonstracao into v_demo
    from public.usuario u
   where u.id = v.publicado_por;

  -- Horários no fuso America/Sao_Paulo (fuso canônico do DF para a grade semanal)
  v_inicio_sp := (v.inicio_em at time zone 'America/Sao_Paulo');
  v_dow       := extract(dow from v_inicio_sp)::int;
  v_dow_ontem := (v_dow + 6) % 7;

  return query
  -- `as materialized`: a barreira de otimização é deliberada, e é o que garante que a
  -- função da vaga e o raio cortem primeiro. Removê-la reintroduz a regressão de 28/09.
  with candidatos as materialized (
    select p.id, p.usuario_id
      from public.profissional_funcao pf
      join public.profissional p on p.id = pf.profissional_id
      join public.usuario u on u.id = p.usuario_id and u.estado = 'ativa'
     -- 1. Função compatível (catálogo fechado) — o filtro mais seletivo da vaga
     where pf.funcao_id = v.funcao_id
       and (v_demo is null or u.demonstracao = v_demo)
       -- Exclusão de conta (ex: quem cancelou na reabertura da posição)
       and (elegiveis.excluir_conta is null or p.usuario_id <> elegiveis.excluir_conta)
       -- 2. Até o raio da RN05, hoje 15 km (usa índice GiST profissional_ponto), ou
       --    equipe de confiança (RF18), que dispensa o raio
       and (
         extensions.ST_DWithin(p.ponto_base, v.ponto_publico, v_raio_m)
         or exists (
           select 1 from public.equipe_confianca e
            where e.estabelecimento_id = v.estabelecimento_id
              and e.profissional_id = p.id
         )
       )
  )
  select c.id
    from candidatos c
   -- 3. Grade cobrindo o horário integral, inclusive janela que atravessa a meia-noite.
   --    Usa disponibilidade_busca (profissional_id, dia_semana): aqui o profissional já
   --    está fixado, que é exatamente o acesso que esse índice serve.
   where exists (
       select 1 from public.disponibilidade d
        where d.profissional_id = c.id
          and (
            -- Janela iniciada no mesmo dia da semana da vaga
            (
              d.dia_semana = v_dow
              and (
                -- Janela no mesmo dia (sem virar a noite)
                (d.hora_inicio < d.hora_fim
                 and tstzrange(
                       (date_trunc('day', v_inicio_sp) + d.hora_inicio) at time zone 'America/Sao_Paulo',
                       (date_trunc('day', v_inicio_sp) + d.hora_fim) at time zone 'America/Sao_Paulo'
                     ) @> tstzrange(v.inicio_em, v.fim_em))
                -- Janela que vira a noite iniciada no dia
                or (d.hora_inicio > d.hora_fim
                    and tstzrange(
                          (date_trunc('day', v_inicio_sp) + d.hora_inicio) at time zone 'America/Sao_Paulo',
                          (date_trunc('day', v_inicio_sp) + interval '1 day' + d.hora_fim) at time zone 'America/Sao_Paulo'
                        ) @> tstzrange(v.inicio_em, v.fim_em))
              )
            )
            -- Janela iniciada na véspera que vira a noite e cobre o turno na madrugada
            or (
              d.dia_semana = v_dow_ontem
              and d.hora_inicio > d.hora_fim
              and tstzrange(
                    (date_trunc('day', v_inicio_sp) - interval '1 day' + d.hora_inicio) at time zone 'America/Sao_Paulo',
                    (date_trunc('day', v_inicio_sp) + d.hora_fim) at time zone 'America/Sao_Paulo'
                  ) @> tstzrange(v.inicio_em, v.fim_em)
            )
          )
     )
     -- 4. Sem bloqueio mútuo com o estabelecimento (RF26). Depois da CTE de propósito:
     --    é função, e custa por linha.
     and not privado.bloqueado_com_estabelecimento(c.usuario_id, v.estabelecimento_id)
     -- 5. Sem turno sobreposto já confirmado (RN21)
     and not exists (
       select 1 from public.posicao x
        where x.profissional_id = c.id
          and x.estado in ('confirmada', 'cumprida')
          and x.vaga_id <> v.id
          and tstzrange(x.inicio_em, x.fim_em) && tstzrange(v.inicio_em, v.fim_em)
     )
     -- 6. Nesta vaga, nem quem faltou (RN12, em qualquer rodada) nem quem já trabalha nela
     and not exists (
       select 1 from public.posicao x
        where x.vaga_id = v.id
          and x.profissional_id = c.id
          and (x.falta or x.estado in ('confirmada', 'cumprida'))
     )
     -- 7. Um despacho por rodada (8zLfn0mt item 2): não despacha de novo nesta rodada
     and not exists (
       select 1 from public.despacho x
        where x.vaga_id = v.id and x.profissional_id = c.id
          and x.rodada = v.rodada_despacho
     );
     -- RN06: Sem ORDER BY por reputação, sem prioridade paga, nada patrocinado.
end $function$;
