-- O aceite da regra do bloqueio, na própria tela de bloquear (contrato 0.2.156).
--
-- A tela mostra a frase e manda `regra_do_bloqueio` em `bloquear`. O servidor guarda conta, versão e hora, à parte do aceite
-- dos Termos. O aceite nunca impede o bloqueio: versão desconhecida é ignorada e falha no registro vira aviso no log.
-- O recurso `aceite_do_bloqueio` nasce desligado; ligar é passo separado (supabase/operacao/aceite-do-bloqueio.md).
--
-- A mesma chave liga a regra que a frase promete. Desligada, o bloqueio volta a fazer o que fazia antes da 20261224150000:
-- o código de chegada e a vaga não abrem para as partes bloqueadas. Ligada, o turno já confirmado segue (0.2.133).

select set_config('lock_timeout', '2s', true);

create table privado.aceite_regra_bloqueio (
  usuario_id uuid        not null references public.usuario (id) on delete cascade,
  versao     text        not null,
  aceito_em  timestamptz not null,
  primary key (usuario_id, versao)
);
comment on table privado.aceite_regra_bloqueio is
  'Versão da regra do bloqueio que a conta aceitou na tela de bloquear, e a primeira vez. Só o servidor grava; o app não lê.';
alter table privado.aceite_regra_bloqueio enable row level security;
revoke all on table privado.aceite_regra_bloqueio from public, anon, authenticated, service_role;
grant select on table privado.aceite_regra_bloqueio to service_role;

-- ── bloquear ganha o parâmetro opcional ──────────────────────────────────────
-- O corpo de antes sai de `public` sem mudar (o nome fica, e com ele as referências `bloquear.alvo_*` de dentro dele). Sobra
-- uma função só em `public`: duas, com default, deixariam a chamada de dois campos ambígua (PGRST203).

alter function public.bloquear(text, uuid) set schema privado;
revoke all on function privado.bloquear(text, uuid) from public, anon, authenticated, service_role;

create function public.bloquear(alvo_tipo text, alvo_id uuid, regra_do_bloqueio text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_resposta jsonb;
begin
  -- Toda recusa (sessão, conta suspensa, alvo) continua sendo a de privado.bloquear.
  v_resposta := privado.bloquear(bloquear.alvo_tipo, bloquear.alvo_id);

  if bloquear.regra_do_bloqueio = '2026-12-27' then
    begin
      -- A exclusão de conta trava a linha (FOR UPDATE). Repetir um bloqueio antigo não grava nada que espere por ela, e sem
      -- esta trava o aceite entraria na conta já anonimizada. NOWAIT: quem não consegue a trava fica sem registro, não sem bloqueio.
      perform 1 from public.usuario u
        where u.id = (select auth.uid()) and u.estado <> 'anonimizada'
          for key share nowait;
      if found then
        insert into privado.aceite_regra_bloqueio (usuario_id, versao, aceito_em)
        values ((select auth.uid()), bloquear.regra_do_bloqueio, privado.agora())
        on conflict (usuario_id, versao) do nothing;
      end if;
    exception when others then
      raise warning 'bloquear: o aceite da regra não foi registrado (%)', sqlstate;
    end;
  end if;

  return v_resposta;
end $$;

comment on function public.bloquear(text, uuid, text) is
  'Bloqueia a outra parte (RF26, UC17) e, se a tela mostrou a frase da regra, guarda o aceite (0.2.156). O aceite nunca impede o bloqueio.';
revoke all on function public.bloquear(text, uuid, text) from public, anon;
grant execute on function public.bloquear(text, uuid, text) to authenticated;

-- ── Exclusão de conta ────────────────────────────────────────────────────────

create function privado.apagar_aceite_do_bloqueio()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  delete from privado.aceite_regra_bloqueio a where a.usuario_id = new.id;
  return new;
end $$;
revoke all on function privado.apagar_aceite_do_bloqueio() from public, anon, authenticated;

create trigger usuario_apaga_aceite_do_bloqueio
after update of estado on public.usuario
for each row
when (new.estado = 'anonimizada' and old.estado <> 'anonimizada')
execute function privado.apagar_aceite_do_bloqueio();

-- ── Exportar meus dados ──────────────────────────────────────────────────────

create or replace function privado.meus_dados(p_usuario uuid)
 returns jsonb
 language sql
 stable security definer
 set search_path to ''
as $function$
  select privado.textos_do_arquivo(p_usuario, c.j || jsonb_build_object(
    'aviso',       'Este arquivo não traz tudo o que o Frila guarda. Ele pode não trazer alguma decisão da equipe sobre conteúdo seu, como a que ainda está em conferência. Para proteger outras pessoas, ele não diz se houve denúncia sobre você, quem denunciou nem se um conteúdo seu ficou escondido durante uma análise. Isso vale para todas as contas. Para pedir mais, escreva para suporte@frilabr.com.',
    'midias',      privado.midias_do_arquivo(p_usuario, c.j -> 'midias'),
    'ocorrencias', privado.ocorrencias_do_arquivo(p_usuario),
    'decisoes',    privado.decisoes_sobre_conteudo(p_usuario),
    'revisoes_de_foto', privado.revisoes_de_foto_do_arquivo(p_usuario),
    'aceites_do_bloqueio', (select coalesce(jsonb_agg(jsonb_build_object('versao', a.versao, 'aceito_em', a.aceito_em)
                                                     order by a.aceito_em, a.versao), '[]'::jsonb)
                              from privado.aceite_regra_bloqueio a
                             where a.usuario_id = p_usuario)))
    from (select privado.meus_dados_colecoes(p_usuario) as j) c
$function$;

-- ── O recurso, desligado ─────────────────────────────────────────────────────
-- Sem versão mínima por plataforma: app que não conhece o campo o ignora.

insert into privado.recurso (chave, ligado) values ('aceite_do_bloqueio', false) on conflict (chave) do nothing;

do $recurso$
declare
  c_config constant text := E'\'recursos\', ';
  v_def    text := pg_get_functiondef('public.configuracao_do_app(text,text)'::regprocedure);
begin
  -- O campo só vem quando está ligado: desligado, a resposta é a mesma de antes, letra por letra.
  if length(v_def) - length(replace(v_def, c_config, '')) <> length(c_config) then
    raise exception 'configuracao_do_app mudou: confira onde entra aceite_do_bloqueio';
  end if;
  execute replace(v_def, c_config, c_config || E'case when privado.recurso_ligado(\'aceite_do_bloqueio\')\n'
    || E'                      then jsonb_build_object(\'aceite_do_bloqueio\', true) else \'{}\'::jsonb end || ');
end $recurso$;

-- ── A regra do turno confirmado passa a seguir a chave ───────────────────────
-- Troca sobre a definição em vigor, e para se o trecho não estiver lá exatamente uma vez.

do $regra$
declare
  v_alvo  record;
  v_antes text;
begin
  for v_alvo in
    select *
      from (values
        ('public.gerar_codigo_checkin(uuid)'::regprocedure,
$a$  if not privado.eh_membro(v_estab) then
$a$,
$b$  if not privado.recurso_ligado('aceite_do_bloqueio')
     and privado.bloqueado_com_estabelecimento(privado.usuario_do_profissional(v_pos.profissional_id), v_estab) then
    perform public.erro(404, 'nao_encontrado');
  end if;

  if not privado.eh_membro(v_estab) then
$b$),
        ('public.validar_codigo_checkin(uuid,text,integer)'::regprocedure,
$a$  perform privado.exigir_recurso_para('checkin_por_codigo', v_estab);
$a$,
$b$  if not privado.recurso_ligado('aceite_do_bloqueio')
     and privado.bloqueado_com_estabelecimento(v_uid, v_estab) then
    perform public.erro(404, 'nao_encontrado');
  end if;

  perform privado.exigir_recurso_para('checkin_por_codigo', v_estab);
$b$),
        ('public.detalhe_vaga(uuid)'::regprocedure,
$a$     and not exists (select 1 from public.posicao x
                      where x.vaga_id = v.id
                        and (x.estado = 'confirmada'
                             or (x.estado = 'cumprida' and privado.agora() <= x.fim_em + interval '60 minutes'))
                        and x.profissional_id = privado.meu_profissional_id()) then
$a$,
$b$     and (not privado.recurso_ligado('aceite_do_bloqueio')
          or not exists (select 1 from public.posicao x
                          where x.vaga_id = v.id
                            and (x.estado = 'confirmada'
                                 or (x.estado = 'cumprida' and privado.agora() <= x.fim_em + interval '60 minutes'))
                            and x.profissional_id = privado.meu_profissional_id())) then
$b$)
      ) t (funcao, trecho, novo)
  loop
    v_antes := pg_get_functiondef(v_alvo.funcao);
    if (length(v_antes) - length(replace(v_antes, v_alvo.trecho, ''))) <> length(v_alvo.trecho) then
      raise exception '%: o trecho do bloqueio não está como esperado', v_alvo.funcao;
    end if;
    execute replace(v_antes, v_alvo.trecho, v_alvo.novo);
  end loop;
end $regra$;
