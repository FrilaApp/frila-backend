-- A tabela da convenção coletiva, para a casa comparar ao publicar a vaga (contrato 0.2.141).
--
-- É só texto de apoio. O servidor guarda a tabela e a entrega; nada mais a lê. O valor da vaga continua livre, e nenhuma função,
-- visão, coluna ou registro compara o que a casa digitou com ela (Jurídico, 24/12/2026).
-- Fonte: convenção coletiva 2026/2028 do setor no DF, cláusula 25ª. O último dia em que a referência aparece é 30/04/2027.
--
-- Nasce DESLIGADA. Para ligar, por plataforma, com o ok de um sócio, e para trocar um valor sem versão nova do app:
-- supabase/operacao/valores-para-comparar.md. Volta: supabase/operacao/voltar-valores-para-comparar.sql.

select set_config('lock_timeout', '2s', true);

-- ── 1. A tabela ───────────────────────────────────────────────────────────────

create table privado.valor_para_comparar (
  funcao_id                         uuid primary key references public.funcao (id) on delete cascade,
  titulo                            text not null constraint valor_para_comparar_titulo check (titulo ~ '^Para comparar: \S'),
  valor_no_estabelecimento_centavos integer not null constraint valor_para_comparar_no_estabelecimento check (valor_no_estabelecimento_centavos > 0),
  valor_fora_centavos               integer not null constraint valor_para_comparar_fora check (valor_fora_centavos > 0),
  horas_limite                      smallint not null constraint valor_para_comparar_horas check (horas_limite between 1 and 24),
  fonte_url                         text not null constraint valor_para_comparar_fonte check (fonte_url ~ '^https://\S+$'),
  valido_ate                        date not null
);
comment on table privado.valor_para_comparar is
  'A tabela da convenção coletiva que a tela de publicar a vaga mostra como texto de apoio. Só public.valores_para_comparar a lê. Proibido compará-la com o valor das vagas, mesmo em conta somada (Jurídico, 24/12/2026).';
comment on column privado.valor_para_comparar.valido_ate is 'O último dia em que a referência aparece, no horário de Brasília.';
alter table privado.valor_para_comparar enable row level security;
revoke all on table privado.valor_para_comparar from public, anon, authenticated, service_role;

-- Num banco novo o catálogo ainda não existe aqui: quem grava as dez é o seed.sql, com os mesmos valores.
insert into privado.valor_para_comparar (funcao_id, titulo, valor_no_estabelecimento_centavos, valor_fora_centavos, horas_limite, fonte_url, valido_ate)
select f.id, 'Para comparar: ' || f.nome || ' em serviço de bufê no DF', v.no_estabelecimento, v.fora, 7,
       'https://sindhobar.com.br/wp-content/uploads/2026/06/CCT-2026-2028.pdf', '2027-04-30'
  from (values ('garçom', 17800, 25200), ('garçonete', 17800, 25200), ('chapeiro', 17800, 25200), ('bartender', 17800, 25200),
               ('auxiliar de cozinha', 14600, 20200), ('auxiliar de bar', 14600, 20200), ('copeiro', 14600, 20200),
               ('churrasqueiro', 22000, 30500), ('cozinheiro de festa', 22000, 30500), ('maître', 26500, 37500)) v (nome, no_estabelecimento, fora)
  join public.funcao f on f.nome = v.nome;

do $confere$
begin
  if exists (select 1 from public.funcao where nome = 'garçom') and (select count(*) from privado.valor_para_comparar) <> 10 then
    raise exception 'valores_para_comparar: o catálogo não tem as dez funções da tabela com estes nomes';
  end if;
end $confere$;

-- ── 2. O recurso, desligado ───────────────────────────────────────────────────

insert into privado.recurso (chave, ligado) values ('valor_sugerido', false) on conflict (chave) do nothing;

do $recurso$
declare
  c_antes  constant text := 'ARRAY[';
  c_config constant text := E'\'recursos\', jsonb_build_object(';
  v_check  text := pg_get_constraintdef((select oid from pg_constraint where conrelid = 'privado.recurso_versao_minima'::regclass and conname = 'recurso_versao_minima_recurso'));
  v_def    text := pg_get_functiondef('public.configuracao_do_app(text,text)'::regprocedure);
begin
  if length(v_check) - length(replace(v_check, c_antes, '')) is distinct from length(c_antes) then
    raise exception 'recurso_versao_minima_recurso mudou: confira onde entra valor_sugerido';
  end if;
  alter table privado.recurso_versao_minima drop constraint recurso_versao_minima_recurso;
  execute 'alter table privado.recurso_versao_minima add constraint recurso_versao_minima_recurso ' || replace(v_check, c_antes, c_antes || E'\'valor_sugerido\'::text, ');

  -- O campo só vem quando está ligado: desligado, a resposta é a mesma de antes, letra por letra.
  if length(v_def) - length(replace(v_def, c_config, '')) <> length(c_config) then
    raise exception 'configuracao_do_app mudou: confira onde entra valor_sugerido';
  end if;
  execute replace(v_def, c_config, E'\'recursos\', case when privado.recurso_na_versao(\'valor_sugerido\', configuracao_do_app.plataforma, v_versao)\n'
    || E'                      then jsonb_build_object(\'valor_sugerido\', true) else \'{}\'::jsonb end || jsonb_build_object(');
end $recurso$;

-- ── 3. A leitura ──────────────────────────────────────────────────────────────

create function public.valores_para_comparar()
returns jsonb language plpgsql security definer set search_path to '' as $$
begin
  if (select auth.uid()) is null then
    perform public.erro(401, 'nao_autenticado');
  end if;
  if not privado.recurso_ligado('valor_sugerido') then
    return '[]'::jsonb;
  end if;
  return (
    select coalesce(jsonb_agg(jsonb_build_object(
             'funcao_id', v.funcao_id, 'titulo', v.titulo,
             'valor_no_estabelecimento_centavos', v.valor_no_estabelecimento_centavos, 'valor_fora_centavos', v.valor_fora_centavos,
             'horas_limite', v.horas_limite, 'fonte_url', v.fonte_url, 'valido_ate', v.valido_ate) order by v.titulo), '[]'::jsonb)
      from privado.valor_para_comparar v
      join public.funcao f on f.id = v.funcao_id and f.ativo
     where v.valido_ate >= (privado.agora() at time zone 'America/Sao_Paulo')::date);
end $$;
comment on function public.valores_para_comparar() is
  'A tabela da convenção coletiva em vigor, para a tela de publicar a vaga (0.2.141). Vazia com o recurso valor_sugerido desligado ou a tabela vencida. Não recebe nem devolve o valor de vaga nenhuma.';
revoke all on function public.valores_para_comparar() from public, anon;
grant execute on function public.valores_para_comparar() to authenticated, service_role;
