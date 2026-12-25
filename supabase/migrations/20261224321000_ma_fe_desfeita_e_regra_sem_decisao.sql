-- O aviso da má-fé desfeita diz o que mudou, e no arquivo dos dados uma retirada só aparece depois de classificada.
--
-- Pareceres J35 a J38 do Jurídico, 24/12/2026.
--   * Má-fé desfeita: o e-mail diz se o efeito automático voltou, se continua fora e até quando, ou nada, para quem não estava sem
--     ele. Quem escolhe é o servidor, depois de desfazer, e grava. O efeito vai num campo à parte: o modelo do e-mail é o mesmo, e
--     a versão anterior da função segue enviando.
--   * "Até [data]...", no e-mail e no arquivo, só com a chave da denúncia urgente ligada. No arquivo, vem logo depois da frase que
--     a causou.
--   * A classificação é da retirada, e não da denúncia: dura o que a retirada durar, mesmo que a denúncia seja apagada. Uma
--     por foto ou texto, em privado.classificacao_da_retirada; a da vaga que a equipe tirou, na ocorrência dela. Nasce
--     `pendente`, gravado, e a retirada nova volta a `pendente`. Só o que estava no ar e saiu é retirada: a recusa no envio não.
--   * No arquivo só entra o que uma pessoa classificou (`termos` é a seção 8 dos Termos). `pendente` fica fora e o vigia chama
--     a equipe. A seção 8 nunca é o padrão.
--   * Enquanto houver denúncia separada daquele conteúdo, ele fica fora do arquivo e não se classifica avulso. Liberar o caso
--     pede, na mesma transação, a classificação ou `sem-retirada`, aceito só quando não há retirada.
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

-- `termos`: a equipe conferiu, e a frase é a da seção 8 dos Termos. `pendente`: ninguém classificou.
alter table privado.regra_da_decisao drop constraint regra_da_decisao_conhecida;
alter table privado.regra_da_decisao add constraint regra_da_decisao_conhecida
  check (regra in ('pendente', 'termos') or privado.regra_da_comunidade(regra) is not null);
alter table privado.regra_da_decisao alter column gravada_por drop not null;  -- nulo: ninguém classificou

create table privado.classificacao_da_retirada (
  conteudo    text not null constraint classificacao_da_retirada_conteudo check (conteudo in
                ('foto_perfil', 'texto_perfil', 'texto_vaga', 'recado_chamada', 'motivo_cancelamento')),
  referencia  uuid not null,
  regra       text not null default 'pendente' constraint classificacao_da_retirada_regra
                check (regra in ('pendente', 'termos') or privado.regra_da_comunidade(regra) is not null),
  fora        boolean not null default false,
  gravada_por uuid references public.usuario (id) on delete set null,
  gravada_em  timestamptz not null default privado.agora(),
  primary key (conteudo, referencia)
);
comment on table privado.classificacao_da_retirada is
  'A classificação de um conteúdo retirado, lida no arquivo dos dados de quem publicou: pendente, termos (seção 8) ou a regra. fora: não sai no arquivo. Não depende de a denúncia existir. A vaga que a equipe tirou é classificada em privado.regra_da_decisao, na ocorrência da retirada.';
alter table privado.classificacao_da_retirada enable row level security;
revoke all on privado.classificacao_da_retirada from public, anon, authenticated, service_role;

-- Classificação gravada não se troca, venha o comando de onde vier. Passam só a correção, a retirada nova e a liberação de um
-- caso separado, e quem faz uma das três diz isso numa variável da transação. `crianca` só sai pela correção.
create function privado.recusar_troca_de_classificacao()
returns trigger language plpgsql set search_path to '' as $$
declare
  v_troca text := coalesce(current_setting('frila.troca_de_classificacao', true), '');
begin
  if old.regra <> 'pendente' and new.regra <> old.regra
     and v_troca <> 'correcao' and not (v_troca in ('retirada_nova', 'liberacao') and old.regra <> 'crianca') then
    perform public.erro(409, 'so_por_correcao', 'regra');
  end if;
  return new;
end $$;
create trigger classificacao_da_retirada_fixa before update of regra on privado.classificacao_da_retirada
  for each row execute function privado.recusar_troca_de_classificacao();
create trigger regra_da_decisao_fixa before update of regra on privado.regra_da_decisao
  for each row execute function privado.recusar_troca_de_classificacao();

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

create function privado.conteudo_com_caso_separado(p_conteudo text, p_referencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
    select 1 from privado.denuncia_detalhe d
     where d.separada_em is not null
       and (d.escondido_id in (select e.id from privado.conteudo_escondido e where e.conteudo = p_conteudo and e.referencia = p_referencia)
            or p_conteudo = 'foto_perfil' and exists (select 1 from public.ocorrencia o where o.id = d.ocorrencia_id and o.midia_id = p_referencia)
            or p_conteudo = 'texto_vaga' and d.vaga_id = p_referencia and coalesce(d.conteudo, 'texto_vaga') = 'texto_vaga'))
$$;

-- Há retirada deste conteúdo? Só conta o que estava no ar e saiu.
create function privado.ha_retirada(p_conteudo text, p_referencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from privado.conteudo_escondido e where e.conteudo = p_conteudo and e.referencia = p_referencia and e.decisao = 'retirar')
      or p_conteudo = 'foto_perfil' and exists (select 1 from privado.decisao_da_foto f where f.midia_id = p_referencia and f.situacao = 'retirado')
      or p_conteudo = 'texto_vaga' and exists (select 1 from public.ocorrencia o
                                                where o.tipo = 'suporte' and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'
                                                  and privado.vaga_da_retirada(o.id) = p_referencia)
$$;

-- A retirada da vaga está fora do arquivo por causa do conteúdo: caso separado, agora ou antes de a denúncia sair do banco.
create function privado.vaga_fora_do_arquivo(p_ocorrencia uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (select 1 from (select privado.vaga_da_retirada(p_ocorrencia) as vaga) v
                  where privado.conteudo_com_caso_separado('texto_vaga', v.vaga)
                     or exists (select 1 from privado.classificacao_da_retirada c
                                 where c.conteudo = 'texto_vaga' and c.referencia = v.vaga and c.fora))
$$;

create function privado.classificar_retirada(p_conteudo text, p_referencia uuid, p_regra text, p_operador uuid)
returns void language sql security definer set search_path to '' as $$
  insert into privado.classificacao_da_retirada as c (conteudo, referencia, regra, gravada_por)
  values (p_conteudo, p_referencia, p_regra, p_operador)
  on conflict on constraint classificacao_da_retirada_pkey do update
    set regra = excluded.regra, gravada_por = excluded.gravada_por, gravada_em = privado.agora()
$$;

-- Fora do arquivo, no conteúdo: vale para as retiradas de hoje e para as que vierem.
create function privado.marcar_conteudo_fora(p_conteudo text, p_referencia uuid)
returns void language sql security definer set search_path to '' as $$
  insert into privado.classificacao_da_retirada as c (conteudo, referencia, fora) values (p_conteudo, p_referencia, true)
  on conflict on constraint classificacao_da_retirada_pkey do update set fora = true;
  update privado.conteudo_escondido e set fora_do_arquivo = true
   where e.conteudo = p_conteudo and e.referencia = p_referencia and not e.fora_do_arquivo;
  update privado.decisao_da_foto f set fora_do_arquivo = true
   where p_conteudo = 'foto_perfil' and f.midia_id = p_referencia and not f.fora_do_arquivo;
$$;

create or replace function privado.marcar_fora_do_arquivo(p_ocorrencia uuid)
returns void language sql security definer set search_path to '' as $$
  select privado.marcar_conteudo_fora(x.conteudo, x.referencia)
    from (select c.conteudo, c.referencia from privado.conteudo_da_denuncia(p_ocorrencia) c
          union
          select 'foto_perfil', o.midia_id from public.ocorrencia o where o.id = p_ocorrencia and o.midia_id is not null) x
$$;

-- ── 3a. Quem grava `pendente` ─────────────────────────────────────────────────

-- A foto que estava no ar e saiu. A retirada nova, depois de uma volta, pede nova classificação, menos `crianca`.
create function privado.anotar_classificacao_da_foto()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  -- A decisão da denúncia urgente, em vigor, já disse a regra.
  if exists (select 1 from privado.conteudo_escondido e
              where e.conteudo = 'foto_perfil' and e.referencia = new.midia_id and e.decisao = 'retirar' and e.devolvido_em is null) then
    insert into privado.classificacao_da_retirada (conteudo, referencia, regra)
    select 'foto_perfil', new.midia_id, e.regra_aplicada from privado.conteudo_escondido e
     where e.conteudo = 'foto_perfil' and e.referencia = new.midia_id and e.decisao = 'retirar' and e.devolvido_em is null
     order by e.decidido_em desc limit 1
    on conflict on constraint classificacao_da_retirada_pkey do nothing;
    return null;
  end if;
  perform set_config('frila.troca_de_classificacao', 'retirada_nova', true);
  insert into privado.classificacao_da_retirada as c (conteudo, referencia) values ('foto_perfil', new.midia_id)
  on conflict on constraint classificacao_da_retirada_pkey do update
    set regra = 'pendente', gravada_por = null, gravada_em = privado.agora()
    where c.regra <> 'crianca'
      and (select f.situacao from privado.decisao_da_foto f where f.midia_id = new.midia_id and f.id < new.id order by f.id desc limit 1) = 'voltou';
  perform set_config('frila.troca_de_classificacao', '', true);
  return null;
end $$;
create trigger decisao_da_foto_classificacao after insert on privado.decisao_da_foto
  for each row when (new.situacao = 'retirado') execute function privado.anotar_classificacao_da_foto();

create function privado.anotar_classificacao_da_decisao()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  -- A decisão é uma retirada nova.
  perform set_config('frila.troca_de_classificacao', 'retirada_nova', true);
  insert into privado.classificacao_da_retirada as c (conteudo, referencia, regra, gravada_por)
  values (new.conteudo, new.referencia, new.regra_aplicada, new.decidido_por)
  on conflict on constraint classificacao_da_retirada_pkey do update
    set regra = excluded.regra, gravada_por = excluded.gravada_por, gravada_em = privado.agora()
    where c.regra <> 'crianca';
  perform set_config('frila.troca_de_classificacao', '', true);
  return null;
end $$;
create trigger conteudo_escondido_classificacao after insert or update of decisao on privado.conteudo_escondido
  for each row when (new.decisao = 'retirar') execute function privado.anotar_classificacao_da_decisao();

create function privado.anotar_retirada_da_equipe()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  insert into privado.regra_da_decisao (ocorrencia_id, regra) values (new.id, 'pendente') on conflict do nothing;
  return null;
end $$;
create trigger ocorrencia_retirada_pendente after insert on public.ocorrencia
  for each row when (new.tipo = 'suporte' and privado.ato_da_equipe(new.motivo, new.resultado) = 'conteudo_retirado')
  execute function privado.anotar_retirada_da_equipe();

-- A denúncia separada que sai do banco deixa o conteúdo fora do arquivo.
create function privado.guardar_caso_separado_que_sai()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  if privado.denuncia_separada(old.id) then
    perform privado.marcar_fora_do_arquivo(old.id);
    perform privado.marcar_conteudo_fora('texto_vaga', d.vaga_id) from privado.denuncia_detalhe d
     where d.ocorrencia_id = old.id and d.vaga_id is not null and coalesce(d.conteudo, 'texto_vaga') = 'texto_vaga';
  end if;
  return old;
end $$;
create trigger ocorrencia_caso_separado_sai before delete on public.ocorrencia
  for each row when (old.tipo = 'denuncia') execute function privado.guardar_caso_separado_que_sai();

-- A classificação sai com a última retirada do conteúdo.
create function privado.apagar_classificacao_sem_retirada()
returns trigger language plpgsql security definer set search_path to '' as $$
begin
  delete from privado.classificacao_da_retirada c
   where c.conteudo = 'foto_perfil' and c.referencia = old.midia_id and not privado.ha_retirada('foto_perfil', old.midia_id);
  return null;
end $$;
create trigger decisao_da_foto_classificacao_sai after delete on privado.decisao_da_foto
  for each row execute function privado.apagar_classificacao_sem_retirada();

-- ── 3b. O que já existe ───────────────────────────────────────────────────────
-- Toda retirada antiga fica com a classificação que uma pessoa já tinha dado, ou `pendente`. Nada é decidido em lote. Numa
-- função para o teste poder rodar sobre linhas antigas; repetir não troca classificação nenhuma.

create function privado.classificar_o_que_ja_existe()
returns void language sql security definer set search_path to '' as $$
insert into privado.regra_da_decisao (ocorrencia_id, regra)
select o.id, 'pendente' from public.ocorrencia o
 where o.tipo = 'suporte' and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'
on conflict do nothing;

-- A decisão da denúncia urgente já tem a regra que a pessoa escolheu.
insert into privado.classificacao_da_retirada (conteudo, referencia, regra, fora)
select distinct on (e.conteudo, e.referencia) e.conteudo, e.referencia, e.regra_aplicada,
       bool_or(e.fora_do_arquivo) over (partition by e.conteudo, e.referencia)
  from privado.conteudo_escondido e
 where e.decisao = 'retirar'
 order by e.conteudo, e.referencia, (e.regra_aplicada = 'crianca') desc, e.decidido_em desc
on conflict on constraint classificacao_da_retirada_pkey do nothing;

-- A foto retirada por fora dela: a regra gravada em denúncia que ainda existe, ou `pendente`.
insert into privado.classificacao_da_retirada as c (conteudo, referencia, regra, fora)
select 'foto_perfil', f.midia_id,
       coalesce((select r.regra from privado.regra_da_decisao r join public.ocorrencia d on d.id = r.ocorrencia_id
                  where d.midia_id = f.midia_id order by (r.regra = 'crianca') desc, r.gravada_em desc limit 1), 'pendente'),
       bool_or(f.fora_do_arquivo)
         or exists (select 1 from public.ocorrencia d join privado.ocorrencia_fora_do_arquivo x on x.ocorrencia_id = d.id where d.midia_id = f.midia_id)
  from privado.decisao_da_foto f
 where exists (select 1 from privado.decisao_da_foto y where y.midia_id = f.midia_id and y.situacao = 'retirado')
 group by f.midia_id
on conflict on constraint classificacao_da_retirada_pkey do update set fora = c.fora or excluded.fora;
$$;
select privado.classificar_o_que_ja_existe();

-- ── 3c. O arquivo ─────────────────────────────────────────────────────────────

-- Passa a dizer também o tipo do conteúdo, para a junção com a classificação.
drop function privado.decisoes_da_denuncia(uuid);
create function privado.decisoes_da_denuncia(p_usuario uuid)
returns table (referencia uuid, situacao text, em timestamptz, regra text, conteudo text)
language sql stable security definer set search_path to '' as $$
  select e.referencia, 'retirado', e.decidido_em, e.regra_aplicada, e.conteudo
    from privado.conteudo_escondido e
   where e.decisao = 'retirar'
     and (privado.quem_publicou(e.conteudo, e.referencia) = p_usuario
          or (e.conteudo = 'foto_perfil'
              and exists (select 1 from privado.midia m join public.membro_estabelecimento x on x.estabelecimento_id = m.estabelecimento_id
                           where m.id = e.referencia and x.usuario_id = p_usuario)))
     and not privado.conteudo_com_caso_separado(e.conteudo, e.referencia)
     and not e.fora_do_arquivo and e.decidido_em > privado.agora() - interval '5 years'
$$;
comment on function privado.decisoes_da_denuncia(uuid) is
  'As retiradas por denúncia do conteúdo do titular, que privado.decisoes_sobre_conteudo põe em frases.';
revoke all on function privado.decisoes_da_denuncia(uuid) from public, anon, authenticated, service_role;

-- Quantas retiradas esperam classificação.
create function privado.retiradas_sem_classificar()
returns integer language sql stable security definer set search_path to '' as $$
  select ((select count(*) from public.ocorrencia o join privado.regra_da_decisao r on r.ocorrencia_id = o.id and r.regra = 'pendente'
            where o.tipo = 'suporte' and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'
              and not exists (select 1 from privado.ocorrencia_fora_do_arquivo f where f.ocorrencia_id = o.id)
              and not privado.vaga_fora_do_arquivo(o.id))
        + (select count(*) from privado.classificacao_da_retirada c
            where c.regra = 'pendente' and not c.fora and privado.ha_retirada(c.conteudo, c.referencia)
              and not privado.conteudo_com_caso_separado(c.conteudo, c.referencia)))::integer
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
       and not privado.vaga_fora_do_arquivo(o.id)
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
       and not privado.vaga_fora_do_arquivo(o.id)
    union all
    select d.em, d.situacao, c.regra
      from (select x.*, lag(x.situacao) over (partition by x.referencia order by x.em) as anterior
              from privado.decisoes_da_denuncia(p_usuario) x where x.situacao in ('retirado', 'voltou')) d
      join privado.classificacao_da_retirada c on c.conteudo = d.conteudo and c.referencia = d.referencia and c.regra <> 'pendente' and not c.fora
     where d.situacao = 'retirado' or d.anterior = 'retirado'
    union all
    select f.em, f.situacao, c.regra
      from privado.decisao_da_foto f
      join privado.midia m on m.id = f.midia_id
      join privado.classificacao_da_retirada c on c.conteudo = 'foto_perfil' and c.referencia = m.id and c.regra <> 'pendente' and not c.fora
     where (m.estabelecimento_id is null and m.dono_usuario_id = p_usuario
            or m.estabelecimento_id in (select e.estabelecimento_id from public.membro_estabelecimento e where e.usuario_id = p_usuario))
       and not exists (select 1 from privado.decisoes_da_denuncia(p_usuario) d where d.referencia = m.id)
       and not f.fora_do_arquivo
       -- O caso pode ser separado depois de o dia já estar anotado.
       and not privado.conteudo_com_caso_separado('foto_perfil', m.id)
       and not exists (select 1 from privado.conteudo_escondido e
                        where e.conteudo = 'foto_perfil' and e.referencia = m.id and e.fora_do_arquivo)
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

-- Sem denúncia, a frase desta regra não se aplica à vaga, ao texto nem à foto, e a seção 8 dos Termos não fala de crianças.
create function privado.recusar_regra_sem_denuncia()
returns void language plpgsql set search_path to '' as $$
begin
  raise sqlstate 'PGRST' using
    message = json_build_object('code', 'campo_invalido', 'message', 'campo_invalido', 'details', 'regra',
                                'hint', 'Sem denúncia liberada, esta regra não se grava. Tire do arquivo dos dados: ./scripts/moderar.sh tirar-do-arquivo <ocorrencia> <operador>, ou classificar-foto <foto> <operador> fora.')::text,
    detail  = json_build_object('status', 422, 'headers', json_build_object())::text;
end $$;

create or replace function privado.operacao_gravar_regra(ocorrencia_id uuid, regra text, operador_id uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_o public.ocorrencia%rowtype;
  v_c record;
begin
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
    if privado.conteudo_com_caso_separado('texto_vaga', privado.vaga_da_retirada(v_o.id)) then
      perform public.erro(409, 'falta_liberar_o_caso', 'regra');
    end if;
    insert into privado.regra_da_decisao as r (ocorrencia_id, regra, gravada_por)
    values (v_o.id, operacao_gravar_regra.regra, operacao_gravar_regra.operador_id)
    on conflict on constraint regra_da_decisao_pkey do update
      set regra = excluded.regra, gravada_por = excluded.gravada_por, gravada_em = privado.agora();
    return true;
  end if;

  select * into v_c from privado.conteudo_da_denuncia(v_o.id);
  if privado.denuncia_separada(v_o.id) or privado.conteudo_com_caso_separado(v_c.conteudo, v_c.referencia) then
    perform public.erro(409, 'falta_liberar_o_caso', 'regra');
  end if;
  if v_c.referencia is null then
    perform public.erro(409, 'sem_retirada', 'regra');
  end if;
  perform privado.travar_conteudo(v_c.conteudo, v_c.referencia);
  if not privado.ha_retirada(v_c.conteudo, v_c.referencia) then
    perform public.erro(409, 'sem_retirada', 'regra');
  end if;
  if operacao_gravar_regra.regra = 'crianca'
     and not exists (select 1 from privado.denuncia_detalhe d where d.ocorrencia_id = v_o.id and d.vista_em is not null) then
    perform public.erro(409, 'falta_liberar_o_caso', 'regra');
  end if;
  perform privado.classificar_retirada(v_c.conteudo, v_c.referencia, operacao_gravar_regra.regra, operacao_gravar_regra.operador_id);
  return true;
end $$;
comment on function privado.operacao_gravar_regra(uuid, text, uuid) is
  'Classifica uma retirada pendente, pela denúncia ou pela ocorrência da equipe: uma chave de privado.regra_da_comunidade, ou termos (a seção 8 dos Termos). Recusa sem retirada, com caso separado e sobre classificação já gravada. Só o service_role executa.';

-- A foto retirada sem denúncia não tem ocorrência: classifica-se pela foto. `fora` tira do arquivo.
create function privado.operacao_classificar_foto(midia_id uuid, regra text, operador_id uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_id uuid := operacao_classificar_foto.midia_id;
  v_m  privado.midia%rowtype;
begin
  select * into v_m from privado.midia m where m.id = v_id for no key update;
  if not found then
    perform public.erro(404, 'nao_encontrado', 'midia_id');
  end if;
  perform privado.operacao_exigir_operador(operacao_classificar_foto.operador_id, v_m.dono_usuario_id);
  if operacao_classificar_foto.regra is null or (operacao_classificar_foto.regra not in ('termos', 'fora')
      and privado.regra_da_comunidade(operacao_classificar_foto.regra) is null) then
    perform public.erro(422, 'campo_invalido', 'regra');
  end if;
  if not privado.ha_retirada('foto_perfil', v_id) then
    perform public.erro(409, 'sem_retirada', 'midia_id');
  end if;
  if privado.conteudo_com_caso_separado('foto_perfil', v_id) then
    perform public.erro(409, 'falta_liberar_o_caso', 'regra');
  end if;
  if operacao_classificar_foto.regra = 'fora' then
    perform privado.marcar_conteudo_fora('foto_perfil', v_id);
    return true;
  end if;
  if operacao_classificar_foto.regra = 'crianca'
     and not exists (select 1 from public.ocorrencia o join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
                      where o.midia_id = v_id and d.vista_em is not null) then
    perform privado.recusar_regra_sem_denuncia();
  end if;
  perform privado.classificar_retirada('foto_perfil', v_id, operacao_classificar_foto.regra, operacao_classificar_foto.operador_id);
  return true;
end $$;
comment on function privado.operacao_classificar_foto(uuid, text, uuid) is
  'Classifica a retirada de uma foto pela própria foto: regra, termos, ou fora (não sai no arquivo). Só o service_role executa.';

create function privado.operacao_corrigir_classificacao(referencia uuid, regra text, motivo text, operador_id uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  v_ref    uuid := operacao_corrigir_classificacao.referencia;
  v_motivo text := btrim(operacao_corrigir_classificacao.motivo);
  v_c      privado.classificacao_da_retirada%rowtype;
  v_o      public.ocorrencia%rowtype;
  v_atual  text;
begin
  -- A foto ou o conteúdo; senão, a ocorrência da retirada que a equipe fez.
  select * into v_c from privado.classificacao_da_retirada c where c.referencia = v_ref for update;
  if found then
    v_atual := v_c.regra;
    perform privado.operacao_exigir_operador(operacao_corrigir_classificacao.operador_id, privado.quem_publicou(v_c.conteudo, v_c.referencia));
  else
    select o.* into v_o from public.ocorrencia o
     where o.id = v_ref and o.tipo = 'suporte' and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado';
    if not found then
      perform public.erro(404, 'nao_encontrado', 'referencia');
    end if;
    select r.regra into v_atual from privado.regra_da_decisao r where r.ocorrencia_id = v_ref for update;
    perform privado.operacao_exigir_operador(operacao_corrigir_classificacao.operador_id, v_o.usuario_id);
  end if;
  if v_motivo is null or length(v_motivo) < 10 then
    perform public.erro(422, 'justificativa_insuficiente');
  end if;
  if operacao_corrigir_classificacao.regra is null or (operacao_corrigir_classificacao.regra <> 'termos'
      and privado.regra_da_comunidade(operacao_corrigir_classificacao.regra) is null) then
    perform public.erro(422, 'campo_invalido', 'regra');
  end if;
  if v_o.id is not null and privado.conteudo_com_caso_separado('texto_vaga', privado.vaga_da_retirada(v_o.id))
     or v_c.referencia is not null and privado.conteudo_com_caso_separado(v_c.conteudo, v_c.referencia) then
    perform public.erro(409, 'falta_liberar_o_caso', 'regra');
  end if;
  -- `crianca` só em denúncia que uma pessoa liberou.
  if operacao_corrigir_classificacao.regra = 'crianca'
     and not exists (select 1 from public.ocorrencia o join privado.denuncia_detalhe d on d.ocorrencia_id = o.id
                      cross join lateral privado.conteudo_da_denuncia(o.id) x
                      where x.conteudo = v_c.conteudo and x.referencia = v_c.referencia and d.vista_em is not null) then
    perform privado.recusar_regra_sem_denuncia();
  end if;

  perform set_config('frila.troca_de_classificacao', 'correcao', true);
  if v_c.referencia is not null then
    perform privado.classificar_retirada(v_c.conteudo, v_c.referencia, operacao_corrigir_classificacao.regra, operacao_corrigir_classificacao.operador_id);
  else
    update privado.regra_da_decisao r
       set regra = operacao_corrigir_classificacao.regra, gravada_por = operacao_corrigir_classificacao.operador_id, gravada_em = privado.agora()
     where r.ocorrencia_id = v_ref;
  end if;
  perform set_config('frila.troca_de_classificacao', '', true);
  insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
  values ('suporte', operacao_corrigir_classificacao.operador_id,
          'Classificação corrigida de ' || v_atual || ' para ' || operacao_corrigir_classificacao.regra || ', conteúdo ' || v_ref || ': ' || v_motivo,
          privado.agora(), privado.agora(), 'Registro interno da Equipe Frila.');
  return true;
end $$;
comment on function privado.operacao_corrigir_classificacao(uuid, text, text, uuid) is
  'O único caminho que troca uma classificação gravada: pede motivo e deixa registro. referencia é a foto, o conteúdo ou a ocorrência da retirada. Só o service_role executa.';

create function privado.operacao_liberar_com_regra(ocorrencia_id uuid, justificativa text, operador_id uuid, regra text)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare
  v_id    uuid := operacao_liberar_com_regra.ocorrencia_id;
  v_regra text := nullif(btrim(operacao_liberar_com_regra.regra), '');
  v_c     record;
  v_tem      boolean;
  v_separado boolean;
  v_antes    text;
  v_r        jsonb;
begin
  if v_regra is null then
    perform public.erro(422, 'campo_obrigatorio', 'regra');
  end if;
  if v_regra not in ('sem-retirada', 'termos') and privado.regra_da_comunidade(v_regra) is null then
    perform public.erro(422, 'campo_invalido', 'regra');
  end if;
  if not exists (select 1 from public.ocorrencia o where o.id = v_id and o.tipo = 'denuncia') then
    perform public.erro(404, 'nao_encontrado', 'ocorrencia_id');
  end if;
  perform privado.exigir_equipe_sem_relacao(operacao_liberar_com_regra.operador_id, v_id);

  -- Só há o que classificar se o caso está separado agora. A trava vem antes da pergunta, na ordem de quem separa e decide:
  -- o conteúdo, depois a denúncia.
  select * into v_c from privado.conteudo_da_denuncia(v_id);
  if v_c.referencia is not null then
    perform privado.travar_conteudo(v_c.conteudo, v_c.referencia);
  end if;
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

  -- Daqui em diante, qualquer recusa desfaz a liberação junto, também a da classificação que já estava gravada.
  v_tem := v_c.referencia is not null and privado.ha_retirada(v_c.conteudo, v_c.referencia);
  if v_regra = 'sem-retirada' then
    if v_tem then
      perform public.erro(409, 'ha_retirada', 'regra');
    end if;
  else
    if not v_tem then
      perform public.erro(409, 'sem_retirada', 'regra');
    end if;
    -- O caso estava separado e uma pessoa o liberou agora: a escolha dela vale no lugar do que estava gravado.
    select string_agg(x.regra, ', ' order by x.regra) into v_antes from (
      select c.regra from privado.classificacao_da_retirada c where c.conteudo = v_c.conteudo and c.referencia = v_c.referencia
      union
      select r.regra from privado.regra_da_decisao r join public.ocorrencia o on o.id = r.ocorrencia_id
       where v_c.conteudo = 'texto_vaga' and o.tipo = 'suporte' and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'
         and privado.vaga_da_retirada(o.id) = v_c.referencia) x
     where x.regra not in ('pendente', v_regra);
    perform set_config('frila.troca_de_classificacao', 'liberacao', true);
    perform privado.classificar_retirada(v_c.conteudo, v_c.referencia, v_regra, operacao_liberar_com_regra.operador_id);
    if v_c.conteudo = 'texto_vaga' then
      update privado.regra_da_decisao r set regra = v_regra, gravada_por = operacao_liberar_com_regra.operador_id, gravada_em = privado.agora()
        from public.ocorrencia o
       where o.id = r.ocorrencia_id and o.tipo = 'suporte' and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'
         and privado.vaga_da_retirada(o.id) = v_c.referencia;
    end if;
    perform set_config('frila.troca_de_classificacao', '', true);
    if v_antes is not null then
      insert into public.ocorrencia (tipo, autor_id, motivo, criada_em, resolvido_em, resultado)
      values ('suporte', operacao_liberar_com_regra.operador_id,
              'Classificação substituída na liberação, de ' || v_antes || ' para ' || v_regra || ', conteúdo ' || v_c.referencia || ': '
                || btrim(operacao_liberar_com_regra.justificativa),
              privado.agora(), privado.agora(), 'Registro interno da Equipe Frila.');
    end if;
  end if;
  return v_r || jsonb_build_object('regra', v_regra);
end $$;
comment on function privado.operacao_liberar_com_regra(uuid, text, uuid, text) is
  'Libera o caso separado com uma escolha explícita na mesma transação: a classificação da retirada, ou sem-retirada, aceita só quando não há retirada. A escolhida substitui a gravada, com registro, menos crianca. Recusada a escolha, nada muda. Caso não separado é recusado, salvo para soltar o aviso segurado. Só o service_role executa.';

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

revoke execute on function privado.conteudo_da_denuncia(uuid), privado.vaga_da_retirada(uuid), privado.conteudo_com_caso_separado(text, uuid),
  privado.ha_retirada(text, uuid), privado.vaga_fora_do_arquivo(uuid), privado.classificar_retirada(text, uuid, text, uuid),
  privado.marcar_conteudo_fora(text, uuid), privado.classificar_o_que_ja_existe(), privado.anotar_classificacao_da_foto(), privado.anotar_classificacao_da_decisao(),
  privado.anotar_retirada_da_equipe(), privado.guardar_caso_separado_que_sai(), privado.apagar_classificacao_sem_retirada(),
  privado.retiradas_sem_classificar(), privado.recusar_regra_sem_denuncia(), privado.recusar_troca_de_classificacao(),
  privado.operacao_classificar_foto(uuid, text, uuid), privado.operacao_corrigir_classificacao(uuid, text, text, uuid),
  privado.operacao_liberar_com_regra(uuid, text, uuid, text) from public, anon, authenticated, service_role;
grant execute on function privado.operacao_classificar_foto(uuid, text, uuid), privado.operacao_corrigir_classificacao(uuid, text, text, uuid),
  privado.operacao_liberar_com_regra(uuid, text, uuid, text) to service_role;
