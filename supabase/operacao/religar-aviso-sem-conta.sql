-- Religa o aviso de quem não tem conta depois de supabase/operacao/voltar-aviso-sem-conta.sql.
--
--   psql -X -1 -v ON_ERROR_STOP=1 -f supabase/operacao/religar-aviso-sem-conta.sql
--   supabase functions deploy notificar-conteudo --project-ref <ref>
--
-- Se a volta rodou antes do primeiro aviso, ela repôs o NOT NULL de ocorrencia.autor_id e tirou a regra que só o permite vazio em
-- denúncia. Só devolver a permissão da função deixaria o aviso sem onde ser gravado: aqui a coluna volta a aceitar nulo, a regra
-- volta, e a porta é aberta. Pode rodar mais de uma vez.
--
-- Sem BEGIN nem COMMIT aqui: quem roda abre a transação (-1), e o ensaio (scripts/ensaio-voltar-aviso-sem-conta.sh) desfaz a dele.

select set_config('lock_timeout', '2s', true);

lock table public.ocorrencia in share row exclusive mode;
do $religa$
begin
  if not exists (select 1 from pg_constraint c
                  where c.conrelid = 'public.ocorrencia'::regclass and c.conname = 'ocorrencia_sem_autor_so_em_denuncia') then
    alter table public.ocorrencia
      add constraint ocorrencia_sem_autor_so_em_denuncia check (autor_id is not null or tipo = 'denuncia') not valid;
    alter table public.ocorrencia validate constraint ocorrencia_sem_autor_so_em_denuncia;
  end if;
  alter table public.ocorrencia alter column autor_id drop not null;
end $religa$;

grant execute on function privado.notificar_conteudo(jsonb, text) to service_role;
