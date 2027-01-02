# Conta da medida ab-espalhado.sh.  kext <antes> <depois>: custo por pagina no kext;  soma <arquivo>: colado x espalhado, par a par
import re, sys
from statistics import median
def le(p):
    t = open(p).read(); d = {m[1]: (int(m[2]), int(m[3]), int(m[4])) for m in re.finditer(r'\| (\w+) calls (\d+) us (\d+) pages (\d+)', t)}
    m = re.search(r'loose \d+ made (\d+) parts (\d+)', t); return d, (int(m[1]), int(m[2])) if m else (0, 0)
if sys.argv[1] == 'kext':
    (a, x), (b, y) = le(sys.argv[2]), le(sys.argv[3])
    for k, n in (('pool_new', 'fazer bloco'), ('chunk_direct', 'fazer na hora'), ('page_single', 'pagina avulsa'), ('run_free', 'devolver'), ('sg_pages', 'montar lista'), ('obj_free', 'apagar imagem')):
        us, pg = b[k][1] - a[k][1], b[k][2] - a[k][2]
        if pg > 0: print('kext %s: %.3f us por pagina (%d paginas)' % (n, us / pg, pg))
    if y[0] > x[0]: print('trechos por bloco de 16: %.2f' % ((y[1] - x[1]) / (y[0] - x[0])))
    sys.exit()
r = {'0': {}, '1': {}}
t = open(sys.argv[2]).read()
for b in re.split(r'(?m)^== ', t)[1:]:
    d = r[b[0]]
    def p(n, v): d.setdefault(n, []).append(float(v))
    for m in re.finditer(r'(\d+) x (\d+)x\d+ .*?memoria nova ([\d.]+) ms .*?pronta ([\d.]+)', b): p('imagem nova, %s de %s: ms' % (m[1], '4K' if m[2] == '3840' else '1080p'), m[3])
    for m in re.finditer(r'(?m)^kext ([^:]+): ([\d.]+)', b): p('kext, %s: us/pagina' % m[1], m[2])
    for m in re.finditer(r'(reto|deitado|borrao|copia) ([\d.]+) ms', b): p('GPU 4K, %s: ms' % m[1], m[2])
    m = re.search(r'dentro da GPU ([\d.]+)', b); m and p('area de trabalho, GPU: ms', m[1])
    m = re.search(r'total ([\d.]+) ms', b); m and p('area de trabalho, quadro: ms', m[1])
    m = re.search(r'trechos por bloco de 16: ([\d.]+)', b); m and p('trechos por bloco de 16', m[1])
print('%-34s %9s %9s %8s   pares' % ('', 'colado', 'espalhado', ''))
for n in sorted(set(r['0']) | set(r['1'])):
    a, b = r['0'].get(n, []), r['1'].get(n, [])
    if a and b: print('%-34s %9.3f %9.3f %+7.1f%%   %s' % (n, median(a), median(b), (median(b) / median(a) - 1) * 100 if median(a) else 0, ' '.join('%+.0f%%' % ((y / x - 1) * 100) for x, y in zip(a, b) if x)))
    else: print('%-34s %9s %9s' % (n, '%.3f' % median(a) if a else '-', '%.3f' % median(b) if b else '-'))
m = re.search(r'falhas da GPU: .*', t); print(m[0] if m else 'sem a linha das falhas: a medida parou no meio')
