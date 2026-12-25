-- O aviso da má-fé desfeita diz o que mudou, e no arquivo dos dados uma retirada só aparece depois de classificada.
--
-- Pareceres J35 a J38 do Jurídico, 24/12/2026.
--   * Má-fé desfeita: o e-mail diz se o efeito automático voltou, se continua fora e até quando, ou nada, para quem não estava sem
--     ele. Quem escolhe é o servidor, depois de desfazer, e grava. O efeito vai num campo à parte: o modelo do e-mail é o mesmo, e
--     a versão anterior da função segue enviando.
--   * "Até [data]...", no e-mail e no arquivo, só com a chave da denúncia urgente ligada. No arquivo, vem logo depois da frase que
--     a causou.
--   * A classificação é da retirada, e não da denúncia nem da foto: fica na linha da retirada e dura o que ela durar. Cada
--     retirada nasce `pendente` (a de decisão urgente, com a regra escolhida) e nunca muda por causa de outra. Só o que estava
--     no ar e saiu é retirada: a recusa no envio não.
--   * No arquivo só entra o que uma pessoa classificou (`termos` é a seção 8 dos Termos). `pendente` fica fora e o vigia chama
--     a equipe. A seção 8 nunca é o padrão.
--   * A retirada ligada a uma denúncia separada fica fora do arquivo e não se classifica avulso. Liberar o caso pede, na mesma
--     transação, a classificação dela ou `sem-retirada`, aceito só quando não há retirada ligada.
--   * Classificação gravada não se troca: a tabela recusa. Passam a correção (privado.operacao_corrigir_classificacao, com
--     motivo e registro), a retirada nova, que volta a `pendente`, e a liberação de um caso que estava mesmo separado,
--     conferido sob trava, em que a escolha vale e a anterior fica registrada. As duas últimas não tiram `crianca`.
--   * A separação e o "tirar do arquivo" também ficam guardados na retirada.
--   * O que já existe nasce com a classificação que tinha ou `pendente`: nada é decidido em lote.
--   * O aviso fixo do arquivo passa a dizer que pode faltar decisão da equipe. É o mesmo para todas as contas, haja ou não
--     alguma esperando.
--
-- A 20261224290000 não entra no servidor sem esta, na mesma publicação.
--
-- Volta: supabase/operacao/voltar-ma-fe-desfeita-e-arquivo.sql.

select set_config('lock_timeout', '2s', true);

-- ── 1. O que se guarda ────────────────────────────────────────────────────────

alter table privado.denuncia_detalhe
  add column vista_em            timestamptz,
  add column ma_fe_desfeita      text constraint denuncia_detalhe_ma_fe_desfeita check (ma_fe_desfeita in ('voltou', 'continua', 'nenhum')),
  add column ma_fe_desfeita_ate  timestamptz,
  add constraint denuncia_detalhe_ma_fe_desfeita_ate check ((ma_fe_desfeita_ate is not null) = (ma_fe_desfeita is not distinct from 'continua'));
comment on column privado.denuncia_detalhe.vista_em is
  'Quando uma pessoa da equipe olhou o caso e o liberou: conteúdo comum, sem sinal de crime. Quem foi está na linha de auditoria. Nulo: ninguém liberou.';
comment on column privado.denuncia_detalhe.ma_fe_desfeita is
  'O que mudou para quem denunciou quando a má-fé desta denúncia foi desfeita: a foto que ele denuncia voltou a poder sair do ar na hora, continua sem isso por outras decisões, ou nada mudou. Nulo: não foi desfeita.';
comment on column privado.denuncia_detalhe.ma_fe_desfeita_ate is 'Só em `continua`: até quando, contado depois de desfazer.';

-- ── 2. O que quem denunciou lê ────────────────────────────────────────────────

create or replace function privado.dados_do_email_da_ma_fe(p_ocorrencia uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  select jsonb_build_object('modelo', case when d.ma_fe_em is null then 'ma_fe_desfeita' when s.ate is null then 'ma_fe' else 'ma_fe_sem_automatico' end,
                            'para', u.email, 'protocolo', o.id, 'motivo', d.ma_fe_motivo)
         || case when d.ma_fe_em is not null and s.ate is not null then jsonb_build_object('vezes', privado.denuncias_de_ma_fe(o.autor_id), 'ate', s.ate)
                 when d.ma_fe_em is null and d.ma_fe_desfeita = 'voltou' and c.ligada then jsonb_build_object('efeito', 'voltou')
                 when d.ma_fe_em is null and d.ma_fe_desfeita = 'continua' and c.ligada then jsonb_build_object('efeito', 'continua', 'ate', d.ma_fe_desfeita_ate)
                 else '{}'::jsonb end
    from public.ocorrencia o
    join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
    join public.usuario u on u.id = o.autor_id and u.estado <> 'anonimizada' and u.email is not null
   cross join (select ligada from privado.denuncia_urgente_chave where unica) c
   cross join lateral (select case when c.ligada then privado.sem_automatico_ate(o.autor_id) end as ate) s
   where o.id = p_ocorrencia and d.ma_fe_motivo is not null
     and case when d.ma_fe_em is null then d.ma_fe_avisada = 'reconhecida' else d.ma_fe_avisada is distinct from 'reconhecida' end
$$;

create or replace function privado.ma_fe_no_arquivo(p_usuario uuid)
returns table (em timestamptz, texto text) language sql stable security definer set search_path to '' as $$
  with ma_fe as (
    select d.ma_fe_em, format('Em %s, a equipe concluiu que a sua denúncia de protocolo %s foi feita de má-fé. Motivo: %s.',
                              to_char(d.ma_fe_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'), upper(left(replace(o.id::text, '-', ''), 8)), d.ma_fe_motivo) as frase
      from public.ocorrencia o
      join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
     where o.autor_id = p_usuario and d.ma_fe_em is not null
  )
  select m.ma_fe_em, m.frase from ma_fe m
  union all
  -- Logo depois da mais nova, que é a que causou.
  select (select max(m.ma_fe_em) from ma_fe m) + interval '1 microsecond',
         format('Até %s, as fotos que você denunciar por motivo comum esperam a análise da equipe antes de sair do ar.', to_char(x.ate at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'))
    from (select privado.sem_automatico_ate(p_usuario) as ate) x
   where x.ate is not null and (select c.ligada from privado.denuncia_urgente_chave c where c.unica)
$$;

-- ── 3. A classificação mora na retirada ───────────────────────────────────────
-- Cada retirada é uma linha: a da foto em privado.decisao_da_foto (sem decisão urgente), a de uma decisão urgente em
-- privado.conteudo_escondido, e a da vaga que a equipe tirou na ocorrência dela. A classificação fica na linha e dura o que
-- ela durar. O número de uma retirada é um identificador sem ordem: não conta quantas há.

-- `termos`: a equipe conferiu, e a frase é a da seção 8 dos Termos. `pendente`: ninguém classificou.
alter table privado.regra_da_decisao drop constraint regra_da_decisao_conhecida;
alter table privado.regra_da_decisao add constraint regra_da_decisao_conhecida
  check (regra in ('pendente', 'termos') or privado.regra_da_comunidade(regra) is not null);
alter table privado.regra_da_decisao alter column gravada_por drop not null;  -- nulo: ninguém classificou

alter table privado.decisao_da_foto
  add column retirada_id     uuid not null default gen_random_uuid() constraint decisao_da_foto_retirada unique,
  add column classificacao   text not null default 'pendente' constraint decisao_da_foto_classificacao
    check (classificacao in ('pendente', 'termos') or privado.regra_da_comunidade(classificacao) is not null),
  add column classificada_por uuid references public.usuario (id) on delete set null,
  add column escondido_id    uuid references privado.conteudo_escondido (id) on delete set null,
  add column episodio_desde  timestamptz not null default '-infinity';
comment on column privado.decisao_da_foto.classificacao is 'Só na linha `retirado`: pendente, termos (seção 8) ou a regra. Na `voltou` não vale.';
comment on column privado.decisao_da_foto.escondido_id is 'A retirada é a da decisão urgente, e não esta linha: não aparece duas vezes.';
comment on column privado.decisao_da_foto.episodio_desde is 'A volta anterior da foto. As denúncias dali até a volta seguinte são as desta retirada.';

alter table privado.conteudo_escondido
  add column classificacao    text constraint conteudo_escondido_classificacao
    check (classificacao in ('pendente', 'termos') or privado.regra_da_comunidade(classificacao) is not null),
  add column classificada_por uuid references public.usuario (id) on delete set null;
comment on column privado.conteudo_escondido.classificacao is 'A classificação desta retirada no arquivo dos dados. Nasce com a regra da decisão; regra_aplicada fica como a decisão a disse.';

create table privado.marca_da_proxima_retirada (
  conteudo    text not null constraint marca_da_proxima_retirada_conteudo check (conteudo in
                ('foto_perfil', 'texto_perfil', 'texto_vaga', 'recado_chamada', 'motivo_cancelamento')),
  referencia  uuid not null,
  marcada_por uuid references public.usuario (id) on delete set null,
  marcada_em  timestamptz not null default privado.agora(),
  primary key (conteudo, referencia)
);
comment on table privado.marca_da_proxima_retirada is
  '"Tirar do arquivo" pedido antes de haver retirada: a próxima retirada do conteúdo sai do arquivo, e a marca some. A equipe a vê em privado.retiradas_para_a_equipe().';
alter table privado.marca_da_proxima_retirada enable row level security;
revoke all on privado.marca_da_proxima_retirada from public, anon, authenticated, service_role;

-- A qual retirada cada denúncia se liga. Grava-se quando é certo, e daí em diante só se lê: recalcular pelo episódio a cada leitura
-- desfazia a ligação quando nascia outra retirada.
create table privado.retirada_ligada_a_denuncia (
  ocorrencia_id uuid not null references public.ocorrencia (id) on delete cascade,
  retirada      uuid not null,
  ligada_em     timestamptz not null default privado.agora(),
  primary key (ocorrencia_id, retirada)
);
comment on table privado.retirada_ligada_a_denuncia is
  'A retirada de cada denúncia, gravada ao separar, ao nascer a retirada de uma denúncia separada ou quando um comando usa a denúncia. A que já não existe não conta.';
alter table privado.retirada_ligada_a_denuncia enable row level security;
revoke all on privado.retirada_ligada_a_denuncia from public, anon, authenticated, service_role;

-- O conteúdo de uma denúncia: o que ela escondeu; senão, a foto ou a vaga que ela aponta.
create function privado.conteudo_da_denuncia(p_ocorrencia uuid)
returns table (conteudo text, referencia uuid) language sql stable security definer set search_path to '' as $$
  select x.conteudo, x.referencia from (
    select e.conteudo, e.referencia, 1 as ordem from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id
     where d.ocorrencia_id = p_ocorrencia
    union all
    select 'foto_perfil', o.midia_id, 2 from public.ocorrencia o
     where o.id = p_ocorrencia and o.tipo = 'denuncia' and o.midia_id is not null
    union all
    select 'texto_vaga', d.vaga_id, 3 from privado.denuncia_detalhe d
     where d.ocorrencia_id = p_ocorrencia and d.conteudo = 'texto_vaga' and d.vaga_id is not null
  ) x order by x.ordem limit 1
$$;

-- A vaga de uma retirada feita pela equipe.
create function privado.vaga_da_retirada(p_ocorrencia uuid)
returns uuid language sql stable security definer set search_path to '' as $$
  select l.vaga_id from privado.lugares_da_ocorrencia(p_ocorrencia) l limit 1
$$;

-- Todas as retiradas: o número, de onde vem, o conteúdo, o dia, a classificação e se está fora do arquivo.
create function privado.retiradas()
returns table (retirada uuid, tipo text, conteudo text, referencia uuid, em timestamptz, classificacao text, fora boolean)
language sql stable security definer set search_path to '' as $$
  select f.retirada_id, 'foto', 'foto_perfil', f.midia_id, f.em, f.classificacao, f.fora_do_arquivo
    from privado.decisao_da_foto f where f.situacao = 'retirado' and f.escondido_id is null
  union all
  select e.id, 'decisao', e.conteudo, e.referencia, e.decidido_em, e.classificacao, e.fora_do_arquivo
    from privado.conteudo_escondido e where e.decisao = 'retirar'
  union all
  select o.id, 'equipe', 'texto_vaga', privado.vaga_da_retirada(o.id), o.criada_em, r.regra,
         exists (select 1 from privado.ocorrencia_fora_do_arquivo x where x.ocorrencia_id = o.id)
    from public.ocorrencia o join privado.regra_da_decisao r on r.ocorrencia_id = o.id
   where o.tipo = 'suporte' and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'
$$;

-- As retiradas da equipe na vaga, no episódio da denúncia: entre a devolução anterior e a seguinte.
create function privado.retiradas_da_equipe_no_episodio(p_ocorrencia uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  select t.retirada
    from public.ocorrencia d
   cross join lateral privado.conteudo_da_denuncia(d.id) c
    join privado.retiradas() t on t.tipo = 'equipe' and c.conteudo = 'texto_vaga' and t.referencia = c.referencia
   cross join lateral (
     select coalesce(max(v.criada_em) filter (where l.retirada_id <> t.retirada and v.criada_em <= t.em), '-infinity') as desde,
            coalesce(min(v.criada_em) filter (where l.retirada_id = t.retirada or v.criada_em > t.em), 'infinity') as ate
       from privado.devolucao_da_retirada l join public.ocorrencia v on v.id = l.devolucao_id
      where privado.vaga_da_retirada(l.retirada_id) = t.referencia) j
   where d.id = p_ocorrencia and d.criada_em >= j.desde and d.criada_em < j.ate
$$;

-- Grava a ligação quando ela é certa. A da decisão que a denúncia abriu sempre é; a do episódio (a da foto entre a volta anterior e
-- a seguinte; na vaga, a única da equipe) é gravada uma vez só, e só quando há uma possível.
create function privado.ligar_denuncia(p_ocorrencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  insert into privado.retirada_ligada_a_denuncia (ocorrencia_id, retirada)
  select d.ocorrencia_id, e.id from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id and e.decisao = 'retirar'
   where d.ocorrencia_id = p_ocorrencia
  on conflict do nothing;
  if exists (select 1 from privado.retirada_ligada_a_denuncia l
              where l.ocorrencia_id = p_ocorrencia
                and l.retirada is distinct from (select d.escondido_id from privado.denuncia_detalhe d where d.ocorrencia_id = p_ocorrencia)) then
    return;
  end if;
  insert into privado.retirada_ligada_a_denuncia (ocorrencia_id, retirada)
  select p_ocorrencia, x.r
    from (select (select f.retirada_id
                    from public.ocorrencia o
                   cross join lateral privado.conteudo_da_denuncia(o.id) c
                    join privado.decisao_da_foto f on c.conteudo = 'foto_perfil' and f.midia_id = c.referencia and f.situacao = 'retirado' and f.escondido_id is null
                   where o.id = p_ocorrencia and o.criada_em >= f.episodio_desde
                     and o.criada_em < coalesce((select min(v.em) from privado.decisao_da_foto v
                                                  where v.midia_id = f.midia_id and v.situacao = 'voltou' and v.id > f.id), 'infinity')
                   order by f.id desc limit 1) as r
           union all
          select min(e.r::text)::uuid from privado.retiradas_da_equipe_no_episodio(p_ocorrencia) e (r) having count(*) = 1) x
   where x.r is not null
  on conflict do nothing;
end $$;

-- A retirada que nasce se liga às denúncias separadas daquele conteúdo que ainda não têm a delas.
create function privado.ligar_as_separadas(p_conteudo text, p_referencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  perform privado.ligar_denuncia(d.ocorrencia_id)
     from privado.denuncia_detalhe d
    cross join lateral privado.conteudo_da_denuncia(d.ocorrencia_id) c
    where d.separada_em is not null and c.conteudo = p_conteudo and c.referencia = p_referencia;
end $$;

-- As retiradas ligadas a uma denúncia, só o que está gravado. A que já saiu do banco não conta.
create function privado.retiradas_ligadas(p_ocorrencia uuid)
returns setof uuid language sql stable security definer set search_path to '' as $$
  select l.retirada from privado.retirada_ligada_a_denuncia l
   where l.ocorrencia_id = p_ocorrencia and exists (select 1 from privado.retiradas() t where t.retirada = l.retirada)
$$;

-- Separada a denúncia ligada, a retirada fica fora; as outras do mesmo conteúdo não mudam: uma linha que sumisse diria o caso.
create function privado.retirada_separada(p_retirada uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from privado.denuncia_detalhe d
     where d.separada_em is not null
       and (d.escondido_id = p_retirada
            or exists (select 1 from privado.retirada_ligada_a_denuncia l where l.ocorrencia_id = d.ocorrencia_id and l.retirada = p_retirada)))
$$;

-- Separar, liberar e a decisão urgente gravam a ligação que já é certa.
create function privado.ligar_ao_separar()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  perform privado.ligar_denuncia(new.ocorrencia_id);
  return null;
end $$;
create trigger denuncia_detalhe_liga after insert or update of separada_em, vista_em, escondido_id on privado.denuncia_detalhe
  for each row when (new.separada_em is not null or new.vista_em is not null) execute function privado.ligar_ao_separar();

-- ── 3a. A trava ───────────────────────────────────────────────────────────────
-- Classificação gravada não se troca, venha o comando de onde vier. Passam só a correção, a liberação de um caso separado (menos
-- `crianca`) e a volta a `pendente` do `termos` numa foto que ganhou `crianca`; quem faz uma delas diz isso numa variável da
-- transação. `termos` não entra em foto que tem `crianca` em outra retirada.
create function privado.recusar_troca_de_classificacao()
returns trigger language plpgsql security definer set search_path to '' as $$
declare
  v_coluna text := tg_argv[0];
  v_antes  text := to_jsonb(old) ->> v_coluna;
  v_nova   text := to_jsonb(new) ->> v_coluna;
  v_troca  text := coalesce(current_setting('frila.troca_de_classificacao', true), '');
  v_foto   uuid;
begin
  if v_antes is not distinct from v_nova or v_antes is null then
    v_troca := v_troca;  -- primeira gravação: só vale a regra da foto, abaixo
  elsif v_antes <> 'pendente'
        and v_troca <> 'correcao'
        and not (v_troca = 'liberacao' and v_antes <> 'crianca')
        and not (v_troca = 'crianca_na_foto' and v_antes = 'termos' and v_nova = 'pendente') then
    perform public.erro(409, 'so_por_correcao', 'regra');
  end if;
  if v_nova = 'termos' and v_antes is distinct from v_nova then
    v_foto := case when to_jsonb(new) ? 'midia_id' then (to_jsonb(new) ->> 'midia_id')::uuid
                   when to_jsonb(new) ->> 'conteudo' = 'foto_perfil' then (to_jsonb(new) ->> 'referencia')::uuid end;
    if v_foto is not null and exists (select 1 from privado.retiradas() t
                                       where t.conteudo = 'foto_perfil' and t.referencia = v_foto and t.classificacao = 'crianca') then
      perform public.erro(409, 'foto_com_crianca', 'regra');
    end if;
  end if;
  return new;
end $$;
create trigger decisao_da_foto_fixa before update of classificacao on privado.decisao_da_foto
  for each row execute function privado.recusar_troca_de_classificacao('classificacao');
create trigger conteudo_escondido_fixa before update of classificacao on privado.conteudo_escondido
  for each row execute function privado.recusar_troca_de_classificacao('classificacao');
create trigger regra_da_decisao_fixa before update of regra on privado.regra_da_decisao
  for each row execute function privado.recusar_troca_de_classificacao('regra');

-- Gravada `crianca` numa retirada da foto, o `termos` de outra retirada dela volta a `pendente`, com registro.
create function privado.rever_termos_da_foto()
returns trigger language plpgsql security definer set search_path to '' as $$
declare
  v_foto uuid := case when tg_table_name = 'decisao_da_foto' then (to_jsonb(new) ->> 'midia_id')::uuid else (to_jsonb(new) ->> 'referencia')::uuid end;
  v_por  uuid := (to_jsonb(new) ->> 'classificada_por')::uuid;
  v_antes text := coalesce(current_setting('frila.troca_de_classificacao', true), '');
  r record;
begin
  perform set_config('frila.troca_de_classificacao', 'crianca_na_foto', true);
  for r in select t.retirada, t.tipo from privado.retiradas() t where t.conteudo = 'foto_perfil' and t.referencia = v_foto and t.classificacao = 'termos' loop
    if r.tipo = 'foto' then
      update privado.decisao_da_foto f set classificacao = 'pendente', classificada_por = null where f.retirada_id = r.retirada;
    else
      update privado.conteudo_escondido e set classificacao = 'pendente', classificada_por = null where e.id = r.retirada;
    end if;
    if v_por is not null then
      insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
      values ('suporte', v_por, 'Classificação voltou a pendente: a foto tem retirada crianca. Retirada ' || r.retirada,
              privado.agora(), privado.agora(), 'Registro interno da Equipe Frila.');
    end if;
  end loop;
  perform set_config('frila.troca_de_classificacao', v_antes, true);
  return null;
end $$;
create trigger decisao_da_foto_crianca after insert or update of classificacao on privado.decisao_da_foto
  for each row when (new.classificacao = 'crianca') execute function privado.rever_termos_da_foto();
create trigger conteudo_escondido_crianca after insert or update of classificacao on privado.conteudo_escondido
  for each row when (new.conteudo = 'foto_perfil' and new.classificacao = 'crianca') execute function privado.rever_termos_da_foto();

-- `termos` e `crianca` não convivem na mesma foto. A trava por conteúdo e o gatilho já recusam; aqui é a tabela recusando, mesmo que
-- alguém escreva por fora deles. Só no fim da transação, depois de o `termos` voltar a `pendente`.
create table privado.retirada_de_foto_sensivel (
  retirada uuid primary key,
  midia_id uuid not null,
  classe   text not null constraint retirada_de_foto_sensivel_classe check (classe in ('termos', 'crianca')),
  constraint termos_nao_convive_com_crianca exclude using gist (midia_id with =, classe with <>) deferrable initially deferred
);
comment on table privado.retirada_de_foto_sensivel is
  'Cópia das retiradas de foto classificadas termos ou crianca, mantida por gatilho, só para a restrição que não deixa as duas na mesma foto.';
alter table privado.retirada_de_foto_sensivel enable row level security;
revoke all on privado.retirada_de_foto_sensivel from public, anon, authenticated, service_role;

create function privado.anotar_foto_sensivel()
returns trigger language plpgsql security definer set search_path to '' as $$
declare
  v        jsonb := to_jsonb(case when tg_op = 'DELETE' then old else new end);
  v_id     uuid;
  v_midia  uuid;
  v_classe text;
begin
  if tg_table_name = 'decisao_da_foto' then
    v_id := (v ->> 'retirada_id')::uuid;
    v_midia := (v ->> 'midia_id')::uuid;
    if v ->> 'situacao' = 'retirado' and v ->> 'escondido_id' is null then
      v_classe := v ->> 'classificacao';
    end if;
  else
    v_id := (v ->> 'id')::uuid;
    v_midia := (v ->> 'referencia')::uuid;
    if v ->> 'conteudo' = 'foto_perfil' and v ->> 'decisao' = 'retirar' then
      v_classe := v ->> 'classificacao';
    end if;
  end if;
  if tg_op <> 'DELETE' and v_classe in ('termos', 'crianca') then
    insert into privado.retirada_de_foto_sensivel as x (retirada, midia_id, classe) values (v_id, v_midia, v_classe)
    on conflict (retirada) do update set classe = excluded.classe;
  else
    delete from privado.retirada_de_foto_sensivel x where x.retirada = v_id;
  end if;
  return null;
end $$;
create trigger decisao_da_foto_sensivel after insert or update or delete on privado.decisao_da_foto
  for each row execute function privado.anotar_foto_sensivel();
create trigger conteudo_escondido_sensivel after insert or update or delete on privado.conteudo_escondido
  for each row execute function privado.anotar_foto_sensivel();

-- ── 3b. Como uma retirada nasce ───────────────────────────────────────────────

-- A marca pedida antes de haver retirada: leva uma vez.
create function privado.levar_marca_pendente(p_conteudo text, p_referencia uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
begin
  delete from privado.marca_da_proxima_retirada m where m.conteudo = p_conteudo and m.referencia = p_referencia;
  return found;
end $$;

-- A da foto: o episódio, a decisão urgente que já a explica, a marca pendente e o "fora" de denúncia deste episódio. Ela não
-- herda nada das retiradas anteriores.
create function privado.nascer_retirada_da_foto()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if new.situacao <> 'retirado' then
    return new;
  end if;
  new.episodio_desde := coalesce((select max(v.em) from privado.decisao_da_foto v where v.midia_id = new.midia_id and v.situacao = 'voltou'), '-infinity');
  new.escondido_id := (select e.id from privado.conteudo_escondido e
                        where e.conteudo = 'foto_perfil' and e.referencia = new.midia_id and e.decisao = 'retirar' and e.devolvido_em is null
                        order by e.decidido_em desc limit 1);
  if new.escondido_id is null and privado.levar_marca_pendente('foto_perfil', new.midia_id)
     or exists (select 1 from privado.conteudo_escondido e where e.id = new.escondido_id and e.fora_do_arquivo) then
    new.fora_do_arquivo := true;
  end if;
  if exists (select 1 from public.ocorrencia o join privado.ocorrencia_fora_do_arquivo x on x.ocorrencia_id = o.id
              where o.midia_id = new.midia_id and o.criada_em >= new.episodio_desde) then
    new.fora_do_arquivo := true;
  end if;
  return new;
end $$;
create trigger decisao_da_foto_nasce before insert on privado.decisao_da_foto
  for each row execute function privado.nascer_retirada_da_foto();

create function privado.ligar_retirada_da_foto()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  perform privado.ligar_as_separadas('foto_perfil', new.midia_id);
  return null;
end $$;
create trigger decisao_da_foto_liga after insert on privado.decisao_da_foto
  for each row when (new.situacao = 'retirado' and new.escondido_id is null) execute function privado.ligar_retirada_da_foto();

create or replace function privado.anotar_decisao_da_foto()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if new.estado <> 'aprovada' then
    insert into privado.decisao_da_foto (midia_id, situacao) values (new.id, 'retirado');
  elsif (select f.situacao from privado.decisao_da_foto f where f.midia_id = new.id order by f.id desc limit 1) = 'retirado' then
    insert into privado.decisao_da_foto (midia_id, situacao, fora_do_arquivo)
    select new.id, 'voltou', f.fora_do_arquivo from privado.decisao_da_foto f where f.midia_id = new.id order by f.id desc limit 1;
  end if;
  return null;
end $$;

-- A de uma decisão urgente nasce com a regra que a pessoa escolheu.
create function privado.nascer_retirada_da_decisao()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if new.decisao = 'retirar' and new.classificacao is null then
    new.classificacao := new.regra_aplicada;
    new.classificada_por := new.decidido_por;
    if privado.levar_marca_pendente(new.conteudo, new.referencia) then
      new.fora_do_arquivo := true;
    end if;
  end if;
  return new;
end $$;
create trigger conteudo_escondido_nasce before insert or update of decisao on privado.conteudo_escondido
  for each row execute function privado.nascer_retirada_da_decisao();
-- A que já nasce `crianca` pela decisão também revê o `termos` das outras.
create trigger conteudo_escondido_decisao_crianca after update of decisao on privado.conteudo_escondido
  for each row when (new.conteudo = 'foto_perfil' and new.classificacao = 'crianca') execute function privado.rever_termos_da_foto();

create function privado.anotar_retirada_da_equipe()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  insert into privado.regra_da_decisao (ocorrencia_id, regra) values (new.id, 'pendente') on conflict do nothing;
  return null;
end $$;
create trigger ocorrencia_retirada_pendente after insert on public.ocorrencia
  for each row when (new.tipo = 'suporte' and privado.ato_da_equipe(new.motivo, new.resultado) = 'conteudo_retirado')
  execute function privado.anotar_retirada_da_equipe();

-- Quando a vaga da retirada da equipe é gravada, ela se liga à denúncia separada e leva a marca pendente.
create function privado.levar_marca_a_vaga()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if new.ocorrencia_id is null then
    return null;
  end if;
  perform privado.ligar_as_separadas('texto_vaga', new.vaga_id);
  if privado.levar_marca_pendente('texto_vaga', new.vaga_id) then
    insert into privado.ocorrencia_fora_do_arquivo (ocorrencia_id, marcada_por)
    select o.id, o.autor_id from public.ocorrencia o where o.id = new.ocorrencia_id
    on conflict do nothing;
  end if;
  return null;
end $$;
create trigger vaga_ocultada_leva_marca after insert on privado.vaga_ocultada for each row execute function privado.levar_marca_a_vaga();
create trigger texto_da_vaga_ocultado_leva_marca after insert on privado.texto_da_vaga_ocultado for each row execute function privado.levar_marca_a_vaga();

-- ── 3c. Fora do arquivo ───────────────────────────────────────────────────────

-- Na retirada ligada à denúncia; sem retirada ainda, a marca espera a próxima.
create or replace function privado.marcar_fora_do_arquivo(p_ocorrencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_r uuid[];
  v_c record;
begin
  perform privado.ligar_denuncia(p_ocorrencia);
  v_r := array(select privado.retiradas_ligadas(p_ocorrencia));
  update privado.conteudo_escondido e set fora_do_arquivo = true
    from privado.denuncia_detalhe d where d.ocorrencia_id = p_ocorrencia and e.id = d.escondido_id and not e.fora_do_arquivo;
  update privado.decisao_da_foto f set fora_do_arquivo = true where f.retirada_id = any (v_r) and not f.fora_do_arquivo;
  update privado.conteudo_escondido e set fora_do_arquivo = true where e.id = any (v_r) and not e.fora_do_arquivo;
  insert into privado.ocorrencia_fora_do_arquivo (ocorrencia_id, marcada_por)
  select o.id, o.autor_id from public.ocorrencia o where o.id = any (v_r) and o.tipo = 'suporte'
  on conflict do nothing;
  if cardinality(v_r) = 0 and not exists (select 1 from privado.retiradas_da_equipe_no_episodio(p_ocorrencia)) then
    select * into v_c from privado.conteudo_da_denuncia(p_ocorrencia);
    if v_c.referencia is not null then
      insert into privado.marca_da_proxima_retirada (conteudo, referencia) values (v_c.conteudo, v_c.referencia) on conflict do nothing;
    end if;
  end if;
end $$;

-- A denúncia separada que sai do banco deixa a retirada dela fora do arquivo.
create function privado.guardar_caso_separado_que_sai()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if privado.denuncia_separada(old.id) then
    perform privado.marcar_fora_do_arquivo(old.id);
  end if;
  return old;
end $$;
create trigger ocorrencia_caso_separado_sai before delete on public.ocorrencia
  for each row when (old.tipo = 'denuncia') execute function privado.guardar_caso_separado_que_sai();

-- ── 3d. O que já existe ───────────────────────────────────────────────────────
-- Toda retirada antiga fica com a classificação que uma pessoa já tinha dado, ou `pendente`. Nada é decidido em lote. A foto com
-- mais de uma retirada só recebe a regra das denúncias quando cada uma tem a sua, no episódio dela: na dúvida, `pendente`.

create function privado.classificar_o_que_ja_existe()
returns void language plpgsql security definer set search_path to '' as $$
begin
  insert into privado.regra_da_decisao (ocorrencia_id, regra)
  select o.id, 'pendente' from public.ocorrencia o
   where o.tipo = 'suporte' and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'
  on conflict do nothing;

  update privado.conteudo_escondido e set classificacao = e.regra_aplicada, classificada_por = e.decidido_por
   where e.decisao = 'retirar' and e.classificacao is null;

  update privado.decisao_da_foto f
     set episodio_desde = coalesce((select max(v.em) from privado.decisao_da_foto v where v.midia_id = f.midia_id and v.situacao = 'voltou' and v.id < f.id), '-infinity'),
         escondido_id = (select e.id from privado.conteudo_escondido e
                          where e.conteudo = 'foto_perfil' and e.referencia = f.midia_id and e.decisao = 'retirar' and e.devolvido_em is null
                            and f.em >= e.decidido_em order by e.decidido_em desc limit 1)
   where f.situacao = 'retirado' and f.escondido_id is null;

  with do_episodio as (
    select f.retirada_id, f.midia_id, x.regra, x.gravada_por
      from privado.decisao_da_foto f
      left join lateral (
        -- Regras diferentes na mesma retirada: não se escolhe pela data, fica sem regra.
        select min(r.regra) as regra, (array_agg(r.gravada_por order by r.gravada_em desc))[1] as gravada_por
          from privado.regra_da_decisao r join public.ocorrencia o on o.id = r.ocorrencia_id
         where o.tipo = 'denuncia' and o.midia_id = f.midia_id and r.regra <> 'pendente' and o.criada_em >= f.episodio_desde
           and o.criada_em < coalesce((select min(v.em) from privado.decisao_da_foto v where v.midia_id = f.midia_id and v.situacao = 'voltou' and v.id > f.id), 'infinity')
        having count(distinct r.regra) = 1) x on true
     where f.situacao = 'retirado' and f.escondido_id is null
  )
  update privado.decisao_da_foto f set classificacao = d.regra, classificada_por = d.gravada_por
    from do_episodio d
   where f.retirada_id = d.retirada_id and f.classificacao = 'pendente' and d.regra is not null
     and (d.regra <> 'termos' or not exists (select 1 from privado.retiradas() t where t.conteudo = 'foto_perfil' and t.referencia = d.midia_id and t.classificacao = 'crianca'))
     -- Duas retiradas e uma regra só: não se sabe de qual é.
     and not exists (select 1 from do_episodio y where y.midia_id = d.midia_id and y.regra is null);

  -- A ligação das denúncias que já foram separadas, liberadas ou tiradas do arquivo.
  perform privado.ligar_denuncia(d.ocorrencia_id) from privado.denuncia_detalhe d where d.separada_em is not null or d.vista_em is not null;
  perform privado.ligar_denuncia(o.id) from privado.ocorrencia_fora_do_arquivo x
    join public.ocorrencia o on o.id = x.ocorrencia_id and o.tipo = 'denuncia';

  -- O "tirar do arquivo" pedido antes de haver retirada.
  insert into privado.marca_da_proxima_retirada (conteudo, referencia)
  select c.conteudo, c.referencia from privado.ocorrencia_fora_do_arquivo x
    join public.ocorrencia o on o.id = x.ocorrencia_id and o.tipo = 'denuncia'
   cross join lateral privado.conteudo_da_denuncia(o.id) c
   where not exists (select 1 from privado.retiradas_ligadas(o.id))
     and not exists (select 1 from privado.retiradas_da_equipe_no_episodio(o.id))
  on conflict do nothing;
end $$;
select privado.classificar_o_que_ja_existe();

-- ── 3e. O arquivo ─────────────────────────────────────────────────────────────

-- Cada retirada por decisão, com a classificação dela. Muda de forma: a de antes não a dizia.
drop function privado.decisoes_da_denuncia(uuid);
create function privado.decisoes_da_denuncia(p_usuario uuid)
returns table (referencia uuid, situacao text, em timestamptz, regra text, classificacao text)
language sql stable security definer set search_path to '' as $$
  select e.referencia, 'retirado', e.decidido_em, e.regra_aplicada, e.classificacao
    from privado.conteudo_escondido e
   where e.decisao = 'retirar'
     and (privado.quem_publicou(e.conteudo, e.referencia) = p_usuario
          or (e.conteudo = 'foto_perfil'
              and exists (select 1 from privado.midia m join public.membro_estabelecimento x on x.estabelecimento_id = m.estabelecimento_id
                           where m.id = e.referencia and x.usuario_id = p_usuario)))
     and not privado.conteudo_separado(e.id)
     and not e.fora_do_arquivo and e.decidido_em > privado.agora() - interval '5 years'
$$;
comment on function privado.decisoes_da_denuncia(uuid) is
  'As retiradas por denúncia do conteúdo do titular, que privado.decisoes_sobre_conteudo põe em frases.';
revoke all on function privado.decisoes_da_denuncia(uuid) from public, anon, authenticated, service_role;

-- A linha de uma retirada de foto entra no arquivo.
create function privado.retirada_de_foto_aparece(p_retirada uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from privado.retiradas() t
     where t.retirada = p_retirada and t.classificacao <> 'pendente' and not t.fora and not privado.retirada_separada(t.retirada))
$$;

-- Quantas retiradas esperam classificação.
create function privado.retiradas_sem_classificar()
returns integer language sql stable security definer set search_path to '' as $$
  select count(*)::integer from privado.retiradas() t
   where t.classificacao = 'pendente' and not t.fora and not privado.retirada_separada(t.retirada)
$$;

create or replace function privado.decisoes_sobre_conteudo(p_usuario uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  with fato (em, situacao, regra) as (
    -- A vaga, ou o texto dela, que a equipe tirou do ar.
    select o.criada_em, 'retirado', r.regra
      from public.ocorrencia o
      join privado.regra_da_decisao r on r.ocorrencia_id = o.id and r.regra <> 'pendente'
     where o.usuario_id = p_usuario and o.autor_id <> p_usuario and o.tipo = 'suporte'
       and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'
       and not exists (select 1 from privado.ocorrencia_fora_do_arquivo f where f.ocorrencia_id = o.id)
       and not privado.retirada_separada(o.id)
    union all
    -- O que voltou, quando a retirada que se desfez é uma das de cima.
    select v.criada_em, 'voltou', null
      from privado.devolucao_da_retirada l
      join public.ocorrencia v on v.id = l.devolucao_id
      join public.ocorrencia o on o.id = l.retirada_id
     where o.usuario_id = p_usuario and o.autor_id <> p_usuario and o.tipo = 'suporte'
       and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'
       and exists (select 1 from privado.regra_da_decisao r where r.ocorrencia_id = o.id and r.regra <> 'pendente')
       and not exists (select 1 from privado.ocorrencia_fora_do_arquivo f where f.ocorrencia_id in (o.id, v.id))
       and not privado.retirada_separada(o.id)
    union all
    select d.em, d.situacao, d.classificacao
      from (select x.*, lag(x.situacao) over (partition by x.referencia order by x.em) as anterior
              from privado.decisoes_da_denuncia(p_usuario) x where x.situacao in ('retirado', 'voltou')) d
     where d.situacao = 'retirado' and d.classificacao <> 'pendente' or d.situacao = 'voltou' and d.anterior = 'retirado'
    union all
    -- A foto retirada sem decisão urgente, e a volta, que acompanha a retirada anterior e só aparece com ela.
    select f.em, f.situacao, coalesce(a.classificacao, f.classificacao)
      from privado.decisao_da_foto f
      join privado.midia m on m.id = f.midia_id
      left join lateral (select y.retirada_id, y.escondido_id, y.classificacao from privado.decisao_da_foto y
                          where y.midia_id = f.midia_id and y.situacao = 'retirado' and y.id < f.id and f.situacao = 'voltou'
                          order by y.id desc limit 1) a on true
     where (m.estabelecimento_id is null and m.dono_usuario_id = p_usuario
            or m.estabelecimento_id in (select e.estabelecimento_id from public.membro_estabelecimento e where e.usuario_id = p_usuario))
       and not f.fora_do_arquivo
       and case f.situacao
             when 'retirado' then f.escondido_id is null and privado.retirada_de_foto_aparece(f.retirada_id)
             else privado.retirada_de_foto_aparece(coalesce(a.escondido_id, a.retirada_id)) end
  ), linha (em, texto) as (
    select f.em, format(case
             when f.situacao = 'voltou' then 'Conteúdo voltou a aparecer em %1$s.'
             when f.regra = 'termos' then 'Conteúdo retirado em %1$s, com base na seção 8 dos Termos de Uso (regras de conduta).'
             else 'Conteúdo retirado em %1$s, porque as Regras da Comunidade %2$s.'
           end, to_char(f.em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'), privado.regra_da_comunidade(f.regra))
           || case when f.situacao = 'retirado' and (privado.agora() at time zone 'America/Sao_Paulo')::date <= privado.prazo_de_resposta(f.em)
                then ' Você pode contestar.' else '' end
      from fato f
  )
  select coalesce(jsonb_agg(l.texto order by l.em, l.texto), '[]'::jsonb) from (select x.em, x.texto from linha x union all select m.em, m.texto from privado.ma_fe_no_arquivo(p_usuario) m) l
$$;

-- ── 4. Quem classifica ────────────────────────────────────────────────────────

-- O que a equipe precisa ver: as retiradas que esperam e as marcas que ainda não acharam retirada.
create function privado.retiradas_para_a_equipe()
returns table (retirada uuid, situacao text, conteudo text, referencia uuid, desde timestamptz)
language sql stable security definer set search_path to '' as $$
  select t.retirada, 'pendente', t.conteudo, t.referencia, t.em from privado.retiradas() t
   where t.classificacao = 'pendente' and not t.fora and not privado.retirada_separada(t.retirada)
  union all
  select null, 'fora na próxima retirada', m.conteudo, m.referencia, m.marcada_em from privado.marca_da_proxima_retirada m
  order by 5
$$;
comment on function privado.retiradas_para_a_equipe() is
  'As retiradas pendentes, com o número que as operações pedem, e as marcas de "tirar do arquivo" que esperam a próxima retirada. Só o service_role executa.';

-- Sem denúncia liberada, a frase desta regra não se aplica, e a seção 8 dos Termos não fala de crianças.
create function privado.recusar_regra_sem_denuncia()
returns void language plpgsql set search_path to '' as $$
begin
  raise sqlstate 'PGRST' using
    message = json_build_object('code', 'campo_invalido', 'message', 'campo_invalido', 'details', 'regra',
                                'hint', 'Sem denúncia liberada, esta regra não se grava. Tire do arquivo dos dados: ./scripts/moderar.sh tirar-do-arquivo <ocorrencia> <operador>, ou classificar <retirada> <operador> fora.')::text,
    detail  = json_build_object('status', 422, 'headers', json_build_object())::text;
end $$;

-- Há denúncia ligada a esta retirada que uma pessoa liberou.
create function privado.retirada_com_denuncia_liberada(p_retirada uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.denuncia_detalhe d
                  where d.vista_em is not null and p_retirada in (select privado.retiradas_ligadas(d.ocorrencia_id)))
$$;

-- O único lugar que grava uma classificação. A trava das tabelas diz o que pode.
create function privado.gravar_classificacao(p_retirada uuid, p_regra text, p_operador uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  update privado.decisao_da_foto f set classificacao = p_regra, classificada_por = p_operador where f.retirada_id = p_retirada and f.situacao = 'retirado';
  update privado.conteudo_escondido e set classificacao = p_regra, classificada_por = p_operador where e.id = p_retirada and e.decisao = 'retirar';
  update privado.regra_da_decisao r set regra = p_regra, gravada_por = p_operador, gravada_em = privado.agora() where r.ocorrencia_id = p_retirada;
end $$;

-- A trava de quem mexe no arquivo, por conteúdo (foto, vaga ou texto), achado pelo número de uma retirada ou de uma ocorrência.
-- Classificar, corrigir, liberar, separar, decidir e tirar do arquivo chamam antes de ler o que vão decidir; ocultar e reexibir a
-- vaga já começam travando a mesma linha.
create function privado.travar_conteudo_de(p_id uuid)
returns void language plpgsql security definer set search_path to '' as $$
declare
  v_conteudo text;
  v_ref      uuid;
begin
  select x.conteudo, x.referencia into v_conteudo, v_ref from (
    select 'foto_perfil' as conteudo, f.midia_id as referencia from privado.decisao_da_foto f where f.retirada_id = p_id
    union all
    select e.conteudo, e.referencia from privado.conteudo_escondido e where e.id = p_id
    union all
    select c.conteudo, c.referencia from privado.conteudo_da_denuncia(p_id) c
    union all
    select 'texto_vaga', privado.vaga_da_retirada(coalesce((select l.retirada_id from privado.devolucao_da_retirada l where l.devolucao_id = o.id), o.id))
      from public.ocorrencia o
     where o.id = p_id and o.tipo = 'suporte' and privado.ato_da_equipe(o.motivo, o.resultado) in ('conteudo_retirado', 'conteudo_devolvido')
  ) x where x.referencia is not null limit 1;
  if v_ref is not null then
    perform privado.travar_conteudo(v_conteudo, v_ref);
  end if;
end $$;

-- Trava o conteúdo da retirada e devolve a classificação que ela tem; confere quem opera contra quem publicou.
create function privado.travar_retirada(p_retirada uuid, p_operador uuid)
returns text language plpgsql security definer set search_path to '' as $$
declare
  v record;
begin
  perform privado.travar_conteudo_de(p_retirada);
  select t.* into v from privado.retiradas() t where t.retirada = p_retirada;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'retirada');
  end if;
  perform privado.operacao_exigir_operador(p_operador,
    case v.tipo when 'equipe' then (select o.usuario_id from public.ocorrencia o where o.id = p_retirada)
                when 'foto' then (select m.dono_usuario_id from privado.midia m where m.id = v.referencia)
                else privado.quem_publicou(v.conteudo, v.referencia) end);
  if privado.retirada_separada(p_retirada) then
    perform public.erro(409, 'falta_liberar_o_caso', 'regra');
  end if;
  return v.classificacao;
end $$;

-- Na vaga, as retiradas que podem ser a desta denúncia quando não se sabe qual é: há mais de uma no episódio, e nenhuma ligada.
create function privado.retiradas_incertas(p_ocorrencia uuid)
returns text language sql stable security definer set search_path to '' as $$
  select string_agg(e.r::text, ', ' order by o.criada_em, e.r)
    from privado.retiradas_da_equipe_no_episodio(p_ocorrencia) e (r)
    join public.ocorrencia o on o.id = e.r
   where not exists (select 1 from privado.retiradas_ligadas(p_ocorrencia))
$$;

create function privado.recusar_retirada_incerta(p_numeros text, p_saida text)
returns void language plpgsql set search_path to '' as $$
begin
  raise sqlstate 'PGRST' using
    message = json_build_object('code', 'retirada_incerta', 'message', 'retirada_incerta', 'details', p_numeros, 'hint', p_saida)::text,
    detail  = json_build_object('status', 409, 'headers', json_build_object())::text;
end $$;

-- Tirar do arquivo diz o que não fez: recusa quando não sabe qual retirada é, ou quando a ocorrência não entra no arquivo.
create or replace function privado.operacao_tirar_do_arquivo(ocorrencia_id uuid, operador_id uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_o       public.ocorrencia%rowtype;
  v_numeros text;
begin
  perform privado.travar_conteudo_de(operacao_tirar_do_arquivo.ocorrencia_id);
  select * into v_o from public.ocorrencia o where o.id = operacao_tirar_do_arquivo.ocorrencia_id;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  perform privado.operacao_exigir_operador(operacao_tirar_do_arquivo.operador_id, v_o.usuario_id);
  perform privado.ligar_denuncia(v_o.id);
  v_numeros := privado.retiradas_incertas(v_o.id);
  if v_numeros is not null then
    perform privado.recusar_retirada_incerta(v_numeros,
      'Nada foi tirado: há mais de uma retirada no episódio desta denúncia. Use ./scripts/moderar.sh classificar <retirada> <operador> fora, uma por uma.');
  end if;
  if v_o.tipo not in ('denuncia', 'suspensao', 'cancelamento')
     and coalesce(privado.ato_da_equipe(v_o.motivo, v_o.resultado), '') not in ('conteudo_retirado', 'conteudo_devolvido') then
    raise sqlstate 'PGRST' using
      message = json_build_object('code', 'sem_efeito', 'message', 'sem_efeito', 'details', 'ocorrencia_id',
                                  'hint', 'Nada foi tirado: esta ocorrência não entra no arquivo dos dados. Confira o número.')::text,
      detail  = json_build_object('status', 422, 'headers', json_build_object())::text;
  end if;
  insert into privado.ocorrencia_fora_do_arquivo (ocorrencia_id, marcada_por)
  values (v_o.id, operacao_tirar_do_arquivo.operador_id)
  on conflict do nothing;
  if not found then
    raise notice 'Já estava fora do arquivo: nada mudou.';
  elsif v_o.tipo = 'denuncia' and not exists (select 1 from privado.retiradas_ligadas(v_o.id)) then
    raise notice 'Nada saiu do arquivo agora: a denúncia não está ligada a retirada nenhuma. A marca fica guardada para o que vier dela.';
  end if;
  return true;
end $$;
comment on function privado.operacao_tirar_do_arquivo(uuid, uuid) is
  'Tira uma decisão do arquivo automático de "Exportar meus dados". Repetir não muda nada, e avisa. Recusa ocorrência que não entra no arquivo e denúncia de vaga sem saber qual retirada é a dela. Só o service_role executa.';

create function privado.operacao_classificar_retirada(retirada uuid, regra text, operador_id uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_id    uuid := operacao_classificar_retirada.retirada;
  v_antes text;
  v_fora  boolean;
begin
  if operacao_classificar_retirada.regra is null or (operacao_classificar_retirada.regra not in ('termos', 'fora')
      and privado.regra_da_comunidade(operacao_classificar_retirada.regra) is null) then
    perform public.erro(422, 'campo_invalido', 'regra');
  end if;
  v_antes := privado.travar_retirada(v_id, operacao_classificar_retirada.operador_id);
  select t.fora into v_fora from privado.retiradas() t where t.retirada = v_id;
  if operacao_classificar_retirada.regra = 'fora' then
    if v_fora then
      raise notice 'Já estava fora do arquivo: nada mudou.';
      return true;
    end if;
    update privado.decisao_da_foto f set fora_do_arquivo = true where f.retirada_id = v_id;
    update privado.conteudo_escondido e set fora_do_arquivo = true where e.id = v_id;
    insert into privado.ocorrencia_fora_do_arquivo (ocorrencia_id, marcada_por)
    select o.id, operacao_classificar_retirada.operador_id from public.ocorrencia o where o.id = v_id and o.tipo = 'suporte'
    on conflict do nothing;
    return true;
  end if;
  if operacao_classificar_retirada.regra = 'crianca' and not privado.retirada_com_denuncia_liberada(v_id) then
    perform privado.recusar_regra_sem_denuncia();
  end if;
  if v_antes = operacao_classificar_retirada.regra then
    raise notice 'Já estava classificada assim: nada mudou.';
    return true;
  end if;
  perform privado.gravar_classificacao(v_id, operacao_classificar_retirada.regra, operacao_classificar_retirada.operador_id);
  if v_fora then
    raise notice 'A classificação ficou gravada, mas esta retirada está fora do arquivo: nada aparece para a pessoa.';
  end if;
  return true;
end $$;
comment on function privado.operacao_classificar_retirada(uuid, text, uuid) is
  'Classifica uma retirada pelo número dela (privado.retiradas_para_a_equipe): regra, termos, ou fora (não sai no arquivo). Só o service_role executa.';

create or replace function privado.operacao_gravar_regra(ocorrencia_id uuid, regra text, operador_id uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_o public.ocorrencia%rowtype;
  v_r uuid;
  v_numeros text;
begin
  perform privado.travar_conteudo_de(operacao_gravar_regra.ocorrencia_id);
  select * into v_o from public.ocorrencia o
   where o.id = operacao_gravar_regra.ocorrencia_id
     and (o.tipo = 'denuncia' or (o.tipo = 'suporte' and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'));
  if not found then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  perform privado.operacao_exigir_operador(operacao_gravar_regra.operador_id, v_o.usuario_id);
  if operacao_gravar_regra.regra is null
     or (operacao_gravar_regra.regra <> 'termos' and privado.regra_da_comunidade(operacao_gravar_regra.regra) is null) then
    perform public.erro(422, 'campo_invalido', 'regra');
  end if;
  if v_o.tipo = 'suporte' then
    if operacao_gravar_regra.regra = 'crianca' then
      perform privado.recusar_regra_sem_denuncia();
    end if;
    v_r := v_o.id;
    if not exists (select 1 from privado.regra_da_decisao r where r.ocorrencia_id = v_r) then
      insert into privado.regra_da_decisao (ocorrencia_id, regra) values (v_r, 'pendente');
    end if;
  else
    if privado.denuncia_separada(v_o.id) then
      perform public.erro(409, 'falta_liberar_o_caso', 'regra');
    end if;
    perform privado.ligar_denuncia(v_o.id);
    -- A da decisão urgente, se houver; senão, a do episódio.
    select l.r into v_r from privado.retiradas_ligadas(v_o.id) l (r)
     order by exists (select 1 from privado.conteudo_escondido e where e.id = l.r) desc limit 1;
    if v_r is null then
      v_numeros := privado.retiradas_incertas(v_o.id);
      if v_numeros is not null then
        perform privado.recusar_retirada_incerta(v_numeros,
          'Nada foi gravado: há mais de uma retirada no episódio desta denúncia. Use ./scripts/moderar.sh classificar <retirada> <operador> <regra|termos>, uma por uma.');
      end if;
      perform public.erro(409, 'sem_retirada', 'regra');
    end if;
    if operacao_gravar_regra.regra = 'crianca'
       and not exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = v_o.id and d.vista_em is not null) then
      perform public.erro(409, 'falta_liberar_o_caso', 'regra');
    end if;
  end if;
  if privado.travar_retirada(v_r, operacao_gravar_regra.operador_id) = operacao_gravar_regra.regra then
    raise notice 'Já estava classificada assim: nada mudou.';
    return true;
  end if;
  perform privado.gravar_classificacao(v_r, operacao_gravar_regra.regra, operacao_gravar_regra.operador_id);
  if exists (select 1 from privado.retiradas() t where t.retirada = v_r and t.fora) then
    raise notice 'A classificação ficou gravada, mas esta retirada está fora do arquivo: nada aparece para a pessoa.';
  end if;
  return true;
end $$;
comment on function privado.operacao_gravar_regra(uuid, text, uuid) is
  'Classifica a retirada ligada a uma denúncia, ou a da ocorrência da equipe: uma chave de privado.regra_da_comunidade, ou termos (a seção 8 dos Termos). Recusa sem retirada, com caso separado e sobre classificação já gravada. Só o service_role executa.';

create function privado.operacao_corrigir_classificacao(retirada uuid, regra text, motivo text, operador_id uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_id     uuid := operacao_corrigir_classificacao.retirada;
  v_motivo text := btrim(operacao_corrigir_classificacao.motivo);
  v_antes  text;
begin
  v_antes := privado.travar_retirada(v_id, operacao_corrigir_classificacao.operador_id);
  if v_motivo is null or length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  if operacao_corrigir_classificacao.regra is null or (operacao_corrigir_classificacao.regra <> 'termos'
      and privado.regra_da_comunidade(operacao_corrigir_classificacao.regra) is null) then
    perform public.erro(422, 'campo_invalido', 'regra');
  end if;
  if operacao_corrigir_classificacao.regra = 'crianca' and not privado.retirada_com_denuncia_liberada(v_id) then
    perform privado.recusar_regra_sem_denuncia();
  end if;
  if v_antes = operacao_corrigir_classificacao.regra then
    raise notice 'Já estava classificada assim: nada mudou.';
    return true;
  end if;
  perform set_config('frila.troca_de_classificacao', 'correcao', true);
  perform privado.gravar_classificacao(v_id, operacao_corrigir_classificacao.regra, operacao_corrigir_classificacao.operador_id);
  perform set_config('frila.troca_de_classificacao', '', true);
  insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
  values ('suporte', operacao_corrigir_classificacao.operador_id,
          'Classificação corrigida de ' || v_antes || ' para ' || operacao_corrigir_classificacao.regra || ', retirada ' || v_id || ': ' || v_motivo,
          privado.agora(), privado.agora(), 'Registro interno da Equipe Frila.');
  if exists (select 1 from privado.retiradas() t where t.retirada = v_id and t.fora) then
    raise notice 'A classificação ficou gravada, mas esta retirada está fora do arquivo: nada aparece para a pessoa.';
  end if;
  return true;
end $$;
comment on function privado.operacao_corrigir_classificacao(uuid, text, text, uuid) is
  'O único caminho que troca uma classificação gravada fora da liberação: pede motivo e deixa registro. Só o service_role executa.';

create function privado.operacao_liberar_com_regra(ocorrencia_id uuid, justificativa text, operador_id uuid, regra text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id       uuid := operacao_liberar_com_regra.ocorrencia_id;
  v_regra    text := nullif(btrim(operacao_liberar_com_regra.regra), '');
  v_alvos    uuid[];
  v_alvo     uuid;
  v_numeros  text;
  v_espera   jsonb;
  v_antes    text;
  v_separado boolean;
  v_r        jsonb;
begin
  if v_regra is null then
    perform public.erro(422, 'campo_obrigatorio', 'regra');
  end if;
  if v_regra not in ('sem-retirada', 'termos') and privado.regra_da_comunidade(v_regra) is null then
    perform public.erro(422, 'campo_invalido', 'regra');
  end if;
  -- A trava vem antes de qualquer leitura, na ordem de quem separa e decide: o conteúdo, depois a denúncia.
  perform privado.travar_conteudo_de(v_id);
  if not exists (select 1 from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia') then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  perform privado.exigir_equipe_sem_relacao(operacao_liberar_com_regra.operador_id, v_id);

  -- Só há o que classificar se o caso está separado agora.
  perform 1 from public.ocorrencia o where o.id = v_id for no key update;
  v_separado := privado.denuncia_separada(v_id);
  -- Sem separação, o que se libera é só o aviso segurado a quem publicou, e nada se classifica.
  if not v_separado and (v_regra <> 'sem-retirada' or not privado.aviso_segurado((select d.escondido_id from privado.denuncia_detalhe d where d.ocorrencia_id = v_id))) then
    perform public.erro(409, 'caso_nao_separado', 'ocorrencia_id');
  end if;

  perform set_config('frila.regra_na_liberacao', v_id::text, true);
  v_r := privado.operacao_separar_denuncia(v_id, operacao_liberar_com_regra.justificativa, operacao_liberar_com_regra.operador_id, false);
  perform set_config('frila.regra_na_liberacao', '', true);
  if not v_separado then
    return v_r || jsonb_build_object('regra', v_regra);
  end if;

  -- Daqui em diante, qualquer recusa desfaz a liberação junto. Só muda a retirada ligada a esta denúncia.
  perform privado.ligar_denuncia(v_id);
  v_alvos := array(select privado.retiradas_ligadas(v_id));
  v_numeros := privado.retiradas_incertas(v_id);
  if v_regra = 'sem-retirada' then
    if cardinality(v_alvos) > 0 then
      perform public.erro(409, 'ha_retirada', 'regra');
    end if;
    -- Episódio incerto: a liberação vale, e a resposta diz o que ficou por classificar.
    select jsonb_agg(t.retirada order by t.em, t.retirada) into v_espera
      from privado.retiradas() t
     where t.classificacao = 'pendente' and not t.fora and t.retirada::text = any (string_to_array(v_numeros, ', '));
    return v_r || jsonb_build_object('regra', v_regra)
      || case when v_espera is null then '{}'::jsonb
              else jsonb_build_object('retiradas_pendentes', v_espera,
                     'ATENCAO', 'Há mais de uma retirada neste episódio, e esta liberação não classificou nenhuma. Classifique cada uma: ./scripts/moderar.sh classificar <retirada> <operador> <regra|termos|fora>.')
         end;
  end if;
  if cardinality(v_alvos) = 0 then
    if v_numeros is not null then
      perform privado.recusar_retirada_incerta(v_numeros,
        'Nada mudou: há mais de uma retirada no episódio desta denúncia. Libere com sem-retirada e classifique cada uma: ./scripts/moderar.sh classificar <retirada> <operador> <regra|termos|fora>.');
    end if;
    perform public.erro(409, 'sem_retirada', 'regra');
  end if;
  -- O caso estava separado e uma pessoa o liberou agora: a escolha dela vale no lugar do que estava gravado, menos crianca.
  perform set_config('frila.troca_de_classificacao', 'liberacao', true);
  foreach v_alvo in array v_alvos loop
    select t.classificacao into v_antes from privado.retiradas() t where t.retirada = v_alvo;
    perform privado.gravar_classificacao(v_alvo, v_regra, operacao_liberar_com_regra.operador_id);
    if v_antes not in ('pendente', v_regra) then
      insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
      values ('suporte', operacao_liberar_com_regra.operador_id,
              'Classificação substituída na liberação, de ' || v_antes || ' para ' || v_regra || ', retirada ' || v_alvo || ': '
                || btrim(operacao_liberar_com_regra.justificativa),
              privado.agora(), privado.agora(), 'Registro interno da Equipe Frila.');
    end if;
  end loop;
  perform set_config('frila.troca_de_classificacao', '', true);
  return v_r || jsonb_build_object('regra', v_regra);
end $$;
comment on function privado.operacao_liberar_com_regra(uuid, text, uuid, text) is
  'Libera o caso separado com uma escolha explícita na mesma transação: a classificação da retirada ligada à denúncia, ou sem-retirada, aceita só quando não há. A escolhida substitui a gravada, com registro, menos crianca. Recusada a escolha, nada muda. Caso não separado é recusado, salvo para soltar o aviso segurado. Só o service_role executa.';

do $troca$
declare
  v_alvo  record;
  v_antes text;
begin
  for v_alvo in
    select *
      from (values
        -- Duas decisões ao mesmo tempo sobre a mesma conta: a segunda espera e conta o que a primeira fez.
        ('privado.aplicar_ma_fe(uuid,text,uuid,boolean)'::regprocedure, E'  v_o      public.ocorrencia%rowtype;\nbegin\n',
         E'  v_o      public.ocorrencia%rowtype;\n  v_antes  timestamptz;\n  v_ate    timestamptz;\nbegin\n'),
        ('privado.aplicar_ma_fe(uuid,text,uuid,boolean)'::regprocedure, E'  select * into v_o from public.ocorrencia o where o.id = v_id and o.tipo = ''denuncia'' for no key update;\n',
$b$  perform pg_advisory_xact_lock(hashtextextended('ma-fe ' || o.autor_id, 0)) from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia';
  select * into v_o from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia' for no key update;
$b$),
        ('privado.aplicar_ma_fe(uuid,text,uuid,boolean)'::regprocedure, E'  v_motivo := privado.conferir_motivo_da_ma_fe(aplicar_ma_fe.motivo, v_id);\n',
$b$  v_motivo := privado.conferir_motivo_da_ma_fe(aplicar_ma_fe.motivo, v_id);
  -- Com a chave desligada, nenhuma foto sai do ar sozinha: não há efeito que volte ou continue fora.
  if not v_sim and (select c.ligada from privado.denuncia_urgente_chave c where c.unica) then
    v_antes := privado.sem_automatico_ate(v_o.autor_id);
  end if;
$b$),
        ('privado.aplicar_ma_fe(uuid,text,uuid,boolean)'::regprocedure, E'ma_fe_motivo = excluded.ma_fe_motivo;\n',
$b$ma_fe_motivo = excluded.ma_fe_motivo;
  if v_antes is not null then
    v_ate := privado.sem_automatico_ate(v_o.autor_id);
  end if;
  update privado.denuncia_detalhe d
     set ma_fe_desfeita = case when v_sim then null when v_antes is null then 'nenhum' when v_ate is null then 'voltou' else 'continua' end, ma_fe_desfeita_ate = v_ate
   where d.ocorrencia_id = v_id;
$b$),

        -- Liberar é uma pessoa dizendo que olhou. Fica gravado mesmo quando não há conteúdo escondido, como na foto retirada com a chave desligada.
        ('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)'::regprocedure, 'set separada_em = null where', 'set separada_em = null, vista_em = case when v_muda then v_agora else d.vista_em end where'),

        -- Liberar um caso separado pede a escolha na mesma transação, sempre.
        ('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)'::regprocedure, E'  perform privado.exigir_equipe_sem_relacao(v_op, v_id);\n',
$b$  perform privado.exigir_equipe_sem_relacao(v_op, v_id);
  if not v_separa and privado.denuncia_separada(v_id)
     and coalesce(current_setting('frila.regra_na_liberacao', true), '') <> v_id::text then
    perform public.erro(409, 'falta_a_regra', 'regra');
  end if;
$b$),

        -- Separar e decidir travam o conteúdo antes de ler, como classificar e liberar.
        ('privado.operacao_separar_denuncia(uuid,text,uuid,boolean)'::regprocedure,
         E'  if not exists (select 1 from public.ocorrencia o where o.id = v_id and o.tipo = ''denuncia'') then\n',
         E'  perform privado.travar_conteudo_de(v_id);\n  if not exists (select 1 from public.ocorrencia o where o.id = v_id and o.tipo = ''denuncia'') then\n'),
        ('privado.aplicar_decisao(uuid,text,text,uuid,uuid[],boolean,text)'::regprocedure,
         E'where x is not null order by x);\n',
         E'where x is not null order by x);\n  perform privado.travar_conteudo_de(v_id);\n'),

        -- O aviso fixo (J23) diz que pode faltar decisão. Sai sempre igual: não conta se há alguma em conferência.
        ('privado.meus_dados(uuid)'::regprocedure, 'Este arquivo não traz tudo o que o Frila guarda. ', 'Este arquivo não traz tudo o que o Frila guarda. Ele pode não trazer alguma decisão da equipe sobre conteúdo seu, como a que ainda está em conferência. '),

        ('privado.verificar_saude()'::regprocedure, '  -- 7. Denúncias abertas além do prazo do tipo',
$b$  -- Retirada sem classificação fica fora do arquivo dos dados: uma vez por dia, a equipe é chamada a classificar.
  declare v_sem_classificar integer := privado.retiradas_sem_classificar();
  begin
    if v_sem_classificar > 0 and not exists (select 1 from privado.alerta_emitido a where a.codigo = 'retirada_sem_classificar' and a.ultimo_em > v_agora - interval '24 hours')
       and privado.emitir_alerta('retirada_sem_classificar', v_sem_classificar) then
      v_alertas := v_alertas + 1;
    end if;
  end;

  -- 7. Denúncias abertas além do prazo do tipo$b$)
      ) t (funcao, trecho, novo)
  loop
    v_antes := pg_get_functiondef(v_alvo.funcao);
    if length(v_antes) - length(replace(v_antes, v_alvo.trecho, '')) <> length(v_alvo.trecho) then
      raise exception '%: o trecho não está como esperado: %', v_alvo.funcao, v_alvo.trecho;
    end if;
    execute replace(v_antes, v_alvo.trecho, v_alvo.novo);
  end loop;
end $troca$;

revoke execute on function privado.conteudo_da_denuncia(uuid), privado.vaga_da_retirada(uuid), 
  privado.retiradas(), privado.retiradas_da_equipe_no_episodio(uuid), privado.retiradas_ligadas(uuid),
  privado.retirada_separada(uuid), privado.ligar_denuncia(uuid), privado.ligar_as_separadas(text, uuid), privado.ligar_ao_separar(),
  privado.ligar_retirada_da_foto(), privado.anotar_foto_sensivel(), privado.travar_conteudo_de(uuid),
  privado.recusar_troca_de_classificacao(), privado.rever_termos_da_foto(), privado.levar_marca_pendente(text, uuid),
  privado.nascer_retirada_da_foto(), privado.nascer_retirada_da_decisao(), privado.anotar_retirada_da_equipe(), privado.levar_marca_a_vaga(),
  privado.guardar_caso_separado_que_sai(), privado.classificar_o_que_ja_existe(), privado.retirada_de_foto_aparece(uuid),
  privado.retiradas_sem_classificar(), privado.retiradas_para_a_equipe(), privado.recusar_regra_sem_denuncia(),
  privado.retirada_com_denuncia_liberada(uuid), privado.gravar_classificacao(uuid, text, uuid), privado.travar_retirada(uuid, uuid),
  privado.operacao_classificar_retirada(uuid, text, uuid), privado.operacao_corrigir_classificacao(uuid, text, text, uuid),
  privado.operacao_liberar_com_regra(uuid, text, uuid, text), privado.retiradas_incertas(uuid), privado.recusar_retirada_incerta(text, text)
  from public, anon, authenticated, service_role;
grant execute on function privado.retiradas_para_a_equipe(), privado.operacao_classificar_retirada(uuid, text, uuid),
  privado.operacao_corrigir_classificacao(uuid, text, text, uuid), privado.operacao_liberar_com_regra(uuid, text, uuid, text) to service_role;
