# renda-classe

Scripts do artigo **Renda e classe no Brasil em 2024** (jardim digital: <https://publish.obsidian.md/chicoary/artigos/renda-e-classe-no-brasil-em-2024>).

Calculam a renda domiciliar per capita (média, mediana, massa anual e participação) por classe social, a partir dos microdados da PNAD Contínua, com o topo da distribuição substituído pelas tabelas de centis do Imposto de Renda (Receita Federal) e uma tabela à parte com remessas de lucros ao exterior e lucros reinvestidos (Banco Central).

Rodam no macOS com zsh, curl e python3. Baixam os dados das fontes públicas e guardam tudo em `~/Downloads/pnadc-cache`, onde também criam um ambiente Python com numpy, openpyxl e xlrd.

| Script | O que faz |
|---|---|
| `renda-classe-topo.zsh [ANO] [CORTE]` | Tabela principal: PNAD + Receita do mesmo ano, classes, intervalos de 95% pelos 200 pesos replicados, sensibilidade ao corte (0,5%, 1%, 2%), tabela à parte e visão integrada com os capitalistas estrangeiros. Padrão: `2024 1`. |
| `renda-classe-pnadc.zsh [ANO]` | Só a PNAD, sem correção do topo, com a composição por pessoa (proprietários, quem trabalha, outra renda própria, dependentes) e as frações de classe. |
| `reconhecer-fontes-renda.zsh`, `-2`, `-3` | Reconhecimento das fontes (anos disponíveis, pesos replicados, séries do Banco Central, tabelas da Receita). Usados para desenhar o cálculo. |

Exemplo:

```
zsh renda-classe-topo.zsh 2024 1
```

A linha `# rz:` no início de cada script declara o que ele pode fazer (leitura, escrita, domínios de rede). É usada por um verificador do autor e ignorada pelo zsh.
