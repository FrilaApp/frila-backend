#!/usr/bin/env bash
# Uso exclusivo em banco descartável. Gera histórico imutável sintético.
# Após a bateria descarte o banco inteiro com supabase stop --no-backup.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ ${1:-} == --descartavel && ${DOCKER_HOST:-} == unix://*/.colima/frila-benchmark/docker.sock && -z ${DOCKER_CONTEXT:-} ]] ||
  { echo 'Exige --descartavel e DOCKER_HOST do perfil frila-benchmark.' >&2; exit 2; }

python3 - <<'PY'
from pathlib import Path
import subprocess
import time

# Duas conexões mantidas abertas e uma terceira observando a espera real.
class Sessao:
    def __init__(self):
        self.p = subprocess.Popen(
            ['docker', 'exec', '-i', 'supabase_db_frila-backend', 'sh', '-c',
             'exec psql -XqAt -U postgres -d postgres -v VERBOSITY=terse 2>&1'],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        self.pid = int(self.sql("set statement_timeout='8s'; select pg_backend_pid();"))

    def enviar(self, comando):
        self.p.stdin.write(comando + "\n\\echo fim :SQLSTATE\n")
        self.p.stdin.flush()

    def ler(self, aceitos=('00000',)):
        linhas = []
        for linha in self.p.stdout:
            if linha.startswith('fim '):
                codigo = linha.split()[1]
                if codigo not in aceitos or (codigo=='00000' and any('ERROR:' in l for l in linhas)):
                    raise RuntimeError((codigo, linhas[:5]))
                return '\n'.join(linhas), codigo
            linhas.append(linha.strip())
        raise RuntimeError('conexão encerrada')

    def sql(self, comando):
        self.enviar(comando)
        return self.ler()[0]

    def fechar(self):
        self.p.stdin.close()
        self.p.wait(timeout=10)

# 'recebida' só existe com o turno confirmado na mesma transação (PR-09c): quem paga confirma a
# posição e cria o turno. Sem cobrança aberta, não faz nada.
def pagar(onde):
    return f"""do $pagar$ declare c record; t uuid; begin
      select id, posicao_id, favorecido_profissional_id into c from privado.pagamento_cobranca
       where {onde} and cobranca_estado='aguardando_pix';
      if not found then return; end if;
      perform set_config('frila.confirmando_cobranca_id', c.id::text, true);
      update public.posicao set estado='confirmada', profissional_id=c.favorecido_profissional_id,
             confirmado_em=privado.agora() where id=c.posicao_id;
      insert into public.turno(posicao_id,valor_acordado_centavos)
        select p.id, v.valor_centavos from public.posicao p join public.vaga v on v.id=p.vaga_id
         where p.id=c.posicao_id returning id into t;
      update privado.pagamento_cobranca set cobranca_estado='recebida', turno_id=t where id=c.id;
    end $pagar$;"""

a,b,obs = Sessao(),Sessao(),Sessao()
base = Path('supabase/tests/944_pagamento_reserva_agenda.sql').read_text()
dados = base.split('-- Dados sintéticos')[1].split('\n',1)[1].split('-- Fim dos dados')[0]
# Os auxiliares existem apenas nas sessões da prova.
funcoes = dados[:dados.index('insert into public.usuario')] + dados[dados.index('create function pg_temp.cotar'):]
dados = dados[dados.index('insert into public.usuario'):dados.index('create function pg_temp.cotar')]
cobrar = "select pg_temp.cobrar(1);"
cancelar = """select set_config('request.jwt.claims',json_build_object('sub',pg_temp.chave(1),'role','authenticated')::text,true);
select public.cancelar_vaga(pg_temp.chave(11),'Cancelamento de teste');"""
# Sem webhook. Só a persistência de um recebimento sob a ordem do futuro consumidor.
receber = """select id from public.vaga where id=pg_temp.chave(11) for update;
select id from public.posicao where id=pg_temp.chave(21) for update;
select id from public.turno where posicao_id=pg_temp.chave(21) for update;
select privado.travar_agenda_pagamento(pg_temp.chave(3));
""" + pagar('posicao_id=pg_temp.chave(21)')
excluir = "select privado.excluir_conta(pg_temp.chave(2));"
bateria = [
    (cobrar, 'select pg_temp.cobrar(2);', ('23P01',)),
    (cobrar, cancelar, ('00000', 'PGRST')),
    (receber, cancelar, ('00000',)),
    (cobrar, excluir, ('00000', 'PGRST')),
    ('select pg_temp.cobrar(2);', 'select privado.travar_agenda_pagamento(pg_temp.chave(3));', ('00000',)),
    (cobrar, cobrar, ('23505','23P01')),
    # Após vencerem A em X e B em Y, disputar B em X e A em Y nas duas ordens.
    ('select pg_temp.cobrar(1,null,true);', 'select pg_temp.cobrar(2);', ('00000',)),
]

def exigir(condicao, contexto):
    if not condicao:
        raise RuntimeError(contexto)

def disputar(primeiro, segundo, aceitos):
    a.sql('begin;')
    b.sql('begin;')
    a.sql(primeiro)
    b.enviar(segundo)
    prazo = time.monotonic()+4
    while obs.sql(f"""select exists(select from pg_locks where pid={b.pid} and not granted)
                       and {a.pid}=any(pg_blocking_pids({b.pid}));""") != 't':
        exigir(time.monotonic()<prazo, 'sem disputa observável')
        time.sleep(.01)
    a.sql('commit;')
    _, codigo = b.ler(aceitos)
    b.sql('commit;' if codigo=='00000' else 'rollback;')
    return codigo

try:
    exigir(obs.sql("select count(*) from privado.pagamento_configuracao;")=='0','configuração preexistente')
    exigir(obs.sql("select count(*) from privado.pagamento_cobranca;")=='0','exige banco novo')
    obs.sql("""begin;
      insert into privado.ambiente(id,eh_teste) values(true,true) on conflict do nothing;
      -- Sem tolerância (como no 944): a reserva vence junto com o Pix, e os 11 minutos abaixo a alcançam.
      insert into privado.pagamento_configuracao(ativo,taxa_bps,pagador_taxa,tolerancia_reserva_segundos,prazo_extra_reserva_segundos)
        values(true,375,'casa',0,60);
      commit;""")
    for n,(esq,dir,aceitos) in enumerate(bateria,1):
        for rodada in range(10):
            prefixo = f'7{n}{rodada}'
            for sessao in (a,b,obs):
                sessao.sql(funcoes.replace('944',prefixo).replace('create function','create or replace function'))
                sessao.sql('reset frila.agora;')
            obs.sql('begin;\n'+dados.replace('944',prefixo).replace('@example.test',prefixo+'@example.test')+'\nselect pg_temp.cotar(1); select pg_temp.cotar(2); commit;')
            if n in (3,5):
                obs.sql(cobrar)
            if n==7:
                obs.sql("select pg_temp.cotar_b(1); select pg_temp.cotar_b(2);")
                obs.sql("select pg_temp.cobrar(1); select pg_temp.cobrar(2,null,true);")
            if n in (5,7):
                for sessao in (a,b):
                    sessao.sql("select set_config('frila.agora',(now()+interval '11 minutes')::text,false);")
            invertida = rodada%2
            codigo = disputar(dir if invertida else esq, esq if invertida else dir, aceitos)
            estado = obs.sql("""select coalesce(string_agg(cobranca_estado,',' order by posicao_id),'vazio')
              from privado.pagamento_cobranca where posicao_id in (pg_temp.chave(21),pg_temp.chave(22));""")
            if n in (1,6):
                exigir(estado=='aguardando_pix', (n,estado))
            if n in (2,4):
                exigir((codigo,estado)==(('PGRST','vazio') if invertida else ('00000','revisao_manual')), (n,codigo,estado))
            if n in (2,3):
                exigir(obs.sql("select estado from public.posicao where id=pg_temp.chave(21);")=='cancelada','posição não cancelada')
            if n==3:
                exigir(estado==('revisao_manual' if invertida else 'recebida'), estado)
            if n==4:
                exigir(obs.sql("select estado from public.usuario where id=pg_temp.chave(2);")=='anonimizada','conta não excluída')
            if n==5:
                exigir(estado=='expirada,aguardando_pix',estado)
            if n==7:
                troca = obs.sql("""select count(*) filter (where cobranca_estado='expirada') = 2
                  and count(*) filter (where cobranca_estado='aguardando_pix' and
                    (posicao_id,favorecido_profissional_id) in
                    ((pg_temp.chave(21),pg_temp.chave(6)),(pg_temp.chave(22),pg_temp.chave(3)))) = 2
                  from privado.pagamento_cobranca where posicao_id in (pg_temp.chave(21),pg_temp.chave(22));""")
                exigir(troca=='t',estado)
        caso = 'troca A/B' if n==7 else f'L-{n}'
        print(f'{caso}: 10 disputas observadas, 0 deadlocks',flush=True)

    # Caso 8: duas Casas distintas — Casa 1 (reservas válidas de A e B) sendo suspensa
    # contra Casa 2 (trocando A vencido por B), com par onde UUID(A) < UUID(B) e
    # hashtext(B::text) < hashtext(A::text), 10 rodadas nas duas ordens.
    # Usa apenas as operações reais dos dois lados (sem chamar travar_agenda_pagamento à mão).
    # Na função antiga, a ordem 1 dá 40P01; com 20261222124000, 0 deadlocks nas duas ordens.
    c_hold = Sessao()
    try:
        suspender_casa1 = "update public.usuario set estado='suspensa' where id=pg_temp.chave(1);"
        trocar_casa2_para_b = """insert into privado.pagamento_cobranca(
          cotacao_id,provedor,conta_emissora_id,conta_recebedora_id,pix_expira_em)
          values(pg_temp.chave(43),'teste','emissora','recebedora',privado.agora()+interval '10 minutes');"""
        prefixos_invertidos = []
        candidato = 800
        while len(prefixos_invertidos) < 10:
            p = str(candidato)
            candidato += 1
            obs.sql(funcoes.replace('944', p).replace('create function', 'create or replace function'))
            if obs.sql("select pg_temp.chave(3) < pg_temp.chave(6) and hashtext(pg_temp.chave(6)::text) < hashtext(pg_temp.chave(3)::text);") == 't':
                prefixos_invertidos.append(p)
        for rodada, prefixo in enumerate(prefixos_invertidos):
            for sessao in (a, b, obs, c_hold):
                sessao.sql(funcoes.replace('944', prefixo).replace('create function', 'create or replace function'))
                sessao.sql('reset frila.agora;')
            obs.sql(
                'begin;\n'
                + dados.replace('944', prefixo).replace('@example.test', prefixo + '@example.test')
                + """
                -- Casa 2 independente (usuário 7, estabelecimento 8, vaga 13, posição 23 em horário distinto das vagas 11/12).
                insert into public.usuario(id,perfil,nome,telefone,email,nascimento,termos_versao,termos_aceite_em)
                  values(pg_temp.chave(7),'contratante','Casa 2','+5561994400007','casa2_""" + prefixo + """@example.test','1990-01-01','2026-09-22',now());
                insert into public.estabelecimento(id,nome,documento,tipo,endereco,ponto)
                  values(pg_temp.chave(8),'Casa 2 teste','TESTEC2""" + prefixo + """0000','outro','Local 2','POINT(-47 -15)');
                insert into public.membro_estabelecimento(usuario_id,estabelecimento_id,papel)
                  values(pg_temp.chave(7),pg_temp.chave(8),'operador');
                insert into public.vaga(id,estabelecimento_id,funcao_id,inicio_em,fim_em,local,ponto,
                  valor_centavos,posicoes,inclui_refeicao,inclui_transporte,exige_material_proprio,
                  responsavel_local,modo,chave_cliente,publicado_por)
                  values(pg_temp.chave(13),pg_temp.chave(8),(select id from public.funcao where ativo limit 1),
                    now()+interval '5 days',now()+interval '6 days','Local 2','POINT(-47 -15)',
                    13000,1,false,false,false,'Casa 2','urgencia',pg_temp.chave(13),pg_temp.chave(7));
                insert into public.posicao(id,vaga_id,inicio_em,fim_em)
                  select pg_temp.chave(23),id,inicio_em,fim_em from public.vaga where id=pg_temp.chave(13);
                -- Casa 1: cotações para A (pos 21) e B (pos 22) com reservas válidas (+30 min).
                select pg_temp.cotar(1);
                select pg_temp.cotar_b(2);
                insert into privado.pagamento_cobranca(cotacao_id,provedor,conta_emissora_id,conta_recebedora_id,pix_expira_em)
                  values(pg_temp.chave(31),'teste','emissora','recebedora',privado.agora()+interval '30 minutes'),
                        (pg_temp.chave(42),'teste','emissora','recebedora',privado.agora()+interval '30 minutes');
                -- Casa 2: cotação/reserva de A (pos 23) que vence em +10 min e cotação de B (pos 23) para a troca.
                insert into privado.pagamento_cotacao(id,posicao_id,contratante_id,favorecido_profissional_id)
                  values(pg_temp.chave(33),pg_temp.chave(23),pg_temp.chave(7),pg_temp.chave(3)),
                        (pg_temp.chave(43),pg_temp.chave(23),pg_temp.chave(7),pg_temp.chave(6));
                insert into privado.pagamento_cobranca(cotacao_id,provedor,conta_emissora_id,conta_recebedora_id,pix_expira_em)
                  values(pg_temp.chave(33),'teste','emissora','recebedora',privado.agora()+interval '10 minutes');
                commit;"""
            )
            for sessao in (a, b):
                sessao.sql("select set_config('frila.agora',(now()+interval '11 minutes')::text,false);")
            invertida = rodada % 2
            if not invertida:
                # Ordem 1: c_hold segura FOR SHARE na cobrança de A da Casa 1 para abrir a janela
                # entre a 1ª e a 2ª trava de retirar_reserva_pagamento; Casa 1 suspende; Casa 2 troca A->B;
                # c_hold libera. Na função antiga, Casa 1 segura hashtext(A) e Casa 2 segura hashtext(B) -> 40P01.
                c_hold.sql('begin;')
                c_hold.sql("select id from privado.pagamento_cobranca where posicao_id=pg_temp.chave(21) for share;")
                b.sql('begin;')
                b.enviar(suspender_casa1)
                prazo = time.monotonic() + 4
                while obs.sql(f"""select exists(select from pg_locks where pid={b.pid} and not granted)
                                   and {c_hold.pid}=any(pg_blocking_pids({b.pid}));""") != 't':
                    exigir(time.monotonic() < prazo, 'Casa 1 não alcançou o UPDATE bloqueado por c_hold')
                    time.sleep(.01)
                a.sql('begin;')
                a.enviar(trocar_casa2_para_b)
                time.sleep(.15)
                c_hold.sql('commit;')
                _, cod_b = b.ler(('00000',))
                b.sql('commit;')
                _, cod_a = a.ler(('00000',))
                a.sql('commit;')
                exigir(cod_a == '00000' and cod_b == '00000', (cod_a, cod_b))
            else:
                # Ordem 2: Casa 2 troca A->B primeiro; Casa 1 suspende em paralelo; ambos concluem sem deadlock.
                a.sql('begin;')
                b.sql('begin;')
                a.sql(trocar_casa2_para_b)
                b.enviar(suspender_casa1)
                time.sleep(.15)
                a.sql('commit;')
                _, cod_b = b.ler(('00000',))
                b.sql('commit;')
                exigir(cod_b == '00000', ('suspensão ordem 2', cod_b))
            exigir(obs.sql("select estado from public.usuario where id=pg_temp.chave(1);") == 'suspensa', 'Casa 1 não suspensa')
            exigir(obs.sql("select count(*) from privado.pagamento_cobranca where posicao_id in (pg_temp.chave(21),pg_temp.chave(22)) and cobranca_estado='revisao_manual';") == '2', 'reservas válidas da Casa 1 não foram para revisao_manual')
            exigir(obs.sql("select count(*) from privado.pagamento_cobranca where posicao_id=pg_temp.chave(23) and cobranca_estado='aguardando_pix' and favorecido_profissional_id=pg_temp.chave(6);") == '1', 'troca A->B da Casa 2 não concluiu')
        print('caso 8 (suspensão Casa 1 vs troca A/B Casa 2, hash invertido): 10 rodadas, 0 deadlocks', flush=True)

        # Caso 9: P, com cobrança aberta válida, confirma vaga em outro horário (public.candidatar)
        # enquanto a conta de P é suspensa (operacao_suspender_conta, 5 rodadas) ou excluída
        # (excluir_conta, 5 rodadas), nas duas ordens.
        # Na função antiga (retirar_reserva_pagamento travando agenda), ordem 1 dá 40P01; na nova, 0 deadlocks.
        for rodada in range(10):
            prefixo = f'90{rodada}'
            excluir_p = (rodada >= 5)
            for sessao in (a, b, obs, c_hold):
                sessao.sql(funcoes.replace('944', prefixo).replace('create function', 'create or replace function'))
                sessao.sql('reset frila.agora;')
            obs.sql(
                'begin;\n'
                + dados.replace('944', prefixo).replace('@example.test', prefixo + '@example.test')
                + """
                -- Vaga 13 em outro horário (+5d..+6d) para P confirmar via candidatar; pausa em vaga 13 FOR UPDATE
                -- abre a janela real entre update public.posicao (agenda) e privado.notificar(v_uid) (FK usuario).
                insert into public.profissional_funcao(profissional_id,funcao_id)
                  select pg_temp.chave(3), (select id from public.funcao where ativo limit 1) on conflict do nothing;
                insert into public.vaga(id,estabelecimento_id,funcao_id,inicio_em,fim_em,local,ponto,
                  valor_centavos,posicoes,inclui_refeicao,inclui_transporte,exige_material_proprio,
                  responsavel_local,modo,chave_cliente,publicado_por)
                  values(pg_temp.chave(13),pg_temp.chave(4),(select id from public.funcao where ativo limit 1),
                    now()+interval '5 days',now()+interval '6 days','Local 9','POINT(-47 -15)',
                    13000,1,false,false,false,'Casa 1','urgencia',pg_temp.chave(13),pg_temp.chave(1));
                insert into public.posicao(id,vaga_id,inicio_em,fim_em)
                  select pg_temp.chave(23),id,inicio_em,fim_em from public.vaga where id=pg_temp.chave(13);
                insert into public.candidatura(posicao_id,profissional_id,estado)
                  values(pg_temp.chave(23),pg_temp.chave(3),'retirada');
                -- Cobrança aberta válida para P na posição 21 (+1d..+2d).
                select pg_temp.cotar(1);
                insert into privado.pagamento_cobranca(cotacao_id,provedor,conta_emissora_id,conta_recebedora_id,pix_expira_em)
                  values(pg_temp.chave(31),'teste','emissora','recebedora',privado.agora()+interval '30 minutes');
                commit;"""
            )
            confirmar_vaga = """select set_config('request.jwt.claims',json_build_object('sub',pg_temp.chave(2),'role','authenticated')::text,true);
              select public.candidatar(pg_temp.chave(13));"""
            derrubar_p = "select privado.excluir_conta(pg_temp.chave(2));" if excluir_p else "select privado.operacao_suspender_conta(pg_temp.chave(2),'Suspensao teste',pg_temp.chave(1));"
            invertida = rodada % 2
            if not invertida:
                # Ordem 1: P confirma vaga 13 (passa por update public.posicao -> agenda de P) e pausa
                # no upsert de candidatura 23 (antes de notificar P / FK usuario); conta de P é suspensa/excluída.
                c_hold.sql('begin;')
                c_hold.sql("select id from public.candidatura where posicao_id=pg_temp.chave(23) for share;")
                a.sql('begin;')
                a.enviar(confirmar_vaga)
                prazo = time.monotonic() + 4
                while obs.sql(f"""select exists(select from pg_locks where pid={a.pid} and not granted)
                                   and {c_hold.pid}=any(pg_blocking_pids({a.pid}));""") != 't':
                    exigir(time.monotonic() < prazo, f'caso 9 rodada {rodada}: candidatar não pausou em candidatura 23')
                    time.sleep(.01)
                b.sql('begin;')
                b.enviar(derrubar_p)
                time.sleep(.15)
                c_hold.sql('commit;')
                _, cod_b = b.ler(('00000',))
                b.sql('commit;')
                _, cod_a = a.ler(('00000', 'PGRST'))
                a.sql('commit;' if cod_a == '00000' else 'rollback;')
            else:
                # Ordem 2: conta de P é suspensa/excluída primeiro; P tenta confirmar vaga em seguida.
                b.sql('begin;')
                b.sql(derrubar_p)
                a.sql('begin;')
                a.enviar(confirmar_vaga)
                time.sleep(.15)
                b.sql('commit;')
                _, cod_a = a.ler(('00000', 'PGRST'))
                a.sql('commit;' if cod_a == '00000' else 'rollback;')
            exigir(obs.sql("select count(*) from privado.pagamento_cobranca where posicao_id=pg_temp.chave(21) and cobranca_estado='aguardando_pix';") == '0', f'caso 9 rodada {rodada}: reserva não retirada')
        print('caso 9 (confirmação de posição vs suspensão/exclusão de P): 10 rodadas, 0 deadlocks', flush=True)

        # Caso 10: suspensão da Casa 1 contra reserva do mesmo profissional pela Casa 2 em horário
        # sobreposto (+1d..+2d), com uma cobrança vencida da Casa 1 no meio (+ uma válida em +3d..+4d).
        # 10 rodadas nas duas ordens: 0 deadlocks e nunca duas reservas válidas sobrepostas.
        for rodada in range(10):
            prefixo = f'91{rodada}'
            for sessao in (a, b, obs, c_hold):
                sessao.sql(funcoes.replace('944', prefixo).replace('create function', 'create or replace function'))
                sessao.sql('reset frila.agora;')
            obs.sql(
                'begin;\n'
                + dados.replace('944', prefixo).replace('@example.test', prefixo + '@example.test')
                + """
                -- Casa 2 com vaga 13 no MESMO horário (+1d..+2d) da vaga 11 da Casa 1.
                insert into public.usuario(id,perfil,nome,telefone,email,nascimento,termos_versao,termos_aceite_em)
                  values(pg_temp.chave(7),'contratante','Casa 2','+5561994400007','casa2_""" + prefixo + """@example.test','1990-01-01','2026-09-22',now());
                insert into public.estabelecimento(id,nome,documento,tipo,endereco,ponto)
                  values(pg_temp.chave(8),'Casa 2 teste','TESTEC2""" + prefixo + """0000','outro','Local 2','POINT(-47 -15)');
                insert into public.membro_estabelecimento(usuario_id,estabelecimento_id,papel)
                  values(pg_temp.chave(7),pg_temp.chave(8),'operador');
                insert into public.vaga(id,estabelecimento_id,funcao_id,inicio_em,fim_em,local,ponto,
                  valor_centavos,posicoes,inclui_refeicao,inclui_transporte,exige_material_proprio,
                  responsavel_local,modo,chave_cliente,publicado_por)
                  select pg_temp.chave(13),pg_temp.chave(8),funcao_id,inicio_em,fim_em,'Local 2','POINT(-47 -15)',
                    13000,1,false,false,false,'Casa 2','urgencia',pg_temp.chave(13),pg_temp.chave(7)
                    from public.vaga where id=pg_temp.chave(11);
                insert into public.posicao(id,vaga_id,inicio_em,fim_em)
                  select pg_temp.chave(23),id,inicio_em,fim_em from public.vaga where id=pg_temp.chave(13);
                -- Vaga 12 da Casa 1 movida para +3d..+4d para reserva válida de A sem sobrepor +1d..+2d.
                update public.vaga set inicio_em=now()+interval '3 days', fim_em=now()+interval '4 days' where id=pg_temp.chave(12);
                update public.posicao set inicio_em=now()+interval '3 days', fim_em=now()+interval '4 days' where id=pg_temp.chave(22);
                -- Casa 1: cobrança de A em pos 21 vencendo em +10m e cobrança de A em pos 22 válida (+30m).
                select pg_temp.cotar(1);
                select pg_temp.cotar(2);
                insert into privado.pagamento_cobranca(cotacao_id,provedor,conta_emissora_id,conta_recebedora_id,pix_expira_em)
                  values(pg_temp.chave(31),'teste','emissora','recebedora',privado.agora()+interval '10 minutes'),
                        (pg_temp.chave(32),'teste','emissora','recebedora',privado.agora()+interval '30 minutes');
                -- Casa 2: cotação para A na pos 23 (sobreposta a pos 21).
                insert into privado.pagamento_cotacao(id,posicao_id,contratante_id,favorecido_profissional_id)
                  values(pg_temp.chave(33),pg_temp.chave(23),pg_temp.chave(7),pg_temp.chave(3));
                commit;"""
            )
            for sessao in (a, b):
                sessao.sql("select set_config('frila.agora',(now()+interval '11 minutes')::text,false);")
            reservar_casa2 = """insert into privado.pagamento_cobranca(
              cotacao_id,provedor,conta_emissora_id,conta_recebedora_id,pix_expira_em)
              values(pg_temp.chave(33),'teste','emissora','recebedora',privado.agora()+interval '10 minutes');"""
            invertida = rodada % 2
            a.sql('begin;')
            b.sql('begin;')
            if not invertida:
                a.enviar(suspender_casa1)
                b.enviar(reservar_casa2)
            else:
                a.enviar(reservar_casa2)
                b.enviar(suspender_casa1)
            _, cod_a = a.ler(('00000',))
            _, cod_b = b.ler(('00000',))
            a.sql('commit;')
            b.sql('commit;')
            exigir(cod_a == '00000' and cod_b == '00000', (cod_a, cod_b))
            exigir(obs.sql("select count(*) from privado.pagamento_cobranca where favorecido_profissional_id=pg_temp.chave(3) and cobranca_estado='aguardando_pix' and posicao_id in (pg_temp.chave(21),pg_temp.chave(23));") == '1', 'mais de uma reserva sobreposta')
            exigir(obs.sql("select cobranca_estado from privado.pagamento_cobranca where posicao_id=pg_temp.chave(22);") == 'revisao_manual', 'reserva válida da Casa 1 não foi retirada')
        print('caso 10 (suspensão Casa 1 vs reserva sobreposta Casa 2 com vencida): 10 rodadas, 0 deadlocks', flush=True)

        # Caso 11 (sequência exata do Prumo): cobrança de P vence ENTRE o início da suspensão de P
        # (T0 + 9m, vê válida) e o início da confirmação de vaga de P (T0 + 11m, vê vencida).
        # Com travar_agenda_pagamento expirando -> 40P01; com travar_agenda_pagamento só travando -> 0 deadlocks.
        for rodada in range(10):
            prefixo = f'92{rodada}'
            for sessao in (a, b, obs, c_hold):
                sessao.sql(funcoes.replace('944', prefixo).replace('create function', 'create or replace function'))
                sessao.sql('reset frila.agora;')
            obs.sql(
                'begin;\n'
                + dados.replace('944', prefixo).replace('@example.test', prefixo + '@example.test')
                + """
                insert into public.profissional_funcao(profissional_id,funcao_id)
                  select pg_temp.chave(3), (select id from public.funcao where ativo limit 1) on conflict do nothing;
                insert into public.vaga(id,estabelecimento_id,funcao_id,inicio_em,fim_em,local,ponto,
                  valor_centavos,posicoes,inclui_refeicao,inclui_transporte,exige_material_proprio,
                  responsavel_local,modo,chave_cliente,publicado_por)
                  values(pg_temp.chave(13),pg_temp.chave(4),(select id from public.funcao where ativo limit 1),
                    now()+interval '5 days',now()+interval '6 days','Local 11','POINT(-47 -15)',
                    13000,1,false,false,false,'Casa 1','urgencia',pg_temp.chave(13),pg_temp.chave(1));
                insert into public.posicao(id,vaga_id,inicio_em,fim_em)
                  select pg_temp.chave(23),id,inicio_em,fim_em from public.vaga where id=pg_temp.chave(13);
                insert into public.candidatura(posicao_id,profissional_id,estado)
                  values(pg_temp.chave(23),pg_temp.chave(3),'retirada');
                select pg_temp.cotar(1);
                insert into privado.pagamento_cobranca(cotacao_id,provedor,conta_emissora_id,conta_recebedora_id,pix_expira_em)
                  values(pg_temp.chave(31),'teste','emissora','recebedora',privado.agora()+interval '10 minutes');
                commit;"""
            )
            confirmar_vaga = """select set_config('request.jwt.claims',json_build_object('sub',pg_temp.chave(2),'role','authenticated')::text,true);
              select public.candidatar(pg_temp.chave(13));"""
            suspender_p = "select privado.operacao_suspender_conta(pg_temp.chave(2),'Suspensao teste',pg_temp.chave(1));"
            # b (suspensão de P) vê T0 + 9m (cobrança ainda válida); a (confirmação de P) vê T0 + 11m (cobrança vencida).
            b.sql("select set_config('frila.agora',(now()+interval '9 minutes')::text,false);")
            a.sql("select set_config('frila.agora',(now()+interval '11 minutes')::text,false);")
            invertida = rodada % 2
            if not invertida:
                # Ordem 1: a (candidatar) passa por conferir_agenda_posicao (se travar_agenda expirar, trava linha 21!)
                # e pausa no upsert de candidatura 23 antes de notificar P (FK usuario 2); b (suspensão) trava usuario 2 FOR UPDATE e pede linha 21.
                c_hold.sql('begin;')
                c_hold.sql("select id from public.candidatura where posicao_id=pg_temp.chave(23) for share;")
                a.sql('begin;')
                a.enviar(confirmar_vaga)
                prazo = time.monotonic() + 4
                while obs.sql(f"""select exists(select from pg_locks where pid={a.pid} and not granted)
                                   and {c_hold.pid}=any(pg_blocking_pids({a.pid}));""") != 't':
                    exigir(time.monotonic() < prazo, f'caso 11 rodada {rodada}: candidatar não pausou em candidatura 23')
                    time.sleep(.01)
                b.sql('begin;')
                b.enviar(suspender_p)
                time.sleep(.15)
                c_hold.sql('commit;')
                _, cod_b = b.ler(('00000',))
                b.sql('commit;')
                _, cod_a = a.ler(('00000', 'PGRST'))
                a.sql('commit;' if cod_a == '00000' else 'rollback;')
            else:
                # Ordem 2: b (suspensão) começa antes e trava usuario 2 + linha 21; a (candidatar) tenta confirmar.
                b.sql('begin;')
                b.sql(suspender_p)
                a.sql('begin;')
                a.enviar(confirmar_vaga)
                time.sleep(.15)
                b.sql('commit;')
                _, cod_a = a.ler(('00000', 'PGRST'))
                a.sql('commit;' if cod_a == '00000' else 'rollback;')
        print('caso 11 (cobrança vence entre suspensão e confirmação de posição): 10 rodadas, 0 deadlocks', flush=True)
    finally:
        c_hold.fechar()
    obs.sql('delete from privado.pagamento_configuracao;')
finally:
    for sessao in (a,b,obs):
        sessao.fechar()
PY
