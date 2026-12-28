-- Dois motivos de denúncia com prazo em lei: imagem ou texto íntimo sem autorização, e violência contra a mulher (Decreto
-- 12.976/2026, arts. 7º e 12; contrato 0.2.139). Sozinhos no arquivo: o Postgres não deixa usar o valor novo de um enum na
-- transação que o cria. A regra deles está em 20261224261000.
--
-- Volta: valor de enum não se remove. Sem 20261224261000, os dois são só mais dois motivos, com prazo de 24 horas.

alter type public.motivo_denuncia add value if not exists 'conteudo_intimo';
alter type public.motivo_denuncia add value if not exists 'violencia_mulher';
