-- Quantas ordens sobre conta foram marcadas com as quatro peças que valiam quando nenhuma era dita (antes da 20261225421000).
-- Só o número, sem alterar nada. O Servidor roda na hora de publicar.
select count(*) as ordens_sobre_conta_com_as_quatro
  from privado.ordem_de_autoridade
 where alvo = 'conta' and cardinality(pecas) = 4 and pecas @> array['vaga', 'chamada', 'ocorrencia', 'estabelecimento'];
