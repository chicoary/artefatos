#!/bin/zsh
# rz: leitura escreve=~/Downloads/pnadc-cache rede=ftp.ibge.gov.br rede=www.gov.br rede=api.bcb.gov.br
#
# reconhecer-fontes-renda-2.zsh — segunda rodada de reconhecimento
#   B. IBGE SCN 2024 e 2023: árvore completa de arquivos e leitura das CEI
#   C. Banco Central: totais anuais de lucros e dividendos remetidos/recebidos e
#      lucros reinvestidos, em US$ e em R$ (câmbio médio mensal, SGS 3698)
#   D. Receita: tabelas de centis AC2024/AC2023 (links corrigidos, sem /view)
# Usa o ambiente Python criado pelo reconhecer-fontes-renda.zsh.

set -e
setopt pipefail
CACHE="$HOME/Downloads/pnadc-cache"
PY="$CACHE/venv/bin/python"
[[ -x "$PY" ]] || { echo "ERRO: rode antes o reconhecer-fontes-renda.zsh (cria $CACHE/venv)"; exit 1; }
mkdir -p "$CACHE/recon"

"$PY" - "$CACHE" <<'PY'
import sys, os, re, json, zipfile, unicodedata, urllib.request, urllib.parse
from collections import defaultdict

CACHE = sys.argv[1]; REC = os.path.join(CACHE, 'recon')
UA = {'User-Agent': 'Mozilla/5.0 (Macintosh) reconhecimento-fontes'}

def fetch(url, binary=False, quiet=False):
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=120) as r:
            d = r.read()
        return d if binary else d.decode('utf-8', 'replace')
    except Exception as e:
        if not quiet: print(f'   ! falhou: {url}  ({e})')
        return None

def baixar(url, nome):
    nome = re.sub(r'[^A-Za-z0-9._-]', '_', nome)
    dest = os.path.join(REC, nome)
    if os.path.exists(dest) and os.path.getsize(dest) > 0: return dest
    d = fetch(url, binary=True)
    if d is None: return None
    open(dest, 'wb').write(d); return dest

def links(html, base):
    return list(dict.fromkeys(urllib.parse.urljoin(base, h) for h in re.findall(r'href="([^"#?]+)"', html or '')))

def norm(s):
    s = unicodedata.normalize('NFKD', str(s)).encode('ascii', 'ignore').decode().lower()
    return re.sub(r'\s+', ' ', s).strip()

def fmt(v):
    if v is None or v == '': return ''
    if isinstance(v, float):
        return (f'{v:,.1f}' if abs(v) < 1e6 else f'{v:,.0f}').replace(',', 'X').replace('.', ',').replace('X', '.')
    return str(v).strip()[:38]

def abrir(path):
    if path.lower().endswith('.xlsx'):
        import openpyxl
        wb = openpyxl.load_workbook(path, read_only=True, data_only=True)
        return [(ws.title, [list(r) for r in ws.iter_rows(values_only=True)]) for ws in wb.worksheets]
    import xlrd
    wb = xlrd.open_workbook(path)
    return [(sh.name, [sh.row_values(i) for i in range(sh.nrows)]) for sh in wb.sheets()]

def varrer(path, chaves, max_linhas=40):
    if path.lower().endswith('.zip'):
        d = path[:-4]; os.makedirs(d, exist_ok=True)
        zipfile.ZipFile(path).extractall(d)
        fs = sorted(os.path.join(r, f) for r, _, ff in os.walk(d) for f in ff if f.lower().endswith(('.xls', '.xlsx')))
        print(f'   zip com {len(fs)} planilhas: ' + ', '.join(os.path.basename(f) for f in fs)[:700])
        for f in fs[:6]:
            print(f'   -- {os.path.basename(f)}'); varrer(f, chaves, max_linhas)
        return
    try: pl = abrir(path)
    except Exception as e: print(f'   ! não abriu: {e}'); return
    ks = [norm(k) for k in chaves]; n = 0
    for t, rows in pl:
        for i, row in enumerate(rows[:5000]):
            txt = norm(' '.join(str(v) for v in row if v not in (None, '')))
            if any(k in txt for k in ks):
                print(f'   [{t[:25]} | l.{i+1}] ' + ' | '.join(fmt(v) for v in row if v not in (None, ''))[:240])
                n += 1
                if n >= max_linhas: print('   (limite)'); return

# ======================================================================
print('\n=== B. IBGE — árvore do SCN 2024 e 2023')
SCN = 'https://ftp.ibge.gov.br/Contas_Nacionais/Sistema_de_Contas_Nacionais/'
for ano in ['2024', '2023']:
    base = SCN + ano + '/'
    pilha, arquivos, req = [base], [], 0
    while pilha and req < 80:
        u = pilha.pop(); req += 1
        for l in links(fetch(u, quiet=True), u):
            if not l.startswith(u) or l == u: continue
            (pilha if l.endswith('/') else arquivos).append(l)
    pastas = defaultdict(list)
    for a in arquivos:
        rel = a[len(base):]; pastas[os.path.dirname(rel)].append(os.path.basename(rel))
    print(f'\n   {ano}: {len(arquivos)} arquivos em {len(pastas)} pastas')
    for p in sorted(pastas):
        fs = sorted(pastas[p])
        print(f'     {p or "."}/ ({len(fs)}): ' + ', '.join(fs[:6]) + (' …' if len(fs) > 6 else ''))
    alvo = [a for a in arquivos if re.search(r'(?i)(integrad|cei|setor_inst|setores|conta_econ|contas_econ)', a)
            and re.search(r'(?i)\.(zip|xls|xlsx)$', a) and '/ods' not in a.lower()]
    for a in alvo[:2]:
        print(f'\n   >> lendo {a[len(SCN):]}')
        p = baixar(a, a[len(SCN):].replace('/', '__'))
        if p: varrer(p, ['dividendos', 'retiradas', 'lucros reinvestidos', 'rendas de propriedade',
                         'poupanca bruta', 'renda disponivel bruta'], max_linhas=30)
    if alvo: break

# ======================================================================
print('\n=== C. Banco Central — totais anuais (US$ milhões e R$ milhões)')
def serie(c, ini='01/01/2010'):
    j = fetch(f'https://api.bcb.gov.br/dados/serie/bcdata.sgs.{c}/dados?formato=json&dataInicial={ini}')
    try: return {(int(o['data'][6:]), int(o['data'][3:5])): float(o['valor']) for o in json.loads(j)}
    except Exception: return {}
cambio = serie(3698)
k = sorted(cambio)
print(f'   câmbio SGS 3698: {len(cambio)} meses' + (f', {k[0]}={cambio[k[0]]} … {k[-1]}={cambio[k[-1]]}' if k else ' (vazio!)'))
S = {'22814': 'IDP dividendos remetidos (despesa)', '22813': 'IDE dividendos recebidos (receita)',
     '22826': 'carteira dividendos pagos (despesa)', '22825': 'carteira dividendos recebidos (receita)',
     '22817': 'IDP lucros reinvestidos (despesa)', '22816': 'IDE lucros reinvestidos (receita)'}
dados = {c: serie(c) for c in S}
anos = sorted({a for d in dados.values() for (a, m) in d})
print('   ' + 'ano  meses ' + ''.join(f'{c:>16}' for c in S))
print('   ' + ' ' * 11 + ''.join(f'{n[:15]:>16}' for n in S.values()))
for a in anos:
    meses = max(sum(1 for (y, m) in d if y == a) for d in dados.values())
    usd = [sum(v for (y, m), v in dados[c].items() if y == a) for c in S]
    brl = [sum(v * cambio.get((y, m), 0) for (y, m), v in dados[c].items() if y == a) for c in S]
    print(f'   {a} {meses:>4}  US$' + ''.join(f'{x:>16,.0f}'.replace(',', '.') for x in usd))
    print(f'   {"":>9} R$ ' + ''.join(f'{x:>16,.0f}'.replace(',', '.') for x in brl))

# ======================================================================
print('\n=== D. Receita — tabelas de centis')
CEN = ('https://www.gov.br/receitafederal/pt-br/centrais-de-conteudo/publicacoes/estudos/'
       'distribuicao-da-renda/distribuicao-de-renda-por-centis-estudo-ampliado-2017-a-2023')
for ano, nomes in [('2024', ['centis-br-ac2024.xlsx', 'centis-rtb-ufi-ac2024.xlsx', 'centis-rb3-ufiv-ac2024.xlsx']),
                   ('2023', ['centis-rb3-ufiv-ac2023-versao-nov-2025.xlsx'])]:
    for nome in nomes:
        p = None
        for url in [f'{CEN}/{ano}/{nome}', f'{CEN}/{ano}/{nome}/@@download/file']:
            p = baixar(url, f'centis_{nome}')
            if p and open(p, 'rb').read(2) == b'PK': break
            if p: os.remove(p); p = None
        print(f'\n   >> {nome}: ' + ('baixado' if p else 'FALHOU'))
        if not p: continue
        try: pl = abrir(p)
        except Exception as e: print('   ! não abriu:', e); continue
        print('   planilhas: ' + ', '.join(f'{t} ({len(r)} linhas)' for t, r in pl)[:500])
        t, rows = pl[0]
        if len(pl) > 1:   # prefere a planilha do Brasil
            for tt, rr in pl:
                if re.search(r'(?i)^(br|brasil)', tt): t, rows = tt, rr; break
        print(f'   planilha lida: {t}')
        for i, r in enumerate(rows[:10]):
            cel = [fmt(v) for v in r]
            if any(cel): print(f'   l.{i+1}: ' + ' | '.join(cel)[:400])
        # cabeçalho: linha com "centil"; colunas de interesse por palavra-chave
        h = next((i for i, r in enumerate(rows[:20]) if any('centil' in norm(v) for v in r if v)), None)
        if h is None: continue
        cab = [' '.join(norm(rows[j][c]) for j in range(max(0, h - 2), min(len(rows), h + 3))
                        if c < len(rows[j]) and rows[j][c] not in (None, '') and not isinstance(rows[j][c], (int, float)))
               for c in range(max(len(r) for r in rows[:h + 3]))]
        quer = {'centil': 'centil', 'quantidade de contribuintes': 'qtd', 'soma da rtb': 'rtb',
                'lucros e dividendos': 'lucdiv', 'juros sobre capital': 'jcp', 'bens e direitos': 'bens',
                'dependentes': 'dep'}
        col = {}
        for c, nm in enumerate(cab):
            for kk, v in quer.items():
                if kk in nm and v not in col: col[v] = c
        print('   colunas achadas: ' + ', '.join(f'{v}=col{c+1}' for v, c in col.items()))
        print('   últimas 24 linhas (topo da distribuição):')
        cauda = [r for r in rows[h + 1:] if any(v not in (None, '') for v in r)][-24:]
        for r in cauda:
            print('     ' + ' | '.join(f'{v}={fmt(r[c]) if c < len(r) else ""}' for v, c in col.items())[:300])

print('\nOK: reconhecimento 2 concluído')
PY
