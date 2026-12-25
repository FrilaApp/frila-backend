-- supabase/operacao/voltar-guarda-da-apuracao.sql
--
-- A volta da migração 20261224254000 (guarda da apuração). Vai ao servidor como migração nova, nunca à mão.
--
-- Sempre: para de guardar. O texto continua saindo do app no prazo de sempre, como antes da migração.
-- O que já está guardado NÃO se apaga aqui. Se alguma das cinco tabelas tiver linha, elas ficam, com a leitura registrada da equipe,
-- as operações e o passo da rotina: cada cópia sai quando o caso ou a ordem acaba. A foto pedida por uma ordem continua segura.
-- Com as cinco vazias, sai tudo, e o banco fica como antes. Pode rodar de novo quando esvaziarem.
--
-- As tabelas que não se esvaziam sozinhas: privado.guarda_da_apuracao_leitura (quem leu a guarda), privado.guarda_da_apuracao_conferencia
-- (as conferências semanais) e privado.ordem_de_autoridade (as ordens, também as encerradas). São a prova de quem viu o quê e por quê.
-- Não apague nenhuma para a volta caber: com linhas nelas, a volta parcial é o estado final, e está tudo bem. Tirar o resto pede antes
-- uma decisão sobre o prazo desses registros, com o Jurídico, e uma migração própria.
--
-- Depois da volta parcial, marcar uma ordem de autoridade NÃO guarda texto novo: os gatilhos saíram. A ordem nova só segura o que já
-- estava guardado e o arquivo das fotos. Chegou um ofício? Guarde o texto pedido por outro caminho antes de ele sair do app.
--
-- Se a 20261224255000 também estiver no banco, volte antes a dela.

select set_config('lock_timeout', '2s', true);

do $volta$
declare
  c_foto  constant text := E'  if privado.guardar_foto_da_ordem(p_id) then\n    return false;\n  end if;\n\n';
  c_passo constant text := E',\n    [\'guarda_da_apuracao_vencida\',      \'privado.limpar_guarda_da_apuracao()\']';
  c_texto constant text := ' O IP vem vazio na maioria das entradas da trilha do Auth: quem tem o último IP da conta é a sessão.';
  v_foto   text := pg_get_functiondef('privado.validar_expurgo_midia_perfil(uuid,text,jsonb)'::regprocedure);
  v_rotina text := pg_get_functiondef('privado.executar_retencao_diaria()'::regprocedure);
  v_trilha text := obj_description('privado.limpar_trilha_e_sessoes_auth(integer,integer)'::regprocedure);
begin
  if to_regclass('privado.guarda_da_apuracao') is null then
    raise exception 'voltar_guarda: a guarda não está neste banco. Não há o que voltar';
  end if;
  if to_regclass('privado.guarda_pendente') is not null then
    raise exception 'voltar_guarda: volte antes a 20261224255000 (supabase/operacao/voltar-guarda-nada-se-perde.sql)';
  end if;

  drop trigger if exists vaga_guarda_da_apuracao on public.vaga;
  drop trigger if exists chamada_guarda_da_apuracao on public.chamada;
  drop trigger if exists chamada_apagada_guarda_da_apuracao on public.chamada;
  drop trigger if exists ocorrencia_guarda_da_apuracao on public.ocorrencia;
  drop trigger if exists estabelecimento_guarda_da_apuracao on public.estabelecimento;
  drop trigger if exists usuario_nome_guarda_da_apuracao on public.usuario;
  drop trigger if exists usuario_email_guarda_da_apuracao on public.usuario;

  if exists (select 1 from privado.guarda_da_apuracao) or exists (select 1 from privado.ordem_de_autoridade) or exists (select 1 from privado.guarda_da_apuracao_leitura)
     or exists (select 1 from privado.denuncia_vaga) or exists (select 1 from privado.guarda_da_apuracao_conferencia) then
    raise notice 'voltar_guarda: há registro na guarda. Ela parou de guardar, também para ordem nova; as tabelas, a leitura e a saída ficam';
    return;
  end if;

  if length(v_foto) - length(replace(v_foto, c_foto, '')) <> length(c_foto) or length(v_rotina) - length(replace(v_rotina, c_passo, '')) <> length(c_passo) then
    raise exception 'validar_expurgo_midia_perfil ou executar_retencao_diaria mudou: confira o que tirar';
  end if;
  execute replace(v_foto, c_foto, '');
  execute replace(v_rotina, c_passo, '');
  execute format('comment on function privado.limpar_trilha_e_sessoes_auth(integer, integer) is %L', replace(v_trilha, c_texto, ''));

  -- A decisão das denúncias (20261224300000) lê da guarda o motivo de quem excluiu a conta. Sem ela, fica o do conteúdo escondido.
  if to_regprocedure('privado.motivo_do_caso(uuid)') is not null then
    execute $motivo$
      create or replace function privado.motivo_do_caso(p_ocorrencia uuid)
      returns text language sql stable security definer set search_path to '' as $f$
        select case when o.motivo <> '[removido por exclusão de conta]' then o.motivo
                    else (select e.regra::text from privado.denuncia_detalhe d join privado.conteudo_escondido e on e.id = d.escondido_id where d.ocorrencia_id = o.id) end
          from public.ocorrencia o
         where o.id = p_ocorrencia
      $f$ $motivo$;
  end if;

  drop function privado.operacao_conferir_guarda(jsonb, uuid), privado.operacao_casos_da_guarda(uuid), privado.operacao_identificar_vaga(uuid, uuid, uuid),
    privado.operacao_ler_guarda(uuid, text, uuid), privado.operacao_encerrar_ordem(uuid, uuid), privado.operacao_marcar_ordem(text, uuid, text, date, uuid, text[]),
    privado.limpar_guarda_da_apuracao(), privado.guardar_foto_da_ordem(uuid), privado.guardar_se_em_apuracao(),
    privado.ordens_que_prendem(text, uuid), privado.casos_que_prendem(text, uuid), privado.casos_em_apuracao();
  drop table privado.guarda_da_apuracao_conferencia, privado.denuncia_vaga, privado.guarda_da_apuracao_leitura, privado.guarda_da_apuracao, privado.ordem_de_autoridade;
  raise notice 'voltar_guarda: a guarda estava vazia e saiu inteira';
end $volta$;
