-- 20261225409000_decisoes_vencem_em_5_anos.sql
--
-- O registro do conteúdo escondido por denúncia passa a sair 5 anos depois da última decisão, inteiro: o que sobrou do
-- original, a regra, o motivo, quem decidiu e as decisões desfeitas. Registro sem decisão não entra. A decisão desfeita ou
-- aceita renova o prazo.
--
-- O registro fica enquanto algo o segura, e o que o segura é o que apagá-lo desfaria:
--   * contestação aberta, denúncia ainda ligada a ele (ela tem o prazo dela), denúncia aberta, caso separado, apuração de
--     menor ou ordem de autoridade sobre o mesmo conteúdo;
--   * original que a rotina ainda não apagou;
--   * código de texto que só vale para quem publicou (sairia junto), decisão de foto ligada a ele (voltaria a contar como
--     outra retirada), nome ainda provisório na conta (a troca do nome precisa do registro) e vaga ainda no banco (o endereço
--     retirado vale para as vagas copiadas dela).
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
    when exists (select 1 from e cross join lateral privado.vagas_do_registro(e.id) v (id) join public.vaga g on g.id = v.id
                  where e.conteudo = 'texto_vaga') then 'vaga_no_banco'
  end
$$;

create function privado.apagar_decisoes_vencidas(p_limite integer default 500)
returns integer language plpgsql security definer set search_path to '' as $$
declare
  v_corte timestamptz := privado.agora() - interval '5 years';
  v_n     integer := 0;
  v_c     record;
begin
  for v_c in
    select e.id, e.conteudo, e.referencia from privado.conteudo_escondido e
     where e.decidido_em <= v_corte and privado.o_que_segura_a_decisao(e.id) is null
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
    -- As guardas de novo, com a linha presa: quem chegou enquanto se esperava é visto.
    continue when not found or privado.o_que_segura_a_decisao(v_c.id) is not null;
    delete from privado.conteudo_escondido e where e.id = v_c.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
comment on function privado.apagar_decisoes_vencidas(integer) is
  'Apaga o registro do conteúdo escondido 5 anos depois da última decisão, se nada o segura. Devolve só quantos saíram.';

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
