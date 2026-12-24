-- O código de chegada no Android liga à mão, junto da versão do app que for à loja, e não com a publicação do servidor.
--
-- Tira a linha que a 20261224140000 pôs. Sem ela, o app Android não mostra o campo do código, e a casa confirma a chegada à mão,
-- como antes. O iPhone não muda.
-- Para ligar, em cada servidor, com o ok de um sócio:
--   insert into privado.recurso_versao_minima (recurso, plataforma, versao_minima) values ('checkin_por_codigo', 'android', '<versão da loja>');

select set_config('lock_timeout', '2s', true);

delete from privado.recurso_versao_minima where recurso = 'checkin_por_codigo' and plataforma = 'android';
