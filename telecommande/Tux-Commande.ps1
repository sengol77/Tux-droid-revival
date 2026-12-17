# ============================================================
#  Tux-Commande : interface en français pour piloter Tux Droid
#  Utilise ScayTux (target\ScayTux.jar) en coulisses.
#  À placer dans le dossier ScayTux, à côté de START_WINDOWS.bat
# ============================================================

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$Dossier = Split-Path -Parent $MyInvocation.MyCommand.Path
$Jar     = Join-Path $Dossier 'target\ScayTux.jar'
$script:FichierSortie  = Join-Path $env:TEMP 'tux_sortie.txt'
$script:FichierErreurs = Join-Path $env:TEMP 'tux_erreurs.txt'
$script:Processus      = $null
$script:Description    = ''
$script:MontrerSortie  = $false

# ---------- Recherche de Java ----------
function Trouver-Java {
    $cmd = Get-Command java.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    if ($env:JAVA_HOME) {
        $p = Join-Path $env:JAVA_HOME 'bin\java.exe'
        if (Test-Path $p) { return $p }
    }
    $outils = Join-Path $Dossier 'tools'
    if (Test-Path $outils) {
        $p = Get-ChildItem -Path $outils -Recurse -Filter java.exe -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($p) { return $p.FullName }
    }
    return $null
}
$script:Java = Trouver-Java

# ---------- Voix française de Windows ----------
$script:Voix = $null
$script:NomVoix = ''
try {
    Add-Type -AssemblyName System.Speech
    $script:Voix = New-Object System.Speech.Synthesis.SpeechSynthesizer
    $fr = $script:Voix.GetInstalledVoices() |
          Where-Object { $_.Enabled -and $_.VoiceInfo.Culture.Name -like 'fr*' } |
          Select-Object -First 1
    if ($fr) {
        $script:Voix.SelectVoice($fr.VoiceInfo.Name)
        $script:NomVoix = $fr.VoiceInfo.Name
    }
} catch {
    $script:Voix = $null
}

# ---------- Renforcement du volume de la voix ----------
# Normalise la voix puis la compresse doucement (comme le son d'une radio),
# pour qu'elle reste bien audible malgré le format 8 bits du poisson.
try {
    Add-Type -Language CSharp -TypeDefinition @"
using System;
using System.IO;
using System.Text;
public static class TuxAudio {
    public static void Renforcer(string chemin, double puissance) {
        byte[] b = File.ReadAllBytes(chemin);
        int pos = 12, debut = -1, taille = 0;
        while (pos + 8 <= b.Length) {
            string id = Encoding.ASCII.GetString(b, pos, 4);
            int t = BitConverter.ToInt32(b, pos + 4);
            if (id == "data") { debut = pos + 8; taille = Math.Min(t, b.Length - debut); break; }
            pos += 8 + t + (t % 2);
        }
        if (debut < 0) return;
        int n = taille / 2;
        int crete = 1;
        for (int i = 0; i < n; i++) {
            int v = Math.Abs((int)BitConverter.ToInt16(b, debut + 2 * i));
            if (v > crete) crete = v;
        }
        double g = Math.Max(0.5, puissance);
        double norme = Math.Tanh(g);
        for (int i = 0; i < n; i++) {
            double x = BitConverter.ToInt16(b, debut + 2 * i) / (double)crete;
            double y = Math.Tanh(g * x) / norme * 0.95;
            short s = (short)Math.Round(y * 32767.0);
            byte[] o = BitConverter.GetBytes(s);
            b[debut + 2 * i] = o[0];
            b[debut + 2 * i + 1] = o[1];
        }
        File.WriteAllBytes(chemin, b);
    }
}
"@
    $script:RenforcementOk = $true
} catch {
    $script:RenforcementOk = $false
}

# ---------- Fenêtre ----------
$police      = New-Object System.Drawing.Font('Segoe UI', 11)
$policeTitre = New-Object System.Drawing.Font('Segoe UI', 11, [System.Drawing.FontStyle]::Bold)

$fenetre = New-Object System.Windows.Forms.Form
$fenetre.Text = 'Tux Droid - Télécommande'
$fenetre.Size = New-Object System.Drawing.Size(910, 760)
$fenetre.StartPosition = 'CenterScreen'
$fenetre.FormBorderStyle = 'FixedSingle'
$fenetre.MaximizeBox = $false
$fenetre.Font = $police

function Nouveau-Bouton([string]$texte, [int]$x, [int]$y, [int]$largeur, [scriptblock]$action) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $texte
    $b.Font = $police
    $b.Location = New-Object System.Drawing.Point($x, $y)
    $b.Size = New-Object System.Drawing.Size($largeur, 42)
    $b.Add_Click($action)
    return $b
}

function Nouveau-Groupe([string]$titre, [int]$x, [int]$y, [int]$largeur, [int]$hauteur) {
    $g = New-Object System.Windows.Forms.GroupBox
    $g.Text = $titre
    $g.Font = $policeTitre
    $g.Location = New-Object System.Drawing.Point($x, $y)
    $g.Size = New-Object System.Drawing.Size($largeur, $hauteur)
    return $g
}

function Nouvelle-Etiquette([string]$texte, [int]$x, [int]$y) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $texte
    $l.AutoSize = $true
    $l.Font = $police
    $l.Location = New-Object System.Drawing.Point($x, $y)
    return $l
}

# ---------- Journal ----------
$journal = New-Object System.Windows.Forms.TextBox
$journal.Multiline = $true
$journal.ReadOnly = $true
$journal.ScrollBars = 'Vertical'
$journal.Font = New-Object System.Drawing.Font('Consolas', 10)
$journal.Location = New-Object System.Drawing.Point(10, 535)
$journal.Size = New-Object System.Drawing.Size(875, 170)

function Ecrire-Journal([string]$texte) {
    $ligne = '[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'), $texte
    $journal.AppendText($ligne + [Environment]::NewLine)
}

$statut = Nouvelle-Etiquette 'Prêt' 545 487
$statut.Font = $policeTitre

# ---------- Lancement d'une commande ScayTux ----------
function Lancer-Tux([string]$arguments, [string]$description, [bool]$montrerSortie = $false) {
    if ($script:Processus -and -not $script:Processus.HasExited) {
        Ecrire-Journal 'Tux est encore occupé, patientez un instant...'
        return
    }
    if (-not $script:Java) {
        Ecrire-Journal 'ERREUR : Java est introuvable. Relancez START_WINDOWS.bat une fois.'
        return
    }
    if (-not (Test-Path $Jar)) {
        Ecrire-Journal "ERREUR : ScayTux.jar est introuvable ($Jar)."
        Ecrire-Journal 'Lancez START_WINDOWS.bat une fois pour le construire.'
        return
    }
    $script:Description   = $description
    $script:MontrerSortie = $montrerSortie
    Ecrire-Journal ($description + '...')
    $statut.Text = 'Tux travaille...'
    try {
        $argsComplets = '-jar "{0}" {1}' -f $Jar, $arguments
        $script:Processus = Start-Process -FilePath $script:Java -ArgumentList $argsComplets `
            -WorkingDirectory $Dossier -WindowStyle Hidden -PassThru `
            -RedirectStandardOutput $script:FichierSortie -RedirectStandardError $script:FichierErreurs
        $null = $script:Processus.Handle   # permet de lire le code de sortie ensuite
        $minuteur.Start()
    } catch {
        Ecrire-Journal ('ERREUR au lancement : ' + $_.Exception.Message)
        $statut.Text = 'Prêt'
    }
}

$minuteur = New-Object System.Windows.Forms.Timer
$minuteur.Interval = 300
$minuteur.Add_Tick({
    if ($script:Processus -and $script:Processus.HasExited) {
        $minuteur.Stop()
        $texte = ''
        if (Test-Path $script:FichierSortie)  { $texte += (Get-Content $script:FichierSortie  -Raw -ErrorAction SilentlyContinue) }
        if (Test-Path $script:FichierErreurs) { $texte += (Get-Content $script:FichierErreurs -Raw -ErrorAction SilentlyContinue) }
        if ($null -eq $texte) { $texte = '' }
        $lignes = $texte -split "`r?`n" | Where-Object { $_.Trim() -ne '' }
        $erreurs = $lignes | Where-Object { $_ -match 'ERROR|Exception|failure|failed|Permission' }
        if ($erreurs) {
            Ecrire-Journal ($script:Description + ' : PROBLÈME')
            foreach ($l in $erreurs) { Ecrire-Journal ('   ' + $l.Trim()) }
            Ecrire-Journal '   -> Vérifiez que Tux est allumé et que les yeux du poisson sont fixes.'
        } else {
            if ($script:MontrerSortie) {
                foreach ($l in $lignes) { Ecrire-Journal ('   ' + $l.Trim()) }
            }
            Ecrire-Journal ($script:Description + ' : terminé.')
        }
        $statut.Text = 'Prêt'
    }
})

# ============================================================
#  Groupe : Mouvements
# ============================================================
# Étalonnage mesuré sur votre Tux (avec la vitesse corrigée dans ScayTux) :
# 180° demandés donnaient environ 1 tour 1/4 avec l'ancien réglage.
# Si les angles ne tombent pas juste, ajustez ce nombre (plus grand = tourne plus).
$script:ValeurParDegre = 100.0 / 475.0
function Valeur-Rotation { return [Math]::Max(1, [int][Math]::Round([double]$nudTours.Value * $script:ValeurParDegre)) }

$gMouv = Nouveau-Groupe 'Mouvements' 10 10 435 155
$nudTours = New-Object System.Windows.Forms.NumericUpDown
$nudTours.Minimum = 45
$nudTours.Maximum = 1080
$nudTours.Increment = 45
$nudTours.Value = 180
$nudTours.Font = $police
$nudTours.Location = New-Object System.Drawing.Point(335, 37)
$nudTours.Size = New-Object System.Drawing.Size(85, 30)

$gMouv.Controls.Add((Nouveau-Bouton 'Battre des ailes' 10 30 200 { Lancer-Tux '--flap' 'Battre des ailes' }))
$gMouv.Controls.Add((Nouvelle-Etiquette 'Angle (°) :' 225 40))
$gMouv.Controls.Add($nudTours)
$gMouv.Controls.Add((Nouveau-Bouton 'Tourner à gauche' 10 85 200 {
    Lancer-Tux ('--spin left --val {0}' -f (Valeur-Rotation)) ('Tourner à gauche de ' + [int]$nudTours.Value + '°') }))
$gMouv.Controls.Add((Nouveau-Bouton 'Tourner à droite' 220 85 200 {
    Lancer-Tux ('--spin right --val {0}' -f (Valeur-Rotation)) ('Tourner à droite de ' + [int]$nudTours.Value + '°') }))

# ============================================================
#  Groupe : Yeux et bouche
# ============================================================
$gYeux = Nouveau-Groupe 'Yeux et bouche' 455 10 430 155
$gYeux.Controls.Add((Nouveau-Bouton 'Ouvrir les yeux'  10  30 135 { Lancer-Tux '--eyes true'  'Ouvrir les yeux' }))
$gYeux.Controls.Add((Nouveau-Bouton 'Fermer les yeux'  150 30 135 { Lancer-Tux '--eyes false' 'Fermer les yeux' }))
$gYeux.Controls.Add((Nouveau-Bouton 'Cligner'          290 30 130 { Lancer-Tux '--blink 3'    'Cligner des yeux' }))
$gYeux.Controls.Add((Nouveau-Bouton 'Ouvrir le bec'    10  85 135 { Lancer-Tux '--mouth true'  'Ouvrir le bec' }))
$gYeux.Controls.Add((Nouveau-Bouton 'Fermer le bec'    150 85 135 { Lancer-Tux '--mouth false' 'Fermer le bec' }))
$gYeux.Controls.Add((Nouveau-Bouton 'Bavarder'         290 85 130 { Lancer-Tux '--talk 5'      'Bouger le bec' }))

# ============================================================
#  Groupe : Lumière des yeux
# ============================================================
$gLum = Nouveau-Groupe 'Lumière des yeux' 10 175 435 155
$choixOeil = New-Object System.Windows.Forms.ComboBox
$choixOeil.DropDownStyle = 'DropDownList'
$choixOeil.Font = $police
[void]$choixOeil.Items.Add('Les deux yeux')
[void]$choixOeil.Items.Add('Œil gauche')
[void]$choixOeil.Items.Add('Œil droit')
$choixOeil.SelectedIndex = 0
$choixOeil.Location = New-Object System.Drawing.Point(10, 35)
$choixOeil.Size = New-Object System.Drawing.Size(170, 30)

$etiqIntensite = Nouvelle-Etiquette 'Intensité : 200' 190 30
$curseur = New-Object System.Windows.Forms.TrackBar
$curseur.Minimum = 0
$curseur.Maximum = 255
$curseur.Value = 200
$curseur.TickFrequency = 32
$curseur.Location = New-Object System.Drawing.Point(185, 50)
$curseur.Size = New-Object System.Drawing.Size(240, 35)
$curseur.Add_Scroll({ $etiqIntensite.Text = 'Intensité : ' + $curseur.Value })

function Numero-Oeil {
    switch ($choixOeil.SelectedIndex) { 1 { return 1 } 2 { return 2 } default { return 3 } }
}

$gLum.Controls.Add($choixOeil)
$gLum.Controls.Add($etiqIntensite)
$gLum.Controls.Add($curseur)
$gLum.Controls.Add((Nouveau-Bouton 'Allumer' 10 95 200 {
    Lancer-Tux ('--led {0} --intensity {1}' -f (Numero-Oeil), $curseur.Value) 'Allumer les yeux' }))
$gLum.Controls.Add((Nouveau-Bouton 'Éteindre' 220 95 200 {
    Lancer-Tux ('--led {0} --intensity 0' -f (Numero-Oeil)) 'Éteindre les yeux' }))

# ============================================================
#  Groupe : Animations et musique
# ============================================================
$gAnim = Nouveau-Groupe 'Animations et musique' 455 175 430 155
$nudAnim = New-Object System.Windows.Forms.NumericUpDown
$nudAnim.Minimum = 1
$nudAnim.Maximum = 100
$nudAnim.Value = 1
$nudAnim.Font = $police
$nudAnim.Location = New-Object System.Drawing.Point(125, 37)
$nudAnim.Size = New-Object System.Drawing.Size(70, 30)

$gAnim.Controls.Add((Nouvelle-Etiquette 'Animation n°' 10 40))
$gAnim.Controls.Add($nudAnim)
$gAnim.Controls.Add((Nouveau-Bouton 'Lancer l''animation' 205 30 215 {
    Lancer-Tux ('--combo {0}' -f [int]$nudAnim.Value) ('Animation n°' + [int]$nudAnim.Value) }))
$gAnim.Controls.Add((Nouveau-Bouton 'Danser sur une musique (MP3)...' 10 95 410 {
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'Musique MP3 (*.mp3)|*.mp3'
    $dlg.Title = 'Choisissez une musique pour Tux'
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        Lancer-Tux ('--play "{0}"' -f $dlg.FileName) ('Danse sur ' + [IO.Path]::GetFileName($dlg.FileName))
    }
}))

# ============================================================
#  Groupe : Parole
# ============================================================
$gParole = Nouveau-Groupe 'Faire parler Tux' 10 340 875 130
$zoneTexte = New-Object System.Windows.Forms.TextBox
$zoneTexte.Font = $police
$zoneTexte.Text = 'Bonjour, je suis Tux et je suis de retour !'
$zoneTexte.Location = New-Object System.Drawing.Point(10, 32)
$zoneTexte.Size = New-Object System.Drawing.Size(855, 30)

$caseBec = New-Object System.Windows.Forms.CheckBox
$caseBec.Text = 'Bouger le bec en parlant'
$caseBec.Checked = $true
$caseBec.AutoSize = $true
$caseBec.Font = $police
$caseBec.Location = New-Object System.Drawing.Point(640, 2)

$etiqPuissance = Nouvelle-Etiquette 'Puissance :' 165 3
$nudPuissance = New-Object System.Windows.Forms.NumericUpDown
$nudPuissance.Minimum = 1
$nudPuissance.Maximum = 6
$nudPuissance.DecimalPlaces = 1
$nudPuissance.Increment = 0.5
$nudPuissance.Value = 3
$nudPuissance.Font = $police
$nudPuissance.Location = New-Object System.Drawing.Point(255, 0)
$nudPuissance.Size = New-Object System.Drawing.Size(60, 30)

$etiqSilence = Nouvelle-Etiquette 'Silence avant (s) :' 330 3
$nudSilence = New-Object System.Windows.Forms.NumericUpDown
$nudSilence.Minimum = 0
$nudSilence.Maximum = 5
$nudSilence.DecimalPlaces = 1
$nudSilence.Increment = 0.5
$nudSilence.Value = 0.5
$nudSilence.Font = $police
$nudSilence.Location = New-Object System.Drawing.Point(470, 0)
$nudSilence.Size = New-Object System.Drawing.Size(60, 30)

$script:Lecteur = $null
$script:FichierVoix = Join-Path $env:TEMP 'tux_voix.wav'

$gParole.Controls.Add($zoneTexte)
$gParole.Controls.Add($caseBec)
$gParole.Controls.Add($etiqPuissance)
$gParole.Controls.Add($nudPuissance)
$etiqPuissance.BringToFront()
$nudPuissance.BringToFront()
$gParole.Controls.Add($etiqSilence)
$gParole.Controls.Add($nudSilence)
$caseBec.BringToFront()
$etiqSilence.BringToFront()
$nudSilence.BringToFront()
$gParole.Controls.Add((Nouveau-Bouton 'Parler en français (voix de Windows)' 10 75 420 {
    $t = $zoneTexte.Text.Trim()
    if ($t -eq '') { return }
    if (-not $script:Voix) {
        Ecrire-Journal 'ERREUR : la synthèse vocale de Windows n''est pas disponible.'
        return
    }
    if ($script:NomVoix -eq '') {
        Ecrire-Journal 'Aucune voix française installée : Tux parlera avec la voix par défaut.'
    }
    # 1) La voix est d'abord enregistrée dans un fichier son...
    try {
        if ($script:Lecteur) { $script:Lecteur.Stop() }
        $format = New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo(16000,
            [System.Speech.AudioFormat.AudioBitsPerSample]::Sixteen,
            [System.Speech.AudioFormat.AudioChannel]::Mono)
        $script:Voix.SetOutputToWaveFile($script:FichierVoix, $format)
        # Un peu de silence avant et après la phrase : laisse à la liaison
        # poisson -> Tux le temps de démarrer avant que la voix commence.
        $phrase = New-Object System.Speech.Synthesis.PromptBuilder($script:Voix.Voice.Culture)
        $phrase.AppendBreak([TimeSpan]::FromSeconds([double]$nudSilence.Value))
        $phrase.AppendText($t)
        $phrase.AppendBreak([TimeSpan]::FromSeconds(0.5))
        $script:Voix.Speak($phrase)
        $script:Voix.SetOutputToNull()
        if ($script:RenforcementOk) {
            [TuxAudio]::Renforcer($script:FichierVoix, [double]$nudPuissance.Value)
        }
    } catch {
        try { $script:Voix.SetOutputToNull() } catch {}
        Ecrire-Journal ('ERREUR de synthèse vocale : ' + $_.Exception.Message)
        return
    }
    # 2) ...puis joué comme un son ordinaire (comme la radio), donc vers le poisson.
    try {
        $script:Lecteur = New-Object System.Media.SoundPlayer($script:FichierVoix)
        $script:Lecteur.Load()
        $script:Lecteur.Play()
        Ecrire-Journal ('Tux dit : ' + $t)
    } catch {
        Ecrire-Journal ('ERREUR de lecture du son : ' + $_.Exception.Message)
        return
    }
    if ($caseBec.Checked) {
        $mots = ($t -split '\s+').Count
        Lancer-Tux ('--talk {0}' -f [Math]::Max(2, $mots)) 'Mouvement du bec'
    }
}))
$gParole.Controls.Add((Nouveau-Bouton 'Parler avec la voix de ScayTux' 445 75 420 {
    $t = $zoneTexte.Text.Trim().Replace('"', "'")
    if ($t -eq '') { return }
    Lancer-Tux ('--say "{0}"' -f $t) ('Tux dit (ScayTux) : ' + $t)
}))

# ============================================================
#  Connexion + statut
# ============================================================
$boutonConnexion = Nouveau-Bouton 'Vérifier la connexion' 10 478 255 {
    Lancer-Tux '--list' 'Vérification de la connexion' $true
}

$fenetre.Controls.Add($gMouv)
$fenetre.Controls.Add($gYeux)
$fenetre.Controls.Add($gLum)
$fenetre.Controls.Add($gAnim)
$fenetre.Controls.Add($gParole)
$fenetre.Controls.Add($boutonConnexion)
$fenetre.Controls.Add($statut)
$fenetre.Controls.Add($journal)

# ============================================================
#  Chorégraphies : Tux bouge en musique, seconde par seconde
# ============================================================

# Fabrique un fichier son de la phrase, avec la voix française renforcée.
function Fabriquer-Voix([string]$texte, [string]$fichier, [double]$silence) {
    $format = New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo(16000,
        [System.Speech.AudioFormat.AudioBitsPerSample]::Sixteen,
        [System.Speech.AudioFormat.AudioChannel]::Mono)
    try {
        $script:Voix.SetOutputToWaveFile($fichier, $format)
        $phrase = New-Object System.Speech.Synthesis.PromptBuilder($script:Voix.Voice.Culture)
        if ($silence -gt 0) { $phrase.AppendBreak([TimeSpan]::FromSeconds($silence)) }
        $phrase.AppendText($texte)
        $phrase.AppendBreak([TimeSpan]::FromSeconds(0.3))
        $script:Voix.Speak($phrase)
    } finally {
        try { $script:Voix.SetOutputToNull() } catch {}
    }
    if ($script:RenforcementOk) {
        [TuxAudio]::Renforcer($fichier, [double]$nudPuissance.Value)
    }
}

# Lance une commande ScayTux sans attendre (plusieurs peuvent tourner en même temps).
$script:ProcChoreo = New-Object System.Collections.ArrayList
function Lancer-TuxLibre([string]$arguments) {
    if (-not $script:Java -or -not (Test-Path $Jar)) { return }
    try {
        $p = Start-Process -FilePath $script:Java -ArgumentList ('-jar "{0}" {1}' -f $Jar, $arguments) `
             -WorkingDirectory $Dossier -WindowStyle Hidden -PassThru
        [void]$script:ProcChoreo.Add($p)
    } catch {
        Ecrire-Choreo ('Erreur au lancement : ' + $_.Exception.Message)
    }
}

$exempleChoreo = @'
# Chorégraphie de Noël pour Tux
# Une ligne = un moment : temps (en secondes)   action   paramètres
# Les lignes qui commencent par # sont des commentaires.
#
# Pour ajouter une musique, utilisez le bouton « Insérer une musique... »
#
0     yeux      cligner 3
0.5   lumiere   deux 255
1     dire      Joyeux Noël à tous !
4     ailes
5     tourner   gauche 180
7     ailes
8     tourner   droite 180
10    dire      Ho ho ho !
10    bec       bavarder 4
12    ailes
13    tourner   gauche 360
16    yeux      cligner 5
17    dire      Bonnes fêtes, et longue vie à Tux !
'@

$aideChoreo = @'
ACTIONS POSSIBLES (temps en secondes, ex. 2.5) :
  musique  C:\chemin\chanson.mp3      joue une musique (ou un .wav)
  dire     Bonjour tout le monde      Tux parle (voix française)
  ailes                               bat des ailes
  tourner  gauche 180                 tourne (gauche/droite, en degrés)
  yeux     ouvrir | fermer | cligner 3
  bec      ouvrir | fermer | bavarder 4
  lumiere  gauche | droit | deux  200 allume les yeux (0 = éteint, 255 = max)
  animation 12                        lance l'animation ScayTux n°12
  fin                                 arrête la musique
'@

$fenChoreo = New-Object System.Windows.Forms.Form
$fenChoreo.Text = 'Tux Droid - Chorégraphies'
$fenChoreo.Size = New-Object System.Drawing.Size(900, 760)
$fenChoreo.StartPosition = 'CenterScreen'
$fenChoreo.Font = $police

$editeur = New-Object System.Windows.Forms.TextBox
$editeur.Multiline = $true
$editeur.ScrollBars = 'Both'
$editeur.WordWrap = $false
$editeur.AcceptsTab = $true
$editeur.Font = New-Object System.Drawing.Font('Consolas', 11)
$editeur.Location = New-Object System.Drawing.Point(10, 10)
$editeur.Size = New-Object System.Drawing.Size(560, 470)
$editeur.Text = $exempleChoreo -replace "`r?`n", "`r`n"

$etiqAide = New-Object System.Windows.Forms.Label
$etiqAide.Text = $aideChoreo
$etiqAide.Font = New-Object System.Drawing.Font('Consolas', 8.5)
$etiqAide.Location = New-Object System.Drawing.Point(580, 10)
$etiqAide.Size = New-Object System.Drawing.Size(300, 300)

$journalChoreo = New-Object System.Windows.Forms.TextBox
$journalChoreo.Multiline = $true
$journalChoreo.ReadOnly = $true
$journalChoreo.ScrollBars = 'Vertical'
$journalChoreo.Font = New-Object System.Drawing.Font('Consolas', 10)
$journalChoreo.Location = New-Object System.Drawing.Point(10, 545)
$journalChoreo.Size = New-Object System.Drawing.Size(870, 160)

function Ecrire-Choreo([string]$texte) {
    $journalChoreo.AppendText($texte + [Environment]::NewLine)
}

$etiqTemps = Nouvelle-Etiquette 'Arrêté' 580 320
$etiqTemps.Font = New-Object System.Drawing.Font('Segoe UI', 16, [System.Drawing.FontStyle]::Bold)

$fenChoreo.Controls.Add((Nouvelle-Etiquette 'Avance des mouvements (s) :' 580 375))
$nudAvance = New-Object System.Windows.Forms.NumericUpDown
$nudAvance.Minimum = 0
$nudAvance.Maximum = 3
$nudAvance.DecimalPlaces = 1
$nudAvance.Increment = 0.1
$nudAvance.Value = 0.6
$nudAvance.Font = $police
$nudAvance.Location = New-Object System.Drawing.Point(790, 372)
$nudAvance.Size = New-Object System.Drawing.Size(70, 30)
$fenChoreo.Controls.Add($nudAvance)
$fenChoreo.Controls.Add((Nouvelle-Etiquette '(compense le délai des commandes)' 580 405))

# ---------- Lecture d'une chorégraphie ----------
$script:Evenements = @()
$script:IndexEvt = 0
$script:Chrono = New-Object System.Diagnostics.Stopwatch
$script:Musique = $null
$script:LecteursVoix = New-Object System.Collections.ArrayList
$script:DossierChoreo = $Dossier

function Lire-Nombre([string]$s) {
    return [double]::Parse($s.Replace(',', '.'), [Globalization.CultureInfo]::InvariantCulture)
}

function Analyser-Choreo {
    $liste = New-Object System.Collections.ArrayList
    $n = 0
    $numVoix = 0
    foreach ($ligne in ($editeur.Text -split "`r?`n")) {
        $n++
        $l = $ligne.Trim()
        if ($l -eq '' -or $l.StartsWith('#')) { continue }
        $morceaux = $l -split '\s+', 3
        if ($morceaux.Count -lt 2) { Ecrire-Choreo "Ligne $n ignorée (incomplète) : $l"; continue }
        try { $t = Lire-Nombre $morceaux[0] } catch { Ecrire-Choreo "Ligne $n ignorée (temps illisible) : $l"; continue }
        $action = $morceaux[1].ToLower()
        $param = ''
        if ($morceaux.Count -ge 3) { $param = $morceaux[2].Trim() }
        $p = $param.ToLower() -split '\s+'
        $evt = @{ Temps = $t; Type = 'tux'; Args = ''; Texte = $l; Fichier = '' }
        $ignorer = $false
        switch ($action) {
            'ailes'   { $evt.Args = '--flap' }
            'tourner' {
                $dir = 'left'; if ($p[0] -like 'dr*') { $dir = 'right' }
                $deg = 180; if ($p.Count -ge 2) { $deg = Lire-Nombre $p[1] }
                $val = [Math]::Max(1, [int][Math]::Round($deg * $script:ValeurParDegre))
                $evt.Args = ('--spin {0} --val {1}' -f $dir, $val)
            }
            'yeux' {
                switch -Wildcard ($p[0]) {
                    'ouv*' { $evt.Args = '--eyes true' }
                    'fer*' { $evt.Args = '--eyes false' }
                    default { $nb = 3; if ($p.Count -ge 2) { $nb = [int](Lire-Nombre $p[1]) }; $evt.Args = "--blink $nb" }
                }
            }
            'bec' {
                switch -Wildcard ($p[0]) {
                    'ouv*' { $evt.Args = '--mouth true' }
                    'fer*' { $evt.Args = '--mouth false' }
                    default { $nb = 4; if ($p.Count -ge 2) { $nb = [int](Lire-Nombre $p[1]) }; $evt.Args = "--talk $nb" }
                }
            }
            { $_ -in 'lumiere', 'lumière' } {
                $oeil = 3
                if ($p[0] -like 'g*') { $oeil = 1 } elseif ($p[0] -like 'dr*') { $oeil = 2 }
                $int = 255; if ($p.Count -ge 2) { $int = [int](Lire-Nombre $p[1]) }
                $evt.Args = ('--led {0} --intensity {1}' -f $oeil, [Math]::Min(255, [Math]::Max(0, $int)))
            }
            'animation' { $evt.Args = ('--combo {0}' -f [int](Lire-Nombre $p[0])) }
            'musique' {
                $f = $param.Trim('"')
                if (-not [IO.Path]::IsPathRooted($f)) { $f = Join-Path $script:DossierChoreo $f }
                if (-not (Test-Path $f)) { Ecrire-Choreo "Ligne $n : musique introuvable : $f"; $ignorer = $true }
                else { $evt.Type = 'musique'; $evt.Fichier = $f }
            }
            'dire' {
                if (-not $script:Voix) { Ecrire-Choreo "Ligne $n : voix indisponible"; $ignorer = $true; break }
                $numVoix++
                $f = Join-Path $env:TEMP ("tux_choreo_{0}.wav" -f $numVoix)
                Ecrire-Choreo "Préparation de la phrase : $param"
                Fabriquer-Voix $param $f 0
                $evt.Type = 'voix'; $evt.Fichier = $f
                $mots = ($param -split '\s+').Count
                # le bec bouge pendant la phrase
                [void]$liste.Add(@{ Temps = $t; Type = 'tux'; Args = ('--talk {0}' -f [Math]::Max(2, $mots)); Texte = '(bec)'; Fichier = '' })
            }
            'fin' { $evt.Type = 'fin' }
            default { Ecrire-Choreo "Ligne $n ignorée (action inconnue « $action ») : $l"; $ignorer = $true }
        }
        if ($ignorer) { continue }
        [void]$liste.Add($evt)
    }
    # Les mouvements partent un peu en avance pour compenser le démarrage de Java
    $avance = [double]$nudAvance.Value
    foreach ($e in $liste) {
        if ($e.Type -eq 'tux') { $e.Declenche = [Math]::Max(0, $e.Temps - $avance) }
        else { $e.Declenche = $e.Temps }
    }
    return @($liste | Sort-Object { $_.Declenche })
}

function Arreter-Choreo {
    $minuteurChoreo.Stop()
    $script:Chrono.Stop()
    if ($script:Musique) { try { $script:Musique.controls.stop() } catch {} }
    foreach ($l in $script:LecteursVoix) { try { $l.Stop() } catch {} }
    $script:LecteursVoix.Clear()
    foreach ($p in $script:ProcChoreo) { try { if (-not $p.HasExited) { $p.Kill() } } catch {} }
    $script:ProcChoreo.Clear()
    $etiqTemps.Text = 'Arrêté'
}

$minuteurChoreo = New-Object System.Windows.Forms.Timer
$minuteurChoreo.Interval = 40
$minuteurChoreo.Add_Tick({
    $s = $script:Chrono.Elapsed.TotalSeconds
    $etiqTemps.Text = ('Lecture : {0:0.0} s' -f $s)
    while ($script:IndexEvt -lt $script:Evenements.Count -and
           $script:Evenements[$script:IndexEvt].Declenche -le $s) {
        $e = $script:Evenements[$script:IndexEvt]
        $script:IndexEvt++
        switch ($e.Type) {
            'tux' { Lancer-TuxLibre $e.Args }
            'voix' {
                try {
                    $lv = New-Object System.Media.SoundPlayer($e.Fichier)
                    $lv.Load(); $lv.Play()
                    [void]$script:LecteursVoix.Add($lv)
                } catch { Ecrire-Choreo ('Erreur voix : ' + $_.Exception.Message) }
            }
            'musique' {
                try {
                    if (-not $script:Musique) { $script:Musique = New-Object -ComObject WMPlayer.OCX }
                    $script:Musique.settings.volume = 100
                    $script:Musique.URL = $e.Fichier
                    $script:Musique.controls.play()
                } catch { Ecrire-Choreo ('Erreur musique : ' + $_.Exception.Message) }
            }
            'fin' { if ($script:Musique) { try { $script:Musique.controls.stop() } catch {} } }
        }
        Ecrire-Choreo ('{0,6:0.0} s  {1}' -f $s, $e.Texte)
    }
    if ($script:IndexEvt -ge $script:Evenements.Count) {
        # tout est lancé : on attend la fin de la musique éventuelle
        $musiqueEnCours = $false
        if ($script:Musique) { try { $musiqueEnCours = ($script:Musique.playState -eq 3) } catch {} }
        if (-not $musiqueEnCours -and $s -gt ($script:Evenements[-1].Temps + 3)) {
            $minuteurChoreo.Stop()
            $script:Chrono.Stop()
            $etiqTemps.Text = 'Terminé'
            Ecrire-Choreo 'Chorégraphie terminée.'
        }
    }
})

function Nouveau-BoutonChoreo([string]$texte, [int]$x, [int]$y, [int]$largeur, [scriptblock]$action) {
    $b = Nouveau-Bouton $texte $x $y $largeur $action
    $fenChoreo.Controls.Add($b)
}

Nouveau-BoutonChoreo '▶  Jouer' 10 490 135 {
    Arreter-Choreo
    $journalChoreo.Clear()
    if (-not $script:Java -or -not (Test-Path $Jar)) { Ecrire-Choreo 'ERREUR : Java ou ScayTux.jar introuvable.'; return }
    $fenChoreo.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try { $script:Evenements = @(Analyser-Choreo) } finally { $fenChoreo.Cursor = [System.Windows.Forms.Cursors]::Default }
    if ($script:Evenements.Count -eq 0) { Ecrire-Choreo 'Rien à jouer.'; return }
    Ecrire-Choreo ('{0} actions prêtes. C''est parti !' -f $script:Evenements.Count)
    $script:IndexEvt = 0
    $script:Chrono.Reset()
    $script:Chrono.Start()
    $minuteurChoreo.Start()
}
Nouveau-BoutonChoreo '■  Arrêter' 150 490 135 { Arreter-Choreo; Ecrire-Choreo 'Arrêté.' }
Nouveau-BoutonChoreo 'Insérer une musique...' 290 490 280 {
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'Musique (*.mp3;*.wav;*.wma)|*.mp3;*.wav;*.wma'
    $dlg.Title = 'Choisissez la musique de la chorégraphie'
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $ligne = '0     musique   ' + $dlg.FileName + "`r`n"
        $editeur.SelectionStart = 0
        $editeur.SelectionLength = 0
        # insère au début, après les commentaires d'en-tête
        $lignes = $editeur.Text -split "`r`n"
        $i = 0
        while ($i -lt $lignes.Count -and $lignes[$i].Trim().StartsWith('#')) { $i++ }
        $avant = ($lignes[0..([Math]::Max(0, $i - 1))] -join "`r`n")
        if ($i -eq 0) { $editeur.Text = $ligne + $editeur.Text }
        else {
            $apres = ''
            if ($i -lt $lignes.Count) { $apres = ($lignes[$i..($lignes.Count - 1)] -join "`r`n") }
            $editeur.Text = $avant + "`r`n" + $ligne + $apres
        }
    }
}
Nouveau-BoutonChoreo 'Ouvrir...' 580 440 145 {
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'Chorégraphie Tux (*.txt)|*.txt'
    $dlg.InitialDirectory = $script:DossierChoreo
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $editeur.Text = [IO.File]::ReadAllText($dlg.FileName, [Text.Encoding]::UTF8) -replace "`r?`n", "`r`n"
        $script:DossierChoreo = Split-Path -Parent $dlg.FileName
        $fenChoreo.Text = 'Tux Droid - Chorégraphies - ' + [IO.Path]::GetFileName($dlg.FileName)
    }
}
Nouveau-BoutonChoreo 'Enregistrer...' 735 440 145 {
    $dlg = New-Object System.Windows.Forms.SaveFileDialog
    $dlg.Filter = 'Chorégraphie Tux (*.txt)|*.txt'
    $dlg.InitialDirectory = $script:DossierChoreo
    $dlg.FileName = 'choregraphie.txt'
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        [IO.File]::WriteAllText($dlg.FileName, $editeur.Text, (New-Object Text.UTF8Encoding($true)))
        $script:DossierChoreo = Split-Path -Parent $dlg.FileName
        $fenChoreo.Text = 'Tux Droid - Chorégraphies - ' + [IO.Path]::GetFileName($dlg.FileName)
    }
}

$fenChoreo.Controls.Add($editeur)
$fenChoreo.Controls.Add($etiqAide)
$fenChoreo.Controls.Add($etiqTemps)
$fenChoreo.Controls.Add($journalChoreo)
$fenChoreo.Add_FormClosing({ Arreter-Choreo })

$boutonChoreo = Nouveau-Bouton 'Chorégraphies...' 275 478 255 { [void]$fenChoreo.ShowDialog() }
$fenetre.Controls.Add($boutonChoreo)

# ---------- Messages de démarrage ----------
Ecrire-Journal 'Bienvenue ! Allumez Tux et attendez que les yeux du poisson soient fixes.'
if ($script:Java) { Ecrire-Journal ('Java trouvé : ' + $script:Java) }
else { Ecrire-Journal 'ATTENTION : Java introuvable.' }
if (Test-Path $Jar) { Ecrire-Journal 'ScayTux trouvé.' }
else { Ecrire-Journal 'ATTENTION : target\ScayTux.jar introuvable. Lancez START_WINDOWS.bat une fois.' }
if ($script:NomVoix) { Ecrire-Journal ('Voix française : ' + $script:NomVoix) }
if (-not $script:RenforcementOk) { Ecrire-Journal 'Remarque : renforcement du volume indisponible.' }

$fenetre.Add_FormClosing({
    $minuteur.Stop()
    if ($script:Voix) { $script:Voix.Dispose() }
})

[void]$fenetre.ShowDialog()
