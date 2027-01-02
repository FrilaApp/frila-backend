-- SÓ PARA O ENSAIO LOCAL: dados inventados, na situação medida no real (5 casas CPF sem ninguém, 8 vagas, 4 turnos).
-- Nunca rodar no real. Usa o schema da `main` (antes do pacote).
begin;
insert into privado.ambiente (id, eh_teste) values (true, true) on conflict (id) do update set eh_teste = true;
do $$
declare
  t0 timestamptz := now() - interval '10 days';
  geo extensions.geography := extensions.ST_SetSRID(extensions.ST_MakePoint(-47.88, -15.79), 4326)::extensions.geography;
  dono uuid := 'a0000000-0000-4000-8000-000000001223';
  prof_u uuid := 'a0000000-0000-4000-8000-000000001224';
  prof uuid := 'b0000000-0000-4000-8000-000000001224';
  funcao uuid;
  casa uuid; vaga uuid; pos uuid;
begin
  insert into auth.users (id, email, email_confirmed_at, aud, role) values
    (dono, 'dono-ensaio@frila.test', t0, 'authenticated', 'authenticated'),
    (prof_u, 'prof-ensaio@frila.test', t0, 'authenticated', 'authenticated');
  insert into public.usuario (id, perfil, nome, email, nascimento, termos_aceite_em, termos_versao) values
    (dono, 'contratante', 'Dono Ensaio', 'dono-ensaio@frila.test', '1990-01-01', t0, '2026-11-16'),
    (prof_u, 'profissional', 'Profissional Ensaio', 'prof-ensaio@frila.test', '1990-01-01', t0, '2026-11-16');
  insert into public.profissional (id, usuario_id, ponto_base) values (prof, prof_u, geo);
  select id into funcao from public.funcao limit 1;

  for i in 1..5 loop
    casa := ('e0000000-0000-4000-8000-00000000122' || i)::uuid;
    insert into public.estabelecimento (id, nome, documento, tipo, endereco, ponto, regiao_administrativa)
    values (casa, 'Casa de Ensaio ' || i, '0000000010' || i, 'servico_domestico', 'Endereço de ensaio ' || i, geo, 'Plano Piloto');
  end loop;

  for i in 1..8 loop
    casa := ('e0000000-0000-4000-8000-00000000122' || (1 + i % 5))::uuid;
    vaga := gen_random_uuid();
    insert into public.vaga (id, estabelecimento_id, funcao_id, posicoes, inclui_refeicao, inclui_transporte,
                             exige_material_proprio, modo, chave_cliente, local, ponto, regiao_administrativa,
                             inicio_em, fim_em, valor_centavos, responsavel_local, estado, publicado_por)
    values (vaga, casa, funcao, 1, false, false, false, 'urgencia', gen_random_uuid(), 'Local de ensaio', geo,
            'Plano Piloto', t0 - i * interval '1 day', t0 - i * interval '1 day' + interval '6 hours', 20000,
            'Ensaio', 'encerrada', dono);
    if i <= 4 then
      pos := gen_random_uuid();
      insert into public.posicao (id, vaga_id, inicio_em, fim_em, estado, profissional_id, confirmado_em)
      values (pos, vaga, t0 - i * interval '1 day', t0 - i * interval '1 day' + interval '6 hours', 'cumprida', prof,
              t0 - (i + 1) * interval '1 day');
      insert into public.turno (id, posicao_id, checkin_em, checkin_tipo, checkin_distancia_m, checkout_em,
                                checkout_distancia_m, verificacao, valor_acordado_centavos)
      values (gen_random_uuid(), pos, t0 - i * interval '1 day', 'geolocalizado', 15,
              t0 - i * interval '1 day' + interval '6 hours', 15, 'verificado', 20000);
    end if;
  end loop;

  casa := 'e0000000-0000-4000-8000-000000001221';
  insert into privado.midia (dono_usuario_id, estabelecimento_id, dono_tipo, tipo, storage_path, mime, bytes, estado)
  values (dono, casa, 'estabelecimento', 'foto_perfil', 'estabelecimentos/' || casa || '/ensaio.jpg', 'image/jpeg', 1, 'aprovada');
  insert into privado.convite_membro (estabelecimento_id, email, papel, convidado_por, token_hash, expira_em)
  values (casa, 'convite-ensaio@frila.test', 'operador', dono, 'hash-de-ensaio-1223', now() + interval '7 days');
end $$;
commit;
