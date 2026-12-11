#!/bin/zsh
# rz: leitura escreve=~/Downloads/pnadc-cache rede=ftp.ibge.gov.br rede=www.gov.br rede=dadosabertos.bcb.gov.br rede=api.bcb.gov.br rede=pypi.org rede=files.pythonhosted.org
#
# reconhecer-fontes-renda.zsh
# Reconhecimento das fontes para corrigir o topo da distribuição de renda:
#   A. PNAD Contínua (1ª visita): anos disponíveis e pesos replicados no layout
#   B. IBGE, Sistema de Contas Nacionais: arquivos das Contas Econômicas Integradas
#      e linhas de dividendos, retiradas, lucros reinvestidos, poupança das empresas
#   C. Banco Central: séries de lucros e dividendos no Balanço de Pagamentos
#   D. Receita Federal: tabelas de distribuição da renda por centis (DIRPF)
# Não altera nada fora de ~/Downloads/pnadc-cache (downloads e um venv Python
# com openpyxl e xlrd, só para ler planilhas).

set -e
setopt pipefail

CACHE="$HOME/Downloads/pnadc-cache"
mkdir -p "$CACHE/recon"
command -v python3 >/dev/null || { echo "ERRO: python3 não encontrado"; exit 1; }

if [[ ! -x "$CACHE/venv/bin/python" ]]; then
  echo "== Criando ambiente Python em $CACHE/venv (openpyxl, xlrd)"
  python3 -m venv "$CACHE/venv"
  "$CACHE/venv/bin/pip" install -q --upgrade pip
  "$CACHE/venv/bin/pip" install -q openpyxl xlrd
fi

"$CACHE/venv/bin/python" - "$CACHE" <<'PY'
import sys, os, re, json, zipfile, unicodedata, urllib.request, urllib.parse
from collections import deque

CACHE = sys.argv[1]
REC = os.path.join(CACHE, 'recon')
UA = {'User-Agent': 'Mozilla/5.0 (Macintosh) reconhecimento-fontes'}

def fetch(url, binary=False, quiet=False):
    try:
        req = urllib.request.Request(url, headers=UA)
        with urllib.request.urlopen(req, timeout=90) as r:
            data = r.read()
        return data if binary else data.decode('utf-8', 'replace')
    except Exception as e:
        if not quiet: print(f'   ! falhou: {url}  ({e})')
        return None

def baixar(url, nome=None):
    nome = nome or urllib.parse.unquote(url.rstrip('/').split('/')[-1]).replace('@@download', '').strip('/') or 'arquivo'
    nome = re.sub(r'[^A-Za-z0-9._-]', '_', nome)
    dest = os.path.join(REC, nome)
    if os.path.exists(dest) and os.path.getsize(dest) > 0:
        return dest
    data = fetch(url, binary=True)
    if data is None: return None
    open(dest, 'wb').write(data)
    return dest

def links(html, base):
    out = []
    for h in re.findall(r'href="([^"#]+)"', html or ''):
        out.append(urllib.parse.urljoin(base, h))
    return list(dict.fromkeys(out))

def norm(s):
    s = unicodedata.normalize('NFKD', str(s)).encode('ascii', 'ignore').decode().lower()
    return re.sub(r'\s+', ' ', s)

def celulas(row):
    vals = []
    for v in row:
        if v is None or v == '': continue
        if isinstance(v, float): v = f'{v:,.1f}'.replace(',', 'X').replace('.', ',').replace('X', '.')
        vals.append(str(v).strip()[:40])
    return vals

def varrer(path, chaves, max_linhas=40, mostrar_planilhas=True):
    """Procura linhas com as palavras-chave em xlsx/xls (também dentro de zip)."""
    if path.lower().endswith('.zip'):
        d = path[:-4]
        os.makedirs(d, exist_ok=True)
        try:
            zipfile.ZipFile(path).extractall(d)
        except Exception as e:
            print(f'   ! zip ilegível: {e}'); return
        for raiz, _, fs in os.walk(d):
            for f in sorted(fs):
                if f.lower().endswith(('.xls', '.xlsx')):
                    print(f'   -- {os.path.relpath(os.path.join(raiz, f), REC)}')
                    varrer(os.path.join(raiz, f), chaves, max_linhas, mostrar_planilhas)
        return
    ks = [norm(k) for k in chaves]
    achados = 0
    try:
        if path.lower().endswith('.xlsx'):
            import openpyxl
            wb = openpyxl.load_workbook(path, read_only=True, data_only=True)
            planilhas = [(ws.title, ws.iter_rows(values_only=True)) for ws in wb.worksheets]
        elif path.lower().endswith('.xls'):
            import xlrd
            wb = xlrd.open_workbook(path)
            planilhas = [(sh.name, (sh.row_values(i) for i in range(sh.nrows))) for sh in wb.sheets()]
        else:
            print('   (formato não lido:', os.path.basename(path), ')'); return
    except Exception as e:
        print(f'   ! não consegui abrir {os.path.basename(path)}: {e}'); return
    if mostrar_planilhas:
        print('   planilhas:', ', '.join(t for t, _ in planilhas)[:600])
    for titulo, linhas in planilhas:
        for i, row in enumerate(linhas):
            if i > 4000: break
            txt = norm(' '.join(str(v) for v in row if v not in (None, '')))
            if any(k in txt for k in ks):
                print(f'   [{titulo[:30]} | linha {i+1}] ' + ' | '.join(celulas(row))[:230])
                achados += 1
                if achados >= max_linhas:
                    print('   (limite de linhas atingido)'); return

# ======================================================================
print('\n=== A. PNAD Contínua — anos da 1ª visita e pesos replicados')
V1 = 'https://ftp.ibge.gov.br/Trabalho_e_Rendimento/Pesquisa_Nacional_por_Amostra_de_Domicilios_continua/Anual/Microdados/Visita/Visita_1/'
dados = fetch(V1 + 'Dados/') or ''
anos = sorted(set(re.findall(r'PNADC_(\d{4})_visita1', dados)))
print('   anos com microdados da 1ª visita:', ', '.join(anos))
doc = fetch(V1 + 'Documentacao/') or ''
inputs = sorted(set(re.findall(r'input_PNADC_\d{4}_visita1[A-Za-z0-9_]*\.txt', doc)))
for nome in inputs[-3:]:
    p = os.path.join(CACHE, nome)
    if not os.path.exists(p):
        p = baixar(V1 + 'Documentacao/' + nome)
    if not p: continue
    txt = open(p, 'rb').read().decode('latin-1')
    rep = sorted(set(re.findall(r'\b(V1032\d{3})\b', txt)))
    pesos = sorted(set(re.findall(r'\b(V10(?:27|28|29|30|31|32|33|34|35|36)\w*)\b', txt)) - set(rep))
    print(f'   {nome}: {len(rep)} pesos replicados V1032xxx' + (f' ({rep[0]}..{rep[-1]})' if rep else '')
          + f' | outras variáveis de peso: {", ".join(pesos[:12])}')

# ======================================================================
print('\n=== B. IBGE — Sistema de Contas Nacionais')
SCN = 'https://ftp.ibge.gov.br/Contas_Nacionais/Sistema_de_Contas_Nacionais/'
raiz = fetch(SCN) or ''
topo = [l for l in links(raiz, SCN) if l.startswith(SCN) and l != SCN]
print('   pastas/arquivos na raiz:')
for l in topo[:60]: print('     ', l[len(SCN):])
# percorre até 3 níveis, preferindo as pastas mais recentes
fila = deque((l, 1) for l in sorted(topo, reverse=True) if l.endswith('/'))
vistos, arquivos, req = set(), [], 0
while fila and req < 120:
    url, nivel = fila.popleft()
    if url in vistos: continue
    vistos.add(url); req += 1
    html = fetch(url, quiet=True) or ''
    for l in links(html, url):
        if not l.startswith(url) or l == url: continue
        if l.endswith('/'):
            if nivel < 3: fila.append((l, nivel + 1))
        else:
            arquivos.append(l)
def ano_de(u):
    a = re.findall(r'(20\d\d)', u); return max(a) if a else '0000'
cands = [u for u in arquivos if re.search(r'(?i)(cei|integrad|setor|sinot|conta_econ)', u)
         and re.search(r'(?i)\.(zip|xls|xlsx)$', u)]
print(f'   {len(arquivos)} arquivos encontrados; candidatos às CEI ({len(cands)}), mais recentes primeiro:')
cands.sort(key=ano_de, reverse=True)
for u in cands[:25]: print('     ', u[len(SCN):])
CHAVES_SCN = ['dividendos', 'retiradas', 'lucros reinvestidos', 'rendas de propriedade',
              'renda de propriedade', 'poupanca bruta', 'poupanca liquida', 'excedente operacional']
for u in cands[:3]:
    print(f'\n   >> lendo {u[len(SCN):]}')
    p = baixar(u, u[len(SCN):].replace('/', '__'))
    if p: varrer(p, CHAVES_SCN, max_linhas=30)

# ======================================================================
print('\n=== C. Banco Central — lucros e dividendos no Balanço de Pagamentos')
CK = 'https://dadosabertos.bcb.gov.br/api/3/action/package_search?rows=12&q='
codigos = {}
for q in ['lucros e dividendos', 'renda primária lucros', 'lucros reinvestidos', 'renda de investimento direto']:
    j = fetch(CK + urllib.parse.quote(q))
    if not j: continue
    try: res = json.loads(j)['result']['results']
    except Exception: continue
    for pkg in res:
        for r in pkg.get('resources', []):
            m = re.search(r'bcdata\.sgs\.(\d+)', r.get('url', ''))
            if m and m.group(1) not in codigos:
                codigos[m.group(1)] = pkg.get('title', '')
print(f'   {len(codigos)} séries SGS candidatas:')
for c, t in list(codigos.items())[:30]:
    ult = fetch(f'https://api.bcb.gov.br/dados/serie/bcdata.sgs.{c}/dados/ultimos/2?formato=json', quiet=True)
    try: ult = '; '.join(f"{o['data']}={o['valor']}" for o in json.loads(ult))
    except Exception: ult = '(sem dados)'
    print(f'     SGS {c:>6}  {t[:85]}  -> {ult}')

# ======================================================================
print('\n=== D. Receita Federal — distribuição da renda por centis (DIRPF)')
CEN = ('https://www.gov.br/receitafederal/pt-br/centrais-de-conteudo/publicacoes/estudos/'
       'distribuicao-da-renda/distribuicao-de-renda-por-centis-estudo-ampliado-2017-a-2023')
html = fetch(CEN) or ''
subs = sorted({l.split('?')[0].rstrip('/') for l in links(html, CEN + '/')
               if l.startswith(CEN + '/') and re.search(r'/20\d\d/?$', l.split('?')[0])})
print('   anos-calendário publicados:', ', '.join(s.rsplit('/', 1)[-1] for s in subs))
for s in subs[-2:]:
    h = fetch(s) or ''
    arqs = [l for l in links(h, s + '/') if l.startswith(s + '/')
            and re.search(r'(?i)\.(xlsx|xls|ods|csv|zip)(/|$|@@)', l)]
    print(f'   {s.rsplit("/",1)[-1]}: ' + (', '.join(a[len(s)+1:] for a in arqs) or '(nenhum arquivo de dados listado; links: '
          + ', '.join(l[len(s)+1:] for l in links(h, s + '/') if l.startswith(s + '/'))[:500] + ')'))
    for a in arqs[:2]:
        url = a if '@@download' in a else a.rstrip('/') + '/@@download/file'
        nome = 'centis_' + s.rsplit('/', 1)[-1] + '_' + re.sub(r'/.*', '', a[len(s)+1:])
        print(f'   >> lendo {nome}')
        p = baixar(url, nome)
        if p: varrer(p, ['centil', 'lucros e dividendos', 'juros sobre capital', '99,9', '99.9'], max_linhas=25)

GN = 'https://www.gov.br/receitafederal/pt-br/centrais-de-conteudo/publicacoes/estudos/imposto-de-renda/estudos-por-ano'
h = fetch(GN) or ''
gn = [l for l in links(h, GN + '/') if 'grandes-numeros' in l.lower()]
print('   Grandes Números IRPF (links):')
for l in gn[-8:]: print('     ', l.replace(GN, '…'))

print('\nOK: reconhecimento concluído (arquivos em ~/Downloads/pnadc-cache/recon)')
PY
