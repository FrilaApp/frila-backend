-- supabase/operacao/fechar-chamado-sem-email.sql
--
-- Fecha chamado de suporte manualmente pela Equipe Frila.
-- Caso padrão: chamado aberto no app cujo e-mail nunca foi enviado pelo usuário
-- dentro do prazo regulamentar de 5 dias úteis (D16, SU-RN10).
--
-- Atualiza public.ocorrencia definindo resolvido_em = now() e resultado = 'sem_email_recebido'.
-- Recusa, sem mudar nada, se nenhum chamado aberto casar, ou se o protocolo curto casar com mais de um.
--
-- Uso no psql:
--   psql -X -v ON_ERROR_STOP=1 -d "service=<serviço>" -v ocorrencia_id="<uuid>" -f supabase/operacao/fechar-chamado-sem-email.sql
--   psql -X -v ON_ERROR_STOP=1 -d "service=<serviço>" -v protocolo_curto="<8-hex>" -f supabase/operacao/fechar-chamado-sem-email.sql
--
-- Com resultado customizado (opcional):
--   psql -X -v ON_ERROR_STOP=1 -d "service=<serviço>" -v ocorrencia_id="<uuid>" -v resultado="atendido_direto" -f supabase/operacao/fechar-chamado-sem-email.sql

\set ON_ERROR_STOP on
\if :{?ocorrencia_id}
\elif :{?protocolo_curto}
\else
  do $recusa$ begin raise exception 'informe ocorrencia_id="<uuid>" ou protocolo_curto="<8-hex>" (exemplos no topo do arquivo)'; end $recusa$;
\endif

\if :{?resultado}
\else
  \set resultado 'sem_email_recebido'
\endif

begin;

-- Só se fecha um chamado por vez: sem nenhum, ou com mais de um casando, recusa e nada muda.
\if :{?ocorrencia_id}
\set protocolo_curto ''
\else
\set ocorrencia_id ''
\endif
select count(*) as achados, min(id::text) as alvo
  from (select id from public.ocorrencia
         where resolvido_em is null and tipo = 'suporte'
           and (id = nullif(:'ocorrencia_id', '')::uuid
                or upper(substring(replace(id::text, '-', '') from 1 for 8)) = upper(:'protocolo_curto'))
           for update) c \gset
select :achados = 0 as nenhum, :achados > 1 as varios \gset
\if :nenhum
  do $recusa$ begin raise exception 'nenhum chamado de suporte aberto com esse id ou protocolo: nada mudou'; end $recusa$;
\elif :varios
  do $recusa$ begin raise exception 'mais de um chamado aberto com esse protocolo: nada mudou. Use o ocorrencia_id inteiro'; end $recusa$;
\endif

update public.ocorrencia
   set resolvido_em = now(),
       resultado    = :'resultado'
 where id = :'alvo'::uuid
returning id as ocorrencia_id,
          upper(substring(replace(id::text, '-', '') from 1 for 8)) as protocolo_curto,
          tipo,
          origem,
          motivo as categoria,
          turno_id,
          autor_id,
          criada_em,
          resolvido_em,
          resultado;

commit;
