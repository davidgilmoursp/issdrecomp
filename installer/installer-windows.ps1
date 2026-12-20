<#
  ISS Deluxe Recomp installer window (Windows). Opened by Install.bat.
  Janela do instalador do ISS Deluxe Recomp (Windows). Aberta pelo Install.bat.

  Pergunta onde está o jogo original (o .zip, o .cue/.bin ou a pasta com o .cue + .bin),
  confere a escolha e roda o setup.ps1 numa janela oculta, mostrando o progresso.
  O setup copia o jogo para a pasta disc\ (o arquivo original não muda) e monta tudo.
  Toda a saída do setup fica em installer.log, na pasta do projeto.
  Idiomas: inglês, português e espanhol (o do Windows; dá para trocar na janela).
#>
param([string]$Lang, [string]$Jogo)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.IO.Compression.FileSystem
[Windows.Forms.Application]::EnableVisualStyles()
# A janela é aberta sem console: um erro inesperado precisa aparecer numa mensagem, senão
# a pessoa clica no Install.bat e "nada acontece".
trap {
    [void][Windows.Forms.MessageBox]::Show(
        "ISS Deluxe Recomp: unexpected error / erro inesperado / error inesperado:`n`n$($_.Exception.Message)`n`n$($_.InvocationInfo.PositionMessage)",
        'ISS Deluxe Recomp', 'OK', 'Error')
    exit 1
}

$Root    = Split-Path -Parent $PSScriptRoot
$Setup   = Join-Path $Root 'setup.ps1'
$DiscDir = Join-Path $Root 'disc'
$Exe     = Join-Path $Root 'ISSDeluxeRecomp\build-release\ISSDeluxe_Recompiled.exe'
$Saida   = Join-Path $Root 'installer.log'
$Oficial = 'International Superstar Soccer Deluxe (Europe)'
$BinSize = 282240000
# Porcentagem no início de cada etapa do setup. A compilação (etapa 5) é quase todo o tempo.
$Base    = @{ 1 = 1; 2 = 4; 3 = 7; 4 = 12; 5 = 18; 6 = 93; 7 = 98 }

$Verde    = [Drawing.Color]::FromArgb(0, 128, 0)
$Vermelho = [Drawing.Color]::FromArgb(190, 0, 0)
$Laranja  = [Drawing.Color]::FromArgb(176, 96, 0)

# --- Textos -------------------------------------------------------------------

$Textos = @{
  en = @{
    Title = 'ISS Deluxe Recomp Installer'
    Where = '1. Choose the original game (European version, SLES-00511)'
    WhereHint = 'The .zip, the .cue or the .bin, or the folder that has them. You can also drag it into this window.'
    BtnFile = 'Choose file...'; BtnFolder = 'Choose folder...'
    Step2 = '2. Install'
    InfoFast = 'It takes 3 to 10 minutes and needs no internet connection: everything comes in the package. Nothing else needs to be installed. The game is copied to the project''s disc folder; your original file is not changed.'
    Info = 'It takes 20 to 45 minutes and needs an internet connection (the first time it downloads about 200 MB of build tools). Nothing else needs to be installed. The game is copied to the project''s disc folder; your original file is not changed.'
    NeedWin = 'The game needs 64-bit Windows 10 or 11.'
    MoveAsk = "For the installation to work, the installer must be in a simple folder.`n`nProblem: {0}`nCurrent folder: {1}`n`nCopy the installer to {2} and continue from there? The game is built there."
    MoveFail = "Could not copy to {0}: {1}`n`nExtract iss-deluxe-recomp.zip into C:\Jogos and open Install.bat from C:\Jogos\iss-deluxe."
    WhyBrackets = 'the folder path has [ ] brackets, which break the build'
    WhyLong = 'the folder path is too long (Windows limits path length)'
    WhyOneDrive = 'the folder is in OneDrive, which would try to sync the 4 GB of the built game'
    WhyZip = 'the installer was opened from inside the .zip, without extracting it'
    WhyReadOnly = 'this folder cannot be written to'
    WhyProtected = 'Windows Security (Controlled folder access) blocks the build tools in this folder'
    ShowDetails = 'Show details'; HideDetails = 'Hide details'
    Install = 'Install'; TryAgain = 'Try again'; Play = 'Play'; ModKit = 'Open the ModKit'
    Close = 'Close'; Cancel = 'Cancel'
    Starting = 'Starting the installation...'
    Steps = @('Checking the computer and free space', 'Preparing the disc', 'Downloading the build tools and checking the disc',
              'Translating the game into C code', 'Compiling the game (the longest step)',
              'Extracting the files for the ModKit', 'Creating the shortcuts')
    Compiling = 'Compiling the game: part {0} of {1}'
    Cancelled = 'Installation cancelled. Click Install to continue later: what was already done is reused.'
    Done = '✅ Installation complete! The "ISS Deluxe Recomp" shortcut is on your Desktop. The first time, check the Mods page in the launcher.'
    Failed = 'The installation stopped. The last messages below usually say what to do. Full log: installer.log'
    AskCancel = 'Cancel the installation?'
    AskClose = 'The installation is still running. Cancel it and close?'
    ErrStart = 'Could not start the setup: {0}'
    NoSetup = 'I couldn''t find setup.ps1 in {0}. Open Install.bat from inside the project folder.'
    PickFile = 'Choose the game: .zip, .cue or .bin'
    PickFolder = 'Choose the folder that has the game''s .cue and .bin'
    Filter = 'Game (*.zip;*.cue;*.bin)|*.zip;*.cue;*.bin|All files (*.*)|*.*'
    ChkEmpty = 'Choose the game: click Choose file or Choose folder, or drag it into this window.'
    ChkNotFound = 'I couldn''t find this file or folder.'
    ChkFolderEmpty = 'I couldn''t find the game in this folder (no .cue, .bin or .zip). Choose the folder that has the .cue and the .bin.'
    ChkFound = 'Found {0}. '
    ChkZipBad = 'This .zip is damaged or is not a real .zip.'
    ChkZipNoBin = 'This .zip has no .bin file inside.'
    ChkCueNoBin = 'The .bin is not in the same folder as the .cue. Put them together and choose again.'
    ChkArchive = 'The file is compressed as {0}. Extract it first (right-click > Extract) and choose the folder that comes out.'
    ChkFormat = 'The {0} format is not supported. You need the .bin + .cue (see the README).'
    ChkUnknown = 'Choose the .zip, the .cue, the .bin or the folder with the .cue and the .bin.'
    ChkOk = '✔ Looks right: the .bin is the size of the European version (SLES-00511).'
    ChkWarn = 'Warning: the .bin is not the size of the European version (282,240,000 bytes). The installation will most likely reject it.'
    ChkInDisc = '✔ The game is already in the project''s disc folder.'
    ChkError = 'Could not read the selection: {0}'
    NoGl = "This computer does not provide OpenGL 3.3, which the game needs to draw the screen. Without it the game closes right after opening.`n`nOpenGL found: {0} {1}`n`nWhat to do:`n• Install your graphics card driver (from NVIDIA, AMD or Intel, or Windows Update).`n• In a virtual machine, turn on 3D acceleration.`n• The game does not open over Remote Desktop: play on the computer itself.`n`nInstall anyway? It will work once the driver is installed."
  }
  pt = @{
    Title = 'Instalador do ISS Deluxe Recomp'
    Where = '1. Escolha o jogo original (versão europeia, SLES-00511)'
    WhereHint = 'O .zip, o .cue ou o .bin, ou a pasta onde eles estão. Você também pode arrastá-lo para esta janela.'
    BtnFile = 'Escolher arquivo...'; BtnFolder = 'Escolher pasta...'
    Step2 = '2. Instalar'
    InfoFast = 'Leva de 3 a 10 minutos e não precisa de internet: tudo vem no pacote. Não é preciso instalar mais nada. O jogo é copiado para a pasta disc do projeto; o arquivo original não muda.'
    Info = 'Leva de 20 a 45 minutos e precisa de internet (na primeira vez, baixa uns 200 MB de ferramentas de compilação). Não é preciso instalar mais nada. O jogo é copiado para a pasta disc do projeto; o arquivo original não muda.'
    NeedWin = 'O jogo precisa do Windows 10 ou 11 de 64 bits.'
    MoveAsk = "Para a instalação funcionar, o instalador precisa ficar numa pasta simples.`n`nProblema: {0}`nPasta atual: {1}`n`nCopiar o instalador para {2} e continuar de lá? O jogo é montado lá."
    MoveFail = "Não consegui copiar para {0}: {1}`n`nExtraia o iss-deluxe-recomp.zip em C:\Jogos e abra o Install.bat de C:\Jogos\iss-deluxe."
    WhyBrackets = 'o caminho da pasta tem colchetes [ ], que quebram a compilação'
    WhyLong = 'o caminho da pasta é comprido demais (o Windows limita o tamanho dos caminhos)'
    WhyOneDrive = 'a pasta está no OneDrive, que tentaria sincronizar os 4 GB do jogo montado'
    WhyZip = 'o instalador foi aberto de dentro do .zip, sem extrair'
    WhyReadOnly = 'não é possível gravar nesta pasta'
    WhyProtected = 'a Segurança do Windows (Acesso controlado a pastas) bloqueia as ferramentas de compilação nesta pasta'
    ShowDetails = 'Mostrar detalhes'; HideDetails = 'Esconder detalhes'
    Install = 'Instalar'; TryAgain = 'Tentar de novo'; Play = 'Jogar'; ModKit = 'Abrir o ModKit'
    Close = 'Fechar'; Cancel = 'Cancelar'
    Starting = 'Começando a instalação...'
    Steps = @('Conferindo o computador e o espaço livre', 'Preparando o disco', 'Baixando as ferramentas e conferindo o disco',
              'Traduzindo o jogo para código C', 'Compilando o jogo (a etapa mais longa)',
              'Extraindo os arquivos para o ModKit', 'Criando os atalhos')
    Compiling = 'Compilando o jogo: parte {0} de {1}'
    Cancelled = 'Instalação cancelada. Clique em Instalar para continuar depois: o que já foi feito é aproveitado.'
    Done = '✅ Instalação concluída! O atalho "ISS Deluxe Recomp" está na Área de Trabalho. Na primeira vez, ligue a Tradução PT-BR na página Mods do launcher.'
    Failed = 'A instalação parou. As últimas mensagens abaixo quase sempre dizem o que fazer (veja também "Deu erro, e agora?" no README). Registro completo: installer.log'
    AskCancel = 'Cancelar a instalação?'
    AskClose = 'A instalação ainda está rodando. Cancelar e fechar?'
    ErrStart = 'Não foi possível iniciar o setup: {0}'
    NoSetup = 'Não achei o setup.ps1 em {0}. Abra o Install.bat de dentro da pasta do projeto.'
    PickFile = 'Escolha o jogo: .zip, .cue ou .bin'
    PickFolder = 'Escolha a pasta onde estão o .cue e o .bin do jogo'
    Filter = 'Jogo (*.zip;*.cue;*.bin)|*.zip;*.cue;*.bin|Todos os arquivos (*.*)|*.*'
    ChkEmpty = 'Escolha o jogo: clique em Escolher arquivo ou Escolher pasta, ou arraste-o para esta janela.'
    ChkNotFound = 'Não achei este arquivo ou pasta.'
    ChkFolderEmpty = 'Não achei o jogo nesta pasta (nenhum .cue, .bin ou .zip). Escolha a pasta onde estão o .cue e o .bin.'
    ChkFound = 'Encontrei {0}. '
    ChkZipBad = 'Este .zip está corrompido ou não é um .zip de verdade.'
    ChkZipNoBin = 'Este .zip não tem nenhum arquivo .bin dentro.'
    ChkCueNoBin = 'O .bin não está na mesma pasta do .cue. Deixe os dois juntos e escolha de novo.'
    ChkArchive = 'O arquivo está compactado em {0}. Extraia primeiro (botão direito > Extrair) e escolha a pasta que saiu.'
    ChkFormat = 'O formato {0} não é aceito. É preciso o .bin + .cue (veja "O meu arquivo do jogo serve?" no README).'
    ChkUnknown = 'Escolha o .zip, o .cue, o .bin ou a pasta com o .cue e o .bin.'
    ChkOk = '✔ Parece certo: o .bin tem o tamanho da versão europeia (SLES-00511).'
    ChkWarn = 'Atenção: o .bin não tem o tamanho da versão europeia (282.240.000 bytes). A instalação deve recusá-lo.'
    ChkInDisc = '✔ O jogo já está na pasta disc do projeto.'
    ChkError = 'Não consegui ler a escolha: {0}'
    NoGl = "Este computador não oferece OpenGL 3.3, que o jogo precisa para desenhar a tela. Sem ele, o jogo fecha logo ao abrir.`n`nOpenGL encontrado: {0} {1}`n`nO que fazer:`n• Instale o driver da placa de vídeo (site da NVIDIA, AMD ou Intel, ou o Windows Update).`n• Em máquina virtual, ligue a aceleração 3D.`n• Pela Área de Trabalho Remota o jogo não abre: jogue no próprio computador.`n`nInstalar mesmo assim? O jogo passa a abrir depois que o driver for instalado."
  }
  es = @{
    Title = 'Instalador de ISS Deluxe Recomp'
    Where = '1. Elige el juego original (versión europea, SLES-00511)'
    WhereHint = 'El .zip, el .cue o el .bin, o la carpeta donde están. También puedes arrastrarlo a esta ventana.'
    BtnFile = 'Elegir archivo...'; BtnFolder = 'Elegir carpeta...'
    Step2 = '2. Instalar'
    InfoFast = 'Tarda de 3 a 10 minutos y no necesita internet: todo viene en el paquete. No hace falta instalar nada más. El juego se copia a la carpeta disc del proyecto; tu archivo original no cambia.'
    Info = 'Tarda de 20 a 45 minutos y necesita internet (la primera vez descarga unos 200 MB de herramientas de compilación). No hace falta instalar nada más. El juego se copia a la carpeta disc del proyecto; tu archivo original no cambia.'
    NeedWin = 'El juego necesita Windows 10 u 11 de 64 bits.'
    MoveAsk = "Para que la instalación funcione, el instalador debe estar en una carpeta simple.`n`nProblema: {0}`nCarpeta actual: {1}`n`n¿Copiar el instalador a {2} y continuar desde allí? El juego se monta allí."
    MoveFail = "No pude copiar a {0}: {1}`n`nExtrae iss-deluxe-recomp.zip en C:\Jogos y abre Install.bat desde C:\Jogos\iss-deluxe."
    WhyBrackets = 'la ruta de la carpeta tiene corchetes [ ], que rompen la compilación'
    WhyLong = 'la ruta de la carpeta es demasiado larga (Windows limita el largo de las rutas)'
    WhyOneDrive = 'la carpeta está en OneDrive, que intentaría sincronizar los 4 GB del juego montado'
    WhyZip = 'el instalador se abrió desde dentro del .zip, sin extraerlo'
    WhyReadOnly = 'no se puede escribir en esta carpeta'
    WhyProtected = 'Seguridad de Windows (Acceso controlado a carpetas) bloquea las herramientas de compilación en esta carpeta'
    ShowDetails = 'Mostrar detalles'; HideDetails = 'Ocultar detalles'
    Install = 'Instalar'; TryAgain = 'Intentar de nuevo'; Play = 'Jugar'; ModKit = 'Abrir el ModKit'
    Close = 'Cerrar'; Cancel = 'Cancelar'
    Starting = 'Iniciando la instalación...'
    Steps = @('Comprobando el equipo y el espacio libre', 'Preparando el disco', 'Descargando las herramientas y comprobando el disco',
              'Traduciendo el juego a código C', 'Compilando el juego (el paso más largo)',
              'Extrayendo los archivos para el ModKit', 'Creando los accesos directos')
    Compiling = 'Compilando el juego: parte {0} de {1}'
    Cancelled = 'Instalación cancelada. Haz clic en Instalar para continuar más tarde: se aprovecha lo que ya se hizo.'
    Done = '✅ ¡Instalación completada! El acceso directo "ISS Deluxe Recomp" está en el Escritorio. La primera vez, revisa la página Mods del launcher.'
    Failed = 'La instalación se detuvo. Los últimos mensajes de abajo casi siempre dicen qué hacer. Registro completo: installer.log'
    AskCancel = '¿Cancelar la instalación?'
    AskClose = 'La instalación sigue en curso. ¿Cancelarla y cerrar?'
    ErrStart = 'No se pudo iniciar el setup: {0}'
    NoSetup = 'No encontré setup.ps1 en {0}. Abre Install.bat desde la carpeta del proyecto.'
    PickFile = 'Elige el juego: .zip, .cue o .bin'
    PickFolder = 'Elige la carpeta donde están el .cue y el .bin del juego'
    Filter = 'Juego (*.zip;*.cue;*.bin)|*.zip;*.cue;*.bin|Todos los archivos (*.*)|*.*'
    ChkEmpty = 'Elige el juego: haz clic en Elegir archivo o Elegir carpeta, o arrástralo a esta ventana.'
    ChkNotFound = 'No encontré este archivo o carpeta.'
    ChkFolderEmpty = 'No encontré el juego en esta carpeta (ningún .cue, .bin o .zip). Elige la carpeta donde están el .cue y el .bin.'
    ChkFound = 'Encontré {0}. '
    ChkZipBad = 'Este .zip está dañado o no es un .zip de verdad.'
    ChkZipNoBin = 'Este .zip no tiene ningún archivo .bin dentro.'
    ChkCueNoBin = 'El .bin no está en la misma carpeta que el .cue. Ponlos juntos y elige de nuevo.'
    ChkArchive = 'El archivo está comprimido en {0}. Extráelo primero (clic derecho > Extraer) y elige la carpeta resultante.'
    ChkFormat = 'El formato {0} no es compatible. Necesitas el .bin + .cue (consulta el README).'
    ChkUnknown = 'Elige el .zip, el .cue, el .bin o la carpeta con el .cue y el .bin.'
    ChkOk = '✔ Parece correcto: el .bin tiene el tamaño de la versión europea (SLES-00511).'
    ChkWarn = 'Atención: el .bin no tiene el tamaño de la versión europea (282.240.000 bytes). Lo más probable es que la instalación lo rechace.'
    ChkInDisc = '✔ El juego ya está en la carpeta disc del proyecto.'
    ChkError = 'No se pudo leer la selección: {0}'
    NoGl = "Este equipo no ofrece OpenGL 3.3, que el juego necesita para dibujar la pantalla. Sin él, el juego se cierra apenas se abre.`n`nOpenGL encontrado: {0} {1}`n`nQué hacer:`n• Instala el controlador de la tarjeta de video (sitio de NVIDIA, AMD o Intel, o Windows Update).`n• En una máquina virtual, activa la aceleración 3D.`n• Por Escritorio remoto el juego no abre: juega en el propio equipo.`n`n¿Instalar de todos modos? El juego abrirá una vez instalado el controlador."
  }
}
$Idiomas = @(@('en', 'English'), @('pt', 'Português'), @('es', 'Español'))

if (-not $Lang) { $Lang = [Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName }
if (-not $Textos.ContainsKey($Lang)) { $Lang = 'en' }
$script:lang = $Lang

function T([string]$chave) { $Textos[$script:lang][$chave] }

function Show-Erro([string]$msg) {
    [void][Windows.Forms.MessageBox]::Show($msg, (T 'Title'), 'OK', 'Error')
}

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

# --- Conferência rápida da escolha (a conferência completa é feita pelo setup) ----
# Test-Escolha devolve chaves de texto (Msg, Prefixo), para a mensagem mudar junto com o idioma.

function Select-Melhor($arquivos, [string]$ext) {
    # Mesma ordem do setup: nome oficial primeiro, depois o .bin com o tamanho certo.
    @($arquivos | Where-Object { $_.Extension -eq $ext } |
      Sort-Object @{ e = { $_.BaseName -ne $Oficial } }, @{ e = { $_.Length -ne $BinSize } }, FullName) |
      Select-Object -First 1
}

function Test-Escolha([string]$p) {
    $p = $p.Trim().Trim('"')
    $r = [pscustomobject]@{ Ok = $false; Aviso = $false; Msg = @('ChkEmpty'); Achado = ''; Disco = $p }
    if (-not $p) { return $r }
    if (-not (Test-Path -LiteralPath $p)) { $r.Msg = @('ChkNotFound'); return $r }

    if (Test-Path -LiteralPath $p -PathType Container) {
        $dirs = @(Get-Item -LiteralPath $p) + @(Get-ChildItem -LiteralPath $p -Directory -ErrorAction SilentlyContinue)
        $arqs = @($dirs | ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -File -ErrorAction SilentlyContinue })
        $f = $null
        foreach ($e in '.cue', '.zip', '.bin') { $f = Select-Melhor $arqs $e; if ($f) { break } }
        if (-not $f) { $r.Msg = @('ChkFolderEmpty'); return $r }
        $r.Achado = $f.Name
        $p = $f.FullName
    }

    $item = Get-Item -LiteralPath $p
    $tamanho = $null
    $ext = $item.Extension.ToLowerInvariant()
    switch ($ext) {
        '.zip' {
            try { $zip = [IO.Compression.ZipFile]::OpenRead($p) }
            catch { $r.Msg = @('ChkZipBad'); return $r }
            try {
                $bin = @($zip.Entries | Where-Object { $_.Name -match '\.bin$' }) | Select-Object -First 1
                if (-not $bin) { $r.Msg = @('ChkZipNoBin'); return $r }
                $tamanho = $bin.Length
            } finally { $zip.Dispose() }
        }
        '.cue' {
            $pasta = Split-Path -Parent $p
            $refs = @(Select-String -LiteralPath $p -Pattern '^\s*FILE\s+"(.+)"' | ForEach-Object { $_.Matches[0].Groups[1].Value })
            $bins = @(Get-ChildItem -LiteralPath $pasta -Filter *.bin -File)
            if ($refs.Count -gt 0 -and (Test-Path -LiteralPath (Join-Path $pasta $refs[0]))) {
                $tamanho = (Get-Item -LiteralPath (Join-Path $pasta $refs[0])).Length
            } elseif ($bins.Count -eq 1) {
                $tamanho = $bins[0].Length   # .bin renomeado: o setup corrige o .cue
            } else { $r.Msg = @('ChkCueNoBin'); return $r }
        }
        '.bin' { $tamanho = $item.Length }
        default {
            if ($ext -in '.7z', '.rar') { $r.Msg = @('ChkArchive', $ext) }
            elseif ($ext -in '.iso', '.chd', '.ecm', '.img', '.pbp') { $r.Msg = @('ChkFormat', $ext) }
            else { $r.Msg = @('ChkUnknown') }
            return $r
        }
    }
    $r.Ok = $true
    $r.Disco = $p
    if ($tamanho -eq $BinSize) { $r.Msg = @('ChkOk') } else { $r.Aviso = $true; $r.Msg = @('ChkWarn') }
    return $r
}

function Format-Check($r) {
    $t = (T $r.Msg[0]) -f @($r.Msg | Select-Object -Skip 1)
    if ($r.Achado) { $t = ((T 'ChkFound') -f $r.Achado) + $t }
    if ($r.Ok -and $r.Disco.StartsWith($DiscDir, [StringComparison]::OrdinalIgnoreCase)) {
        $t = (T 'ChkInDisc') + ' ' + $t.Replace('✔ ', '')
    }
    return $t
}

function Find-Sugestao {
    # O jogo já está em disc\? Senão, procura em Downloads, Área de Trabalho e Documentos.
    $c = Join-Path $DiscDir "$Oficial.cue"
    if ((Test-Path -LiteralPath $c) -and (Test-Path -LiteralPath (Join-Path $DiscDir "$Oficial.bin"))) { return $c }
    $lugares = @((Join-Path $env:USERPROFILE 'Downloads'), [Environment]::GetFolderPath('Desktop'),
                 [Environment]::GetFolderPath('MyDocuments'))
    foreach ($l in $lugares) {
        if (-not $l -or -not (Test-Path -LiteralPath $l)) { continue }
        $a = @(Get-ChildItem -LiteralPath $l -ErrorAction SilentlyContinue |
               Where-Object { $_.Name -like '*Superstar Soccer Deluxe*' })
        foreach ($e in '.zip', '.cue', '.bin') {
            $f = $a | Where-Object { -not $_.PSIsContainer -and $_.Extension -eq $e } | Select-Object -First 1
            if ($f) { return $f.FullName }
        }
        $d = $a | Where-Object { $_.PSIsContainer } | Select-Object -First 1
        if ($d) { return $d.FullName }
    }
    return ''
}

# --- Pasta do projeto ----------------------------------------------------------
# Problemas que fazem a instalação falhar por causa da pasta onde o pacote foi extraído.
# Devolve a chave do texto que explica o problema, ou '' se a pasta serve.
function Get-ProblemaPasta([string]$p) {
    if ($p -match '[\[\]]') { return 'WhyBrackets' }
    if ($p.Length -gt 70) { return 'WhyLong' }       # o setup.ps1 usa o mesmo limite
    if ($env:TEMP -and $p.StartsWith($env:TEMP, [StringComparison]::OrdinalIgnoreCase)) { return 'WhyZip' }
    try {
        $t = Join-Path $p ".teste-gravacao-$PID"
        [IO.File]::WriteAllText($t, 'ok'); Remove-Item -LiteralPath $t -Force
    } catch { return 'WhyReadOnly' }
    if ($p -match '\\OneDrive( - [^\\]*)?(\\|$)' -or
        ($env:OneDrive -and $p.StartsWith($env:OneDrive, [StringComparison]::OrdinalIgnoreCase))) { return 'WhyOneDrive' }
    # Acesso controlado a pastas (proteção contra ransomware do Defender): o Python e o
    # clang baixados não podem gravar em Documentos, Área de Trabalho, Imagens...
    $protegidas = @('MyDocuments', 'Desktop', 'MyPictures', 'MyMusic', 'MyVideos') |
                  ForEach-Object { [Environment]::GetFolderPath($_) } | Where-Object { $_ }
    if ($protegidas | Where-Object { $p.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) }) {
        try {
            if ((Get-MpPreference -ErrorAction Stop).EnableControlledFolderAccess -eq 1) { return 'WhyProtected' }
        } catch { }
    }
    return ''
}

# Copia o pacote para uma pasta simples (C:\Jogos\iss-deluxe) e abre o instalador de lá.
# Não copia o que é refeito pela instalação (build, código gerado, disco).
function Move-ParaPastaSimples([string]$motivo) {
    $destinos = @((Join-Path "$env:SystemDrive\" 'Jogos\iss-deluxe'), (Join-Path $env:USERPROFILE 'Jogos\iss-deluxe'))
    $dest = $destinos | Where-Object { -not (Get-ProblemaPastaDestino $_) } | Select-Object -First 1
    if (-not $dest) { $dest = $destinos[0] }
    if ([IO.Path]::GetFullPath($dest).TrimEnd('\') -ieq [IO.Path]::GetFullPath($Root).TrimEnd('\')) { return $false }
    $resp = [Windows.Forms.MessageBox]::Show(((T 'MoveAsk') -f (T $motivo), $Root, $dest), (T 'Title'), 'YesNo', 'Warning')
    if ($resp -ne 'Yes') { return $false }
    try {
        New-Item -ItemType Directory -Force $dest | Out-Null
        $fora = @('ISSDeluxeRecomp\build-release', 'ISSDeluxeRecomp\generated', 'ISSDeluxeRecomp\.cache',
                  'modkit_data', 'disc', '.ferramentas') | ForEach-Object { Join-Path $Root $_ }
        $rcArgs = @($Root, $dest, '/E', '/R:1', '/W:1', '/NFL', '/NDL', '/NJH', '/NJS', '/NP', '/XD') + $fora
        & (Join-Path $env:SystemRoot 'System32\robocopy.exe') @rcArgs | Out-Null
        if ($LASTEXITCODE -ge 8) { throw "robocopy: código $LASTEXITCODE" }
        if (-not (Test-Path -LiteralPath (Join-Path $dest 'installer\installer-windows.ps1'))) { throw 'a cópia ficou incompleta' }
    } catch {
        Show-Erro ((T 'MoveFail') -f $dest, $_.Exception.Message)
        return $false
    }
    $jogo = $txt.Text.Trim().Trim('"')
    if ($jogo.EndsWith('\')) { $jogo += '.' }
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $argList = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$dest\installer\installer-windows.ps1`" -Lang $script:lang"
    if ($jogo) { $argList += " -Jogo `"$jogo`"" }
    Start-Process -FilePath $ps -ArgumentList $argList -WorkingDirectory $dest
    return $true
}
function Get-ProblemaPastaDestino([string]$p) {
    if ($p -match '[\[\]]' -or $p.Length -gt 70) { return $true }
    if ($env:OneDrive -and $p.StartsWith($env:OneDrive, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    # Dá para criar pastas ali? (Na raiz do C:, quem não é administrador cria pastas, mas
    # não arquivos: por isso o teste é com uma pasta.)
    $base = $p
    while ($base -and -not (Test-Path -LiteralPath $base)) { $base = Split-Path -Parent $base }
    if (-not $base) { return $true }
    try {
        $t = Join-Path $base ".teste-gravacao-$PID"
        [void][IO.Directory]::CreateDirectory($t); [IO.Directory]::Delete($t)
        return $false
    } catch { return $true }
}

# --- Janela -------------------------------------------------------------------

$fonte   = New-Object Drawing.Font('Segoe UI', 9.75)
$negrito = New-Object Drawing.Font('Segoe UI', 10.5, [Drawing.FontStyle]::Bold)

$form = New-Object Windows.Forms.Form
$form.Font = $fonte
$form.AutoScaleMode = 'Dpi'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.StartPosition = 'CenterScreen'
$form.ClientSize = New-Object Drawing.Size(640, 470)
$form.AllowDrop = $true
$ico = Join-Path $Root 'ISSDeluxeRecomp\assets\icone\ISSDeluxe.ico'
if (Test-Path -LiteralPath $ico) { try { $form.Icon = New-Object Drawing.Icon($ico) } catch { } }

function New-Ctl([string]$tipo, [int]$x, [int]$y, [int]$w, [int]$h) {
    $c = New-Object "Windows.Forms.$tipo"
    $c.Location = New-Object Drawing.Point($x, $y)
    $c.Size = New-Object Drawing.Size($w, $h)
    $form.Controls.Add($c)
    return $c
}

$cbLang = New-Ctl ComboBox 500 12 120 26
$cbLang.DropDownStyle = 'DropDownList'
foreach ($i in $Idiomas) { [void]$cbLang.Items.Add($i[1]) }

$y = 12
$png = Join-Path $Root 'ISSDeluxeRecomp\launcher_assets\img\title_logo.png'
if (Test-Path -LiteralPath $png) {
    $logo = New-Ctl PictureBox 20 $y 470 80
    $logo.SizeMode = 'Zoom'
    $logo.Image = [Drawing.Image]::FromFile($png)
    $y += 90
} else { $y += 36 }
$lbl1 = New-Ctl Label 20 $y 600 24
$lbl1.Font = $negrito
$y += 26
$lblDica = New-Ctl Label 20 $y 600 22
$y += 26
$txt = New-Ctl TextBox 20 ($y + 1) 318 26
$btnArq   = New-Ctl Button 346 $y 134 28
$btnPasta = New-Ctl Button 486 $y 134 28
$y += 34
$lblCheck = New-Ctl Label 20 $y 600 40
$y += 46
$lbl2 = New-Ctl Label 20 $y 600 24
$lbl2.Font = $negrito
$y += 26
$lblInfo = New-Ctl Label 20 $y 600 72
$y += 76
$bar = New-Ctl ProgressBar 20 $y 600 22
$y += 28
$lblEtapa = New-Ctl Label 20 $y 600 42
$y += 46
$lnkDet      = New-Ctl LinkLabel 20 ($y + 6) 180 22
$btnJogar    = New-Ctl Button 222 $y 126 32
$btnModKit   = New-Ctl Button 354 $y 130 32
$btnInstalar = New-Ctl Button 354 $y 130 32
$btnFechar   = New-Ctl Button 490 $y 130 32
$btnJogar.Visible = $false; $btnModKit.Visible = $false
$y += 42
$txtLog = New-Ctl TextBox 20 $y 600 230
$txtLog.Multiline = $true; $txtLog.ReadOnly = $true; $txtLog.ScrollBars = 'Vertical'; $txtLog.WordWrap = $false
$txtLog.Font = New-Object Drawing.Font('Consolas', 8.5)
$txtLog.Visible = $false
$AlturaBase = $y + 8
$form.ClientSize = New-Object Drawing.Size(640, $AlturaBase)
$form.AcceptButton = $btnInstalar

# --- Estado e textos que dependem dele ----------------------------------------

$script:rodando = $false
$script:estado = ''        # '', 'rodando', 'ok', 'falhou', 'cancelado'
$script:etapa = 0
$script:parte = $null      # @(a, b) durante a compilação
$script:jaFalhou = $false

function Set-Detalhes([bool]$mostrar) {
    $txtLog.Visible = $mostrar
    $lnkDet.Text = $(if ($mostrar) { T 'HideDetails' } else { T 'ShowDetails' })
    $h = $(if ($mostrar) { $AlturaBase + 240 } else { $AlturaBase })
    $form.ClientSize = New-Object Drawing.Size(640, $h)
}

function Update-Check {
    try { $r = Test-Escolha $txt.Text }
    catch { $r = [pscustomobject]@{ Ok = $false; Aviso = $false; Msg = @('ChkError', $_.Exception.Message); Achado = ''; Disco = '' } }
    $lblCheck.Text = Format-Check $r
    $lblCheck.ForeColor = $(if (-not $txt.Text.Trim()) { [Drawing.SystemColors]::ControlText }
                            elseif (-not $r.Ok) { $Vermelho } elseif ($r.Aviso) { $Laranja } else { $Verde })
    $btnInstalar.Enabled = $r.Ok -and -not $script:rodando
    return $r
}

function Update-Status {
    switch ($script:estado) {
        'rodando' {
            $lblEtapa.ForeColor = [Drawing.SystemColors]::ControlText
            if ($script:etapa -eq 0) { $lblEtapa.Text = T 'Starting' }
            elseif ($script:etapa -eq 5 -and $script:parte) {
                $lblEtapa.Text = '[5/7] ' + ((T 'Compiling') -f $script:parte[0], $script:parte[1])
            } else { $lblEtapa.Text = "[$($script:etapa)/7] " + (T 'Steps')[$script:etapa - 1] }
        }
        'ok'        { $lblEtapa.ForeColor = $Verde;    $lblEtapa.Text = T 'Done' }
        'falhou'    { $lblEtapa.ForeColor = $Vermelho; $lblEtapa.Text = T 'Failed' }
        'cancelado' { $lblEtapa.ForeColor = $Laranja;  $lblEtapa.Text = T 'Cancelled' }
        default     { $lblEtapa.Text = '' }
    }
}

function Set-Idioma([string]$codigo) {
    $script:lang = $codigo
    $form.Text = T 'Title'
    $lbl1.Text = T 'Where'
    $lblDica.Text = T 'WhereHint'
    $btnArq.Text = T 'BtnFile'
    $btnPasta.Text = T 'BtnFolder'
    $lbl2.Text = T 'Step2'
    # Pacote com o executável pronto: só o código do jogo é compilado (com o tcc), sem baixar nada.
    $rapido = Test-Path -LiteralPath (Join-Path $Root 'ISSDeluxeRecomp\build-release\modulo\abi.txt')
    $lblInfo.Text = T $(if ($rapido) { 'InfoFast' } else { 'Info' })
    $btnInstalar.Text = $(if ($script:jaFalhou) { T 'TryAgain' } else { T 'Install' })
    $btnJogar.Text = T 'Play'
    $btnModKit.Text = T 'ModKit'
    $btnFechar.Text = $(if ($script:rodando) { T 'Cancel' } else { T 'Close' })
    $lnkDet.Text = $(if ($txtLog.Visible) { T 'HideDetails' } else { T 'ShowDetails' })
    [void](Update-Check)
    Update-Status
}

function Set-Escolha([string]$p) {
    $txt.Text = $p
    [void](Update-Check)
}

# --- Rodar o setup e acompanhar a saída ---------------------------------------

$script:proc = $null
$script:pos = 0
$script:resto = ''
$script:dec = [Text.Encoding]::UTF8.GetDecoder()
$timer = New-Object Windows.Forms.Timer
$timer.Interval = 400

function Read-Saida {
    if (-not (Test-Path -LiteralPath $Saida)) { return }
    $fs = [IO.File]::Open($Saida, 'Open', 'Read', 'ReadWrite, Delete')
    try {
        if ($fs.Length -le $script:pos) { return }
        $fs.Position = $script:pos
        $buf = [byte[]]::new([int]($fs.Length - $script:pos))
        $n = $fs.Read($buf, 0, $buf.Length)
        $script:pos += $n
        $chars = [char[]]::new($script:dec.GetCharCount($buf, 0, $n))
        $m = $script:dec.GetChars($buf, 0, $n, $chars, 0)
        $script:resto += [string]::new($chars, 0, $m)
    } finally { $fs.Dispose() }

    $linhas = $script:resto -split "`r?`n"
    $script:resto = $linhas[$linhas.Count - 1]
    if ($linhas.Count -lt 2) { return }
    $sb = New-Object Text.StringBuilder
    $mudou = $false
    for ($i = 0; $i -lt $linhas.Count - 1; $i++) {
        $l = $linhas[$i]
        [void]$sb.Append($l).Append("`r`n")
        if ($l -match '==> \[(\d)/7\]') {
            $script:etapa = [int]$Matches[1]; $script:parte = $null
            $bar.Value = $Base[$script:etapa]; $mudou = $true
        } elseif ($script:etapa -eq 5 -and $l -match '^\[(\d+)/(\d+)\]') {
            $a = [int]$Matches[1]; $b = [int]$Matches[2]
            if ($b -ge 100) {
                $script:parte = @($a, $b)
                $bar.Value = [math]::Min(100, 18 + [int][math]::Floor(75 * $a / $b)); $mudou = $true
            }
        }
    }
    if ($mudou) { Update-Status }
    if ($txtLog.TextLength -gt 400000) { $txtLog.Text = $txtLog.Text.Substring(200000) }
    $txtLog.AppendText($sb.ToString())
}

function Set-Rodando([bool]$sim) {
    $script:rodando = $sim
    foreach ($c in $txt, $btnArq, $btnPasta) { $c.Enabled = -not $sim }
    $btnInstalar.Enabled = -not $sim
    $btnFechar.Text = $(if ($sim) { T 'Cancel' } else { T 'Close' })
}

function Start-Instalacao {
    $r = Update-Check
    if (-not $r.Ok) { return }
    $disco = $r.Disco
    if ($disco.EndsWith('\')) { $disco += '.' }   # "C:\pasta\" + aspas quebraria a linha de comando

    Remove-Item -LiteralPath $Saida -Force -ErrorAction SilentlyContinue
    $script:pos = 0; $script:resto = ''; $script:etapa = 0; $script:parte = $null
    $script:dec = [Text.Encoding]::UTF8.GetDecoder()
    $txtLog.Clear()
    $btnJogar.Visible = $false; $btnModKit.Visible = $false; $btnInstalar.Visible = $true
    $bar.Value = 0
    $script:estado = 'rodando'; Update-Status
    Set-Rodando $true

    # cmd.exe grava toda a saída do setup (inclusive a dos compiladores) em installer.log;
    # a janela lê esse arquivo aos poucos. chcp 65001: acentos em UTF-8.
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $cmd = "/d /s /c `"chcp 65001 >nul & `"$ps`" -NoProfile -ExecutionPolicy Bypass -File `"$Setup`" -Sim -Disc `"$disco`" > `"$Saida`" 2>&1`""
    $psi = New-Object Diagnostics.ProcessStartInfo((Join-Path $env:SystemRoot 'System32\cmd.exe'), $cmd)
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.WorkingDirectory = $Root
    $psi.EnvironmentVariables['PYTHONUNBUFFERED'] = '1'
    try { $script:proc = [Diagnostics.Process]::Start($psi) }
    catch {
        Set-Rodando $false; $script:estado = ''; Update-Status
        Show-Erro ((T 'ErrStart') -f $_.Exception.Message); return
    }
    $timer.Start()
}

function Stop-Instalacao {
    $timer.Stop()
    if ($script:proc -and -not $script:proc.HasExited) {
        # /T: encerra também o PowerShell, o Python e os compiladores abertos pelo setup.
        Start-Process taskkill.exe -ArgumentList '/PID', $script:proc.Id, '/T', '/F' -WindowStyle Hidden -Wait
    }
    Set-Rodando $false
    $bar.Value = 0
    $script:estado = 'cancelado'; Update-Status
}

function Complete-Instalacao([int]$codigo) {
    Set-Rodando $false
    if ($codigo -eq 0) {
        $bar.Value = 100
        $script:estado = 'ok'
        $btnInstalar.Visible = $false
        $btnJogar.Visible = (Test-Path -LiteralPath $Exe)
        $btnModKit.Visible = $true
        $form.AcceptButton = $btnJogar
    } else {
        $script:estado = 'falhou'
        $script:jaFalhou = $true
        $btnInstalar.Text = T 'TryAgain'
        [void](Update-Check)
        Set-Detalhes $true
        $txtLog.SelectionStart = $txtLog.TextLength
        $txtLog.ScrollToCaret()
    }
    Update-Status
}

# --- Eventos ------------------------------------------------------------------

$timer.Add_Tick({
    try {
        Read-Saida
        if ($script:proc.HasExited) {
            $timer.Stop()
            Read-Saida
            if ($script:resto) { $txtLog.AppendText($script:resto + "`r`n"); $script:resto = '' }
            Complete-Instalacao $script:proc.ExitCode
        }
    } catch { }   # arquivo ainda sendo criado: tenta de novo no próximo tique
})

$cbLang.Add_SelectedIndexChanged({ Set-Idioma $Idiomas[$cbLang.SelectedIndex][0] })

function Get-PastaInicial {
    $ini = Join-Path $env:USERPROFILE 'Downloads'
    $atual = $txt.Text.Trim().Trim('"')
    if ($atual -and (Test-Path -LiteralPath $atual)) {
        $ini = $(if (Test-Path -LiteralPath $atual -PathType Container) { $atual } else { Split-Path -Parent $atual })
    }
    return $ini
}
$btnArq.Add_Click({
    $ini = Get-PastaInicial
    $dlg = New-Object Windows.Forms.OpenFileDialog
    $dlg.Title = T 'PickFile'
    $dlg.Filter = T 'Filter'
    if (Test-Path -LiteralPath $ini) { $dlg.InitialDirectory = $ini }
    if ($dlg.ShowDialog($form) -eq 'OK') { Set-Escolha $dlg.FileName }
})
$btnPasta.Add_Click({
    $ini = Get-PastaInicial
    $dlg = New-Object Windows.Forms.FolderBrowserDialog
    $dlg.Description = T 'PickFolder'
    $dlg.ShowNewFolderButton = $false
    if (Test-Path -LiteralPath $ini) { $dlg.SelectedPath = $ini }
    if ($dlg.ShowDialog($form) -eq 'OK') { Set-Escolha $dlg.SelectedPath }
})

$txt.Add_TextChanged({ [void](Update-Check) })
$lnkDet.Add_LinkClicked({ Set-Detalhes (-not $txtLog.Visible) })
$btnInstalar.Add_Click({ Start-Instalacao })
$btnJogar.Add_Click({ Start-Process -FilePath $Exe -WorkingDirectory (Split-Path -Parent $Exe) })
$btnModKit.Add_Click({ Start-Process -FilePath (Join-Path $Root 'modkit\ModKit.bat') -WorkingDirectory (Join-Path $Root 'modkit') })
$btnFechar.Add_Click({
    if ($script:rodando) {
        $resp = [Windows.Forms.MessageBox]::Show((T 'AskCancel'), (T 'Title'), 'YesNo', 'Question')
        if ($resp -eq 'Yes') { Stop-Instalacao }
    } else { $form.Close() }
})
$form.Add_FormClosing({
    param($s, $e)
    if ($script:rodando) {
        $resp = [Windows.Forms.MessageBox]::Show((T 'AskClose'), (T 'Title'), 'YesNo', 'Question')
        if ($resp -eq 'Yes') { Stop-Instalacao } else { $e.Cancel = $true }
    }
})
# Arrastar o arquivo ou a pasta para a janela.
$form.Add_DragEnter({
    param($s, $e)
    if ($e.Data.GetDataPresent([Windows.Forms.DataFormats]::FileDrop) -and -not $script:rodando) { $e.Effect = 'Copy' }
})
$form.Add_DragDrop({
    param($s, $e)
    $arqs = $e.Data.GetData([Windows.Forms.DataFormats]::FileDrop)
    if ($arqs -and $arqs.Count -gt 0) { Set-Escolha $arqs[0] }
})

if (-not (Test-Path -LiteralPath $Setup)) {
    Show-Erro ((T 'NoSetup') -f $Root)
    exit 1
}
if (-not [Environment]::Is64BitOperatingSystem -or [Environment]::OSVersion.Version.Major -lt 10) {
    Show-Erro (T 'NeedWin')
    exit 1
}
# Sem OpenGL 3.3 o jogo não abre: avisa antes de instalar. Dá para continuar, porque a
# instalação vale depois que o driver de vídeo for instalado.
$gl = Test-OpenGl
if ($gl -and -not $gl.Ok) {
    $resp = [Windows.Forms.MessageBox]::Show(((T 'NoGl') -f $gl.Versao, $gl.Placa), (T 'Title'), 'YesNo', 'Warning')
    if ($resp -ne 'Yes') { exit 0 }
}
$sug = $(if ($Jogo -and (Test-Path -LiteralPath $Jogo)) { $Jogo } else { Find-Sugestao })
if ($sug) { $txt.Text = $sug }
# Escolher o idioma na lista aplica todos os textos (Set-Idioma).
$cbLang.SelectedIndex = [array]::IndexOf(@($Idiomas | ForEach-Object { $_[0] }), $script:lang)

# Pasta com problema (colchetes, caminho longo, OneDrive, dentro do .zip...): oferece
# copiar o instalador para C:\Jogos\iss-deluxe e continuar de lá.
$problema = Get-ProblemaPasta $Root
if ($problema -and (Move-ParaPastaSimples $problema)) { exit 0 }

[void]$form.ShowDialog()
