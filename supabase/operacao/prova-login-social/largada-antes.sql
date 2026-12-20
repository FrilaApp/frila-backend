-- ESCREVE DUAS LINHAS FICTÍCIAS em auth.flow_state. Só no ambiente de teste; rode por ../../../scripts/prova-entrada-largada.sh.
-- ...0001: entrada largada no meio há 2 dias, com chave de acesso INVENTADA. ...0002: começada agora, também com chave.
-- A chave nunca é mostrada: só se existe.
\set ON_ERROR_STOP on
insert into auth.flow_state (id, auth_code, code_challenge_method, code_challenge, provider_type, authentication_method,
                             provider_access_token, provider_refresh_token, created_at, updated_at)
values ('f1c71c10-0000-4000-8000-000000000001', 'prova-ficticia-largada', 's256', repeat('p', 43), 'google', 'oauth',
        'chave-inventada-para-a-prova', 'chave-inventada-para-a-prova', now() - interval '2 days', now() - interval '2 days'),
       ('f1c71c10-0000-4000-8000-000000000002', 'prova-ficticia-recente', 's256', repeat('q', 43), 'google', 'oauth',
        'chave-inventada-para-a-prova', 'chave-inventada-para-a-prova', now(), now())
on conflict (id) do nothing;
