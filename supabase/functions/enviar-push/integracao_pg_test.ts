// Integração com Postgres REAL (não o sqlClient falso dos outros testes): o parâmetro JSON chega
// ao banco como lista. Com `${JSON.stringify(lista)}::jsonb`, o postgres.js 3.4.4 codificava de novo e
// o banco recebia um texto JSON: jsonb_to_recordset falhava SEMPRE (22023) e nenhum aviso chamada_*
// saía (B-019, achado no ponta a ponta do frila-dev, 13/11/2026). Roda só com FRILA_PG_TESTE_URL
// apontando para o banco LOCAL da stack (porta 54322), com as migrações.
import "./test_setup.ts";
import postgres from "npm:postgres@3.4.4";
import { assertEquals } from "jsr:@std/assert@1.0.19";
import { criarSqlClient } from "./index.ts";

const URL = Deno.env.get("FRILA_PG_TESTE_URL");

Deno.test({
  name: "integração Postgres: aparelhosQueRecebemChamada manda a lista como jsonb e filtra pelo mínimo",
  ignore: !URL,
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const adm = postgres(URL!, { max: 1, connect_timeout: 5 });
    const [antes] = await adm`select ligado from privado.recurso where chave = 'chamada_direta'`;
    const minimo = await adm`select versao_minima from privado.recurso_versao_minima where recurso = 'chamada_direta' and plataforma = 'ios'`;
    try {
      await adm`update privado.recurso set ligado = true where chave = 'chamada_direta'`;
      await adm`insert into privado.recurso_versao_minima (recurso, plataforma, versao_minima) values ('chamada_direta', 'ios', '1.2.0')
                on conflict (recurso, plataforma) do update set versao_minima = excluded.versao_minima`;
      const cliente = criarSqlClient({ dbUrl: URL });
      const recebem = await cliente.aparelhosQueRecebemChamada!([
        { id: "a", plataforma: "ios", versao_app: "1.2.0" },
        { id: "b", plataforma: "ios", versao_app: null },
        { id: "c", plataforma: "ios", versao_app: "1.1.0" },
        { id: "d", plataforma: "android", versao_app: "9.9.9" },
      ]);
      assertEquals(recebem, ["a"], "só o aparelho iOS no mínimo recebe o aviso de chamada");
    } finally {
      await adm`update privado.recurso set ligado = ${antes?.ligado ?? false} where chave = 'chamada_direta'`;
      await adm`delete from privado.recurso_versao_minima where recurso = 'chamada_direta' and plataforma = 'ios'`;
      if (minimo.length) {
        await adm`insert into privado.recurso_versao_minima (recurso, plataforma, versao_minima) values ('chamada_direta', 'ios', ${minimo[0].versao_minima})`;
      }
      await adm.end({ timeout: 2 });
    }
  },
});

Deno.test({
  name: "integração Postgres: aparelhosDeSessaoEncerrada aponta só o aparelho cuja sessão acabou",
  ignore: !URL,
  sanitizeOps: false,
  sanitizeResources: false,
  fn: async () => {
    const adm = postgres(URL!, { max: 1, connect_timeout: 5 });
    const conta = crypto.randomUUID(), aberta = crypto.randomUUID();
    try {
      await adm`insert into auth.users (instance_id, id, aud, role, email, created_at, updated_at, is_sso_user, is_anonymous)
                values ('00000000-0000-0000-0000-000000000000', ${conta}, 'authenticated', 'authenticated',
                        ${"push-" + conta + "@teste.invalid"}, now(), now(), false, false)`;
      await adm`insert into public.usuario (id, perfil, nome, email, telefone, nascimento, termos_versao, termos_aceite_em)
                values (${conta}, 'profissional', 'Conta Sintética', ${"push-" + conta + "@teste.invalid"},
                        ${"+5561" + String(900000000 + Math.floor(Math.random() * 99999999))}, '1990-01-01', '2026-11-13', now())`;
      await adm`insert into auth.sessions (id, user_id, created_at, updated_at) values (${aberta}, ${conta}, now(), now())`;
      const linhas = await adm`
        insert into public.dispositivo (usuario_id, token_fcm, plataforma, sessao_id) values
          (${conta}, ${"tok-integracao-aberta-" + conta}, 'ios', ${aberta}),
          (${conta}, ${"tok-integracao-acabou-" + conta}, 'ios', ${crypto.randomUUID()}),
          (${conta}, ${"tok-integracao-antigo-" + conta}, 'ios', null)
        returning id, token_fcm`;
      const acabou = linhas.find((l) => l.token_fcm.includes("acabou"))!.id;
      const cliente = criarSqlClient({ dbUrl: URL });
      assertEquals(await cliente.aparelhosDeSessaoEncerrada!(linhas.map((l) => String(l.id))), [String(acabou)]);
    } finally {
      await adm`delete from public.dispositivo where usuario_id = ${conta}`;
      await adm`delete from auth.sessions where user_id = ${conta}`;
      await adm`delete from public.usuario where id = ${conta}`;
      await adm`delete from auth.users where id = ${conta}`;
      await adm.end({ timeout: 2 });
    }
  },
});
