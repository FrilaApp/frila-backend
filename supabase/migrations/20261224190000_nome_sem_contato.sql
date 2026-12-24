-- O nome da pessoa não leva telefone, e-mail, link nem chave Pix (contrato 0.2.134).
--
-- `criar_conta` só conferia a lista de termos bloqueados, e o nome aparece para a outra parte. Passa a valer nele a mesma
-- conferência da apresentação e dos cursos (`privado.texto_sem_contato_ou_pix`), com o erro que os apps já tratam:
-- `422 campo_invalido`, `details: nome`. Nome curto, com acento, apóstrofo ou número pequeno continua aceito.
-- Vale para conta nova: quem já tem conta não é reconferido.
--
-- A troca é feita sobre a definição em vigor, e para se o trecho não estiver lá exatamente uma vez.

select set_config('lock_timeout', '2s', true);

do $troca$
declare
  v_funcao constant regprocedure := 'public.criar_conta(public.perfil_conta,text,text,date,text,text,text,text,text)'::regprocedure;
  v_trecho constant text := 'if not privado.texto_aceitavel(criar_conta.nome) then';
  v_antes  text := pg_get_functiondef(v_funcao);
begin
  if (length(v_antes) - length(replace(v_antes, v_trecho, ''))) <> length(v_trecho) then
    raise exception 'public.criar_conta: a conferência do nome não está como esperado';
  end if;
  execute replace(v_antes, v_trecho,
    'if not (privado.texto_aceitavel(criar_conta.nome) and privado.texto_sem_contato_ou_pix(criar_conta.nome)) then');
end $troca$;
