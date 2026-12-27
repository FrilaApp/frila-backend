-- Volta de 20261225360000 (aviso de quem não tem conta). Nada é apagado, e funciona com avisos já recebidos.
--
--   psql -X -1 -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-aviso-sem-conta.sql
--   supabase functions delete notificar-conteudo --project-ref <ref>
--
-- O que a volta faz: desliga a porta. Ninguém mais executa privado.notificar_conteudo, e a função de borda sai do ar (a página passa a
-- receber erro e mostra o 190, o 180 e o suporte).
-- A coluna: com pelo menos um aviso sem conta gravado, ocorrencia.autor_id CONTINUA aceitando nulo, e a regra que só o permite em
-- denúncia fica. Repor o NOT NULL exigiria apagar avisos, o que a volta não faz. Sem nenhum, a coluna volta a ser obrigatória.
-- O que fica de propósito: privado.aviso_sem_conta e as funções que passaram a tratar o autor nulo, porque os avisos recebidos
-- continuam na fila, na decisão e na resposta.
-- Religar: grant execute on function privado.notificar_conteudo(jsonb, text) to service_role; e publicar a função de borda.
--
-- Sem BEGIN nem COMMIT aqui: quem roda abre a transação (-1), e o ensaio (scripts/ensaio-voltar-aviso-sem-conta.sh) desfaz a dele.

select set_config('lock_timeout', '2s', true);

revoke execute on function privado.notificar_conteudo(jsonb, text) from service_role;

lock table public.ocorrencia in share row exclusive mode;
do $volta$
begin
  if exists (select 1 from public.ocorrencia o where o.autor_id is null) then
    raise notice 'há avisos sem conta: autor_id continua aceitando nulo';
  else
    alter table public.ocorrencia drop constraint ocorrencia_sem_autor_so_em_denuncia;
    alter table public.ocorrencia alter column autor_id set not null;
    raise notice 'nenhum aviso sem conta: autor_id voltou a ser obrigatório';
  end if;
end $volta$;
