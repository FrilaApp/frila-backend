-- Volta de 20261225350000: tira ocultar, reexibir, separar e a lista de vagas da área. Numa transação só; rode com `psql -1`
-- e publique a Edge Function `equipe` anterior. O que já foi ocultado, reexibido ou separado continua como está. As colunas
-- novas e o valor `ver_vagas` do registro ficam: guardam o que já foi feito.
select set_config('lock_timeout', '2s', true);

drop function privado.equipe_ocultar_conferir(uuid, uuid, jsonb);
drop function privado.equipe_ocultar(uuid, uuid, jsonb);
drop function privado.equipe_previa_de_ocultar(uuid, uuid, jsonb);
drop function privado.equipe_reexibir_conferir(uuid, uuid, jsonb);
drop function privado.equipe_reexibir(uuid, uuid, jsonb);
drop function privado.equipe_previa_de_reexibir(uuid, jsonb);
drop function privado.equipe_separar_conferir(uuid, uuid, jsonb);
drop function privado.equipe_separar(uuid, uuid, jsonb);
drop function privado.equipe_previa_de_separar(uuid, uuid, jsonb);
drop function privado.equipe_vagas(uuid, uuid, jsonb);
drop function privado.equipe_acao_repetida(uuid, uuid, uuid, text);
drop function privado.equipe_mexeu(uuid);
drop function privado.equipe_travar_para_agir(uuid, uuid, uuid);
drop function privado.equipe_recusa_do_erro(text, text);

drop function privado.equipe_miolo(uuid);
alter function privado.equipe_miolo_sem_ocultado(uuid) rename to equipe_miolo;
drop function privado.equipe_ocultado(uuid);
drop function privado.equipe_vaga_do_caso(uuid);

create or replace function privado.operacao_exigir_operador(operador uuid, alvo uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if operador is null then
    perform public.erro(422, 'campo_obrigatorio', 'operador_id');
  end if;

  -- Conta ativa: a ocorrência aponta para ela (`autor_id not null references usuario`).
  if not exists (select 1 from public.usuario u
                  where u.id = operador and u.estado = 'ativa') then
    perform public.erro(422, 'campo_invalido', 'operador_id');
  end if;

  -- Quem age sobre a própria conta ou a própria vaga não é a Equipe Frila agindo.
  if operador = alvo then
    perform public.erro(422, 'campo_invalido', 'operador_id');
  end if;

  if not exists (select 1 from privado.conta_equipe c where c.usuario_id = operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
end $$;

create or replace function privado.exigir_equipe_sem_relacao(p_operador uuid, p_ocorrencia uuid)
returns void language plpgsql security definer set search_path to '' as $$
begin
  perform privado.operacao_exigir_operador(p_operador, null);
  if not exists (select 1 from privado.conta_equipe c where c.usuario_id = p_operador)
     or privado.tem_relacao_com_a_denuncia(p_ocorrencia, p_operador) then
    perform public.erro(403, 'sem_permissao', 'operador_id');
  end if;
end $$;
