-- O prazo da resposta sobre a vaga (20261225436000): 5 anos depois da resposta ou, se vier depois, até o endereço e o nome
-- saírem da vaga. Esperam também denúncia, contestação, apuração e pedido de autoridade em aberto. A marca de problema no
-- endereço não é apagada por aqui. Vem depois de 20261225429000.

set local lock_timeout = '5s';

-- ── 1. De que vaga é cada anotação ───────────────────────────────────────────
-- Fora do motivo da ocorrência, que sai quando a conta de quem a escreveu é excluída. Sem chave para a vaga: ela pode sair antes.
-- `if not exists`: a volta guarda a tabela quando já há anotação, e a migração pode ser aplicada de novo.
create table if not exists privado.ocorrencia_de_resposta (
  ocorrencia_id uuid not null references public.ocorrencia (id) on delete cascade,
  vaga_id       uuid not null,
  primary key (ocorrencia_id, vaga_id)
);
comment on table privado.ocorrencia_de_resposta is 'A vaga de cada anotação da equipe sobre o endereço ou o nome. Sai com a ocorrência.';
alter table privado.ocorrencia_de_resposta enable row level security;
revoke all on privado.ocorrencia_de_resposta from public, anon, authenticated, service_role;

insert into privado.ocorrencia_de_resposta (ocorrencia_id, vaga_id)
select o.id, substring(o.motivo from '^Resposta sobre a vaga ([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}):')::uuid
  from public.ocorrencia o
 where o.tipo = 'suporte' and o.origem is distinct from 'app' and o.resultado = 'Registro interno da Equipe Frila.'
   and o.motivo ~ '^Resposta sobre a vaga [0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}:'
on conflict do nothing;
-- A anotação da marcação de endereço não diz a vaga: fica ligada a todas as escondidas da casa até então, e espera por elas.
insert into privado.ocorrencia_de_resposta (ocorrencia_id, vaga_id)
select o.id, x.vaga_id
  from public.ocorrencia o
  join public.vaga v on v.estabelecimento_id = o.estabelecimento_id
  join privado.vaga_ocultada x on x.vaga_id = v.id and x.oculta_em <= o.criada_em
 where o.tipo = 'suporte' and o.origem is distinct from 'app' and o.resultado = 'Endereço conferido pela Equipe Frila na vaga escondida.'
on conflict do nothing;
-- Sem vaga escondida para ligar, espera pelas que quem publicou tinha na casa até então.
insert into privado.ocorrencia_de_resposta (ocorrencia_id, vaga_id)
select o.id, v.id
  from public.ocorrencia o
  join public.vaga v on v.estabelecimento_id = o.estabelecimento_id and v.publicado_por = o.usuario_id and v.publicado_em <= o.criada_em
 where o.tipo = 'suporte' and o.origem is distinct from 'app' and o.resultado = 'Endereço conferido pela Equipe Frila na vaga escondida.'
   and not exists (select 1 from privado.ocorrencia_de_resposta y where y.ocorrencia_id = o.id)
on conflict do nothing;

-- ── 2. O que ainda está na vaga, e o que a segura ────────────────────────────
-- Na linha da vaga ou guardado à parte: enquanto houver de onde voltar, o endereço e o nome não saíram.
create or replace function privado.vaga_com_endereco_ou_nome(p_vaga uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select exists (
           select 1 from public.vaga v,
                  (values (array['Expurgado (LGPD)', '[removido por exclusão de conta]', 'Texto não disponível',
                                 '[removido pela moderação]'])) m (marcas)
            where v.id = p_vaga
              and (v.local is not null and not v.local = any (m.marcas)
                   or v.responsavel_local is not null and not v.responsavel_local = any (m.marcas)))
      or exists (select 1 from privado.texto_da_vaga_ocultado t
                  where t.vaga_id = p_vaga and t.apagado_em is null and (t.local is not null or t.responsavel_local is not null))
      or exists (select 1 from privado.endereco_da_vaga_ocultado e where e.vaga_id = p_vaga and e.local is not null)
      or exists (select 1 from privado.conteudo_escondido e
                  where e.conteudo = 'texto_vaga' and e.referencia = p_vaga and e.devolvido_em is null
                    and not privado.conteudo_ja_apagado(e.id))
      or exists (select 1 from privado.conteudo_escondido e
                  cross join lateral jsonb_array_elements(coalesce(e.nao_voltou -> 'vagas', '[]')) x
                  where e.conteudo = 'texto_vaga' and x ->> 'id' = p_vaga::text and x ?| array['local', 'responsavel_local'])
$$;

-- `stable` porque `prazo_da_ocorrencia` é stable e a chama. `vaga_escondida_presa` está marcada volátil, mas só lê.
create or replace function privado.vaga_com_resposta_presa(p_vaga uuid)
returns boolean language sql stable security definer set search_path to '' as $$
  select privado.vaga_escondida_presa(p_vaga)
      or cardinality(privado.contestacoes_abertas_da_vaga(p_vaga) || privado.contestacoes_abertas_do_texto(p_vaga)) > 0
      or cardinality(privado.casos_que_prendem('vaga', p_vaga)) > 0
      or cardinality(privado.ordens_que_prendem('vaga', p_vaga)) > 0
      or exists (select 1 from public.ocorrencia c
                  where c.tipo = 'denuncia' and c.resolvido_em is null
                    and exists (select 1 from privado.vagas_da_denuncia(c.id) x (id) where x.id = p_vaga))
$$;

-- ── 3. A resposta guardada sai ───────────────────────────────────────────────
create or replace function privado.apagar_respostas_sobre_a_vaga_vencidas()
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_total integer;
begin
  if exists (select 1 from privado.resposta_sobre_a_vaga r where r.respondida_em <= privado.agora() - interval '5 years') then
    lock table privado.ordem_de_autoridade in share mode;
  end if;
  delete from privado.resposta_sobre_a_vaga r
   where r.respondida_em <= privado.agora() - interval '5 years'
     and not privado.vaga_com_endereco_ou_nome(r.vaga_id)
     and not privado.vaga_com_resposta_presa(r.vaga_id);
  get diagnostics v_total = row_count;
  return v_total;
end $$;
revoke all on function privado.vaga_com_endereco_ou_nome(uuid), privado.vaga_com_resposta_presa(uuid),
  privado.apagar_respostas_sobre_a_vaga_vencidas() from public, anon, authenticated;

-- ── 4. Os pontos que já existem ──────────────────────────────────────────────
-- Os trechos de uma função vêm juntos, e ela é recriada uma vez, já inteira. O trecho que já está no lugar fica como está.
do $trechos$
declare
  r        record;
  v_funcao text;
  v_def    text;
begin
  for r in select * from (values
    ('privado.operacao_responder_sobre_a_vaga',
     $a$returning id into v_oc;$a$,
     $b$returning id into v_oc;
  insert into privado.ocorrencia_de_resposta (ocorrencia_id, vaga_id) values (v_oc, p_vaga);$b$),
    ('privado.operacao_marcar_endereco_da_vaga',
     $a$returning id into v_oc;$a$,
     $b$returning id into v_oc;
  insert into privado.ocorrencia_de_resposta (ocorrencia_id, vaga_id) values (v_oc, v_id);$b$),
    ('privado.prazo_da_ocorrencia',
     $a$classe := privado.ato_da_equipe(o.motivo, o.resultado);$a$,
     $b$classe := case when o.resultado = 'Endereço conferido pela Equipe Frila na vaga escondida.'
                       or exists (select 1 from privado.ocorrencia_de_resposta x where x.ocorrencia_id = o.id)
                     then 'resposta_sobre_a_vaga' else privado.ato_da_equipe(o.motivo, o.resultado) end;$b$),
    ('privado.prazo_da_ocorrencia',
     $a$if classe is null then$a$,
     $b$if greatest(o.criada_em, v_turno) + interval '5 years' <= privado.agora()
         and exists (select 1 from privado.ocorrencia_de_resposta x
                      where x.ocorrencia_id = o.id and privado.vaga_com_resposta_presa(x.vaga_id)) then
        espera := 'vaga_presa';
      elsif exists (select 1 from privado.ocorrencia_de_resposta x
                     where x.ocorrencia_id = o.id and privado.vaga_com_endereco_ou_nome(x.vaga_id)) then
        espera := 'dado_na_vaga';
      elsif classe is null then$b$),
    -- Vaga sem endereço e sem nome não se pergunta de novo, mesmo depois de a resposta sair.
    ('privado.vagas_sem_resposta',
     $a$and privado.vaga_com_dado_guardado(v.id)$a$,
     $b$and privado.vaga_com_dado_guardado(v.id)
     and privado.vaga_com_endereco_ou_nome(v.id)$b$),
    ('privado.executar_retencao_diaria',
     $a$'privado.apagar_ocorrencias_vencidas(500)'],$a$,
     $b$'privado.apagar_ocorrencias_vencidas(500)'],
    ['respostas_sobre_a_vaga_vencidas',  'privado.apagar_respostas_sobre_a_vaga_vencidas()'],$b$)
  ) x (funcao, antes, depois) loop
    if r.funcao is distinct from v_funcao then
      if v_funcao is not null then
        execute v_def;
      end if;
      v_funcao := r.funcao;
      v_def := pg_get_functiondef(r.funcao::regproc::oid);
    end if;
    continue when position(r.depois in v_def) > 0;
    if (length(v_def) - length(replace(v_def, r.antes, ''))) <> length(r.antes) then
      raise exception 'prazo_da_resposta: o trecho esperado não está como se esperava em %', r.funcao;
    end if;
    v_def := replace(v_def, r.antes, r.depois);
  end loop;
  execute v_def;
end $trechos$;
