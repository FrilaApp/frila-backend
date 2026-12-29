-- Quantas ordens sobre conta foram marcadas com as quatro peças que valiam quando nenhuma era dita (antes da 20261225421000).
-- Só os números, sem alterar nada: as em vigor separadas das encerradas ou vencidas. O Servidor roda na hora de publicar.
select count(*) filter (where m.encerrada_em is null
                          and (m.vale_ate is null or m.vale_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date)) as em_vigor,
       count(*) filter (where m.encerrada_em is not null
                           or m.vale_ate < (privado.agora() at time zone 'America/Sao_Paulo')::date) as encerradas_ou_vencidas
  from privado.ordem_de_autoridade m
 where m.alvo = 'conta' and cardinality(m.pecas) = 4 and m.pecas @> array['vaga', 'chamada', 'ocorrencia', 'estabelecimento'];
