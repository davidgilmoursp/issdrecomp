**Baixe o pacote do seu sistema abaixo**, extraia e abra o instalador:

- **Windows:** `iss-deluxe-recomp-windows.zip` → `Install.bat`
- **Linux:** `iss-deluxe-recomp-linux.tar.gz` → `bash install.sh`
- **Mac:** `iss-deluxe-recomp.zip` → `Install.command`

Não precisa de Git, Python nem de instalar nada. O passo a passo está no
[README](https://github.com/issdrecomp/issdrecomp#readme).

**Download the package for your system below**, extract it and open the installer:
`iss-deluxe-recomp-windows.zip` → `Install.bat` on Windows, `iss-deluxe-recomp-linux.tar.gz` →
`bash install.sh` on Linux, `iss-deluxe-recomp.zip` → `Install.command` on macOS. No Git,
Python or anything else to install.

**Descarga abajo el paquete de tu sistema**, extráelo y abre el instalador:
`iss-deluxe-recomp-windows.zip` → `Install.bat` en Windows, `iss-deluxe-recomp-linux.tar.gz` →
`bash install.sh` en Linux, `iss-deluxe-recomp.zip` → `Install.command` en macOS. No necesitas
Git, Python ni instalar nada.

> ⚠️ O jogo não vem junto: é preciso o seu próprio *International Superstar Soccer Deluxe*
> (versão europeia, SLES-00511). / The game is not included: you need your own copy (European
> version, SLES-00511). / El juego no está incluido: necesitas tu propia copia (versión
> europea, SLES-00511).

## O que mudou na v0.2.1

Correções no **ModKit** para quem relatou que as mudanças não apareciam no jogo:

- **Instalação movida ou renomeada:** o ModKit guardava o caminho antigo do jogo e
  instalava os mods num lugar que o jogo não lê, mesmo dizendo que tinha dado certo. Agora
  ele acha sozinho o jogo que está na mesma pasta que ele.
- Se a pasta do jogo não for encontrada, **Aplicar no jogo** mostra um erro em vez de
  "construído e ligado". Se o mod for para outro jogo que não o desta pasta, aparece um aviso.
- **Uniformes pintados sobre as cores originais** agora vão para o jogo com o botão
  **Aplicar no jogo**. Antes, o botão ignorava o mod que só tinha essas estampas.

**Já instalou a v0.2.0?** O jogo não mudou. Para ter as correções, baixe o pacote, copie a
pasta `modkit` dele por cima da sua e clique em **Aplicar no jogo** com o jogo fechado.
Seus mods e times continuam na pasta `modkit_data`.

## What's new in v0.2.1

**ModKit** fixes for players whose changes did not show up in the game:

- **Moved or renamed installation:** the ModKit kept the old game path and installed mods
  where the game does not read them, while reporting success. It now finds the game in the
  same folder as itself.
- If the game folder is not found, **Aplicar no jogo** (Apply to game) shows an error instead
  of reporting success. If the mod goes to a game other than the one in this folder, a
  warning appears.
- **Kits painted over the original colors** now reach the game through **Aplicar no jogo**.
  Before, the button skipped a mod that had only these prints.

**Already on v0.2.0?** The game itself is unchanged. To get the fixes, download the package,
copy its `modkit` folder over yours and click **Aplicar no jogo** with the game closed. Your
mods and teams stay in the `modkit_data` folder.

## Novedades de la v0.2.1

Correcciones del **ModKit** para quienes vieron que sus cambios no aparecían en el juego:

- **Instalación movida o renombrada:** el ModKit guardaba la ruta antigua del juego e
  instalaba los mods donde el juego no los lee, aunque decía que todo había ido bien. Ahora
  encuentra solo el juego que está en la misma carpeta.
- Si no encuentra la carpeta del juego, **Aplicar no jogo** (Aplicar en el juego) muestra un
  error en lugar de indicar que todo salió bien. Si el mod va a otro juego distinto del de esta
  carpeta, aparece un aviso.
- **Los uniformes pintados sobre los colores originales** ahora llegan al juego con
  **Aplicar no jogo**. Antes, el botón ignoraba el mod que solo tenía esos estampados.

**¿Ya tienes la v0.2.0?** El juego no cambió. Para tener las correcciones, descarga el
paquete, copia su carpeta `modkit` encima de la tuya y pulsa **Aplicar no jogo** con el juego
cerrado. Tus mods y equipos siguen en la carpeta `modkit_data`.
