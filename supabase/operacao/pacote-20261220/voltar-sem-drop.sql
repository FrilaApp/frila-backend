-- VOLTAR SEM DROP TRIGGER: para quando o voltar.sql falha porque a plataforma nega a remoção do gatilho (ou não dá a
-- trava na tabela). As três funções de gatilho passam a só devolver a linha: o Auth grava como gravava antes. Não mexe
-- em tabela do Auth, não trava ninguém, não apaga nada e deixa o histórico como está. A rotina diária e o aviso à
-- equipe continuam: com a limpeza desligada, a verificar_saude vai avisar "nome_foto_guardado" até a correção, que
-- entra como migração nova.
-- Gerado por scripts/ensaio-pacote-20261220.sh --gerar; não edite à mão.
\set ON_ERROR_STOP on
begin;
set local lock_timeout = '2s';
set local statement_timeout = '60s';
select pg_advisory_xact_lock(20261220120000);
do $guarda$ begin
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('privado.gatilho_ligacao_sem_nome_nem_foto()')) is distinct from 'a86d24cf27f3cb27f6a510e106355e4a' then
    raise exception 'recusado: o corpo de privado.gatilho_ligacao_sem_nome_nem_foto() não é o esperado';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('privado.gatilho_conta_sem_nome_nem_foto()')) is distinct from '4ab62354600c52d38266f65687e0a0c7' then
    raise exception 'recusado: o corpo de privado.gatilho_conta_sem_nome_nem_foto() não é o esperado';
  end if;
  if (select md5(prosrc) from pg_proc where oid = to_regprocedure('privado.gatilho_auditoria_sem_nome()')) is distinct from '696ca5ef76157095131185839838b7a7' then
    raise exception 'recusado: o corpo de privado.gatilho_auditoria_sem_nome() não é o esperado';
  end if;
end $guarda$;

create or replace function privado.gatilho_ligacao_sem_nome_nem_foto() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  return new;
end $$;
create or replace function privado.gatilho_conta_sem_nome_nem_foto() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  return new;
end $$;
create or replace function privado.gatilho_auditoria_sem_nome() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  return new;
end $$;

do $confere$ begin
  if (select count(*) from pg_proc where pronamespace = 'privado'::regnamespace and proname in ('gatilho_ligacao_sem_nome_nem_foto','gatilho_conta_sem_nome_nem_foto','gatilho_auditoria_sem_nome')
        and btrim(prosrc, E' \n') = E'begin\n  return new;\nend') <> 3 then
    raise exception 'recusado: as três funções não ficaram só devolvendo a linha';
  end if;
end $confere$;
commit;
