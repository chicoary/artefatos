#!/bin/zsh
# rz: leitura rede=ftp.ibge.gov.br escreve=~/Downloads/pnadc-cache
#
# renda-classe-pnadc.zsh
# Renda domiciliar per capita (média e mediana) da população toda e de quem
# vive da venda da força de trabalho, a partir dos microdados da PNAD Contínua
# (1ª visita anual, rendimento de todas as fontes), ano mais recente no FTP do IBGE.
#
# Uso: zsh renda-classe-pnadc.zsh [ANO]      (sem ANO: o mais recente)
# Os arquivos baixados ficam em ~/Downloads/pnadc-cache e são reaproveitados.

set -e
setopt pipefail

BASE="https://ftp.ibge.gov.br/Trabalho_e_Rendimento/Pesquisa_Nacional_por_Amostra_de_Domicilios_continua/Anual/Microdados/Visita/Visita_1"
CACHE="$HOME/Downloads/pnadc-cache"
mkdir -p "$CACHE"

command -v python3 >/dev/null || { echo "ERRO: python3 não encontrado (instale as Command Line Tools: xcode-select --install)"; exit 1; }

ANO="${1:-}"

echo "== Listando microdados no FTP do IBGE"
DADOS_LIST=$(curl -fsSL "$BASE/Dados/") || { echo "ERRO: não consegui ler $BASE/Dados/"; exit 1; }
if [[ -z "$ANO" ]]; then
  ZIPNAME=$(print -r -- "$DADOS_LIST" | grep -oE 'PNADC_[0-9]{4}_visita1[A-Za-z0-9_]*\.zip' | sort -u | tail -1)
else
  ZIPNAME=$(print -r -- "$DADOS_LIST" | grep -oE "PNADC_${ANO}_visita1[A-Za-z0-9_]*\.zip" | sort -u | tail -1)
fi
[[ -n "$ZIPNAME" ]] || { echo "ERRO: nenhum arquivo PNADC_*_visita1*.zip encontrado em $BASE/Dados/"; exit 1; }
ANO=$(print -r -- "$ZIPNAME" | grep -oE '[0-9]{4}' | head -1)
echo "   arquivo de dados: $ZIPNAME (ano $ANO)"

if [[ ! -s "$CACHE/$ZIPNAME" ]]; then
  echo "== Baixando $ZIPNAME (algumas centenas de MB)"
  curl -fL --retry 3 -o "$CACHE/$ZIPNAME.part" "$BASE/Dados/$ZIPNAME"
  mv "$CACHE/$ZIPNAME.part" "$CACHE/$ZIPNAME"
else
  echo "   já está no cache"
fi

echo "== Procurando o arquivo input (layout) na documentação"
DOC_LIST=$(curl -fsSL "$BASE/Documentacao/") || { echo "ERRO: não consegui ler $BASE/Documentacao/"; exit 1; }
INPUTNAME=$(print -r -- "$DOC_LIST" | grep -oE "input_PNADC_${ANO}_visita1[A-Za-z0-9_]*\.txt" | sort -u | tail -1 || true)
INPUT=""
if [[ -n "$INPUTNAME" ]]; then
  [[ -s "$CACHE/$INPUTNAME" ]] || curl -fL --retry 3 -o "$CACHE/$INPUTNAME" "$BASE/Documentacao/$INPUTNAME"
  INPUT="$CACHE/$INPUTNAME"
else
  # alguns anos trazem o input dentro de um zip de documentação
  for z in $(print -r -- "$DOC_LIST" | grep -oE '[A-Za-z0-9_]+\.zip' | sort -u); do
    [[ -s "$CACHE/$z" ]] || curl -fL --retry 3 -o "$CACHE/$z" "$BASE/Documentacao/$z"
    d="$CACHE/${z%.zip}"
    mkdir -p "$d"; unzip -oq "$CACHE/$z" -d "$d"
    cand=$(find "$d" -iname "input*${ANO}*visita1*.txt" | head -1)
    [[ -z "$cand" ]] && cand=$(find "$d" -iname "input*visita1*.txt" | head -1)
    if [[ -n "$cand" ]]; then INPUT="$cand"; break; fi
  done
fi
[[ -n "$INPUT" && -s "$INPUT" ]] || { echo "ERRO: arquivo input do ano $ANO não encontrado em $BASE/Documentacao/"; exit 1; }
echo "   layout: ${INPUT:t}"

echo "== Calculando (leva de 1 a 3 minutos)"
python3 - "$CACHE/$ZIPNAME" "$INPUT" "$ANO" <<'PY'
import sys, re, zipfile, io
from collections import defaultdict

zpath, inpath, ano = sys.argv[1], sys.argv[2], sys.argv[3]

# ---------- layout (arquivo input no formato SAS: @0001 Ano $4. /* ... */)
raw = open(inpath, 'rb').read().decode('latin-1')
pos = {}
for m in re.finditer(r'@\s*(\d+)\s+([A-Za-z0-9_]+)\s+\$?\s*(\d+)\.', raw):
    pos[m.group(2).upper()] = (int(m.group(1)) - 1, int(m.group(3)))

def need(*names):
    for n in names:
        if n in pos: return n
    return None

W = need('V1032', 'V1031')
OUTRAS = ['V5001A2','V5002A2','V5003A2','V5004A2','V5005A2','V5006A2','V5007A2','V5008A2']
faltam = [v for v in ['UPA','V1008','V1014','V2005','VD4009','VD4019','VD5008'] + OUTRAS if v not in pos]
if W is None or faltam:
    print('ERRO: variáveis ausentes no layout:', faltam or 'peso V1032/V1031')
    print('Variáveis V50*/VD5* disponíveis:', sorted(k for k in pos if k.startswith(('V50','VD5'))))
    sys.exit(1)

TAM = 'V4016' if 'V4016' in pos else None     # faixa de nº de empregados do empregador
CNPJ = 'V4019' if 'V4019' in pos else None    # negócio registrado no CNPJ (1 sim, 2 não)
if not TAM or not CNPJ:
    print('AVISO: sem V4016 ou V4019 no layout; variáveis V401*/V402* disponíveis:',
          sorted(k for k in pos if k.startswith(('V401', 'V402'))))

def num(line, var):
    a, n = pos[var]
    s = line[a:a+n].strip()
    if not s or s == '.': return None
    try: return float(s)
    except ValueError: return None

def txt(line, var):
    a, n = pos[var]
    return line[a:a+n].strip()

# ---------- leitura dos microdados
# Unidade de renda: o domicílio. Pensionistas (V2005=17) formam cada um a sua
# própria unidade; empregado doméstico residente e seus parentes (18, 19), outra.
# Assim todo morador entra em alguma unidade e a soma dos pesos fecha com a população.
z = zipfile.ZipFile(zpath)
dname = max(z.namelist(), key=lambda n: z.getinfo(n).file_size)
def novo():
    return {'w': 0.0, 'n': 0, 'w_sem': 0.0, 'lab': 0.0, 'outras': defaultdict(float),
            'emp': False, 'top_inc': 0.0, 'top_pos': None, 'vd5008': None, 'pesos': [], 'papeis': [], 'tam_max': 0, 'top_cnpj': None}
uni = defaultdict(novo)
n = 0
with z.open(dname) as f:
    for bline in io.TextIOWrapper(f, encoding='latin-1'):
        n += 1
        cond = num(bline, 'V2005')
        dom = (txt(bline, 'UPA'), txt(bline, 'V1008'), txt(bline, 'V1014'))
        if cond is not None and cond == 17:
            key = dom + ('P%d' % n,)
        elif cond is not None and cond >= 18:
            key = dom + ('D',)
        else:
            key = dom + ('',)
        w = num(bline, W) or 0.0
        lab = num(bline, 'VD4019') or 0.0
        pos_ocup = num(bline, 'VD4009')
        h = uni[key]
        h['pesos'].append(w); h['w'] += w; h['n'] += 1
        h['lab'] += lab
        ind = lab
        cap_p = 0.0
        for v in OUTRAS:
            x = num(bline, v) or 0.0
            h['outras'][v] += x
            ind += x
            if v in ('V5007A2', 'V5008A2'): cap_p += x
        if ind <= 0:
            h['w_sem'] += w
        # papel da própria pessoa
        if pos_ocup == 8 or (ind > 0 and cap_p >= 0.5 * ind): papel = 'prop'
        elif lab > 0: papel = 'trab'
        elif ind > 0: papel = 'outra'
        else: papel = 'dep'
        h['papeis'].append((w, papel))
        if pos_ocup == 8:
            h['emp'] = True
            t = int(num(bline, TAM) or 0) if TAM else 0
            h['tam_max'] = max(h['tam_max'], t)
        if pos_ocup is not None and lab > h['top_inc']:
            h['top_inc'], h['top_pos'] = lab, int(pos_ocup)
            h['top_cnpj'] = num(bline, CNPJ) if CNPJ else None
        if key[3] == '' and h['vd5008'] is None:
            h['vd5008'] = num(bline, 'VD5008')

print(f'Registros lidos: {n:,}  | unidades de renda: {len(uni):,}  | peso: {W}'.replace(',', '.'))

# ---------- estatísticas ponderadas
def wstats(pares):
    pares = [p for p in pares if p[0] > 0]
    if not pares: return None
    tw = sum(w for w, _ in pares)
    media = sum(w * x for w, x in pares) / tw
    pares.sort(key=lambda p: p[1])
    acc = 0.0
    for w, x in pares:
        acc += w
        if acc >= 0.5 * tw: med = x; break
    return tw, media, med

POS_NOME = {1:'empregado privado c/ carteira', 2:'empregado privado s/ carteira', 3:'doméstico c/ carteira',
            4:'doméstico s/ carteira', 5:'setor público c/ carteira', 6:'setor público s/ carteira',
            7:'militar ou estatutário', 10:'trabalhador familiar auxiliar', 9:'conta própria'}
FONTE_NOME = {'V5004A2':'aposentadoria ou pensão', 'V5001A2':'BPC-LOAS', 'V5002A2':'Bolsa Família',
              'V5003A2':'outros programas sociais', 'V5005A2':'seguro-desemprego/defeso',
              'V5006A2':'pensão alimentícia, doação, mesada', 'V5007A2':'aluguel/arrendamento (<50%)',
              'V5008A2':'outros (poupança, aplicações, bolsas)'}

grupos = defaultdict(list)   # chave -> [(peso, pc)]
sem = defaultdict(float)     # chave -> peso de pessoas sem renda própria
amostra = defaultdict(int)   # chave -> nº de unidades entrevistadas
check = []
def poe(chave, h, pc):
    for w in h['pesos']: grupos[chave].append((w, pc))
    sem[chave] += h['w_sem']
    amostra[chave] += 1
    if isinstance(chave, str):
        for w, p in h['papeis']:
            grupos[(chave, 'papel', p)].append((w, pc))
            if p == 'dep': sem[(chave, 'papel', p)] += w
        for p in {p for _, p in h['papeis']}:
            amostra[(chave, 'papel', p)] += 1

for h in uni.values():
    tot = h['lab'] + sum(h['outras'].values())
    pc = tot / h['n']
    capital = h['outras']['V5007A2'] + h['outras']['V5008A2']
    poe('T', h, pc)
    if h['vd5008'] is not None:
        for w in h['pesos']: check.append((w, h['vd5008']))
    if h['emp'] or (tot > 0 and capital >= 0.5 * tot):
        poe('A', h, pc)
        if not h['emp']: poe('A_rent', h, pc)
        elif h['tam_max'] == 1: poe('A_peq', h, pc); poe('PB', h, pc)
        elif h['tam_max'] in (2, 3): poe('A_med', h, pc)
        elif h['tam_max'] == 4: poe('A_gra', h, pc)
        else: poe('A_sem', h, pc)
    else:
        poe('NAOCAP', h, pc)
        if h['lab'] > 0:
            poe('B', h, pc); poe(('B', h['top_pos']), h, pc)
            if h['top_pos'] == 9:
                poe(('B', 9, 'cnpj' if h['top_cnpj'] == 1 else 'sem'), h, pc)
                if h['top_cnpj'] == 1: poe('PB', h, pc)
            if h['top_pos'] != 9: poe('B_sem_cp', h, pc)
        elif tot > 0:
            fonte = max(h['outras'], key=lambda v: h['outras'][v])
            poe('C', h, pc); poe(('C', fonte), h, pc)
        else:
            poe('D', h, pc)

def brl(x): return f'R$ {x:,.0f}'.replace(',', '.')
def hab(x): return f'{x:,.0f}'.replace(',', '.')
pop = sum(w for w, _ in grupos['T'])

PAPEL_NOME = [('prop', 'proprietários (empregador ou ≥50% capital próprio)'),
              ('trab', 'trabalham (têm renda do trabalho)'),
              ('outra', 'outra renda própria (aposentadoria, benefício...)'),
              ('dep', 'dependentes sem renda (filhos, cônjuges, idosos...)')]
def papeis(chave):
    print('   quem são, pela renda de cada pessoa:')
    for p, nome in PAPEL_NOME:
        linha('     ' + nome, (chave, 'papel', p))

def linha(rot, chave):
    s = wstats(grupos[chave])
    if not s: return 0.0
    tw, me, md = s
    print(f'{rot:<56} {100*tw/pop:5.1f}%  {hab(tw):>12}  {hab(sem[chave]):>12}  {brl(me):>10}  {brl(md):>10}  {hab(amostra[chave]):>8}')
    return tw

print(f'\nRENDA DOMICILIAR PER CAPITA — PNAD Contínua {ano}, 1ª visita, R$ nominais/mês')
print('Cada morador (criança, cônjuge, idoso, desempregado...) recebe a renda total do domicílio')
print('dividida pelo número de moradores. Os grupos A, B, C e D são excludentes e somam a população.\n')
print(f'{"":<56} {"pop.":>6}  {"habitantes":>12}  {"sem renda":>12}  {"média":>10}  {"mediana":>10}  {"amostra":>8}')
print(f'{"":<56} {"":>6}  {"":>12}  {"própria":>12}  {"":>10}  {"":>10}  {"(domic.)":>8}')
linha('POPULAÇÃO TODA', 'T')
print()
a = linha('A. Vivem de capital (empregador ou ≥50% aluguel/juros)', 'A')
papeis('A')
print('   por fração, pelo maior empregador do domicílio:')
for k, nome in [('A_peq', 'A1. pequena burguesia empregadora (1 a 5 empregados)'),
                ('A_med', 'A2. média burguesia (6 a 50 empregados)'),
                ('A_gra', 'A3. grande burguesia (51 ou mais empregados)'),
                ('A_sem', 'A4. empregador sem faixa informada'),
                ('A_rent', 'A5. rentistas (≥50% aluguel/juros, sem empregar)')]:
    if linha('  ' + nome, k):
        papeis(k)
print()
b = linha('B. Vivem de renda do trabalho (sem capital)', 'B')
papeis('B')
print('   pela posição de quem tem a maior renda do trabalho:')
for k in [1,2,3,4,5,6,7,10,9]:
    linha('     ' + POS_NOME[k], ('B', k))
    if k == 9:
        linha('       com CNPJ (pequena burguesia sem empregados)', ('B', 9, 'cnpj'))
        linha('       sem CNPJ (informal)', ('B', 9, 'sem'))
linha('   B sem os domicílios chefiados por conta própria', 'B_sem_cp')
print()
c = linha('C. Só renda que não é do trabalho (nem capital)', 'C')
papeis('C')
print('   pela principal fonte do domicílio:')
for v in ['V5004A2','V5001A2','V5002A2','V5003A2','V5005A2','V5006A2','V5007A2','V5008A2']:
    linha('     ' + FONTE_NOME[v], ('C', v))
print()
d = linha('D. Domicílios sem renda nenhuma', 'D')
print()
linha('B + C + D: todos que não vivem de capital', 'NAOCAP')
papeis('NAOCAP')
print()
linha('Pequena burguesia ampla (A1 + conta própria c/ CNPJ)', 'PB')
papeis('PB')
print(f'\nFechamento: A+B+C+D = {hab(a+b+c+d)} habitantes | população estimada pela PNAD = {hab(pop)}')

s = wstats(check)
if s: print(f'Conferência: média de VD5008 (per capita do IBGE, sem pensionistas e domésticos residentes) = {brl(s[1])}')
print('\nOK: cálculo concluído')
PY
