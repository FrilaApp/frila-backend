-- O campo do código de chegada aparece no app Android.
--
-- A chave `checkin_por_codigo` está ligada para todos (20261112230000), e o servidor exige o código do profissional em
-- qualquer aparelho. O app só mostra onde digitá-lo quando `configuracao_do_app` traz `checkin_por_codigo: true`, e a
-- plataforma sem linha em privado.recurso_versao_minima recebe false: no Android, o turno ficava à espera de um código
-- que a pessoa não tinha onde escrever. 1.2.0 é a versão do app Android que tem as telas, a do profissional e a da casa.
--
-- Como voltar, numa migração corretiva:
--   delete from privado.recurso_versao_minima where recurso = 'checkin_por_codigo' and plataforma = 'android';

select set_config('lock_timeout', '2s', true);

insert into privado.recurso_versao_minima (recurso, plataforma, versao_minima)
values ('checkin_por_codigo', 'android', '1.2.0')
on conflict (recurso, plataforma)
  do update set versao_minima = excluded.versao_minima, atualizado_em = privado.agora();
