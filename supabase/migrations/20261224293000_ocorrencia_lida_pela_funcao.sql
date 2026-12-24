-- A pessoa lê as ocorrências pela função, não pela tabela.
--
-- Nenhuma versão dos apps lê public.ocorrencia direto: iPhone, Android e web só leem por REST os catálogos (funcao, especialidade e
-- regiao_administrativa) e chamam funções para o resto. As funções rodam com o dono e não dependem desta política.
-- A tabela fica como as outras de operação: RLS ligada e nenhuma política. A leitura direta devolve lista vazia, sem erro.
--
-- Volta: recriar a política ocorrencia_leitura de 20260922200100.

select set_config('lock_timeout', '2s', true);

drop policy ocorrencia_leitura on public.ocorrencia;
