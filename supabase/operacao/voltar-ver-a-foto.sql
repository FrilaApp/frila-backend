-- Volta de 20261225376500_ver_a_foto_da_denuncia.sql.
--
-- Uso: psql -v ON_ERROR_STOP=1 -f supabase/operacao/voltar-ver-a-foto.sql
-- As aberturas já anotadas ficam no registro: a regra antiga da coluna volta sem conferir o que já está gravado.

begin;
set local lock_timeout = '2s';

do $volta$
declare
  v_def text := pg_get_functiondef('privado.caminho_para_a_equipe(uuid,uuid)'::regprocedure);
  v_nova text;
begin
  v_nova := regexp_replace(v_def, '\n  union all\n.*limit 1', '');
  if v_nova = v_def then
    raise exception 'caminho_para_a_equipe: o trecho a tirar não está lá';
  end if;
  execute v_nova;
end $volta$;

drop function privado.operacao_ver_foto_da_denuncia(uuid, text, uuid);
drop function privado.foto_de_acesso_restrito(uuid);
drop function privado.foto_do_caso(uuid);

alter table privado.equipe_registro drop constraint equipe_registro_acao;
alter table privado.equipe_registro
  add constraint equipe_registro_acao check (acao in ('abrir', 'assumir', 'mostrar_quem_denunciou')) not valid;

commit;
