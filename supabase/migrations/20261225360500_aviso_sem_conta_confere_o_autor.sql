-- Confere nas linhas antigas a regra que a 20261225360000 criou sem conferir: só a denúncia pode não ter autor. Em transação à parte,
-- a conferência não segura a tabela de ocorrências.
select set_config('lock_timeout', '2s', true);
alter table public.ocorrencia validate constraint ocorrencia_sem_autor_so_em_denuncia;
