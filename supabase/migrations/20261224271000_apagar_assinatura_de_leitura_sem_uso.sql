-- Apaga privado.token_de_leitura_storage, sem uso desde a 20261114003000: a leitura da foto de perfil passou ao link da
-- função ler-midia, e nenhuma função, política, tarefa agendada ou Edge Function chama esta.
--
-- Ela era a única função fora da verificação de identidade (dormente desde 19/11/2026) que ainda lia o segredo de
-- assinatura do Storage. Sem ela, só o pedido de envio de documento lê esse segredo, e nada no produto precisa dele.
--
-- O resto da verificação de identidade fica: ver docs/VerificacaoDeIdentidade.md, seção 6.
--
-- Sem CASCADE: se algo dependesse dela, a migração falharia em vez de levar o dependente junto.
-- Volta: recriar a função, o comentário e as permissões como na 20261109150000, linhas 35 a 69.

select set_config('lock_timeout', '2s', true);

drop function privado.token_de_leitura_storage(text, text, integer);
