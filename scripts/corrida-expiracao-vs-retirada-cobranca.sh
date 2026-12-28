#!/usr/bin/env bash
# Uso exclusivo em banco descartável. Prova ausência de deadlock (40P01) entre
# expiração em privado.reservar_agenda_pagamento() (20261222123000) e retirada em
# privado.retirar_reserva_pagamento() (20261222124000) com duas linhas elegíveis
# e relógios cruzados (uma transação vê ambas vencidas; outra vê ambas válidas).
# Após a bateria descarte o banco inteiro com supabase stop --no-backup.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ ${1:-} == --descartavel && ${DOCKER_HOST:-} == unix://*/.colima/frila-benchmark/docker.sock && -z ${DOCKER_CONTEXT:-} ]] ||
  { echo 'Exige --descartavel e DOCKER_HOST do perfil frila-benchmark.' >&2; exit 2; }

python3 - <<'PY'
from pathlib import Path
import queue
import subprocess
import threading
import time

class Sessao:
    def __init__(self, nome):
        self.nome = nome
        self.p = subprocess.Popen(
            ['docker', 'exec', '-i', 'supabase_db_frila-backend', 'sh', '-c',
             'exec psql -XqAt -U postgres -d postgres -v VERBOSITY=terse 2>&1'],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        self._fila = queue.Queue()
        self._leitor = threading.Thread(target=self._bombear, daemon=True)
        self._leitor.start()
        self.pid = int(self.sql("set statement_timeout='8s'; select pg_backend_pid();"))

    def _bombear(self):
        try:
            for linha in self.p.stdout:
                self._fila.put(linha)
        finally:
            self._fila.put(None)

    def enviar(self, comando):
        self.p.stdin.write(comando + "\n\\echo fim :SQLSTATE\n")
        self.p.stdin.flush()

    def tentar_ler(self, buffer, timeout=0.05):
        prazo = time.monotonic() + timeout
        while True:
            restante = prazo - time.monotonic()
            if restante <= 0:
                return None
            try:
                linha = self._fila.get(timeout=restante)
            except queue.Empty:
                return None
            if linha is None:
                raise RuntimeError(f'{self.nome}: conexão encerrada')
            if linha.startswith('fim '):
                codigo = linha.split()[1]
                return '\n'.join(buffer), codigo
            buffer.append(linha.strip())

    def ler(self, aceitos=('00000',), timeout=10.0, buffer=None):
        linhas = [] if buffer is None else buffer
        prazo = time.monotonic() + timeout
        while True:
            restante = prazo - time.monotonic()
            if restante <= 0:
                raise RuntimeError(f'{self.nome}: timeout aguardando resposta ({linhas[:5]})')
            res = self.tentar_ler(linhas, timeout=restante)
            if res is not None:
                texto, codigo = res
                if codigo not in aceitos or (codigo == '00000' and any('ERROR:' in l for l in linhas)):
                    raise RuntimeError((self.nome, codigo, linhas[:5]))
                return texto, codigo

    def sql(self, comando):
        self.enviar(comando)
        return self.ler()[0]

    def fechar(self):
        self.p.stdin.close()
        self.p.wait(timeout=10)

def exigir(condicao, contexto):
    if not condicao:
        raise RuntimeError(contexto)

def concluir_vencedora_e_depois_segunda(sessoes, timeout=10.0):
    """Identifica qual sessão terminou primeiro, faz COMMIT/ROLLBACK dela
    imediatamente para liberar suas travas, e só então aguarda a segunda."""
    buffers = {s: [] for s in sessoes}
    resultados = {}
    prazo = time.monotonic() + timeout
    pendentes = list(sessoes)
    while pendentes:
        progresso = False
        for s in list(pendentes):
            res = s.tentar_ler(buffers[s], timeout=0.02)
            if res is not None:
                texto, codigo = res
                if codigo != '00000' or any('ERROR:' in l for l in buffers[s]):
                    s.sql('rollback;')
                    raise RuntimeError((s.nome, codigo, buffers[s][:5]))
                # Libera imediatamente todas as travas da sessão vencedora!
                s.sql('commit;')
                resultados[s.nome] = (codigo, texto)
                pendentes.remove(s)
                progresso = True
        if not progresso and time.monotonic() >= prazo:
            nomes = [s.nome for s in pendentes]
            raise RuntimeError(f'timeout aguardando conclusão das sessões: {nomes}')
    return resultados

a, b, obs, hold = Sessao('a'), Sessao('b'), Sessao('obs'), Sessao('hold')
base = Path('supabase/tests/944_pagamento_reserva_agenda.sql').read_text()
dados = base.split('-- Dados sintéticos')[1].split('\n', 1)[1].split('-- Fim dos dados')[0]
funcoes = dados[:dados.index('insert into public.usuario')] + dados[dados.index('create function pg_temp.cotar'):]
dados = dados[dados.index('insert into public.usuario'):dados.index('create function pg_temp.cotar')]

try:
    exigir(obs.sql("select count(*) from privado.pagamento_configuracao;") == '0', 'configuração preexistente')
    exigir(obs.sql("select count(*) from privado.pagamento_cobranca;") == '0', 'exige banco novo')
    obs.sql("""begin;
      insert into privado.ambiente(id,eh_teste) values(true,true) on conflict do nothing;
      insert into privado.pagamento_configuracao(ativo,taxa_bps,pagador_taxa) values(true,375,'casa');
      commit;""")

    # 10 rodadas alternando qual transação adquire primeiro (5 em cada ordem).
    # Duas cobranças elegíveis do mesmo profissional A (pos 21 e pos 22, horários distintos):
    # - sessão a (expiração via inserir cobrança em pos 23 para A) vê relógio T0+11m (ambas vencidas).
    # - sessão b (retirada via suspender Casa 1) vê relógio T0+9m (ambas válidas).
    # Após liberar hold, a sessão vencedora sofre COMMIT imediato antes de aguardar a segunda,
    # provando ausência de deadlock (40P01) sem auto-aguardar os próprios locks.
    for rodada in range(10):
        prefixo = f'95{rodada}'
        for s in (a, b, obs, hold):
            s.sql(funcoes.replace('944', prefixo).replace('create function', 'create or replace function'))
            s.sql('reset frila.agora;')
        obs.sql(
            'begin;\n'
            + dados.replace('944', prefixo).replace('@example.test', prefixo + '@example.test')
            + """
            -- Move vaga/posição 12/22 para +3d..+4d para coexistir com 11/21 (+1d..+2d) sem colisão GiST.
            update public.vaga set inicio_em=now()+interval '3 days', fim_em=now()+interval '4 days' where id=pg_temp.chave(12);
            update public.posicao set inicio_em=now()+interval '3 days', fim_em=now()+interval '4 days' where id=pg_temp.chave(22);
            -- Vaga/posição 13/23 em +5d..+6d da Casa 2 para disparar reservar_agenda_pagamento(A).
            insert into public.usuario(id,perfil,nome,telefone,email,nascimento,termos_versao,termos_aceite_em)
              values(pg_temp.chave(7),'contratante','Casa 2','+5561994400007','c2_""" + prefixo + """@example.test','1990-01-01','2026-09-22',now());
            insert into public.estabelecimento(id,nome,documento,tipo,endereco,ponto)
              values(pg_temp.chave(8),'Casa 2','TESTEC2""" + prefixo + """0000','outro','Local 2','POINT(-47 -15)');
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
            select pg_temp.cotar(1);
            select pg_temp.cotar(2);
            insert into privado.pagamento_cobranca(cotacao_id,provedor,conta_emissora_id,conta_recebedora_id,pix_expira_em)
              values(pg_temp.chave(31),'teste','emissora','recebedora',privado.agora()+interval '10 minutes'),
                    (pg_temp.chave(32),'teste','emissora','recebedora',privado.agora()+interval '10 minutes');
            insert into privado.pagamento_cotacao(id,posicao_id,contratante_id,favorecido_profissional_id)
              values(pg_temp.chave(33),pg_temp.chave(23),pg_temp.chave(7),pg_temp.chave(3));
            commit;"""
        )

        # Relógios cruzados: a vê ambas vencidas (+11m); b vê ambas válidas (+9m).
        a.sql("select set_config('frila.agora',(now()+interval '11 minutes')::text,false);")
        b.sql("select set_config('frila.agora',(now()+interval '9 minutes')::text,false);")
        expirar = """insert into privado.pagamento_cobranca(
          cotacao_id,provedor,conta_emissora_id,conta_recebedora_id,pix_expira_em)
          values(pg_temp.chave(33),'teste','emissora','recebedora',privado.agora()+interval '10 minutes');"""
        retirar = "select privado.operacao_suspender_conta(pg_temp.chave(1),'Suspensao teste',pg_temp.chave(1));"

        # Segurar a menor cobrança (order by id limit 1) em FOR SHARE para sincronizar as duas transações.
        menor_id = obs.sql("select id from privado.pagamento_cobranca where posicao_id in (pg_temp.chave(21),pg_temp.chave(22)) order by id limit 1;")
        hold.sql('begin;')
        hold.sql(f"select id from privado.pagamento_cobranca where id='{menor_id}' for share;")

        a.sql('begin;')
        b.sql('begin;')
        if rodada % 2 == 0:
            a.enviar(expirar)
            b.enviar(retirar)
        else:
            b.enviar(retirar)
            a.enviar(expirar)

        prazo = time.monotonic() + 4
        while obs.sql(f"""select exists(select from pg_locks where pid={a.pid} and not granted)
                           and exists(select from pg_locks where pid={b.pid} and not granted);""") != 't':
            exigir(time.monotonic() < prazo, f'rodada {rodada}: disputa não observada nas duas sessões')
            time.sleep(.01)

        hold.sql('commit;')
        res = concluir_vencedora_e_depois_segunda((a, b), timeout=10.0)
        exigir(res['a'][0] == '00000' and res['b'][0] == '00000', (rodada, res))
        exigir(obs.sql("select count(*) from privado.pagamento_cobranca where posicao_id in (pg_temp.chave(21),pg_temp.chave(22)) and cobranca_estado='aguardando_pix';") == '0', f'rodada {rodada}: linha ficou aguardando_pix')

    print('expiração vs retirada (2 linhas elegíveis, relógios cruzados): 10 rodadas, 0 deadlocks', flush=True)
    obs.sql('delete from privado.pagamento_configuracao;')
finally:
    for s in (a, b, obs, hold):
        s.fechar()
PY
