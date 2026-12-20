<#
.SYNOPSIS
  Instala o ISS Deluxe Recomp a partir do SEU disco: gera o código C do jogo,
  compila o executável, extrai os arquivos para o ModKit e cria atalhos.

.DESCRIPTION
  O repositório não traz nenhum dado do jogo. Este script:
    1. confere o Windows (10/11 de 64 bits), a pasta e o espaço livre (~6 GB)
    2. localiza o seu disco (.zip, .cue, .bin ou a pasta com o .cue + .bin), extrai/copia para disc\
    3. baixa os submódulos (só na cópia com Git), as ferramentas de compilação (cmake, clang
       e o Python que roda o psxrecomp, num pacote só) e confere o disco
    4. gera ISSDeluxeRecomp\generated\ (psxrecomp_cli generate)
    5. compila ISSDeluxeRecomp\build-release\ISSDeluxe_Recompiled.exe (psxrecomp_cli rebuild)
    6. extrai os arquivos do disco para modkit_data\original (ModKit)
    7. cria o atalho "ISS Deluxe Recomp" na Área de Trabalho e Jogar.bat na pasta do projeto

  Não é preciso instalar Python, Git nem nada: as ferramentas vêm no pacote cmake-clang-v1,
  baixado pelo próprio Windows. Tudo o que aparece na tela também é gravado em setup.log.

  Dois jeitos de compilar o código do jogo (etapas 3 a 5):
  - Pacote do Windows (iss-deluxe-recomp-windows.zip): o executável já vem compilado, e só
    o código do jogo é compilado aqui, com o tcc que vem no pacote, em menos de 1 minuto. Não
    baixa nada. Se o jogo não rodar assim, o setup refaz sozinho do outro jeito.
  - -Otimizado, 'git clone' ou o pacote só de fontes: baixa as ferramentas e compila tudo
    com clang (3 a 15 minutos). O jogo usa uns 30% menos processador: indicado para
    computadores fracos.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File setup.ps1
  (usa o disco da pasta disc\ ou abre uma janela para escolher o arquivo)
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File setup.ps1 -Disc "$HOME\Downloads\ISS Deluxe.zip"
.EXAMPLE
  Install.bat  (instalador com janela em inglês, português e espanhol: escolhe o arquivo
  ou a pasta do jogo e mostra o progresso)
#>
param(
    [string]$Disc,
    [switch]$SemCompilar,   # só gera o C (não roda o rebuild)
    [switch]$SemModKit,     # não extrai os arquivos para o ModKit
    [switch]$SemAtalho,     # não cria o atalho na Área de Trabalho
    [switch]$Sim,           # sem perguntas (usado pelo instalador com janela)
    [switch]$Otimizado,     # compila tudo com clang (3 a 15 minutos; jogo mais leve)
    [switch]$MontarPacote   # manutenção/CI: só monta o executável sem o jogo, para o pacote
)
$ErrorActionPreference = 'Stop'
# O build roda passos em arquivos .bat, e o cmd.exe os lê na página de código do
# console. UTF-8 é o que faz funcionar caminhos com acento (ex.: "Área de Trabalho").
chcp 65001 | Out-Null
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$env:PYTHONUNBUFFERED = '1'   # mensagens do Python aparecem na hora, na ordem certa
# Saída do Python sempre em UTF-8: redirecionada para arquivo, ele usaria a página de código
# do Windows e pararia com UnicodeEncodeError num acento ou símbolo.
$env:PYTHONUTF8 = '1'; $env:PYTHONIOENCODING = 'utf-8'
# Variáveis de outro Python instalado no computador quebram o Python do pacote.
Remove-Item Env:PYTHONHOME, Env:PYTHONPATH -ErrorAction SilentlyContinue
$env:PYTHONNOUSERSITE = '1'
# Saída redirecionada (instalador com janela): no Windows PowerShell 5.1 o stderr dos
# programas (avisos do compilador, progresso do git) pode virar erro fatal. Nesse caso
# ele é juntado à saída normal, linha por linha.
$Redirecionado = [Console]::IsOutputRedirected -or [Console]::IsErrorRedirected
$Root    = $PSScriptRoot
$Game    = Join-Path $Root 'ISSDeluxeRecomp'
$DiscDir = Join-Path $Root 'disc'
$Exe     = Join-Path $Game 'build-release\ISSDeluxe_Recompiled.exe'
$Log     = Join-Path $Root 'setup.log'
# Módulo do jogo: o pacote do Windows traz o executável pronto (montado com
# ISS_GAME_MODULE=ON), o Python (.ferramentas\python) e o tcc (overlay_toolchain\tcc). Só o
# código do jogo é compilado aqui, num módulo (issd_jogo.dll) que o executável carrega.
$Build   = Join-Path $Game 'build-release'
$ModInfo = Join-Path $Build 'modulo'
$ModArq  = Join-Path $Build 'issd_jogo.dll'
$ModPy   = Join-Path $Root '.ferramentas\python\python.exe'
$Modulo  = (-not $Otimizado) -and (-not $MontarPacote) -and (Test-Path -LiteralPath $Exe) -and
           (Test-Path -LiteralPath (Join-Path $ModInfo 'abi.txt')) -and (Test-Path -LiteralPath $ModPy) -and
           (Test-Path -LiteralPath (Join-Path $Build 'overlay_toolchain\tcc\tcc.exe'))
$script:Etapa = 'início'

try { Start-Transcript -LiteralPath $Log -Force | Out-Null } catch { }

function Write-Step($msg) { $script:Etapa = $msg; Write-Host "`n==> $msg" -ForegroundColor Cyan }
function Write-Ok($msg)   { Write-Host "  [OK] $msg" -ForegroundColor Green }
function Write-Warn($msg) { Write-Host "  [!] $msg" -ForegroundColor Yellow }
# OpenGL 3.3: o jogo precisa dele para desenhar a tela. Sem driver de vídeo, numa máquina
# virtual sem 3D ou pela Área de Trabalho Remota, o Windows só tem o OpenGL 1.1 genérico e o
# jogo fecha logo ao abrir. installer\opengl-check.ps1 testa num processo separado (um
# driver com defeito não derruba este script). Devolve $null quando não dá para saber.
function Test-OpenGl {
    $teste = Join-Path $Root 'installer\opengl-check.ps1'
    if (-not (Test-Path -LiteralPath $teste)) { return $null }
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $psi = New-Object Diagnostics.ProcessStartInfo($ps, "-NoProfile -ExecutionPolicy Bypass -File `"$teste`"")
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    try {
        $p = [Diagnostics.Process]::Start($psi)
        $saida = $p.StandardOutput.ReadToEndAsync()
        if (-not $p.WaitForExit(20000)) { try { $p.Kill() } catch { }; return $null }
        $partes = @("$($saida.Result)".Trim().Split('|'))
    } catch { return $null }
    if ($partes[0] -ne 'OK' -and $partes[0] -ne 'FALTA') { return $null }
    $versao = $(if ($partes.Count -gt 1 -and $partes[1]) { $partes[1] } else { '?' })
    $placa  = $(if ($partes.Count -gt 2) { $partes[2] } else { '' })
    [pscustomobject]@{ Ok = ($partes[0] -eq 'OK'); Versao = $versao; Placa = $placa }
}
# Mensagem de erro em português, com o que fazer, e encerra.
function Stop-Setup([string[]]$Lines) {
    Write-Host "`n[X] $($Lines[0])" -ForegroundColor Red
    $Lines | Select-Object -Skip 1 | ForEach-Object { Write-Host "    $_" }
    Write-Host "`nO registro completo está em: $Log"
    try { Stop-Transcript | Out-Null } catch { }
    exit 1
}
# Roda um programa só para ver o código de saída, sem mostrar nada. No Windows
# PowerShell 5.1, redirecionar o stderr de um programa com ErrorAction 'Stop' vira
# erro fatal; por isso a preferência é relaxada durante a chamada.
function Test-Native([string]$Exe, [string[]]$ArgList) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { & $Exe @ArgList 2>&1 | Out-Null; return $LASTEXITCODE } finally { $ErrorActionPreference = $old }
}
function Invoke-Native([string]$Exe, [string[]]$ArgList) {
    if ($Redirecionado) {
        $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
        try { & $Exe @ArgList 2>&1 | ForEach-Object { "$_" } } finally { $ErrorActionPreference = $old }
    } else { & $Exe @ArgList }
}
# Baixa um arquivo usando os certificados do Windows. O Python só confia nos certificados
# raiz que já estão no Windows, e um Windows recém-instalado (ou um antivírus que inspeciona
# HTTPS) faz o download dele falhar com CERTIFICATE_VERIFY_FAILED. O PowerShell e o
# curl.exe usam o sistema do Windows, que busca a raiz que falta sozinho.
function Get-Arquivo([string]$Url, [string]$Dest) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $erro = ''
    $oldP = $ProgressPreference; $ProgressPreference = 'SilentlyContinue'   # a barra de progresso deixa o PS 5.1 muito lento
    try { Invoke-WebRequest -Uri $Url -OutFile $Dest -UseBasicParsing; return }
    catch { $erro = $_.Exception.Message; Remove-Item -LiteralPath $Dest -Force -ErrorAction SilentlyContinue }
    finally { $ProgressPreference = $oldP }
    # Segunda tentativa: curl.exe (Windows 10 1803+), sem a checagem de revogação que
    # antivírus e redes corporativas costumam bloquear.
    if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
        if ((Test-Native curl.exe @('-fsSL', '--ssl-no-revoke', '--retry', '3', '-o', $Dest, $Url)) -eq 0) { return }
        Remove-Item -LiteralPath $Dest -Force -ErrorAction SilentlyContinue
    }
    throw $erro
}
# Pacotes de ferramentas (cmake-clang-v1) já instalados no cache compartilhado do Retro, do
# mais novo para o mais antigo: devolve o python.exe de cada um (os de antes da 1.0.6 não têm).
# Mesmos lugares e ordem do psxrecomp (toolchain_pack.shared_cache_roots): ele instala em
# %USERPROFILE%\.local\share\retcomm, e versões antigas usavam %LOCALAPPDATA%.
function Get-PacotesLocais {
    $dirs = @()
    if ($env:RETCOMM_TOOLCHAIN_DIR) { $dirs += $env:RETCOMM_TOOLCHAIN_DIR }
    $bases = @()
    if ($env:RETCOMM_TOOLCHAIN_CACHE) { $bases += $env:RETCOMM_TOOLCHAIN_CACHE }
    if ($env:RETCOMM_DATA_HOME) { $bases += (Join-Path $env:RETCOMM_DATA_HOME 'toolchains\cmake-clang-v1') }
    $bases += @((Join-Path $HOME '.local\share\retcomm\toolchains\cmake-clang-v1'),
                (Join-Path $env:LOCALAPPDATA 'retcomm\toolchains\cmake-clang-v1'),
                (Join-Path $env:LOCALAPPDATA 'psxrecomp\toolchains\cmake-clang-v1'))
    foreach ($b in $bases) {
        if (Test-Path -LiteralPath $b) {
            $dirs += @(Get-ChildItem -LiteralPath $b -Directory -ErrorAction SilentlyContinue |
                       Where-Object { $_.Name -notlike '.*' } | Sort-Object LastWriteTime -Descending |
                       ForEach-Object { $_.FullName })
        }
    }
    foreach ($d in $dirs) {
        $py = Join-Path $d 'python\python.exe'
        if ((Test-Path -LiteralPath $py) -and (Test-Path -LiteralPath (Join-Path $d 'bin\cmake.exe'))) { $py }
    }
}
# Extrai só a pasta python\ do pacote de ferramentas, para rodar o psxrecomp que instala o resto.
function Expand-PythonDoPacote([string]$Zip, [string]$Dest) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    Remove-Item -LiteralPath $Dest -Recurse -Force -ErrorAction SilentlyContinue
    $z = [IO.Compression.ZipFile]::OpenRead($Zip)
    try {
        foreach ($e in $z.Entries) {
            $nome = $e.FullName -replace '\\', '/'
            if ($nome -notmatch '^python/' -or -not $e.Name) { continue }
            $alvo = Join-Path $Dest ($nome -replace '/', '\')
            New-Item -ItemType Directory -Force (Split-Path -Parent $alvo) | Out-Null
            [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $alvo, $true)
        }
    } finally { $z.Dispose() }
    if (-not (Test-Path -LiteralPath (Join-Path $Dest 'python\python.exe'))) { throw 'o arquivo não tem python\python.exe' }
}
# Roda um programa mostrando a saída e devolve o código de saída (sem parar o setup).
function Invoke-Codigo([string]$Exe, [string[]]$ArgList) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { Invoke-Native $Exe $ArgList | Out-Host; return $LASTEXITCODE } finally { $ErrorActionPreference = $old }
}
# O executável pronto dá lugar ao compilado aqui, com o jogo dentro: sem estes arquivos,
# uma próxima instalação não o toma por um executável que espera o módulo.
function Remove-Modulo {
    Remove-Item -LiteralPath $ModInfo -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $ModArq, "$ModArq.abi" -Force -ErrorAction SilentlyContinue
}
# Apaga o C gerado antes de gerar de novo: sobras de outra versão (partes que a nova não
# tem mais) seriam compiladas junto. Refazer leva segundos.
function Remove-Gerado {
    Remove-Item -LiteralPath (Join-Path $Game 'generated') -Recurse -Force -ErrorAction SilentlyContinue
}
# Espaço livre (GB) no disco de um caminho.
function Get-EspacoLivre([string]$Caminho) {
    (New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($Caminho))).AvailableFreeSpace / 1GB
}
function Invoke-Checked {
    param([string]$Exe, [string[]]$ArgList)
    Invoke-Native $Exe $ArgList
    if ($LASTEXITCODE -ne 0) { throw "Falhou ($LASTEXITCODE): $Exe $($ArgList -join ' ')" }
}

# Colchetes no caminho quebram a compilação: o CMake lê [ ] como padrão de busca e não
# acha os arquivos gerados. Melhor avisar já do que falhar depois de meia hora.
if ($Root -match '[\[\]]') {
    Stop-Setup @('O caminho desta pasta tem colchetes [ ], e a compilação não funciona com eles:',
                 "    $Root",
                 'Mova ou renomeie a pasta para um caminho sem [ ] (ex.: C:\Jogos\iss-deluxe) e rode de novo.')
}
# O Windows limita os caminhos a 260 letras, e a compilação cria arquivos até 180 letras
# abaixo desta pasta.
if ($Root.Length -gt 70) {
    Stop-Setup @("O caminho desta pasta é comprido demais para a compilação ($($Root.Length) letras, o limite é 70):",
                 "    $Root",
                 'Mova a pasta iss-deluxe para C:\Jogos (fica C:\Jogos\iss-deluxe) e rode de novo.')
}

try {
# --- 1. Computador, pasta e espaço ---------------------------------------------
Write-Step '[1/7] Conferindo o computador e o espaço livre (alguns segundos)'
if (-not [Environment]::Is64BitOperatingSystem) {
    Stop-Setup @('Este Windows é de 32 bits. O jogo precisa do Windows 10 ou 11 de 64 bits.')
}
if ([Environment]::OSVersion.Version.Major -lt 10) {
    Stop-Setup @('O jogo precisa do Windows 10 ou 11 (este é o Windows ' + [Environment]::OSVersion.Version + ').')
}
Write-Ok "Windows $([Environment]::OSVersion.Version) de 64 bits"
# Python, cmake e clang vêm no pacote de ferramentas baixado na etapa 3. O Git só é
# preciso na cópia feita com 'git clone' (o pacote .zip já vem completo).
if (Test-Path -LiteralPath (Join-Path $Root '.git')) {
    if (Get-Command git -ErrorAction SilentlyContinue) { Write-Ok 'Git' }
    else {
        Stop-Setup @('Esta pasta foi baixada com o Git, mas o Git não foi encontrado.', '',
                     'Instale o Git (no PowerShell: winget install --id Git.Git -e), feche e abra',
                     'o instalador de novo. Ou use o pacote, que não precisa do Git:',
                     '    https://github.com/issdrecomp/issdrecomp/releases/latest')
    }
}
# OneDrive: sincronizar os 4 GB do jogo montado deixa tudo lento e pode travar arquivos
# no meio da compilação.
if ($Root -match '\\OneDrive( - [^\\]*)?(\\|$)' -or
    ($env:OneDrive -and $Root.StartsWith($env:OneDrive, [StringComparison]::OrdinalIgnoreCase))) {
    Write-Warn 'A pasta do projeto está dentro do OneDrive. Se a instalação falhar, mova a pasta para C:\Jogos.'
}
# Só avisa: a instalação continua e passa a valer quando o driver de vídeo for instalado.
# No -MontarPacote (CI) não há placa de vídeo, e o pacote não depende disso.
if (-not $MontarPacote) {
    $gl = Test-OpenGl
    if ($gl -and $gl.Ok) { Write-Ok "OpenGL $($gl.Versao)" }
    elseif ($gl) {
        Write-Warn "Este computador não oferece OpenGL 3.3 (encontrado: $($gl.Versao) $($gl.Placa))."
        Write-Warn 'Sem ele o jogo fecha logo ao abrir. Instale o driver da placa de vídeo (NVIDIA, AMD'
        Write-Warn 'ou Intel, ou o Windows Update); em máquina virtual, ligue a aceleração 3D; pela'
        Write-Warn 'Área de Trabalho Remota o jogo não abre. A instalação continua.'
    }
}

# Espaço livre: imagem (270 MB) + C gerado (~120 MB) + build (~300 MB) + ModKit (~100 MB).
# As ferramentas (~1 GB, na primeira vez) ficam na pasta do usuário, que pode ser outro disco.
$TemFerramentas = $Modulo -or [bool](Get-PacotesLocais | Select-Object -First 1)
if ($Modulo) { Write-Ok 'executável do jogo e ferramentas do pacote (Python e tcc)' }
elseif (-not $MontarPacote -and (Test-Path -LiteralPath $ModInfo)) { Remove-Modulo }
$freeGb = [math]::Floor((Get-EspacoLivre $Root))
$precisa = @{}
if (-not (Test-Path -LiteralPath (Join-Path $Game 'generated'))) { $precisa[[IO.Path]::GetPathRoot($Root)] = 2 }
if (-not $TemFerramentas) {
    $d = [IO.Path]::GetPathRoot($HOME)
    $precisa[$d] = $(if ($precisa.ContainsKey($d)) { $precisa[$d] } else { 0 }) + 2
}
foreach ($d in $precisa.Keys) {
    $livre = [math]::Floor((Get-EspacoLivre $d))
    if ($livre -lt $precisa[$d]) {
        Stop-Setup @("Pouco espaço livre: $livre GB no disco $d. A instalação precisa de uns $($precisa[$d]) GB nele.",
                     'Libere espaço (esvazie a Lixeira, apague downloads antigos) e rode de novo.')
    }
}
Write-Ok "espaço livre: $freeGb GB"

# O .zip guarda o horário de quem montou o pacote, sem fuso: a oeste dali (no Brasil, por 3
# horas depois do lançamento) os arquivos saem com data no futuro, e o ninja reconfigura sem
# parar ("manifest 'build.ninja' still dirty after 100 tries"). Traz essas datas para agora.
$agora = Get-Date
Get-ChildItem -LiteralPath $Game -Recurse -File -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -gt $agora } |
    ForEach-Object { try { $_.LastWriteTime = $agora } catch { } }

# --- 2. Disco ---------------------------------------------------------------
if (-not $MontarPacote) {
Write-Step '[2/7] Preparando o disco (até 1 minuto)'
New-Item -ItemType Directory -Force $DiscDir | Out-Null
$Criados = @()   # arquivos copiados para disc\ nesta execução (apagados se o disco for recusado)

if (-not $Disc) {
    $oficial = Join-Path $DiscDir 'International Superstar Soccer Deluxe (Europe).cue'
    if (Test-Path -LiteralPath $oficial) { $Disc = $oficial }
    else {
        foreach ($ext in '*.cue', '*.zip', '*.bin') {
            $found = Get-ChildItem -LiteralPath $DiscDir -Filter $ext -File -ErrorAction SilentlyContinue |
                     Sort-Object Name | Select-Object -First 1
            if ($found) { $Disc = $found.FullName; break }
        }
    }
}
if (-not $Disc) {
    Add-Type -AssemblyName System.Windows.Forms
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Title  = 'Escolha o International Superstar Soccer Deluxe (PAL, SLES-00511): .zip, .cue ou .bin'
    $dlg.Filter = 'Jogo (*.zip;*.cue;*.bin)|*.zip;*.cue;*.bin|Todos os arquivos (*.*)|*.*'
    if ($dlg.ShowDialog() -ne 'OK') {
        Stop-Setup @('Nenhum disco escolhido.',
                     "Copie o arquivo do jogo (.zip, ou .cue + .bin) para $DiscDir e rode de novo.")
    }
    $Disc = $dlg.FileName
}
if (-not (Test-Path -LiteralPath $Disc)) {
    Stop-Setup @("Arquivo não encontrado: $Disc", 'Confira o nome e a pasta. Nomes com espaços precisam ficar entre aspas.')
}
# Veio uma pasta: escolhe o arquivo do jogo dentro dela (e das subpastas, 1 nível):
# o .cue (de preferência o de nome oficial), senão um .zip, senão o .bin.
if (Test-Path -LiteralPath $Disc -PathType Container) {
    $pasta = (Resolve-Path -LiteralPath $Disc).Path
    $dirs = @(Get-Item -LiteralPath $pasta) + @(Get-ChildItem -LiteralPath $pasta -Directory -ErrorAction SilentlyContinue)
    $achados = @($dirs | ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -File -ErrorAction SilentlyContinue })
    $escolhido = $null
    foreach ($e in '.cue', '.zip', '.bin') {
        $c = @($achados | Where-Object { $_.Extension -eq $e } |
               Sort-Object @{ e = { $_.BaseName -ne 'International Superstar Soccer Deluxe (Europe)' } },
                           @{ e = { $_.Length -ne 282240000 } }, FullName)
        if ($c.Count -gt 0) { $escolhido = $c[0].FullName; break }
    }
    if (-not $escolhido) {
        Stop-Setup @('Não achei o jogo na pasta escolhida (nenhum .cue, .bin ou .zip):', "    $pasta",
                     'Escolha a pasta onde estão o .cue e o .bin, ou o .zip do jogo.')
    }
    Write-Host "  na pasta escolhida, vou usar: $($escolhido.Substring($pasta.TrimEnd('\').Length + 1))"
    $Disc = $escolhido
}
$Disc = (Resolve-Path -LiteralPath $Disc).Path
$ext  = [IO.Path]::GetExtension($Disc).ToLowerInvariant()

function Copy-ToDisc([string]$src) {
    $dest = Join-Path $DiscDir (Split-Path -Leaf $src)
    if ((Resolve-Path -LiteralPath (Split-Path -Parent $src)).Path -eq (Resolve-Path -LiteralPath $DiscDir).Path) { return $dest }
    Write-Host "  copiando $(Split-Path -Leaf $src) ..."
    Copy-Item -LiteralPath $src -Destination $dest -Force
    $script:Criados += $dest
    return $dest
}
function New-Cue([string]$cuePath, [string]$binName) {
    $txt = "FILE `"$binName`" BINARY`n  TRACK 01 MODE2/2352`n    INDEX 01 00:00:00`n"
    [IO.File]::WriteAllText($cuePath, $txt, (New-Object Text.UTF8Encoding $false))
    $script:Criados += $cuePath
}

if ($ext -in '.7z', '.rar') {
    Stop-Setup @("O arquivo está compactado em $ext.",
                 'Extraia primeiro (botão direito > Extrair tudo / 7-Zip > Extrair aqui) e escolha o .cue ou o .bin.')
}
if ($ext -in '.iso', '.chd', '.ecm', '.img', '.pbp') {
    Stop-Setup @("O formato $ext não é aceito. É preciso o .bin + .cue (veja o guia do disco no README).")
}
if ($ext -eq '.zip') {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    try { $zip = [IO.Compression.ZipFile]::OpenRead($Disc) }
    catch { Stop-Setup @('O .zip está corrompido ou não é um .zip de verdade. Copie-o de novo.') }
    try {
        $entries = @($zip.Entries | Where-Object { $_.Name -match '\.(cue|bin)$' })
        if (-not ($entries | Where-Object { $_.Name -match '\.bin$' })) {
            $vistos = ($zip.Entries | Select-Object -First 5 | ForEach-Object { $_.Name }) -join ', '
            Stop-Setup @("O .zip não tem nenhum arquivo .bin dentro (encontrei: $vistos).",
                         'É preciso o jogo em .bin + .cue (veja o guia do disco no README).')
        }
        foreach ($e in $entries) {
            $dest = Join-Path $DiscDir $e.Name
            if ((Test-Path -LiteralPath $dest) -and (Get-Item -LiteralPath $dest).Length -eq $e.Length) {
                Write-Host "  já extraído: $($e.Name)"; continue
            }
            Write-Host "  extraindo $($e.Name) ..."
            [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $dest, $true)
            $Criados += $dest
        }
        $cue = $entries | Where-Object { $_.Name -match '\.cue$' } | Select-Object -First 1
        $bin = $entries | Where-Object { $_.Name -match '\.bin$' } | Select-Object -First 1
        $Disc = Join-Path $DiscDir $(if ($cue) { $cue.Name } else { $bin.Name })
        $ext  = [IO.Path]::GetExtension($Disc).ToLowerInvariant()
    } finally { $zip.Dispose() }
}
if ($ext -eq '.bin') {
    $bin = Copy-ToDisc $Disc
    $Disc = [IO.Path]::ChangeExtension($bin, '.cue')
    if (-not (Test-Path -LiteralPath $Disc)) {
        Write-Host '  criando o .cue que faltava'
        New-Cue $Disc (Split-Path -Leaf $bin)
    }
} elseif ($ext -eq '.cue') {
    # Copia o .cue e os .bin que ele cita. Se o .bin foi renomeado e há um só .bin
    # na pasta, corrige o .cue (o jogo tem uma trilha só).
    $srcDir = Split-Path -Parent $Disc
    $bins = @(Select-String -LiteralPath $Disc -Pattern '^\s*FILE\s+"(.+)"' |
              ForEach-Object { $_.Matches[0].Groups[1].Value })
    if ($bins.Count -eq 0) { Stop-Setup @('O .cue não cita nenhum arquivo .bin (linha FILE). Ele parece estar danificado.') }
    $faltando = @($bins | Where-Object { -not (Test-Path -LiteralPath (Join-Path $srcDir $_)) })
    $cueDest = Join-Path $DiscDir (Split-Path -Leaf $Disc)
    if ($faltando.Count -gt 0) {
        $naPasta = @(Get-ChildItem -LiteralPath $srcDir -Filter *.bin -File)
        if ($bins.Count -eq 1 -and $naPasta.Count -eq 1) {
            Write-Host "  o .cue cita '$($bins[0])', mas o .bin se chama '$($naPasta[0].Name)': corrigindo o .cue"
            $b = Copy-ToDisc $naPasta[0].FullName
            New-Cue $cueDest (Split-Path -Leaf $b)
        } else {
            Stop-Setup @("O .cue cita '$($faltando[0])', mas esse arquivo não está na mesma pasta do .cue:",
                         "    $srcDir",
                         'Deixe o .cue e o .bin juntos, na mesma pasta, e rode de novo.')
        }
    } else {
        foreach ($b in $bins) { Copy-ToDisc (Join-Path $srcDir $b) | Out-Null }
        Copy-ToDisc $Disc | Out-Null
    }
    $Disc = $cueDest
} elseif ($ext -ne '.zip') {
    Stop-Setup @("Não sei usar o arquivo $(Split-Path -Leaf $Disc). Escolha um .zip, .cue ou .bin.")
}
Write-Ok "disco: $Disc"

}   # -not $MontarPacote

# --- 3. Submódulos, patches e conferência do disco ----------------------------
if ($Modulo) { Write-Step '[3/7] Conferindo o pacote e o disco (alguns segundos)' }
else { Write-Step '[3/7] Baixando as ferramentas e conferindo o disco (na primeira vez, 3 a 10 minutos)' }
$Cli = Join-Path $Game 'psxrecomp\psxrecomp_cli.py'
if (Test-Path -LiteralPath (Join-Path $Root '.git')) {
    git -C $Root config core.longpaths true
    # Desfaz os patches antes de atualizar: com eles aplicados, o git recusa trocar o
    # commit do submódulo depois de um 'git pull'. Eles são reaplicados logo abaixo.
    foreach ($p in Get-ChildItem -LiteralPath (Join-Path $Game 'mods\patches') -Filter '*.patch' -ErrorAction SilentlyContinue) {
        $sub = @('psxrecomp', 'recomp-ui') | Where-Object { $p.Name.StartsWith("$_-") } | Select-Object -First 1
        if (-not $sub -or -not (Test-Path -LiteralPath (Join-Path $Game "$sub\.git"))) { continue }
        if ((Test-Native git @('-C', (Join-Path $Game $sub), 'apply', '--reverse', '--check', $p.FullName)) -eq 0) {
            Invoke-Checked git @('-C', (Join-Path $Game $sub), 'apply', '--reverse', $p.FullName)
        }
    }
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    Invoke-Native git @('-C', $Root, 'submodule', 'update', '--init', '--recursive')
    $subCode = $LASTEXITCODE; $ErrorActionPreference = $old
    if ($subCode -ne 0) {
        Stop-Setup @('Não foi possível baixar os submódulos (psxrecomp e recomp-ui).',
                     'Confira a internet e rode o setup de novo.')
    }
} elseif (-not (Test-Path -LiteralPath $Cli)) {
    Stop-Setup @('Esta pasta está incompleta: falta o framework (psxrecomp e recomp-ui).',
                 "O botão 'Code > Download ZIP' do GitHub não traz o framework. Baixe o pacote",
                 'completo (iss-deluxe-recomp.zip) em:',
                 '    https://github.com/issdrecomp/issdrecomp/releases/latest',
                 'ou use: git clone --recursive https://github.com/issdrecomp/issdrecomp.git iss-deluxe')
} else {
    # Pacote .zip baixado da internet: tira a marca "veio da internet" dos scripts, para o
    # Windows não perguntar de novo a cada .bat (Jogar.bat, ModKit.bat).
    Get-ChildItem -LiteralPath $Root -Recurse -File -Include *.bat, *.ps1, *.cmd -ErrorAction SilentlyContinue |
        Unblock-File -ErrorAction SilentlyContinue
}
if (-not (Test-Path -LiteralPath $Cli)) { Stop-Setup @("Framework ausente: $Cli", "Rode: git submodule update --init --recursive") }
Write-Ok 'psxrecomp e recomp-ui prontos'

# mods\patches\<submódulo>-*.patch é aplicado dentro de ISSDeluxeRecomp\<submódulo>
foreach ($p in Get-ChildItem -LiteralPath (Join-Path $Game 'mods\patches') -Filter '*.patch' -ErrorAction SilentlyContinue) {
    $sub = @('psxrecomp', 'recomp-ui') | Where-Object { $p.Name.StartsWith("$_-") } | Select-Object -First 1
    if (-not $sub) { continue }
    $fw = Join-Path $Game $sub
    if (-not (Test-Path -LiteralPath (Join-Path $fw '.git'))) {
        # Pacote .zip (sem Git): os patches vêm aplicados e listados em .patches-applied.
        $lista = Join-Path $fw '.patches-applied'
        if ((Test-Path -LiteralPath $lista) -and ((Get-Content -LiteralPath $lista) -contains $p.Name)) {
            Write-Ok "patch já aplicado (pacote): $($p.Name)"; continue
        }
        Stop-Setup @("O pacote não traz o patch $($p.Name) aplicado ao $sub.",
                     'Baixe o pacote de novo em https://github.com/issdrecomp/issdrecomp/releases/latest')
    }
    if ((Test-Native git @('-C', $fw, 'apply', '--reverse', '--check', $p.FullName)) -eq 0) {
        Write-Ok "patch já aplicado: $($p.Name)"; continue
    }
    if ((Test-Native git @('-C', $fw, 'apply', '--check', $p.FullName)) -ne 0) {
        Stop-Setup @("O patch $($p.Name) não se aplica ao $sub.",
                     "Rode 'git submodule update --init --recursive' e depois o setup de novo.")
    }
    Invoke-Checked git @('-C', $fw, 'apply', $p.FullName)
    Write-Ok "patch aplicado: $($p.Name)"
}

# --- 4 e 5. Conferir, gerar e compilar ---------------------------------------
# Caminhos com acento (ex.: "Área de Trabalho") precisam do chcp 65001 do início e
# do patch mods\patches\psxrecomp-utf8-paths.patch, aplicado acima.
Push-Location -LiteralPath $Game
try {
    # Ferramentas de compilação: cmake, clang e o Python que roda o psxrecomp vêm num pacote
    # só (cmake-clang-v1). O download é feito pelo Windows (veja Get-Arquivo): o Python não
    # confia nos certificados que um Windows novo ou um antivírus apresentam.
    $Py = $null; $PyArgs = @()
    $InstalarFerramentas = {
    foreach ($c in Get-PacotesLocais) {
        if ((Test-Native $c @($Cli, 'ensure-toolchain', '--project-root', '.', '--no-download')) -eq 0) { $Py = $c; break }
    }
    if ($Py) { Write-Ok 'ferramentas de compilação já instaladas' }
    else {
        $tcNome = 'cmake-clang-v1-windows-x64.zip'
        $tcUrl  = "https://github.com/RetroPortingToolKit/RetroPorting-Toolchains/releases/latest/download/$tcNome"
        # Quem baixou pelo navegador (rede que bloqueia o download) deixa o zip em Downloads.
        # (A pasta Downloads pode ter sido movida para outro lugar: pergunta ao Windows onde está.)
        $downloads = @((Join-Path $HOME 'Downloads'))
        try { $downloads += (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path } catch { }
        $tcZip = @((Join-Path $Root $tcNome)) + @($downloads | ForEach-Object { Join-Path $_ $tcNome }) |
                 Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
        $baixado = $false
        if (-not $tcZip) {
            $tcZip = Join-Path $env:TEMP $tcNome
            Write-Host '  baixando as ferramentas de compilação (cmake, clang e Python, uns 200 MB)...'
            try { Get-Arquivo $tcUrl $tcZip; $baixado = $true }
            catch {
                Stop-Setup @('Não foi possível baixar as ferramentas de compilação.',
                             "Motivo: $($_.Exception.Message)",
                             '',
                             'Baixe pelo navegador este arquivo e deixe-o na pasta Downloads (sem extrair):',
                             "    $tcUrl",
                             'Depois rode o instalador de novo: ele acha o arquivo sozinho.')
            }
        } else { Write-Host "  usando $tcZip" }
        $boot = Join-Path $env:TEMP "issd-python-$PID"
        try { Expand-PythonDoPacote $tcZip $boot }
        catch {
            Remove-Item -LiteralPath $boot -Recurse -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $tcZip -Force -ErrorAction SilentlyContinue
            Stop-Setup @('O arquivo das ferramentas de compilação veio incompleto ou danificado.',
                         "Motivo: $($_.Exception.Message)",
                         'Rode o instalador de novo para baixá-lo outra vez.')
        }
        Write-Host '  instalando as ferramentas (1 a 3 minutos)...'
        Invoke-Checked (Join-Path $boot 'python\python.exe') @($Cli, 'ensure-toolchain', '--project-root', '.', '--from-zip', $tcZip)
        foreach ($c in Get-PacotesLocais) {
            if ((Test-Native $c @($Cli, 'ensure-toolchain', '--project-root', '.', '--no-download')) -eq 0) { $Py = $c; break }
        }
        if (-not $Py) {
            # O pacote foi instalado, mas não num lugar conhecido: guarda o Python extraído.
            $fixo = Join-Path $Root '.ferramentas\python'
            Remove-Item -LiteralPath $fixo -Recurse -Force -ErrorAction SilentlyContinue
            New-Item -ItemType Directory -Force (Split-Path -Parent $fixo) | Out-Null
            Copy-Item -LiteralPath (Join-Path $boot 'python') -Destination $fixo -Recurse
            $Py = Join-Path $fixo 'python.exe'
        }
        Remove-Item -LiteralPath $boot -Recurse -Force -ErrorAction SilentlyContinue
        if ($baixado) { Remove-Item -LiteralPath $tcZip -Force -ErrorAction SilentlyContinue }
        Write-Ok 'ferramentas de compilação instaladas'
    }
    Write-Ok ("Python " + (& $Py -c 'import platform; print(platform.python_version())') + " (do pacote de ferramentas)")
    }
    if ($Modulo) {
        $Py = $ModPy
        if ((Test-Native $Py @('-c', 'import sys')) -ne 0) {
            Write-Warn 'O Python que vem no pacote não roda neste computador: vou baixar as ferramentas e compilar com o clang.'
            $Modulo = $false; Remove-Modulo
        } else { Write-Ok ("Python " + (& $Py -c 'import platform; print(platform.python_version())') + " (do pacote)") }
    }
    if (-not $Modulo) { . $InstalarFerramentas }

    if (-not $MontarPacote) {
    # Confere o disco antes das etapas demoradas (leva menos de 1 segundo).
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    Invoke-Native $Py ($PyArgs + @($Cli, 'verify-disc', '--config', 'game.toml', '--project-root', '.', '--disc', $Disc))
    $verifyCode = $LASTEXITCODE; $ErrorActionPreference = $old
    if ($verifyCode -ne 0) {
        $Criados | ForEach-Object { Remove-Item -LiteralPath $_ -Force -ErrorAction SilentlyContinue }
        Stop-Setup @('Este disco não é a versão aceita (International Superstar Soccer Deluxe, PAL europeia, SLES-00511).',
                     'Versões americana/japonesa, .iso ou cópias com erro de leitura são recusadas.',
                     'Veja "O meu arquivo do jogo serve?" no README.md.')
    }
    Write-Ok 'disco conferido: é a versão PAL SLES-00511'
    }

    $BaixarOverlay = {
    # Python embutido e tcc, usados para compilar trechos do jogo carregados do CD
    # (overlays). O psxrecomp aproveita o que estiver no cache se o SHA256 bater; sem
    # eles o jogo funciona, mas esses trechos rodam mais devagar (interpretados).
    $ovlDir = Join-Path $Game '.cache\overlay-toolchain'
    New-Item -ItemType Directory -Force $ovlDir | Out-Null
    # Endereços e SHA256 vêm do próprio psxrecomp (release_stage.TOOLCHAIN_PINS), para
    # acompanhar uma atualização do submódulo; os valores abaixo são só a reserva.
    $ovlArquivos = @(
        @{ Url = 'https://www.python.org/ftp/python/3.13.1/python-3.13.1-embed-amd64.zip'
           Sha = '7b7923ff0183a8b8fca90f6047184b419b108cb437f75fc1c002f9d2f8bcec16' },
        @{ Url = 'https://download.savannah.gnu.org/releases/tinycc/tcc-0.9.27-win64-bin.zip'
           Sha = '34a721949a2583fdff725312da092fa0f5f1f284b702e6f811c6954714faabb2' })
    $pinsPy = "import sys; sys.path.insert(0, sys.argv[1]); import release_stage as r; p = r.TOOLCHAIN_PINS['win']; " +
              "print(p['python_url'] + '|' + p['python_sha256']); print(p['tcc_url'] + '|' + p['tcc_sha256'])"
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        $pins = @(& $Py @PyArgs -c $pinsPy (Join-Path $Game 'psxrecomp\tools') 2>$null | Where-Object { "$_" -match '^https://\S+\|[0-9a-f]{64}$' })
        if ($LASTEXITCODE -eq 0 -and $pins.Count -eq 2) {
            $ovlArquivos = @($pins | ForEach-Object { $u, $h = "$_" -split '\|'; @{ Url = $u; Sha = $h } })
        }
    } catch { } finally { $ErrorActionPreference = $old }
    foreach ($a in $ovlArquivos) {
        $dest = Join-Path $ovlDir ($a.Url -split '/')[-1]
        if ((Test-Path -LiteralPath $dest) -and (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash -eq $a.Sha) { continue }
        Write-Host "  baixando $(Split-Path -Leaf $dest)..."
        try {
            Get-Arquivo $a.Url $dest
            if ((Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash -ne $a.Sha) {
                Remove-Item -LiteralPath $dest -Force; throw 'o arquivo baixado veio diferente do esperado'
            }
        } catch { Write-Warn "Não consegui baixar $(Split-Path -Leaf $dest) ($($_.Exception.Message)). O jogo funciona, com alguns trechos mais lentos." }
    }

    }
    if (-not $Modulo) { . $BaixarOverlay }

    # --- Manutenção: monta o executável sem o jogo, para o pacote ----------------
    # Usado pelo CI (.github/workflows/package.yml), que não tem o disco: compila o runtime
    # com ISS_GAME_MODULE=ON e o gerador de código, guarda o Python das ferramentas em
    # .ferramentas\python e confere o mecanismo do módulo com um módulo de mentira.
    if ($MontarPacote) {
        Write-Step '[montar-pacote] Compilando o executável sem o jogo e o gerador de código'
        # O gerador vem antes: o rebuild copia para junto do executável o tcc e o Python
        # (overlay_toolchain), e essa cópia precisa do gerador já compilado.
        Invoke-Checked $Py ($PyArgs + @($Cli, 'ensure-emitters', '--project-root', '.'))
        Invoke-Checked $Py ($PyArgs + @($Cli, 'rebuild', '--config', 'game.toml', '--project-root', '.',
            '--build-dir', 'build-release', '--target', 'psx-runtime',
            '--exe-basename', 'ISSDeluxe_Recompiled', '--no-pgo', '--cmake-extra=-DISS_GAME_MODULE=ON'))
        if (-not (Test-Path -LiteralPath $Exe)) { Stop-Setup @('O executável não apareceu em:', "    $Exe") }
        if (-not (Test-Path -LiteralPath (Join-Path $Build 'overlay_toolchain\tcc\tcc.exe'))) {
            Stop-Setup @('O rebuild não copiou o tcc para junto do executável (overlay_toolchain\tcc).', 'Veja o aviso "overlay toolchain staging failed" acima.')
        }
        Write-Ok 'executável e gerador compilados'
        if ($Py -ne $ModPy) {
            Remove-Item -LiteralPath (Split-Path -Parent $ModPy) -Recurse -Force -ErrorAction SilentlyContinue
            New-Item -ItemType Directory -Force (Split-Path -Parent (Split-Path -Parent $ModPy)) | Out-Null
            Copy-Item -LiteralPath (Split-Path -Parent $Py) -Destination (Split-Path -Parent $ModPy) -Recurse
        }
        Write-Step '[montar-pacote] Autoteste do módulo (tcc do pacote, sem código do jogo)'
        $teste = Join-Path $ModInfo 'autoteste.dll'
        Invoke-Checked $ModPy @((Join-Path $ModInfo 'construir_modulo.py'), '--runtime', $Build,
            '--gerado', (Join-Path $Game 'modulo\autoteste'), '--saida', $teste)
        $env:ISS_MODULO_AUTOTESTE = '1'; $env:ISS_MODULO = $teste
        $c = Invoke-Codigo $Exe @()
        $env:ISS_MODULO_AUTOTESTE = $null; $env:ISS_MODULO = $null
        if ($c -ne 0) { Stop-Setup @("O autoteste do módulo falhou (código $c): o executável não conversa com um módulo montado pelo tcc.") }
        Remove-Item -LiteralPath $teste, "$teste.abi" -Force -ErrorAction SilentlyContinue
        Write-Ok 'autoteste do módulo'
        Write-Host "`nExecutável pronto para o pacote: $Build" -ForegroundColor Green
        try { Stop-Transcript | Out-Null } catch { }
        exit 0
    }

    $feito = $false
    if ($Modulo) {
        # O gerador de código vem compilado no pacote (psxrecomp\recompiler\build).
        $env:PSXRECOMP_PREBUILT_EMITTERS = '1'
        # Carimbo do módulo: identidade do runtime + versão do port. Uma atualização pode
        # mudar a tradução do jogo (game.toml, seeds) sem mudar o runtime: refaz a cada versão.
        $abi = (Get-Content -LiteralPath (Join-Path $ModInfo 'abi.txt') -Raw).Trim() + ' ' +
               (Get-Content -LiteralPath (Join-Path $Game 'VERSION') -Raw).Trim()
        $montar = @((Join-Path $ModInfo 'construir_modulo.py'), '--runtime', $Build,
                    '--gerado', (Join-Path $Game 'generated'), '--verificar', $Disc)
        if ((Test-Path -LiteralPath $ModArq) -and (Test-Path -LiteralPath "$ModArq.abi") -and
            ((Get-Content -LiteralPath "$ModArq.abi" -Raw).Trim() -eq $abi)) {
            Write-Step '[4/7] O código do jogo já está traduzido e compilado para esta versão'
            if ((Invoke-Codigo $Py ($montar + @('--so-verificar'))) -eq 0) {
                Write-Ok 'módulo do jogo conferido'
                Write-Step '[5/7] Nada a compilar'
                $feito = $true
            } else { Write-Warn 'O módulo que estava instalado não rodou: vou traduzir e compilar de novo.' }
        }
        if (-not $feito) {
            Write-Step '[4/7] Traduzindo o jogo para código C (alguns segundos)'
            Remove-Gerado
            if ((Invoke-Codigo $Py @($Cli, 'generate', '--config', 'game.toml', '--project-root', '.', '--disc', $Disc)) -eq 0) {
                Write-Ok 'código C gerado em ISSDeluxeRecomp\generated\'
                if ($SemCompilar) { Write-Step '[5/7] Compilação pulada (-SemCompilar)'; $feito = $true }
                else {
                    Write-Step '[5/7] Compilando o jogo (até 1 minuto)'
                    if ((Invoke-Codigo $Py ($montar + @('--carimbo', $abi))) -eq 0) { Write-Ok 'código do jogo compilado e conferido'; $feito = $true }
                }
            }
        }
        if (-not $feito) {
            # O tcc não deu conta neste computador: refaz tudo com o clang, nesta mesma execução.
            Write-Warn 'O código do jogo não compilou ou não rodou com o tcc.'
            Write-Warn 'Vou refazer a instalação compilando com o clang (3 a 15 minutos, baixa as ferramentas).'
            $env:PSXRECOMP_PREBUILT_EMITTERS = $null
            $Modulo = $false; Remove-Modulo
            Write-Step '[3/7] Baixando as ferramentas (na primeira vez, 3 a 10 minutos)'
            . $InstalarFerramentas
            . $BaixarOverlay
        }
    }
    if (-not $feito) {
        Write-Step '[4/7] Traduzindo o jogo para código C (alguns segundos)'
        Remove-Gerado
        Invoke-Checked $Py ($PyArgs + @($Cli, 'generate', '--config', 'game.toml', '--project-root', '.', '--disc', $Disc))
        Write-Ok 'código C gerado em ISSDeluxeRecomp\generated\'

        if (-not $SemCompilar) {
            Write-Step '[5/7] Compilando o jogo (3 a 15 minutos, a etapa mais longa)'
            # Cada compilação do clang usa até ~0,5 GB de RAM (medido nas partes de 14 MB do C
            # gerado). Uma por núcleo, num PC de 8 GB com 8 a 16 núcleos, enche a memória: o
            # Windows passa a usar o disco e a compilação parece travada. Limita pela memória livre.
            if (-not $env:CMAKE_BUILD_PARALLEL_LEVEL) {
                $nucleos = [Environment]::ProcessorCount
                $livreGb = 0
                try { $livreGb = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB } catch { }
                $porRam = $(if ($livreGb -gt 0) { [math]::Max(1, [math]::Floor(($livreGb - 1) / 0.7)) } else { 2 })
                $env:CMAKE_BUILD_PARALLEL_LEVEL = [string][math]::Min($nucleos, $porRam)
                Write-Host ("  compilando $($env:CMAKE_BUILD_PARALLEL_LEVEL) partes por vez " +
                            "($([math]::Round($livreGb, 1)) GB de memória livre, $nucleos núcleos)")
            }
            Write-Host '  Aparecem muitas mensagens técnicas e avisos ("warning"). Isso é normal.'
            Invoke-Checked $Py ($PyArgs + @($Cli, 'rebuild', '--config', 'game.toml', '--project-root', '.',
                '--build-dir', 'build-release', '--target', 'psx-runtime',
                '--exe-basename', 'ISSDeluxe_Recompiled', '--no-pgo', '--cmake-extra=-DISS_GAME_MODULE=OFF'))
            if (-not (Test-Path -LiteralPath $Exe)) {
                Stop-Setup @('A compilação terminou, mas o executável não apareceu em:', "    $Exe")
            }
            Write-Ok 'executável criado'
        } else { Write-Step '[5/7] Compilação pulada (-SemCompilar)' }
    }
} finally { Pop-Location }

# --- 6. ModKit --------------------------------------------------------------
if (-not $SemModKit) {
    Write-Step '[6/7] Extraindo os arquivos do disco para o ModKit (cerca de 1 minuto)'
    $data = Join-Path $Root 'modkit_data'
    New-Item -ItemType Directory -Force $data | Out-Null
    $cfg = [ordered]@{ cue = $Disc; game_dir = (Join-Path $Game 'build-release') }
    [IO.File]::WriteAllText((Join-Path $data 'config.json'), ($cfg | ConvertTo-Json), (New-Object Text.UTF8Encoding $false))
    # O ModKit.bat usa este Python (o do pacote de ferramentas): não é preciso ter outro.
    [IO.File]::WriteAllText((Join-Path $data 'python.txt'), $Py, (New-Object Text.UTF8Encoding $false))
    Push-Location -LiteralPath (Join-Path $Root 'modkit')
    try { Invoke-Checked $Py ($PyArgs + @('-m', 'issmodkit', 'extrair')) } finally { Pop-Location }
    Write-Ok 'arquivos extraídos em modkit_data\'
} else { Write-Step '[6/7] ModKit pulado (-SemModKit)' }

# --- 7. Atalhos -------------------------------------------------------------
Write-Step '[7/7] Criando os atalhos'
$Bat = Join-Path $Root 'Jogar.bat'
$Lnk = $null
if (-not $SemCompilar) {
    $batTxt = "@echo off`r`nrem Abre o ISS Deluxe Recomp. Criado pelo setup.ps1.`r`nchcp 65001 >nul`r`ncd /d `"%~dp0ISSDeluxeRecomp\build-release`"`r`nstart `"`" `"ISSDeluxe_Recompiled.exe`" %*`r`n"
    [IO.File]::WriteAllText($Bat, $batTxt, (New-Object Text.UTF8Encoding $false))
    Write-Ok "Jogar.bat: $Bat"
    if (-not $SemAtalho) {
        try {
            $Lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'ISS Deluxe Recomp.lnk'
            $sh = New-Object -ComObject WScript.Shell
            $s = $sh.CreateShortcut($Lnk)
            $s.TargetPath = $Exe
            $s.WorkingDirectory = Split-Path -Parent $Exe
            $s.IconLocation = "$Exe,0"
            $s.Description = 'International Superstar Soccer Deluxe, port nativo para PC'
            $s.Save()
            Write-Ok "atalho na Área de Trabalho: $Lnk"
        } catch { Write-Warn "Não foi possível criar o atalho na Área de Trabalho ($($_.Exception.Message)). Use o Jogar.bat."; $Lnk = $null }
    }
}

$script:Etapa = 'fim'
Write-Host "`nInstalação concluída!" -ForegroundColor Green
if (-not $SemCompilar) {
    Write-Host '  Para jogar, escolha uma opção:'
    if ($Lnk) { Write-Host '    - clique duas vezes em "ISS Deluxe Recomp" na Área de Trabalho;' }
    Write-Host "    - ou clique duas vezes em Jogar.bat, na pasta $Root"
    Write-Host ''
    Write-Host "  Executável:     $Exe"
    Write-Host "  Memory cards:   $Game\saves\"
}
if (-not $SemModKit) { Write-Host "  ModKit:         $Root\modkit\ModKit.bat" }
Write-Host "  Registro:       $Log"
}
catch {
    Write-Host "`n[X] A instalação parou na etapa `"$script:Etapa`"." -ForegroundColor Red
    Write-Host "    Erro: $($_.Exception.Message)"
    Write-Host '    Veja "Problemas comuns" no README.md. Se pedir ajuda, envie o arquivo:'
    Write-Host "    $Log"
    try { Stop-Transcript | Out-Null } catch { }
    exit 1
}
try { Stop-Transcript | Out-Null } catch { }
