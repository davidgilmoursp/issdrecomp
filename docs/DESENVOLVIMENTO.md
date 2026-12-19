# Desenvolvimento

Para quem quer entender ou modificar o port. Para **instalar e jogar**, siga o
[README](../README.md).

## Como o port funciona

```
disco (.cue/.bin) ──verificação de hashes──▶ SLES_005.11 (executável do PS1)
        │
        ▼
psxrecomp-game (recompilador) ──▶ generated/*.c           MIPS R3000A → C, instrução por instrução
        │
        ▼
runtime psxrecomp (GPU/SPU/CD/GTE/MDEC/SIO + OpenBIOS)
  + recomp-ui (launcher, controles, mods)
  + mods nativos (ISSDeluxeRecomp/mods/src)      ──CMake/clang──▶ ISSDeluxe_Recompiled(.exe)
```

- O C gerado **nunca** é editado à mão. As correções vão para a análise, a configuração
  (`game.toml`, `seeds/`) ou o runtime.
- Mods de dados (tradução, ModKit) são patches declarativos sobre o disco/executável.
  Mods de imagem e de jogabilidade são plugins em C ligados ao executável.
- Os submódulos recebem patches pequenos (`ISSDeluxeRecomp/mods/patches/<submódulo>-*.patch`),
  aplicados pelo setup. O `psxrecomp-htp1-bank0.patch` faz o posicionamento sub-pixel de
  sprites usado pelos mods, e o `psxrecomp-utf8-paths.patch` permite caminhos com acento no
  Windows. O setup desfaz os patches antes de `git submodule update` e os reaplica depois,
  para que uma atualização do submódulo não esbarre nas alterações locais.

## Estrutura do repositório

```
iss-deluxe/
├── setup.ps1 | setup.sh       gera e compila tudo a partir do seu disco
├── Install.bat | install.sh   instalador com janelas (EN/PT/ES): escolhe o jogo e roda o setup com barra de progresso
├── installer/                 janela do instalador no Windows (WinForms, aberta pelo Install.bat)
├── README.md                  guia de instalação
├── modkit/                    ISS ModKit (Python + interface web)
│   ├── ModKit.bat | modkit.sh
│   └── issmodkit/             leitura do ISO, formatos (TIM, PIC, ADPCM...), editores, construtor
├── ISSDeluxeRecomp/           projeto do jogo
│   ├── game.toml              identidade do disco, endereços, configuração do runtime
│   ├── CMakeLists.txt         build do executável + mods nativos
│   ├── seeds/                 funções conhecidas para o recompilador
│   ├── modulo/                ponte executável ↔ módulo do jogo (instalação com tcc)
│   ├── mods/                  mods nativos, shaders, HUD, tradução, pacotes pré-instalados
│   ├── psxrecomp/             submódulo: framework (recompilador + runtime)
│   ├── recomp-ui/             submódulo: launcher e interface
│   ├── generated/             C do jogo (criado pelo setup, NUNCA versionado)
│   ├── build-release/         executável compilado (criado pelo setup)
│   └── saves/                 memory cards (criado ao jogar)
├── disc/                      sua imagem do jogo (ignorada pelo git)
├── bios/                      BIOS opcional do seu console (ignorada pelo git)
├── modkit_data/               arquivos extraídos e mods em edição (ignorado pelo git)
└── docs/                      estudo das ferramentas, roteiro e registro de decisões
```

O setup também cria, fora do controle de versão: `setup.log`, `jogar.sh` (Linux/macOS)
ou `Jogar.bat` (Windows) e o atalho do sistema (`~/.local/share/applications/iss-deluxe-recomp.desktop`
no Linux, `ISS Deluxe Recomp.lnk` na Área de Trabalho do Windows).

## Comandos do dia a dia

Depois do setup, dentro de `ISSDeluxeRecomp/` (no Linux/macOS, troque `py` por `python3`
e `\` por `/`):

```powershell
# Recompilar depois de mexer em mods/src, CMakeLists.txt ou no runtime
py psxrecomp\psxrecomp_cli.py rebuild --config game.toml --project-root . `
   --build-dir build-release --target psx-runtime --exe-basename ISSDeluxe_Recompiled --no-pgo

# Gerar o C de novo depois de mudar seeds/ ou game.toml
py psxrecomp\psxrecomp_cli.py generate --config game.toml --project-root . `
   --disc "..\disc\International Superstar Soccer Deluxe (Europe).cue"

# Só conferir se um disco é o dump aceito (menos de 1 segundo)
py psxrecomp\psxrecomp_cli.py verify-disc --config game.toml --project-root . `
   --disc "..\disc\International Superstar Soccer Deluxe (Europe).cue"

# Regenerar o manifesto da tradução depois de editar mods/translations/ptbr.json
py mods\tools\build_ptbr_mod.py
```

ModKit pela linha de comando:

```powershell
cd modkit; py -m issmodkit extrair             # extrai o disco de novo
cd modkit; py -m issmodkit construir Meu_Mod   # gera o .psxmod e instala no port
```

No Windows, rode `chcp 65001` antes se o caminho tiver acentos. Mais detalhes sobre o
projeto do jogo em [ISSDeluxeRecomp/README.md](../ISSDeluxeRecomp/README.md), e sobre os
mods em [ISSDeluxeRecomp/mods/README.md](../ISSDeluxeRecomp/mods/README.md).

## Pacote para download (instalar sem Git)

Quem não usa Git baixa um pacote da página de Releases. Todos são o projeto com os
submódulos e os patches já aplicados (cada submódulo leva um `.patches-applied` com a
lista, que o setup confere quando a pasta não tem `.git`). Nenhum tem dado do jogo:
`installer/make_package.py` recusa disco, BIOS, C gerado, build, saves e dados do ModKit.

| Pacote | O que traz a mais | Como o setup compila o jogo |
|---|---|---|
| `iss-deluxe-recomp-windows.zip` | executável sem o código do jogo, gerador compilado, tcc e Python | tcc, menos de 1 min, sem baixar nada |
| `iss-deluxe-recomp-linux.tar.gz` | idem | idem |
| `iss-deluxe-recomp.zip` | nada (só fontes) | clang, 3 a 15 min (Mac; ou `--otimizado`) |

O setup escolhe o caminho pelo que encontra: com `build-release/modulo/abi.txt` e o
executável no lugar, vai de tcc (módulo `issd_jogo.dll`/`.so`); senão, ou com
`--otimizado` / `-Otimizado`, compila tudo com clang. Se o tcc falhar, recua sozinho para
o clang. O executável do pacote é montado no CI por `setup.sh --montar-pacote` /
`setup.ps1 -MontarPacote` (runtime com `-DISS_GAME_MODULE=ON`, gerador e autoteste do
módulo, sem disco). Detalhes do módulo em [CONCLUSOES.md](CONCLUSOES.md).

Para testar o módulo sem pacote, num clone: `bash setup.sh --montar-pacote` (troca o
`build-release` pelo executável sem o jogo) e depois `bash setup.sh`. Variáveis de
diagnóstico da ponte: `ISS_MODULO=<arquivo>`, `ISS_MODULO_RESUMO=<n>` (hash da execução a
cada n entradas), `ISS_MODULO_VERIFICA=<n>`, `ISS_MODULO_AUTOTESTE=1`.

- **Publicar:** crie e envie uma tag, por exemplo `git tag v0.2.0 && git push origin v0.2.0`.
  O workflow `.github/workflows/package.yml` monta os três pacotes, testa cada um num
  runner limpo e cria a Release. Os links `releases/latest/download/<pacote>` (usados no
  README) sempre apontam para a mais nova. O texto da Release vem de `installer/release-notes.md`.
- **Testar sem publicar:** Actions → Package → *Run workflow* (os pacotes ficam como artefatos), ou
  localmente: `python3 installer/make_package.py dist/iss-deluxe-recomp.zip`. Localmente
  entram também os arquivos novos da raiz ainda não versionados (o script lista quais).

## Problemas de build menos comuns

| Sintoma | Causa provável e solução |
|---|---|
| `O patch ... não se aplica` | O submódulo está num commit diferente do esperado. Rode `git submodule update --init --recursive` na raiz e o setup de novo |
| Erro ao baixar o toolchain (Windows) | Sem internet ou GitHub bloqueado. Baixe `cmake-clang-v1-windows-x64.zip` e use `psxrecomp_cli.py ensure-toolchain --from-zip <zip>` |
| Aviso `CERTIFICATE_VERIFY_FAILED` ao baixar `tcc-0.9.27-win64-bin.zip` | O jogo compila assim mesmo, mas os overlays rodam interpretados. Baixe o zip manualmente para `ISSDeluxeRecomp/.cache/overlay-toolchain/` e rode o setup de novo |
| Caminhos longos no Windows | `git config --global core.longpaths true` (o setup já ativa no repositório) |
| `psxrecomp: ccache not found` | Só um aviso. Instale o `ccache` se for recompilar muitas vezes |

## Documentação e regras

- Framework: `ISSDeluxeRecomp/psxrecomp/docs/` (comece por `GETTING_STARTED.md` e
  `GAME_PROJECT_SETUP.md`).
- Histórico de decisões: [CONCLUSOES.md](CONCLUSOES.md). Roteiro: [ROTEIRO_ISS.md](ROTEIRO_ISS.md).
- **Nunca faça commit** de `disc/`, `bios/`, `modkit_data/`, `generated/`, memory cards ou
  dumps de RAM/VRAM. O `.gitignore` já bloqueia todos eles.
