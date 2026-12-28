-- 20261225409000_decisoes_vencem_em_5_anos.sql
--
-- O registro do conteúdo escondido por denúncia passa a sair 5 anos depois da última decisão, inteiro: o que sobrou do
-- original, a regra, o motivo, quem decidiu e as decisões desfeitas. Registro sem decisão não entra. A decisão desfeita ou
-- aceita renova o prazo.
--
-- Fica inteiro enquanto for prova: contestação aberta, denúncia ainda ligada a ele (ela tem o prazo dela), denúncia aberta,
-- caso separado, apuração de menor, ordem de autoridade sobre o mesmo conteúdo ou original que a rotina ainda não apagou.
--
-- Quando só o funcionamento do sistema o segura, aos 5 anos saem o motivo (fica "Expurgado (LGPD)"), quem decidiu e as
-- decisões desfeitas; ficam o conteúdo a que se refere, o resultado, a regra e as datas. É o caso de:
--   * código de texto que só vale para quem publicou (sairia junto com o registro);
--   * decisão de foto ligada a ele (voltaria a contar como outra retirada);
--   * nome ainda provisório na conta (a troca do nome precisa do registro);
--   * vaga que, ela ou uma cópia dela, ainda não está limpa (o endereço retirado vale para as cópias). Limpas todas, nenhuma
--     cópia ligada nova pode nascer delas: só republicar as posições restantes e abrir ao público a vaga direta ligam uma
--     vaga a outra, e as duas pedem vaga que ainda não passou.
-- O código que impede escrever ou enviar de novo o que foi retirado continua, só com o mês, como o gatilho já fazia.
--
-- Entra na rotina diária. Devolve só quantos saíram. Volta: supabase/operacao/voltar-decisoes-vencem-em-5-anos.sql.

set local lock_timeout = '2s';

-- O primeiro motivo que segura o registro; nulo, nada segura.
create function privado.o_que_segura_a_decisao(p_escondido uuid)
returns text language sql stable security definer set search_path to '' as $$
  with e as (select * from privado.conteudo_escondido c where c.id = p_escondido),
       mesmo as (select r.id from e join privado.conteudo_escondido r on r.conteudo = e.conteudo and r.referencia = e.referencia),
       denuncias as (select x.id from privado.denuncias_do_mesmo_conteudo(p_escondido) x (id))
  select case
    when exists (select 1 from privado.contestacao_da_retirada c
                  where c.escondido_id in (select m.id from mesmo m) and c.respondida_em is null) then 'contestacao'
    when exists (select 1 from privado.denuncia_detalhe d where d.escondido_id = p_escondido)
      or exists (select 1 from e join public.ocorrencia o on o.id::text = e.original ->> 'ocorrencia_id') then 'denuncia'
    when exists (select 1 from denuncias d join public.ocorrencia o on o.id = d.id where o.resolvido_em is null) then 'denuncia_aberta'
    when exists (select 1 from mesmo m where privado.conteudo_separado(m.id))
      or exists (select 1 from denuncias d where privado.denuncia_separada(d.id)) then 'caso_separado'
    when exists (select 1 from denuncias d join privado.guarda_menor g on g.ocorrencia_id = d.id
                  where g.marca in ('indicio', 'sem_indicio')) then 'apuracao_de_menor'
    when exists (select 1 from mesmo m where privado.ordem_sobre_o_registro(m.id)) then 'ordem_de_autoridade'
    when exists (select 1 from e where e.nao_voltou is not null or e.conteudo = 'nome' and e.original ? 'nome'
                    or e.decisao = 'retirar' and e.devolvido_em is null and not privado.conteudo_ja_apagado(e.id)) then 'original_guardado'
    when exists (select 1 from e join privado.codigo_de_texto k on k.escondido_id = e.id
                  where k.so_do_autor and e.decisao = 'retirar' and e.devolvido_em is null) then 'codigo_so_do_autor'
    when exists (select 1 from privado.decisao_da_foto f where f.escondido_id = p_escondido) then 'decisao_da_foto'
    when exists (select 1 from e where e.conteudo = 'nome'
                    and (exists (select 1 from public.usuario u where u.id = e.referencia and u.nome in ('Nome em análise', 'Nome retirado'))
                      or exists (select 1 from public.estabelecimento c
                                  where c.id = e.referencia and c.nome in ('Nome em análise', 'Nome retirado')))) then 'nome_provisorio'
    when exists (select 1 from e
                   cross join lateral privado.vagas_do_registro(e.id) r (id)
                   cross join lateral privado.vagas_da_mesma_origem(r.id) c (id)
                   join public.vaga g on g.id = c.id
                  where e.conteudo = 'texto_vaga'
                    and not (g.fim_em <= privado.agora() - interval '5 years'
                             and g.local in ('Expurgado (LGPD)', '[removido por exclusão de conta]')
                             and g.ponto::text = privado.ponto_expurgado()::text
                             and not exists (select 1 from privado.endereco_da_vaga_ocultado a where a.vaga_id = g.id)
                             and not exists (select 1 from privado.texto_da_vaga_ocultado x where x.vaga_id = g.id))) then 'vaga_no_banco'
  end
$$;

create function privado.apagar_decisoes_vencidas(p_limite integer default 500)
returns integer language plpgsql security definer set search_path to '' as $$
declare
  -- O que só o funcionamento do sistema segura: aí saem o motivo, quem decidiu e as desfeitas, e o resto fica.
  c_sistema constant text[] := array['codigo_so_do_autor', 'decisao_da_foto', 'nome_provisorio', 'vaga_no_banco'];
  c_marca   constant text := 'Expurgado (LGPD)';
  v_corte   timestamptz := privado.agora() - interval '5 years';
  v_n       integer := 0;
  v_segura  text;
  v_c       record;
begin
  for v_c in
    select e.id, e.conteudo, e.referencia from privado.conteudo_escondido e
     cross join lateral (select privado.o_que_segura_a_decisao(e.id) as motivo) g
     where e.decidido_em <= v_corte
       and (g.motivo is null
            or g.motivo = any (c_sistema)
               and (e.decisao_motivo is distinct from c_marca or e.decidido_por is not null or e.classificada_por is not null
                    or e.reanalises_desfeitas <> '[]'))
     order by e.decidido_em, e.id
     limit least(greatest(coalesce(p_limite, 500), 1), 5000)
  loop
    -- A mesma ordem dos comandos: o conteúdo (no nome, a conta ou a casa) e depois o registro.
    if v_c.conteudo = 'nome' then
      perform 1 from public.usuario u where u.id = v_c.referencia for no key update;
      perform 1 from public.estabelecimento c where c.id = v_c.referencia for no key update;
    else
      perform privado.travar_conteudo(v_c.conteudo, v_c.referencia);
    end if;
    perform 1 from privado.conteudo_escondido e where e.id = v_c.id and e.decidido_em <= v_corte for update skip locked;
    continue when not found;
    -- A ordem de autoridade entra sem tocar no conteúdo: até o fim desta transação nenhuma entra, e a que estava entrando é vista.
    lock table privado.ordem_de_autoridade in share mode;
    -- As guardas de novo, com tudo preso: quem chegou enquanto se esperava é visto.
    v_segura := privado.o_que_segura_a_decisao(v_c.id);
    if v_segura is null then
      delete from privado.conteudo_escondido e where e.id = v_c.id;
      v_n := v_n + 1;
    elsif v_segura = any (c_sistema) then
      update privado.conteudo_escondido e
         set decisao_motivo = c_marca, decidido_por = null, classificada_por = null, reanalises_desfeitas = '[]'
       where e.id = v_c.id;
    end if;
  end loop;
  return v_n;
end $$;
comment on function privado.apagar_decisoes_vencidas(integer) is
  '5 anos depois da última decisão: apaga o registro do conteúdo escondido que nada segura, e tira o motivo, quem decidiu e as desfeitas do que só o sistema segura. Devolve só quantos saíram.';

revoke all on function privado.o_que_segura_a_decisao(uuid), privado.apagar_decisoes_vencidas(integer) from public, anon, authenticated;

-- A rotina diária ganha o passo, depois das decisões de foto, que seguram o registro até saírem. Trecho conferido.
do $passo$
declare
  c_antes constant text := $a$['decisoes_da_foto_vencidas',        'privado.apagar_decisoes_da_foto_vencidas(1000)'],$a$;
  v_def   text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
begin
  if length(v_def) - length(replace(v_def, c_antes, '')) <> length(c_antes) then
    raise exception 'decisoes_vencidas: trecho esperado não encontrado uma vez na rotina diária';
  end if;
  execute replace(v_def, c_antes, c_antes || E'\n    [''decisoes_escondidas_vencidas'',     ''privado.apagar_decisoes_vencidas(500)''],');
end $passo$;
