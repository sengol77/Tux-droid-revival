# ============================================================
#  Installateur Tux Droid Revival (Windows)
#  Un double-clic sur « Installer Tux.bat » suffit.
#  Il installe ScayTux corrigé, la télécommande et les deux studios,
#  récupère vos créations et crée les raccourcis sur le bureau.
# ============================================================
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
$kit   = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'fichiers'
$docs  = [Environment]::GetFolderPath('MyDocuments')
$dest  = Join-Path $docs 'ScayTux-master'
$tmp   = Join-Path $env:TEMP 'tux-installation'

function Etape($texte) { Write-Host ''; Write-Host ('>>> ' + $texte) -ForegroundColor Cyan }
function Ok($texte)    { Write-Host ('    OK : ' + $texte) -ForegroundColor Green }
function Echec($texte) {
    Write-Host ''; Write-Host ('PROBLEME : ' + $texte) -ForegroundColor Red
    [void][System.Windows.Forms.MessageBox]::Show("L'installation s'est arrêtée :`r`n`r`n$texte`r`n`r`nCopiez le texte de la fenêtre noire pour obtenir de l'aide.", 'Installation de Tux', 'OK', 'Warning')
    exit 1
}

try {
    Etape '1/7 Fermeture de la télécommande et de ScayTux, s''ils tournent'
    Get-CimInstance Win32_Process | Where-Object {
        ($_.Name -like 'powershell*' -and $_.CommandLine -like '*Tux-Commande.ps1*') -or
        ($_.Name -like 'java*' -and $_.CommandLine -like '*ScayTux*')
    } | ForEach-Object { try { Stop-Process -Id $_.ProcessId -Force } catch {} }
    Start-Sleep -Seconds 1
    Ok 'fait'

    Etape '2/7 Mise de côté de l''ancienne installation'
    $ancien = $null
    if (Test-Path $dest) {
        $ancien = Join-Path $docs ('ScayTux-ancien-' + (Get-Date -Format 'yyyy-MM-dd-HHmm'))
        Rename-Item $dest $ancien
        Ok ('ancienne installation renommée en ' + (Split-Path $ancien -Leaf))
    } else { Ok 'aucune ancienne installation' }

    Etape '3/7 Téléchargement de ScayTux corrigé (github.com/sengol77/ScayTux)'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
    New-Item -ItemType Directory $tmp | Out-Null
    $zip = Join-Path $tmp 'ScayTux.zip'
    Invoke-WebRequest 'https://github.com/sengol77/ScayTux/archive/refs/heads/master.zip' -OutFile $zip -UseBasicParsing
    Expand-Archive $zip -DestinationPath (Join-Path $tmp 'x') -Force
    $bat = Get-ChildItem (Join-Path $tmp 'x') -Recurse -Filter 'START_WINDOWS.bat' | Select-Object -First 1
    if (-not $bat) { Echec 'START_WINDOWS.bat introuvable dans le téléchargement.' }
    Move-Item $bat.DirectoryName $dest
    Get-ChildItem $dest -Recurse | Unblock-File
    Ok ('installé dans ' + $dest)

    Etape '4/7 Mise en place des correctifs, de la télécommande et des studios'
    # START_WINDOWS.bat au format Windows (sans abîmer les caractères spéciaux)
    $f = Join-Path $dest 'START_WINDOWS.bat'
    $t = [IO.File]::ReadAllText($f, [Text.Encoding]::UTF8) -replace "`r?`n", "`r`n"
    [IO.File]::WriteAllText($f, $t, (New-Object Text.UTF8Encoding($false)))
    # correctifs Java (même s'ils sont déjà là : on est sûr d'avoir les bons)
    $jt = Join-Path $dest 'src\main\java\com\kowalski7cc\jtuxdriver'
    Get-ChildItem $jt -File | Where-Object { $_.Name -ceq 'Tuxdroid.java' } | Remove-Item -Force
    Copy-Item (Join-Path $kit 'java\TuxDroid.java') $jt -Force
    Copy-Item (Join-Path $kit 'java\Command.java') $jt -Force
    Copy-Item (Join-Path $kit 'java\ServeurTux.java') (Join-Path $jt 'cli') -Force
    # télécommande (dernière version) et studios
    Copy-Item (Join-Path $kit 'Tux-Commande.ps1') $dest -Force
    Copy-Item (Join-Path $kit 'Lancer Tux.bat') $dest -Force
    New-Item -ItemType Directory (Join-Path $dest 'studio') -Force | Out-Null
    Copy-Item (Join-Path $kit 'studio\*') (Join-Path $dest 'studio') -Force
    Get-ChildItem $dest -Recurse | Unblock-File
    Ok 'fait'

    Etape '5/7 Récupération de vos créations'
    if ($ancien) {
        $n = 0
        foreach ($d in 'voix', 'choregraphies', 'sons', 'musiques', 'mes-creations') {
            $src = Join-Path $ancien $d
            if (Test-Path $src) { Copy-Item $src $dest -Recurse -Force; $n++ }
        }
        Get-ChildItem $ancien -File | Where-Object {
            $_.Extension -match '^\.(txt|mp3|wav|wma|att)$' -and -not (Test-Path (Join-Path $dest $_.Name))
        } | ForEach-Object { Copy-Item $_.FullName $dest; $n++ }
        # Maven déjà téléchargé : on le réutilise pour gagner du temps
        $outils = Join-Path $ancien 'tools'
        if ((Test-Path $outils) -and -not (Test-Path (Join-Path $dest 'tools'))) { Copy-Item $outils $dest -Recurse }
        Ok ("$n élément(s) recopié(s)")
    } else { Ok 'rien à récupérer' }

    Etape '6/7 Compilation de ScayTux (une à deux minutes, patience...)'
    $target = Join-Path $dest 'target'
    if (Test-Path $target) { Remove-Item $target -Recurse -Force }
    Push-Location $dest
    cmd /c 'START_WINDOWS.bat < nul > journal-installation.txt 2>&1'
    Pop-Location
    if (-not (Test-Path (Join-Path $target 'ScayTux.jar'))) {
        Start-Process notepad (Join-Path $dest 'journal-installation.txt')
        Echec 'la compilation a échoué. Le journal vient de s''ouvrir dans le Bloc-notes.'
    }
    Ok 'ScayTux est prêt'

    Etape '7/7 Raccourcis sur le bureau'
    $sh = New-Object -ComObject WScript.Shell
    $bureau = [Environment]::GetFolderPath('Desktop')
    function Raccourci($nom, $cible) {
        $r = $sh.CreateShortcut((Join-Path $bureau ($nom + '.lnk')))
        $r.TargetPath = $cible
        $r.WorkingDirectory = Split-Path $cible
        $r.Save()
    }
    Raccourci 'Tux - Télécommande'    (Join-Path $dest 'Lancer Tux.bat')
    Raccourci 'Tux - Studio clair'    (Join-Path $dest 'studio\tux-attitunes-studio.html')
    Raccourci 'Tux - Studio sombre'   (Join-Path $dest 'studio\attitune-studio.html')
    Ok 'trois raccourcis créés'

    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host ''
    Write-Host 'INSTALLATION TERMINEE !' -ForegroundColor Green
    [void][System.Windows.Forms.MessageBox]::Show("Tux est installé !`r`n`r`nSur le bureau :`r`n - Tux - Télécommande (à lancer en premier)`r`n - Tux - Studio clair`r`n - Tux - Studio sombre", 'Installation de Tux', 'OK', 'Information')
}
catch {
    Echec $_.Exception.Message
}
