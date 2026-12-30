-- OiL8roRZ: `vagas_abertas` passa a aplicar o corte de 24 h do modo seleção (RN24).
--
-- `privado.candidatar_na_selecao` (20260929234100_modo_selecao.sql:525) recusa com
-- `409 vaga_encerrada` quando `agora >= v.inicio_em - interval '24 hours'`. Porém
-- `privado.vaga_na_lista` (20261224100000_endereco_da_vaga_na_confirmacao.sql:201-207),
-- chamada pelos três ramos de `public.vagas_abertas`, só checava `v.inicio_em > agora`
-- (e `posicoes_candidataveis > 0`): entre `inicio_em - 24 h` e o próximo minuto do cron
-- `fechar_selecoes`, `vagas_abertas` ainda devolvia a vaga que `candidatar` já recusava.
--
-- Posição de seleção reaberta a menos de 24 h já converte `v.modo` para `'urgencia'`
-- (20261007110000_modo_selecao_reabertura_urgencia.sql), então toda vaga que ainda está
-- em `modo = 'selecao'` obedece estritamente a `agora < v.inicio_em - interval '24 hours'`.
--
-- Sem mudança de superfície nem de assinatura; preserva `security definer`, `set search_path`
-- e revogação de permissões de `public`, `anon` e `authenticated`.
-- contrato: corpo-sem-mudanca-de-superficie public.vagas_abertas 0.2.146

create or replace function privado.vaga_na_lista(v public.vaga, uid uuid, demo boolean, agora timestamptz)
returns boolean language sql stable security definer set search_path to '' as $$
  select not privado.vaga_oculta(v.id)
     and (v.modo <> 'selecao' or agora < v.inicio_em - interval '24 hours')
     and (v.inicio_em > agora or privado.posicoes_candidataveis(v.id, agora) > 0)
     and exists (select 1 from public.usuario u where u.id = v.publicado_por and u.demonstracao = demo)
     and not privado.bloqueado_com_estabelecimento(uid, v.estabelecimento_id)
$$;

revoke all on function privado.vaga_na_lista(public.vaga, uuid, boolean, timestamptz)
  from public, anon, authenticated;
