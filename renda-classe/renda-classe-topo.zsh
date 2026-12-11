#!/bin/zsh
# rz: leitura escreve=~/Downloads/pnadc-cache rede=ftp.ibge.gov.br rede=www.gov.br rede=api.bcb.gov.br rede=pypi.org rede=files.pythonhosted.org
#
# renda-classe-topo.zsh [ANO] [CORTE]
# Renda domiciliar per capita por classe, com o topo da PNAD Contínua substituído
# pela distribuição do Imposto de Renda (Receita, "Distribuição da Renda por Centis",
# planilha BRIV, ordenada por RB3), do mesmo ano-calendário.
#   ANO   = ano da PNAD e da DIRPF (padrão 2024)
#   CORTE = fração de declarantes do topo que substitui o topo da PNAD: 0.5, 1 ou 2 (padrão 1)
# Intervalos de 95% pelos 200 pesos replicados da PNAD (a parte da Receita é
# administrativa, sem erro amostral). Ao final, sensibilidade ao CORTE e a conta à
# parte do Banco Central (lucros remetidos e reinvestidos).

set -e
setopt pipefail

ANO="${1:-2024}"
CORTE="${2:-1}"
CACHE="$HOME/Downloads/pnadc-cache"
PY="$CACHE/venv/bin/python"
mkdir -p "$CACHE/recon"

if [[ ! -x "$PY" ]]; then
  python3 -m venv "$CACHE/venv"
  "$CACHE/venv/bin/pip" install -q --upgrade pip
fi
"$PY" -c 'import numpy, openpyxl' 2>/dev/null || "$CACHE/venv/bin/pip" install -q numpy openpyxl xlrd

BASE="https://ftp.ibge.gov.br/Trabalho_e_Rendimento/Pesquisa_Nacional_por_Amostra_de_Domicilios_continua/Anual/Microdados/Visita/Visita_1"
echo "== PNAD Contínua $ANO (1ª visita)"
ZIPNAME=$(curl -fsSL "$BASE/Dados/" | grep -oE "PNADC_${ANO}_visita1[A-Za-z0-9_]*\.zip" | sort -u | tail -1)
[[ -n "$ZIPNAME" ]] || { echo "ERRO: microdados de $ANO não encontrados"; exit 1; }
if [[ ! -s "$CACHE/$ZIPNAME" ]]; then
  echo "   baixando $ZIPNAME"
  curl -fL --retry 3 -o "$CACHE/$ZIPNAME.part" "$BASE/Dados/$ZIPNAME" && mv "$CACHE/$ZIPNAME.part" "$CACHE/$ZIPNAME"
fi
INPUTNAME=$(curl -fsSL "$BASE/Documentacao/" | grep -oE "input_PNADC_${ANO}_visita1[A-Za-z0-9_]*\.txt" | sort -u | tail -1)
[[ -s "$CACHE/$INPUTNAME" ]] || curl -fsL --retry 3 -o "$CACHE/$INPUTNAME" "$BASE/Documentacao/$INPUTNAME"
echo "   $ZIPNAME | $INPUTNAME"

CEN="https://www.gov.br/receitafederal/pt-br/centrais-de-conteudo/publicacoes/estudos/distribuicao-da-renda/distribuicao-de-renda-por-centis-estudo-ampliado-2017-a-2023/$ANO"
XL="$CACHE/recon/centis_centis-br-ac${ANO}.xlsx"
if [[ ! -s "$XL" ]]; then
  echo "== Baixando a tabela de centis AC$ANO da Receita"
  NOME=$(curl -fsSL "$CEN" | grep -oE "centis-br-ac${ANO}[A-Za-z0-9_-]*\.xlsx" | sort -u | head -1)
  [[ -n "$NOME" ]] || { echo "ERRO: tabela centis-br-ac$ANO não encontrada em $CEN"; exit 1; }
  curl -fsL --retry 3 -o "$XL" "$CEN/$NOME"
fi

echo "== Calculando (leitura dos 200 pesos replicados: alguns minutos)"
"$PY" - "$CACHE/$ZIPNAME" "$CACHE/$INPUTNAME" "$XL" "$ANO" "$CORTE" <<'PY'
import sys, re, io, json, zipfile, unicodedata, urllib.request
from collections import defaultdict
import numpy as np

zpath, inpath, xlpath, ANO, CORTE = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], float(sys.argv[5])

# ---------------------------------------------------------------- layout PNAD
raw = open(inpath, 'rb').read().decode('latin-1')
pos = {m.group(2).upper(): (int(m.group(1)) - 1, int(m.group(3)))
       for m in re.finditer(r'@\s*(\d+)\s+([A-Za-z0-9_]+)\s+\$?\s*(\d+)\.', raw)}
OUTRAS = ['V5001A2','V5002A2','V5003A2','V5004A2','V5005A2','V5006A2','V5007A2','V5008A2']
REP = sorted(k for k in pos if re.fullmatch(r'V1032\d{3}', k))
falta = [v for v in ['UPA','V1008','V1014','V1032','V2005','VD4009','VD4019'] + OUTRAS if v not in pos]
if falta: sys.exit(f'ERRO: variáveis ausentes: {falta}')
NR = len(REP)
if NR:
    a0, w0 = pos[REP[0]]
    contig = all(pos[REP[i]][0] == a0 + i * w0 and pos[REP[i]][1] == w0 for i in range(NR))
    if not contig: sys.exit('ERRO: pesos replicados não contíguos no layout')
TAM = 'V4016' if 'V4016' in pos else None
CNPJ = 'V4019' if 'V4019' in pos else None

def num(l, v):
    a, n = pos[v]; s = l[a:a+n].strip()
    try: return float(s) if s and s != '.' else None
    except ValueError: return None
def txt(l, v):
    a, n = pos[v]; return l[a:a+n].strip()

# ---------------------------------------------------------------- leitura PNAD
z = zipfile.ZipFile(zpath)
dname = max(z.namelist(), key=lambda n: z.getinfo(n).file_size)
uid_de = {}
U = []          # unidades de renda (dicionários)
R = None        # matriz de pesos replicados por unidade (soma das pessoas)
buf_raw, buf_uid = [], []
def descarrega():
    global R
    if not buf_raw: return
    M = np.frombuffer(b''.join(buf_raw), dtype=f'S{w0}').astype(np.float32).reshape(-1, NR)
    need = max(buf_uid) + 1
    if R is None: R = np.zeros((max(need, 200000), NR), np.float32)
    elif R.shape[0] < need: R = np.vstack([R, np.zeros((need, NR), np.float32)])
    np.add.at(R, np.array(buf_uid), M)
    buf_raw.clear(); buf_uid.clear()

n = 0
with z.open(dname) as f:
    for bl in f:
        n += 1
        l = bl.decode('latin-1')
        cond = num(l, 'V2005')
        dom = (txt(l, 'UPA'), txt(l, 'V1008'), txt(l, 'V1014'))
        key = dom + (('P%d' % n,) if cond == 17 else ('D',) if (cond or 0) >= 18 else ('',))
        if key not in uid_de:
            uid_de[key] = len(U)
            U.append({'W': 0.0, 'n': 0, 'lab': 0.0, 'out': defaultdict(float), 'emp': False, 'tam': 0,
                      'top_inc': 0.0, 'top_pos': None, 'top_cnpj': None, 'papel': defaultdict(float)})
        u = uid_de[key]; h = U[u]
        w = num(l, 'V1032') or 0.0
        lab = num(l, 'VD4019') or 0.0
        po = num(l, 'VD4009')
        h['W'] += w; h['n'] += 1; h['lab'] += lab
        ind, capp = lab, 0.0
        for v in OUTRAS:
            x = num(l, v) or 0.0
            h['out'][v] += x; ind += x
            if v in ('V5007A2', 'V5008A2'): capp += x
        if po == 8:
            h['emp'] = True
            if TAM: h['tam'] = max(h['tam'], int(num(l, TAM) or 0))
        if po is not None and lab > h['top_inc']:
            h['top_inc'], h['top_pos'] = lab, int(po)
            h['top_cnpj'] = num(l, CNPJ) if CNPJ else None
        papel = ('prop' if po == 8 or (ind > 0 and capp >= 0.5 * ind) else
                 'trab' if lab > 0 else 'outra' if ind > 0 else 'dep')
        h['papel'][papel] += w
        if NR:
            buf_raw.append(bl[a0:a0 + NR * w0]); buf_uid.append(u)
            if len(buf_raw) >= 20000: descarrega()
descarrega()
NU = len(U)
R = R[:NU] if NR else np.zeros((NU, 0))
print(f'Registros: {n:,} | unidades de renda: {NU:,} | pesos replicados: {NR}'.replace(',', '.'))

# ---------------------------------------------------------------- classes PNAD
W = np.array([h['W'] for h in U])
PC = np.zeros(NU); TOT = np.zeros(NU)
grupo = {}       # nome -> conjunto de índices
def poe(nome, i): grupo.setdefault(nome, []).append(i)
for i, h in enumerate(U):
    tot = h['lab'] + sum(h['out'].values())
    TOT[i] = tot; PC[i] = tot / h['n']
    cap = h['out']['V5007A2'] + h['out']['V5008A2']
    if h['emp'] or (tot > 0 and cap >= 0.5 * tot):
        poe('A', i)
        k = ('A5' if not h['emp'] else 'A1' if h['tam'] == 1 else 'A2' if h['tam'] in (2, 3)
             else 'A3' if h['tam'] == 4 else 'A4')
        poe(k, i)
        if k == 'A1': poe('PB', i)
        else: poe('GB', i)
    elif h['lab'] > 0:
        poe('B', i); poe('TRAB', i)
        if h['top_pos'] == 9:
            if h['top_cnpj'] == 1: poe('B_cp_cnpj', i); poe('PB', i); grupo['TRAB'].pop()
            else: poe('B_cp_inf', i)
        else: poe('B_assal', i)
    elif tot > 0: poe('C', i); poe('TRAB', i)
    else: poe('D', i); poe('TRAB', i)
grupo = {k: np.array(v, dtype=int) for k, v in grupo.items()}

# ---------------------------------------------------------------- topo da Receita
import openpyxl
def norm(s):
    s = unicodedata.normalize('NFKD', str(s)).encode('ascii', 'ignore').decode().lower()
    return re.sub(r'\s+', ' ', s).strip()
def fnum(v):
    if v in (None, ''): return 0.0
    if isinstance(v, (int, float)): return float(v)
    try: return float(str(v).replace('.', '').replace(',', '.'))
    except ValueError: return 0.0
wb = openpyxl.load_workbook(xlpath, read_only=True, data_only=True)
aba = next(t for t in wb.sheetnames if t.upper().startswith('BR') and t.upper().endswith('IV'))
rows = [list(r) for r in wb[aba].iter_rows(values_only=True)]
hh = next(i for i, r in enumerate(rows[:20]) if any(norm(v) == 'centil' for v in r if v))
ncol = max(len(r) for r in rows[hh:hh + 3])
grp, g = [], ''
for c in range(ncol):
    v = rows[hh][c] if c < len(rows[hh]) else None
    if v not in (None, ''): g = norm(v)
    grp.append(g)
sub = [norm(rows[hh+1][c]) if c < len(rows[hh+1]) and rows[hh+1][c] not in (None, '') else '' for c in range(ncol)]
nomes = [(sub[c] or grp[c]) + ' || ' + grp[c] for c in range(ncol)]
QUER = [('cent', ['centil ||']), ('decl', ['quantidade de contribu']), ('rb', ['soma de rb3', 'soma da rb3']),
        ('lucdiv', ['lucros e dividendos']), ('simples', ['simples']), ('jcp', ['juros sobre capital']),
        ('aplic', ['aplicacoes financeiras']), ('ganho', ['ganhos de capital']), ('rvar', ['renda variavel']),
        ('pj', ['pessoa juridica pelo titular', 'pessoa juridica pelo tit']), ('decimo', ['13']),
        ('plr', ['participacao nos lucros', 'plr']), ('ndep', ['quantidade de dependentes'])]
col = {}
for k, pads in QUER:
    for c in range(ncol):
        if c not in col.values() and any(p in nomes[c] for p in pads):
            col[k] = c; break
falta = [k for k in ('cent', 'decl', 'rb', 'lucdiv', 'ndep') if k not in col]
if falta: sys.exit(f'ERRO: colunas não achadas na planilha {aba}: {falta}')
fat = {}
for r in rows[hh + 2:]:
    try: i = int(fnum(r[col['cent']]))
    except Exception: continue
    if i: fat[i] = {k: fnum(r[c]) if c < len(r) else 0.0 for k, c in col.items()}

def fatias(corte):
    """linhas da Receita que compõem o topo: 2% = C99 + 99,0..100 ; 1% ; 0,5%"""
    finas = [i for i in range(101, 110)] + [i for i in range(111, 121)]   # 99,0..99,9 em 0,1 e 99,9..100 em 0,01
    if corte >= 2: return [99] + finas
    if corte >= 1: return finas
    return [i for i in range(106, 110)] + [i for i in range(111, 121)]
def rot(i):
    if i <= 100: return f'{i-1}–{i}%'
    if i <= 110: return f'{98.9 + (i-100)/10:.1f}–{99 + (i-100)/10:.1f}%'
    return f'{99.89 + (i-110)/100:.2f}–{99.9 + (i-110)/100:.2f}%'

def topo(corte):
    out = []
    for i in fatias(corte):
        d = fat[i]
        pess = d['decl'] + d['ndep']
        capital = d.get('lucdiv', 0) + d.get('jcp', 0) + d.get('simples', 0) + d.get('aplic', 0) + d.get('ganho', 0) + d.get('rvar', 0)
        trabalho = d.get('pj', 0) + d.get('decimo', 0) + d.get('plr', 0)
        out.append({'i': i, 'rot': rot(i), 'decl': d['decl'], 'dep': d['ndep'], 'pess': pess,
                    'pc': d['rb'] / 12 / pess, 'rb': d['rb'], 'cap': capital, 'trab': trabalho,
                    'classe': 'A' if capital >= 0.5 * d['rb'] else 'B'})
    return out

# ---------------------------------------------------------------- combinação
def montar(corte):
    T = topo(corte)
    alvo = sum(t['pess'] for t in T)
    ordem = np.argsort(-PC)
    cum = np.cumsum(W[ordem])
    k = int(np.searchsorted(cum, alvo)) + 1
    fora = np.zeros(NU, bool); fora[ordem[:k]] = True
    return T, fora, PC[ordem[k-1]], PC[ordem[k]] if k < NU else 0

def estat(vals, wm, wr):
    """média, mediana e erros-padrão pelos replicados"""
    if len(vals) == 0 or wm.sum() <= 0: return None
    o = np.argsort(vals, kind='stable'); v = vals[o]
    def med(w):
        c = np.cumsum(w); return v[min(np.searchsorted(c, 0.5 * c[-1]), len(v) - 1)]
    me = float((vals * wm).sum() / wm.sum()); md = float(med(wm[o]))
    if wr.shape[1]:
        mer = (vals[:, None] * wr).sum(0) / wr.sum(0)
        C = np.cumsum(wr[o], axis=0)
        idx = np.minimum((C < 0.5 * C[-1]).sum(0), len(v) - 1)
        mdr = v[idx]
        se_me = float(np.sqrt(((mer - me) ** 2).mean())); se_md = float(np.sqrt(((mdr - md) ** 2).mean()))
    else: se_me = se_md = 0.0
    return me, md, se_me, se_md

def brl(x): return f'{x:,.0f}'.replace(',', '.')
def hab(x): return f'{x:,.0f}'.replace(',', '.')

def tabela(corte, imprimir=True):
    T, fora, pc_corte, pc_seg = montar(corte)
    dentro = ~fora
    # vetores combinados: unidades PNAD que ficam + fatias da Receita
    vals = np.concatenate([PC[dentro], [t['pc'] for t in T]])
    wm = np.concatenate([W[dentro], [t['pess'] for t in T]])
    wr = np.concatenate([R[dentro], np.repeat(np.array([[t['pess']] for t in T]), R.shape[1], axis=1)]) if NR else np.zeros((len(vals), 0))
    nP = int(dentro.sum())
    mapa = -np.ones(NU, int); mapa[np.where(dentro)[0]] = np.arange(nP)
    def idx(nome_pnad=(), topo_classe=None):
        partes = []
        for nm in nome_pnad:
            g = grupo.get(nm, np.array([], int))
            m = mapa[g]; partes.append(m[m >= 0])
        if topo_classe:
            partes.append(np.array([nP + j for j, t in enumerate(T) if t['classe'] in topo_classe], int))
        return np.unique(np.concatenate(partes)) if partes else np.array([], int)
    pop = wm.sum(); massa = (vals * wm).sum()
    linhas = []
    def linha(rotulo, ix):
        if len(ix) == 0: return None
        s = estat(vals[ix], wm[ix], wr[ix])
        if not s: return None
        tw = wm[ix].sum(); sh = (vals[ix] * wm[ix]).sum() / massa
        me, md, sme, smd = s
        r = (rotulo, tw, sh, me, md, sme, smd)
        linhas.append(r)
        if imprimir:
            m_ano = (vals[ix] * wm[ix]).sum() * 12
            print(f'{rotulo:<52}{100*tw/pop:6.1f}% {hab(tw):>12} {bi(m_ano):>9} {100*sh:6.1f}% {100*m_ano/(massa*12+EXTRA):6.1f}%'
                  f' {brl(me):>9} ±{brl(1.96*sme):<7} {brl(md):>8} ±{brl(1.96*smd):<6}')
        return r
    if imprimir:
        print(f'\nCORTE: {corte:g}% dos declarantes do topo ({hab(sum(t["decl"] for t in T))} declarações, '
              f'{hab(sum(t["pess"] for t in T))} pessoas com dependentes) substituem as unidades da PNAD com '
              f'renda per capita acima de R$ {brl(pc_corte)}')
        print(f'   continuidade: menor per capita das fatias da Receita = R$ {brl(min(t["pc"] for t in T))} | '
              f'maior per capita que ficou na PNAD = R$ {brl(pc_seg)}')
        print(f'\n{"":<52}{"pop.":>7} {"habitantes":>12} {"R$ bi/ano":>9} {"% fam.":>7} {"% tudo":>7} {"média":>9} {"(IC 95%)":<8} {"mediana":>8} {"(IC 95%)":<7}')
        print(f'{"":<52}{"":>7} {"":>12} {"":>9} {"":>7} {"":>7} {"mensal per capita":>27}')
    tudo = np.arange(len(vals))
    linha('POPULAÇÃO TODA', tudo)
    if imprimir: print()
    linha('A. Vivem de capital', idx(('A',), 'A'))
    linha('   A1. pequena burguesia empregadora (1–5 empreg.)', idx(('A1',)))
    linha('   A2. média burguesia (6–50 empregados)', idx(('A2',)))
    linha('   A3. grande burguesia na PNAD (51+ empregados)', idx(('A3',)))
    linha('   A4. empregador sem faixa informada', idx(('A4',)))
    linha('   A5. rentistas na PNAD', idx(('A5',)))
    linha('   A6. topo da Receita com renda de capital ≥50%', idx((), 'A'))
    linha('B. Vivem de renda do trabalho', idx(('B',), 'B'))
    linha('   assalariados (privados, públicos, domésticos)', idx(('B_assal',)))
    linha('   conta própria com CNPJ', idx(('B_cp_cnpj',)))
    linha('   conta própria sem CNPJ (informal)', idx(('B_cp_inf',)))
    linha('   topo da Receita com renda do trabalho >50%', idx((), 'B'))
    linha('C. Só renda que não é do trabalho', idx(('C',)))
    linha('D. Sem renda nenhuma', idx(('D',)))
    if imprimir: print('\nCLASSES RESUMIDAS')
    linha('Grande e média burguesia, rentistas, topo de capital', idx(('GB',), 'A'))
    linha('Pequena burguesia ampla (A1 + conta própria c/ CNPJ)', idx(('PB',)))
    linha('Trabalhadores e famílias (B, C, D, exceto c/ CNPJ)', idx(('TRAB',), 'B'))
    if imprimir:
        total_geral = massa * 12 + EXTRA
        tf = massa * 12
        tg = tf + EXTRA
        L = 62
        print('\n\nTABELA À PARTE — o que não entrou nas estatísticas acima')
        print('(não conta na população, nas médias, nas medianas nem em "% fam."; entra só no total geral)\n')
        print(f'{"":<{L}} {"R$ bi/ano":>10} {"% do total geral":>17}')
        print(f'{"Renda realizada das famílias residentes (tabela acima)":<{L}} {bi(tf):>10} {100*tf/tg:>16.1f}%')
        for nome, v, nm in FORA:
            extra = '' if nm == 12 else f'  ({nm} meses)'
            print(f'{nome:<{L}} {bi(v):>10} {100*v/tg:>16.1f}%{extra}')
        print(f'{"Lucros retidos por empresas nacionais":<{L}} {"sem dado":>10} {"":>17}  (CEI não publicadas)')
        print(f'{"-"*L} {"-"*10} {"-"*17}')
        print(f'{"TOTAL GERAL":<{L}} {bi(tg):>10} {100.0:>16.1f}%')
        print(f'\nnota: lucros, dividendos e JCP recebidos por residentes (DIRPF) = R$ {bi(DIV_RES)} bi/ano;'
              f' já estão dentro da renda das famílias ({100*DIV_RES/tf:.1f}% dela) e não são somados de novo.')
    if imprimir:
        print('\n   fatias da Receita usadas (renda per capita mensal, pessoas com dependentes, classe pela composição):')
        for t in T:
            print(f'     {t["rot"]:<14} {hab(t["decl"]):>8} decl. {hab(t["pess"]):>9} pessoas  per capita R$ {brl(t["pc"]):>11}'
                  f'  capital {100*t["cap"]/t["rb"]:4.0f}% trabalho {100*t["trab"]/t["rb"]:4.0f}% -> {t["classe"]}')
    return {r[0]: r for r in linhas}

# ---------------------------------------------------------------- fora das estatísticas (Banco Central)
def serie(c):
    try:
        with urllib.request.urlopen(f'https://api.bcb.gov.br/dados/serie/bcdata.sgs.{c}/dados?formato=json'
                                    f'&dataInicial=01/01/{ANO}&dataFinal=31/12/{ANO}', timeout=60) as r:
            return {int(o['data'][3:5]): float(o['valor']) for o in json.loads(r.read())}
    except Exception as e:
        print(f'   ! série {c}: {e}'); return {}
cambio = serie(3698)
FORA = []
for c, nome in [('22814', 'Lucros e dividendos remetidos ao exterior (invest. direto)'),
                ('22826', 'Lucros e dividendos pagos a estrangeiros (carteira)'),
                ('22817', 'Lucros reinvestidos de multinacionais (retidos)')]:
    sr = serie(c)
    FORA.append((nome, sum(v * cambio.get(m, 0) for m, v in sr.items()) * 1e6, len(sr)))
EXTRA = sum(v for _, v, _ in FORA)
DIV_RES = sum(fat[i].get('lucdiv', 0) + fat[i].get('jcp', 0) for i in range(1, 101))

def bi(x): return f'{x/1e9:,.1f}'.replace(',', 'X').replace('.', ',').replace('X', '.')

# ---------------------------------------------------------------- saídas
print(f'\nRENDA DOMICILIAR PER CAPITA POR CLASSE — PNAD Contínua {ANO} + DIRPF AC{ANO}, R$ nominais/mês')
print('Renda realizada pelas famílias residentes; lucros retidos e remessas ao exterior ficam fora (ver conta à parte).')
print('IC 95% = ±1,96 erro-padrão pelos pesos replicados da PNAD.')
base = tabela(CORTE)

# ---------------------------------------------------------------- visão integrada com estrangeiros
def massa_de(r): return r[1] * r[3] * 12
GB = massa_de(base['Grande e média burguesia, rentistas, topo de capital'])
PBm = massa_de(base['Pequena burguesia ampla (A1 + conta própria c/ CNPJ)'])
TRm = massa_de(base['Trabalhadores e famílias (B, C, D, exceto c/ CNPJ)'])
popg = base['POPULAÇÃO TODA'][1]
FAM = massa_de(base['POPULAÇÃO TODA'])
EST = FORA[0][1] + FORA[1][1]       # dividendos remetidos (IDP) + pagos (carteira)
REINV = FORA[2][1]
REAL = FAM + EST; GER = REAL + REINV
L = 58
print('\n\nVISÃO INTEGRADA COM OS CAPITALISTAS ESTRANGEIROS (R$ bilhões/ano)')
print('"% realizada" = renda que chegou a alguém (famílias residentes + pagamentos a estrangeiros);')
print('lucros reinvestidos ainda não distribuídos entram só no total geral.\n')
print(f'{"":<{L}} {"pessoas":>12} {"R$ bi/ano":>10} {"% realizada":>12} {"% total geral":>14}')
def lin(rot, pess, v, real=True):
    pr = f'{100*v/REAL:>11.1f}%' if real else f'{"—":>12}'
    print(f'{rot:<{L}} {pess:>12} {bi(v):>10} {pr} {100*v/GER:>13.1f}%')
lin('Grande e média burguesia residente, rentistas, topo', hab(base['Grande e média burguesia, rentistas, topo de capital'][1]), GB)
lin('Capitalistas estrangeiros (dividendos remetidos e pagos)', '—', EST)
lin('= Capital realizado (residente + estrangeiro)', '', GB + EST)
lin('Pequena burguesia ampla', hab(base['Pequena burguesia ampla (A1 + conta própria c/ CNPJ)'][1]), PBm)
lin('Trabalhadores e famílias', hab(base['Trabalhadores e famílias (B, C, D, exceto c/ CNPJ)'][1]), TRm)
lin('TOTAL REALIZADO', hab(popg), REAL)
lin('Lucros reinvestidos de multinacionais (retidos)', '—', REINV, real=False)
print(f'{"Lucros retidos por empresas nacionais":<{L}} {"—":>12} {"sem dado":>10}')
lin('TOTAL GERAL', '', GER, real=False)
print(f'\nCapital incluindo o reinvestido estrangeiro: R$ {bi(GB + EST + REINV)} bi = {100*(GB + EST + REINV)/GER:.1f}% do total geral.')
print('nota: "estrangeiros" segue o Balanço de Pagamentos (residência do recebedor); inclui offshores e fundos')
print('      no exterior controlados por brasileiros.')

print('\n\nSEM CORREÇÃO (só PNAD), para comparação')
vals0, wm0 = PC, W
pop0, massa0 = wm0.sum(), (vals0 * wm0).sum()
for rotulo, nm in [('POPULAÇÃO TODA', None), ('Grande e média burguesia, rentistas', 'GB'),
                   ('Pequena burguesia ampla', 'PB'), ('Trabalhadores e famílias', 'TRAB')]:
    ix = np.arange(NU) if nm is None else grupo[nm]
    s = estat(vals0[ix], wm0[ix], R[ix])
    print(f'{rotulo:<52}{100*wm0[ix].sum()/pop0:6.1f}% R$ {bi((vals0[ix]*wm0[ix]).sum()*12):>7} bi/ano {100*(vals0[ix]*wm0[ix]).sum()/massa0:6.1f}% da renda'
          f'  média {brl(s[0]):>8}  mediana {brl(s[1]):>7}')

print('\n\nSENSIBILIDADE AO CORTE (participação na renda das famílias, média mensal per capita, massa anual)')
CH = ['POPULAÇÃO TODA', 'Grande e média burguesia, rentistas, topo de capital',
      'Pequena burguesia ampla (A1 + conta própria c/ CNPJ)', 'Trabalhadores e famílias (B, C, D, exceto c/ CNPJ)']
print(f'{"":<54}' + ''.join(f'{"corte "+format(c,"g")+"%":>34}' for c in (0.5, 1, 2)))
print(f'{"":<54}' + ''.join(f'{"% fam. | média | R$/ano":>34}' for c in (0.5, 1, 2)))
res = {c: (base if c == CORTE else tabela(c, imprimir=False)) for c in (0.5, 1, 2)}
for ch in CH:
    cel = ''
    for c in (0.5, 1, 2):
        r = res[c].get(ch)
        cel += f'{(f"{100*r[2]:.1f}% | R$ {brl(r[3])} | {bi(r[1]*r[3]*12)} bi" if r else "-"):>34}'
    print(f'{ch[:52]:<54}{cel}')

print('\nOK: cálculo concluído')
PY
