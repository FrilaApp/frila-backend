-- O navegador com os avisos ligados passa a valer como aparelho para a chamada direta.
--
-- Até aqui só o app contava: sem linha `web` em privado.recurso_versao_minima, quem usa o Frila só pelo navegador
-- ficava fora da busca de profissionais e não podia ser chamado, mesmo com os avisos ligados. A regra não muda, e
-- nenhuma função muda: aparece na busca, pode ser chamado e recebe o aviso quem tem ao menos um aparelho registrado na
-- versão mínima (privado.recurso_na_versao, lida por profissionais_na_busca, chamar_profissional, pendencias_para_busca
-- e pela Edge Function enviar-push). O navegador só tem registro enquanto os avisos estão ligados nele.
--
-- `configuracao_do_app('web', '1.0.0')` passa a trazer `recursos.chamada_direta: true`. A busca pela web continua
-- desligada: ela depende de `busca_profissionais`, que não ganha linha aqui.
--
-- Como voltar, numa migração corretiva:
--   delete from privado.recurso_versao_minima where recurso = 'chamada_direta' and plataforma = 'web';

select set_config('lock_timeout', '2s', true);

insert into privado.recurso_versao_minima (recurso, plataforma, versao_minima)
values ('chamada_direta', 'web', '1.0.0')
on conflict (recurso, plataforma)
  do update set versao_minima = excluded.versao_minima, atualizado_em = privado.agora();
