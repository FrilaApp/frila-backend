-- A pessoa lê as ocorrências pela função, não pela tabela.
--
-- Nenhuma versão dos apps lê public.ocorrencia direto: iPhone, Android e web só leem por REST os catálogos (funcao, especialidade e
-- regiao_administrativa) e chamam funções para o resto. As funções rodam com o dono e não dependem desta política.
-- A tabela fica como as outras de operação: RLS ligada, nenhuma política e nenhuma permissão de leitura para quem usa o app. A leitura
-- direta responde 42501.
--
-- Volta: `grant select on public.ocorrencia to authenticated` e recriar a política ocorrencia_leitura de 20260922200100.

select set_config('lock_timeout', '2s', true);

drop policy ocorrencia_leitura on public.ocorrencia;
revoke select on public.ocorrencia from authenticated;
