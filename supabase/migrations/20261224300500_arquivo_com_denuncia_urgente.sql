-- O arquivo de "Exportar meus dados" depois da denúncia urgente: completa os dois encaixes de 20261224290000, e a volta de um conteúdo só
-- aparece quando a retirada daquele mesmo conteúdo também aparece.
--
-- Vem depois de 20261224290000 e de 20261224300000, e cumpre a condição `arquivo` para ligar a chave da denúncia urgente. Parecer do
-- Jurídico de 24/12/2026 (J23).
-- Volta: recriar privado.decisoes_da_denuncia, privado.textos_do_arquivo e privado.decisoes_sobre_conteudo com os corpos de 20261224290000
-- e tirar o cumprimento da condição `arquivo`. privado.devolucao_da_retirada e o que a preenche podem ficar.

select set_config('lock_timeout', '2s', true);

-- ── 1. Os encaixes ────────────────────────────────────────────────────────────

-- A decisão de retirar, com a regra que a equipe escolheu. A de manter não entra: o conteúdo nunca foi retirado. O caso com roteiro próprio
-- também não. A foto da casa é de todos os que a administram.
create or replace function privado.decisoes_da_denuncia(p_usuario uuid)
returns table (referencia uuid, situacao text, em timestamptz, regra text)
language sql stable security definer set search_path to '' as $$
  select e.referencia, 'retirado', e.decidido_em, e.regra_aplicada
    from privado.conteudo_escondido e
   where e.decisao = 'retirar'
     and (privado.quem_publicou(e.conteudo, e.referencia) = p_usuario
          or (e.conteudo = 'foto_perfil'
              and exists (select 1 from privado.midia m join public.membro_estabelecimento x on x.estabelecimento_id = m.estabelecimento_id
                           where m.id = e.referencia and x.usuario_id = p_usuario)))
     and not privado.conteudo_separado(e.id)
     and not exists (select 1 from privado.denuncia_detalhe d join privado.ocorrencia_fora_do_arquivo f on f.ocorrencia_id = d.ocorrencia_id where d.escondido_id = e.id)
$$;

-- Os textos saem no arquivo como a pessoa os escreveu, até haver decisão. O que ela escreveu depois vale, e o que ela apagou não volta.
-- O recado é da casa: quem o recebeu vê no arquivo o mesmo que no app.
create or replace function privado.textos_do_arquivo(p_usuario uuid, p_arquivo jsonb)
returns jsonb language plpgsql stable security definer set search_path to '' as $$
declare
  v_arquivo jsonb := p_arquivo;
  v_perfil  jsonb := p_arquivo -> 'perfil_profissional';
  v_guarda  record;
begin
  if jsonb_typeof(v_perfil) = 'object' then
    for v_guarda in
      select e.original - e.apagado as original from privado.conteudo_escondido e
       where e.conteudo = 'texto_perfil' and e.referencia = (v_perfil ->> 'id')::uuid and e.devolvido_em is null and e.decisao is null
       order by e.escondido_em desc
    loop
      v_perfil := v_perfil || jsonb_build_object(
        'apresentacao',   coalesce(v_perfil ->> 'apresentacao', v_guarda.original ->> 'apresentacao'),
        'onde_trabalhei', coalesce(v_perfil ->> 'onde_trabalhei', v_guarda.original ->> 'onde_trabalhei'),
        'cursos',         case when v_perfil -> 'cursos' = '[]' then coalesce(v_guarda.original -> 'cursos', '[]') else v_perfil -> 'cursos' end,
        'servicos',       (select coalesce(jsonb_agg(coalesce(v_guarda.original -> 'servicos' -> (s.o -> 'funcao' ->> 'id'), '{}') || s.o order by s.n), '[]')
                             from jsonb_array_elements(v_perfil -> 'servicos') with ordinality s (o, n)));
    end loop;
    v_arquivo := v_arquivo || jsonb_build_object('perfil_profissional', v_perfil);
  end if;

  if exists (select 1 from public.membro_estabelecimento x where x.usuario_id = p_usuario) then
    v_arquivo := v_arquivo || jsonb_build_object('chamadas', (
      select coalesce(jsonb_agg(c.o || case when c.o ->> 'recado' is null then coalesce((
                 select jsonb_build_object('recado', e.original ->> 'recado') from privado.conteudo_escondido e
                  where e.conteudo = 'recado_chamada' and e.referencia = (c.o ->> 'id')::uuid and e.devolvido_em is null and e.decisao is null
                  order by e.escondido_em desc limit 1), '{}') else '{}' end order by c.n), '[]')
        from jsonb_array_elements(v_arquivo -> 'chamadas') with ordinality c (o, n)));
  end if;

  return v_arquivo || jsonb_build_object('ocorrencias', (
    select coalesce(jsonb_agg(o.o || coalesce((
               select jsonb_build_object('motivo', e.original ->> 'motivo') from privado.conteudo_escondido e
                where e.conteudo = 'motivo_cancelamento' and e.referencia = (o.o ->> 'id')::uuid and e.devolvido_em is null and e.decisao is null
                  and o.o ->> 'papel' = 'autor'
                order by e.escondido_em desc limit 1), '{}') order by o.n), '[]')
      from jsonb_array_elements(v_arquivo -> 'ocorrencias') with ordinality o (o, n)));
end $$;

-- ── 2. A volta de cada retirada ───────────────────────────────────────────────
-- Ao devolver a vaga ou o texto, o servidor anota qual retirada se desfez. Sem isso, a volta de um conteúdo que não sai no arquivo
-- pareceria a volta de outro.

create table privado.devolucao_da_retirada (
  devolucao_id uuid primary key references public.ocorrencia (id) on delete cascade,
  retirada_id  uuid not null references public.ocorrencia (id) on delete cascade
);
create index devolucao_da_retirada_por_retirada on privado.devolucao_da_retirada (retirada_id);
comment on table privado.devolucao_da_retirada is
  'Qual retirada cada devolução desfez. Escrevem aqui privado.operacao_moderar_conteudo e privado.operacao_moderar_texto, ao reexibir.';
alter table privado.devolucao_da_retirada enable row level security;
revoke all on privado.devolucao_da_retirada from public, anon, authenticated, service_role;

do $troca$
declare
  c_insere constant text := ') returning id into v_oc_id;';
  v_alvo   record;
  v_def    text;
  v_corte  integer;
begin
  for v_alvo in
    select * from (values ('privado.operacao_moderar_conteudo(uuid,text,text,uuid)'::regprocedure, 'delete from privado.vaga_ocultada where vaga_id = v_vaga_id'),
                          ('privado.operacao_moderar_texto(uuid,text,text,uuid)'::regprocedure, 'delete from privado.texto_da_vaga_ocultado where vaga_id = v_vaga_id')) t (funcao, apaga)
  loop
    v_def := pg_get_functiondef(v_alvo.funcao);
    v_corte := position(v_alvo.apaga in v_def);
    if length(v_def) - length(replace(v_def, v_alvo.apaga || ';', '')) <> length(v_alvo.apaga) + 1 or position(c_insere in substr(v_def, v_corte)) = 0
       or regexp_count(v_def, '\n  v_oc_id +uuid;\n') <> 1 then
      raise exception '% mudou: confira onde a devolução se grava', v_alvo.funcao;
    end if;
    -- Depois de apagar a marca de oculta, o primeiro registro é o da devolução.
    v_def := left(v_def, v_corte - 1)
             || regexp_replace(replace(substr(v_def, v_corte), v_alvo.apaga || ';', v_alvo.apaga || ' returning ocorrencia_id into v_retirada;'),
                               '\) returning id into v_oc_id;',
                               E') returning id into v_oc_id;\n    insert into privado.devolucao_da_retirada (devolucao_id, retirada_id) select v_oc_id, v_retirada where v_retirada is not null;');
    execute regexp_replace(v_def, '\n  v_oc_id +uuid;\n', E'\\&  v_retirada uuid;\n');
  end loop;
end $troca$;

-- As devoluções de antes: só quando não há dúvida, porque na casa havia uma única retirada daquele tipo já desfeita.
insert into privado.devolucao_da_retirada (devolucao_id, retirada_id)
select v.id, (array_agg(o.id))[1]
  from public.ocorrencia v
  join public.ocorrencia o on o.tipo = 'suporte' and o.estabelecimento_id = v.estabelecimento_id and o.usuario_id = v.usuario_id and o.criada_em <= v.criada_em
   and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado' and (o.resultado like 'Texto%') = (v.resultado like 'Texto%')
   and not exists (select 1 from privado.vaga_ocultada x where x.ocorrencia_id = o.id)
   and not exists (select 1 from privado.texto_da_vaga_ocultado x where x.ocorrencia_id = o.id)
 where v.tipo = 'suporte' and privado.ato_da_equipe(v.motivo, v.resultado) = 'conteudo_devolvido'
 group by v.id
having count(*) = 1;

create or replace function privado.decisoes_sobre_conteudo(p_usuario uuid)
returns jsonb language sql stable security definer set search_path to '' as $$
  with fato (em, situacao, regra) as (
    -- A vaga, ou o texto dela, que a equipe tirou do ar.
    select o.criada_em, 'retirado', (select r.regra from privado.regra_da_decisao r where r.ocorrencia_id = o.id)
      from public.ocorrencia o
     where o.usuario_id = p_usuario and o.autor_id <> p_usuario and o.tipo = 'suporte'
       and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'
       and not exists (select 1 from privado.ocorrencia_fora_do_arquivo f where f.ocorrencia_id = o.id)
    union all
    -- O que voltou, quando a retirada que se desfez é uma das de cima.
    select v.criada_em, 'voltou', null
      from privado.devolucao_da_retirada l
      join public.ocorrencia v on v.id = l.devolucao_id
      join public.ocorrencia o on o.id = l.retirada_id
     where o.usuario_id = p_usuario and o.autor_id <> p_usuario and o.tipo = 'suporte'
       and privado.ato_da_equipe(o.motivo, o.resultado) = 'conteudo_retirado'
       and not exists (select 1 from privado.ocorrencia_fora_do_arquivo f where f.ocorrencia_id in (o.id, v.id))
    union all
    select d.em, d.situacao, d.regra
      from (select x.*, lag(x.situacao) over (partition by x.referencia order by x.em) as anterior
              from privado.decisoes_da_denuncia(p_usuario) x where x.situacao in ('retirado', 'voltou')) d
     where d.situacao = 'retirado' or d.anterior = 'retirado'
    union all
    select f.em, f.situacao,
           (select r.regra from privado.regra_da_decisao r join public.ocorrencia d on d.id = r.ocorrencia_id where d.midia_id = m.id order by r.gravada_em desc limit 1)
      from privado.decisao_da_foto f
      join privado.midia m on m.id = f.midia_id
     where (m.estabelecimento_id is null and m.dono_usuario_id = p_usuario
            or m.estabelecimento_id in (select e.estabelecimento_id from public.membro_estabelecimento e where e.usuario_id = p_usuario))
       and not exists (select 1 from privado.decisoes_da_denuncia(p_usuario) d where d.referencia = m.id)
       and not exists (select 1 from public.ocorrencia d join privado.ocorrencia_fora_do_arquivo x on x.ocorrencia_id = d.id where d.midia_id = m.id)
  ), linha (em, texto) as (
    select f.em, format(case
             when f.situacao = 'voltou' then 'Conteúdo voltou a aparecer em %1$s.'
             when f.regra is not null   then 'Conteúdo retirado em %1$s, porque as Regras da Comunidade %2$s.'
             else 'Conteúdo retirado em %1$s, com base na seção 8 dos Termos de Uso (regras de conduta).'
           end, to_char(f.em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'), privado.regra_da_comunidade(f.regra))
           || case when f.situacao = 'retirado' and (privado.agora() at time zone 'America/Sao_Paulo')::date <= privado.prazo_de_resposta(f.em)
                then ' Você pode contestar.' else '' end
      from fato f
  )
  select coalesce(jsonb_agg(l.texto order by l.em, l.texto), '[]'::jsonb) from linha l
$$;

-- ── 3. A condição ─────────────────────────────────────────────────────────────

update privado.denuncia_urgente_condicao set cumprida_em = privado.agora() where codigo = 'arquivo';
