#!/bin/zsh
# rz: leitura escreve=~/Downloads/pnadc-cache rede=ftp.ibge.gov.br rede=www.gov.br
#
# reconhecer-fontes-renda-3.zsh
#   B. IBGE: procura a conta das famílias (dividendos, retiradas, rendas de
#      propriedade) nas tabelas sinóticas de 2024 e outras pastas de Contas Nacionais
#   D. Receita: tabela limpa do topo (planilha BRIV, ordenada por RB3), AC2024 e AC2023,
#      com declarantes, dependentes, RB3, lucros e dividendos, JCP, Simples, bens e dívidas,
#      e as participações do 1%, 0,1% e 0,01% mais ricos

set -e
setopt pipefail
CACHE="$HOME/Downloads/pnadc-cache"
PY="$CACHE/venv/bin/python"
[[ -x "$PY" ]] || { echo "ERRO: rode antes o reconhecer-fontes-renda.zsh"; exit 1; }

"$PY" - "$CACHE" <<'PY'
import sys, os, re, unicodedata, urllib.request, urllib.parse
CACHE = sys.argv[1]; REC = os.path.join(CACHE, 'recon')
UA = {'User-Agent': 'Mozilla/5.0 (Macintosh) reconhecimento-fontes'}

def fetch(url, binary=False, quiet=False):
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=120) as r:
            d = r.read()
        return d if binary else d.decode('utf-8', 'replace')
    except Exception as e:
        if not quiet: print(f'   ! falhou: {url} ({e})')
        return None

def baixar(url, nome):
    dest = os.path.join(REC, re.sub(r'[^A-Za-z0-9._-]', '_', nome))
    if os.path.exists(dest) and os.path.getsize(dest) > 0: return dest
    d = fetch(url, binary=True)
    if d is None: return None
    open(dest, 'wb').write(d); return dest

def links(html, base):
    return list(dict.fromkeys(urllib.parse.urljoin(base, h) for h in re.findall(r'href="([^"#?]+)"', html or '')))

def norm(s):
    s = unicodedata.normalize('NFKD', str(s)).encode('ascii', 'ignore').decode().lower()
    return re.sub(r'\s+', ' ', s).strip()

def abrir(path):
    if path.lower().endswith('.xlsx'):
        import openpyxl
        wb = openpyxl.load_workbook(path, read_only=True, data_only=True)
        return {ws.title: [list(r) for r in ws.iter_rows(values_only=True)] for ws in wb.worksheets}
    import xlrd
    wb = xlrd.open_workbook(path)
    return {sh.name: [sh.row_values(i) for i in range(sh.nrows)] for sh in wb.sheets()}

def num(v):
    if v in (None, ''): return 0.0
    if isinstance(v, (int, float)): return float(v)
    s = str(v).strip().replace('.', '').replace(',', '.')
    try: return float(s)
    except ValueError: return 0.0

def bi(x): return f'{x/1e9:,.1f}'.replace(',', 'X').replace('.', ',').replace('X', '.')
def inteiro(x): return f'{x:,.0f}'.replace(',', '.')
def mi(x): return f'{x/1e6:,.2f}'.replace(',', 'X').replace('.', ',').replace('X', '.')

# ======================================================================
print('\n=== B. IBGE — conta das famílias nas tabelas sinóticas 2024')
SCN = 'https://ftp.ibge.gov.br/Contas_Nacionais/Sistema_de_Contas_Nacionais/2024/tabelas_xls/sinoticas/'
CH = ['dividendos', 'retiradas', 'rendas de propriedade', 'renda de propriedade', 'lucros reinvestidos',
      'renda disponivel', 'familias', 'sociedades nao financeiras', 'poupanca']
for l in links(fetch(SCN), SCN):
    if not l.lower().endswith('.xls'): continue
    p = baixar(l, 'scn2024_' + l.rsplit('/', 1)[-1])
    try: pl = abrir(p)
    except Exception as e: print('   !', e); continue
    for t, rows in pl.items():
        titulo = next((str(v) for r in rows[:6] for v in r if v not in (None, '') and len(str(v)) > 15), '')
        print(f'   {l.rsplit("/",1)[-1]} [{t}]: {titulo[:150]}')
        n = 0
        for i, r in enumerate(rows):
            txt = norm(' '.join(str(v) for v in r if v not in (None, '')))
            if any(k in txt for k in CH[:6]):
                vals = [v for v in r if v not in (None, '')]
                print(f'      l.{i+1}: ' + ' | '.join(str(v)[:40] if not isinstance(v, float) else f'{v:,.0f}' for v in vals)[:220])
                n += 1
                if n >= 12: break
print('\n   outras pastas em Contas_Nacionais/:')
CN = 'https://ftp.ibge.gov.br/Contas_Nacionais/'
for l in links(fetch(CN), CN):
    if l.startswith(CN) and l != CN: print('     ', l[len(CN):])

# ======================================================================
print('\n=== D. Receita — topo da distribuição por RB3 (planilha BRIV)')
CEN = ('https://www.gov.br/receitafederal/pt-br/centrais-de-conteudo/publicacoes/estudos/'
       'distribuicao-da-renda/distribuicao-de-renda-por-centis-estudo-ampliado-2017-a-2023')
ARQ = {'2024': 'centis-br-ac2024.xlsx', '2023': 'centis-br-ac2023-versao-nov-2025.xlsx'}
QUER = [('decl', ['quantidade de contribu']),
        ('conj', ['declaracoes conjuntas']),
        ('rb', ['soma de rb3', 'soma da rb3']),
        ('lucdiv', ['lucros e dividendos']),
        ('simples', ['simples', 'microempresa']),
        ('jcp', ['juros sobre capital']),
        ('aplic', ['aplicacoes financeiras']),
        ('bens', ['bens e direitos']),
        ('div', ['dividas e onus']),
        ('ndep', ['quantidade de dependentes'])]
for ano, nome in ARQ.items():
    p = None
    for url in [f'{CEN}/{ano}/{nome}', f'{CEN}/{ano}/{nome}/@@download/file']:
        p = baixar(url, 'centis_' + nome)
        if p and open(p, 'rb').read(2) == b'PK': break
        if p: os.remove(p); p = None
    if not p: print(f'   {ano}: não baixou'); continue
    pl = abrir(p)
    aba = next((t for t in pl if t.upper().endswith('IV') and t.upper().startswith('BR')), None)
    if not aba: print(f'   {ano}: sem planilha BRIV; planilhas: {list(pl)}'); continue
    rows = pl[aba]
    h = next(i for i, r in enumerate(rows[:20]) if any(norm(v) == 'centil' for v in r if v))
    ncol = max(len(r) for r in rows[h:h + 3])
    # nome de cada coluna = grupo (linha h, propagado para a direita) + subtítulo (linha h+1)
    grupo, g = [], ''
    for c in range(ncol):
        v = rows[h][c] if c < len(rows[h]) else None
        if v not in (None, ''): g = norm(v)
        grupo.append(g)
    sub = [norm(rows[h + 1][c]) if c < len(rows[h + 1]) and rows[h + 1][c] not in (None, '') else '' for c in range(ncol)]
    nomes = [(sub[c] or grupo[c]) + ' || ' + grupo[c] for c in range(ncol)]
    ccent = next(c for c in range(ncol) if norm(rows[h][c] if c < len(rows[h]) else '') == 'centil')
    col = {}
    for chave, pads in QUER:
        for c in range(ncol):
            if c in col.values(): continue
            if any(pd in nomes[c] for pd in pads):
                col[chave] = c; break
    print(f'\n   AC{ano} [{aba}] colunas: ' + '; '.join(f'{k}=c{c+1} "{nomes[c][:45]}"' for k, c in col.items()))
    dados = {}
    for r in rows[h + 2:]:
        if ccent >= len(r) or r[ccent] in (None, ''): continue
        try: i = int(num(r[ccent]))
        except Exception: continue
        dados[i] = {k: num(r[c]) if c < len(r) else 0.0 for k, c in col.items()}
    base = [dados[i] for i in range(1, 101) if i in dados]
    T = {k: sum(d.get(k, 0) for d in base) for k, _ in QUER}
    print(f'   total: {inteiro(T["decl"])} declarações, {inteiro(T["ndep"])} dependentes | RB3 R$ {bi(T["rb"])} bi | '
          f'lucros e dividendos R$ {bi(T["lucdiv"])} bi | JCP R$ {bi(T["jcp"])} bi | Simples R$ {bi(T["simples"])} bi | '
          f'bens R$ {bi(T["bens"])} bi')
    def rot(i):
        if i <= 100: return f'C{i}'
        if i <= 110: return f'99,{i-101}–' + ('100' if i == 110 else f'99,{i-100}')
        return f'99,9{i-111}–' + ('100' if i == 120 else f'99,9{i-110}')
    print(f'   {"fatia":<14}{"decl.":>9}{"dep.":>9}{"RB3 bi":>10}{"lucdiv bi":>11}{"JCP bi":>9}{"Simpl bi":>10}'
          f'{"bens bi":>10}{"RB3 média mi":>14}{"% RB3":>7}{"% lucdiv":>9}')
    for i in list(range(90, 101)) + list(range(101, 121)):
        if i not in dados: continue
        d = dados[i]
        media = d['rb'] / d['decl'] if d['decl'] else 0
        print(f'   {rot(i):<14}{inteiro(d.get("decl",0)):>9}{inteiro(d.get("ndep",0)):>9}{bi(d.get("rb",0)):>10}{bi(d.get("lucdiv",0)):>11}'
              f'{bi(d.get("jcp",0)):>9}{bi(d.get("simples",0)):>10}{bi(d.get("bens",0)):>10}{mi(media):>14}'
              f'{100*d.get("rb",0)/(T["rb"] or 1):>7.2f}{100*d.get("lucdiv",0)/(T["lucdiv"] or 1):>9.2f}')
    for nome_f, idx in [('1% mais rico', [100]), ('0,1% mais rico', [110]), ('0,01% mais rico', [120])]:
        d = dados.get(idx[0], {})
        if d:
            print(f'   {nome_f:<16}: {100*d.get("rb",0)/(T["rb"] or 1):5.1f}% da RB3 | {100*d.get("lucdiv",0)/(T["lucdiv"] or 1):5.1f}% dos lucros e dividendos'
                  f' | {100*d.get("bens",0)/(T["bens"] or 1):5.1f}% dos bens declarados')

print('\nOK: reconhecimento 3 concluído')
PY
