# ============================================================
#  Tux-Commande : interface en français pour piloter Tux Droid
#  Utilise ScayTux (target\ScayTux.jar) en coulisses.
#  À placer dans le dossier ScayTux, à côté de START_WINDOWS.bat
# ============================================================

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# Une seule télécommande à la fois : un second lancement s'arrête ici.
$script:Verrou = New-Object System.Threading.Mutex($false, 'Local\TuxCommande-Telecommande')
$script:VerrouPris = $false
try { $script:VerrouPris = $script:Verrou.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $script:VerrouPris = $true }
if (-not $script:VerrouPris) {
    [void][System.Windows.Forms.MessageBox]::Show(
        "La télécommande est déjà ouverte.`r`n`r`nCherchez sa fenêtre dans la barre des tâches.",
        'Tux Droid', 'OK', 'Information')
    exit
}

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
function Lancer-Tux([string]$arguments, [string]$description, [bool]$montrerSortie = $false, [scriptblock]$suite = $null) {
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
        $script:Suite = $suite             # action à faire ensuite (ex. rouvrir les yeux)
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
        if ($script:Suite) { $s = $script:Suite; $script:Suite = $null; & $s }
    }
})

# Après un clignement, Tux rouvre les yeux (le clignement peut finir yeux fermés).
$script:Suite = $null
$minuteurYeux = New-Object System.Windows.Forms.Timer
$minuteurYeux.Add_Tick({ $minuteurYeux.Stop(); Lancer-Tux '--eyes true' 'Yeux ouverts' })
function Rouvrir-YeuxApres([int]$nb) {
    $minuteurYeux.Interval = [Math]::Max(300, $nb * 400 + 300)
    $minuteurYeux.Start()
}

# Après « bavarder », Tux referme le bec (le mouvement peut finir bec ouvert).
$minuteurBec = New-Object System.Windows.Forms.Timer
$minuteurBec.Add_Tick({ $minuteurBec.Stop(); Lancer-Tux '--mouth false' 'Bec fermé' })
function Fermer-BecApres([int]$nb) {
    $minuteurBec.Interval = [Math]::Max(300, $nb * 200 + 300)
    $minuteurBec.Start()
}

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
$gYeux.Controls.Add((Nouveau-Bouton 'Cligner'          290 30 130 { Lancer-Tux '--blink 3'    'Cligner des yeux' $false { Rouvrir-YeuxApres 3 } }))
$gYeux.Controls.Add((Nouveau-Bouton 'Ouvrir le bec'    10  85 135 { Lancer-Tux '--mouth true'  'Ouvrir le bec' }))
$gYeux.Controls.Add((Nouveau-Bouton 'Fermer le bec'    150 85 135 { Lancer-Tux '--mouth false' 'Fermer le bec' }))
$gYeux.Controls.Add((Nouveau-Bouton 'Bavarder'         290 85 130 { Lancer-Tux '--talk 5'      'Bouger le bec' $false { Fermer-BecApres 5 } }))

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
# Si les yeux sont allumés, le curseur change leur intensité tout de suite
# (petit délai pour ne pas envoyer un ordre à chaque cran pendant le glissement).
$script:OeilAllume = 0
$minuteurLum = New-Object System.Windows.Forms.Timer
$minuteurLum.Interval = 350
$minuteurLum.Add_Tick({
    if ($script:Processus -and -not $script:Processus.HasExited) { return }   # Tux occupé : on réessaie
    $minuteurLum.Stop()
    if ($script:OeilAllume -ne 0) {
        Lancer-Tux ('--led {0} --intensity {1}' -f $script:OeilAllume, $curseur.Value) ('Intensité des yeux : ' + $curseur.Value)
    }
})
$curseur.Add_Scroll({
    $etiqIntensite.Text = 'Intensité : ' + $curseur.Value
    if ($script:OeilAllume -ne 0) { $minuteurLum.Stop(); $minuteurLum.Start() }
})

function Numero-Oeil {
    switch ($choixOeil.SelectedIndex) { 1 { return 1 } 2 { return 2 } default { return 3 } }
}

$gLum.Controls.Add($choixOeil)
$gLum.Controls.Add($etiqIntensite)
$gLum.Controls.Add($curseur)
$gLum.Controls.Add((Nouveau-Bouton 'Allumer' 10 95 200 {
    $script:OeilAllume = Numero-Oeil
    Lancer-Tux ('--led {0} --intensity {1}' -f (Numero-Oeil), $curseur.Value) 'Allumer les yeux' }))
$gLum.Controls.Add((Nouveau-Bouton 'Éteindre' 220 95 200 {
    $minuteurLum.Stop(); $script:OeilAllume = 0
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
        $phrase.AppendText((Prononciation $t))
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
        $nbBec = [Math]::Max(2, $mots)
        Lancer-Tux ('--talk {0}' -f $nbBec) 'Mouvement du bec' $false ({ Fermer-BecApres $nbBec }.GetNewClosure())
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
# ---------- Garder la liaison son éveillée ----------
# Quand rien ne joue, Windows met en veille la sortie son du poisson : au
# réveil, le début du son suivant (le premier mot) sort très faible.
# On joue donc en boucle un son de silence pour la garder active.
$script:Eveil = $null
function Fichier-Silence {
    $f = Join-Path $env:TEMP 'tux_silence.wav'
    if (Test-Path $f) { return $f }
    $n = 8000                                   # 1 seconde, 8000 Hz, 8 bits, mono
    $donnees = New-Object byte[] $n
    for ($i = 0; $i -lt $n; $i++) { $donnees[$i] = 128 }   # 128 = silence en 8 bits
    $ms = New-Object System.IO.MemoryStream
    $w = New-Object System.IO.BinaryWriter($ms)
    $ascii = [System.Text.Encoding]::ASCII
    $w.Write($ascii.GetBytes('RIFF')); $w.Write([int](36 + $n)); $w.Write($ascii.GetBytes('WAVEfmt '))
    $w.Write([int]16); $w.Write([int16]1); $w.Write([int16]1); $w.Write([int]8000); $w.Write([int]8000)
    $w.Write([int16]1); $w.Write([int16]8); $w.Write($ascii.GetBytes('data')); $w.Write([int]$n); $w.Write($donnees)
    $w.Flush()
    [System.IO.File]::WriteAllBytes($f, $ms.ToArray())
    return $f
}
function Activer-Eveil([bool]$actif) {
    try {
        if ($actif) {
            if (-not $script:Eveil) {
                $script:Eveil = New-Object -ComObject WMPlayer.OCX
                $script:Eveil.settings.setMode('loop', $true)
                $script:Eveil.settings.volume = 100
                $script:Eveil.URL = (Fichier-Silence)
                $script:Eveil.controls.play()
            }
        } elseif ($script:Eveil) {
            $script:Eveil.controls.stop()
            $script:Eveil = $null
        }
    } catch {
        Ecrire-Journal ('Impossible de garder le son éveillé : ' + $_.Exception.Message)
    }
}
$caseEveil = New-Object System.Windows.Forms.CheckBox
$caseEveil.Text = 'Garder le son de Tux éveillé'
$caseEveil.Checked = $true
$caseEveil.AutoSize = $true
$caseEveil.Font = $police
$caseEveil.Location = New-Object System.Drawing.Point(680, 485)
$caseEveil.Add_CheckedChanged({ Activer-Eveil $caseEveil.Checked })
$fenetre.Controls.Add($caseEveil)

$fenetre.Controls.Add($journal)

# ============================================================
#  Chorégraphies : Tux bouge en musique, seconde par seconde
# ============================================================

# Corrige la prononciation de certains mots par la voix française
# (Hortense lit « Tux » comme « tax » ; « Tûx » se prononce bien).
function Prononciation([string]$texte) {
    return ($texte -replace '\bTux\b', 'Tûx')
}

# Fabrique un fichier son de la phrase, avec la voix française renforcée.
function Fabriquer-Voix([string]$texte, [string]$fichier, [double]$silence) {
    $format = New-Object System.Speech.AudioFormat.SpeechAudioFormatInfo(16000,
        [System.Speech.AudioFormat.AudioBitsPerSample]::Sixteen,
        [System.Speech.AudioFormat.AudioChannel]::Mono)
    try {
        $script:Voix.SetOutputToWaveFile($fichier, $format)
        $phrase = New-Object System.Speech.Synthesis.PromptBuilder($script:Voix.Voice.Culture)
        if ($silence -gt 0) { $phrase.AppendBreak([TimeSpan]::FromSeconds($silence)) }
        $phrase.AppendText((Prononciation $texte))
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


# ---------- Connexion permanente (ServeurTux) ----------
# Un seul programme Java reste connecté au poisson pendant les chorégraphies :
# les ordres partent instantanément au lieu de relancer Java à chaque fois.
$script:Serveur = $null
$script:ServeurEntree = $null

function Serveur-Actif {
    return ($script:Serveur -and -not $script:Serveur.HasExited -and $script:ServeurEntree)
}

function Demarrer-Serveur {
    if (Serveur-Actif) { return $true }
    if (-not $script:Java -or -not (Test-Path $Jar)) { return $false }
    try {
        $info = New-Object System.Diagnostics.ProcessStartInfo
        $info.FileName = $script:Java
        $info.Arguments = ('-cp "{0}" com.kowalski7cc.jtuxdriver.cli.ServeurTux' -f $Jar)
        $info.WorkingDirectory = $Dossier
        $info.UseShellExecute = $false
        $info.RedirectStandardInput = $true
        $info.CreateNoWindow = $true
        $script:Serveur = [System.Diagnostics.Process]::Start($info)
        $script:ServeurEntree = $script:Serveur.StandardInput
        $script:ServeurEntree.AutoFlush = $true
        Start-Sleep -Milliseconds 2500     # le temps de se connecter au poisson
        if ($script:Serveur.HasExited) { $script:Serveur = $null; $script:ServeurEntree = $null; return $false }
        return $true
    } catch {
        $script:Serveur = $null; $script:ServeurEntree = $null
        return $false
    }
}

function Arreter-Serveur {
    try { if (Serveur-Actif) { $script:ServeurEntree.WriteLine('quit') } } catch {}
    try { if ($script:Serveur -and -not $script:Serveur.WaitForExit(2000)) { $script:Serveur.Kill() } } catch {}
    $script:Serveur = $null; $script:ServeurEntree = $null
}

function Envoyer-Tux([string]$arguments) {
    if (Serveur-Actif) {
        try { $script:ServeurEntree.WriteLine($arguments); return } catch {}
    }
    Lancer-TuxLibre $arguments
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
  son      wavs\bruit.wav              joue un son (en plus de la musique)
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
$editeur.Size = New-Object System.Drawing.Size(560, 420)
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
$nudAvance.Value = 0.2
$nudAvance.Font = $police
$nudAvance.Location = New-Object System.Drawing.Point(790, 372)
$nudAvance.Size = New-Object System.Drawing.Size(70, 30)
$fenChoreo.Controls.Add($nudAvance)
$caseCame = New-Object System.Windows.Forms.CheckBox
$caseCame.Text = 'Rotations en quarts de tour (came)'
$caseCame.Checked = $true
$caseCame.AutoSize = $true
$caseCame.Font = $police
$caseCame.Location = New-Object System.Drawing.Point(580, 405)
$fenChoreo.Controls.Add($caseCame)

# ---------- Lecture d'une chorégraphie ----------
$script:Evenements = @()
$script:IndexEvt = 0
$script:Chrono = New-Object System.Diagnostics.Stopwatch
$script:Musique = $null
$script:Sons = New-Object System.Collections.ArrayList
$script:LecteursVoix = New-Object System.Collections.ArrayList
$script:DossierChoreo = $Dossier
$script:FichierChoreo = $null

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
                $quarts = [Math]::Max(1, [int][Math]::Round($deg / 90.0))
                $evt.ArgsServeur = ('--quarts {0} --n {1}' -f $dir, $quarts)
            }
            'yeux' {
                switch -Wildcard ($p[0]) {
                    'ouv*' { $evt.Args = '--eyes true' }
                    'fer*' { $evt.Args = '--eyes false' }
                    default {
                        $nb = 3; if ($p.Count -ge 2) { $nb = [int](Lire-Nombre $p[1]) }; $evt.Args = "--blink $nb"
                        # puis Tux rouvre les yeux à la fin du clignement
                        [void]$liste.Add(@{ Temps = $t + [Math]::Max(1, $nb) * 0.4 + 0.3; Type = 'tux'; Args = '--eyes true'; Texte = '(yeux ouverts)'; Fichier = '' })
                    }
                }
            }
            'bec' {
                switch -Wildcard ($p[0]) {
                    'ouv*' { $evt.Args = '--mouth true' }
                    'fer*' { $evt.Args = '--mouth false' }
                    default {
                        $nb = 4; if ($p.Count -ge 2) { $nb = [int](Lire-Nombre $p[1]) }; $evt.Args = "--talk $nb"
                        # puis Tux referme le bec à la fin du mouvement
                        [void]$liste.Add(@{ Temps = $t + [Math]::Max(1, $nb) * 0.2 + 0.3; Type = 'tux'; Args = '--mouth false'; Texte = '(bec fermé)'; Fichier = '' })
                    }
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
                [void]$liste.Add(@{ Temps = $t + [Math]::Max(2, $mots) * 0.2 + 0.3; Type = 'tux'; Args = '--mouth false'; Texte = '(bec fermé)'; Fichier = '' })
            }
            'son' {
                $f = $param.Trim('"')
                if (-not [IO.Path]::IsPathRooted($f)) { $f = Join-Path $script:DossierChoreo $f }
                if (-not (Test-Path $f)) { Ecrire-Choreo "Ligne $n : son introuvable : $f"; $ignorer = $true }
                else { $evt.Type = 'son'; $evt.Fichier = $f }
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
    foreach ($so in $script:Sons) { try { $so.controls.stop() } catch {} }
    $script:Sons.Clear()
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
            'tux' {
                if ($e.ArgsServeur -and $caseCame.Checked -and (Serveur-Actif)) { Envoyer-Tux $e.ArgsServeur }
                else { Envoyer-Tux $e.Args }
            }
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
            'son' {
                try {
                    $so = New-Object -ComObject WMPlayer.OCX
                    $so.settings.volume = 100
                    $so.URL = $e.Fichier
                    $so.controls.play()
                    [void]$script:Sons.Add($so)
                } catch { Ecrire-Choreo ('Erreur son : ' + $_.Exception.Message) }
            }
            'fin' { if ($script:Musique) { try { $script:Musique.controls.stop() } catch {} } }
        }
        Ecrire-Choreo ('{0,6:0.0} s  {1}' -f $s, $e.Texte)
    }
    if ($script:IndexEvt -ge $script:Evenements.Count) {
        # tout est lancé : on attend la fin de la musique éventuelle
        $musiqueEnCours = $false
        if ($script:Musique) { try { $musiqueEnCours = ($script:Musique.playState -eq 3) } catch {} }
        foreach ($so in $script:Sons) { try { if ($so.playState -eq 3) { $musiqueEnCours = $true } } catch {} }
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
    if (Demarrer-Serveur) {
        Ecrire-Choreo 'Connexion permanente avec Tux établie : les mouvements partent sans délai.'
    } else {
        Ecrire-Choreo 'Connexion permanente indisponible (ScayTux recompilé avec ServeurTux.java ?) : mode lent.'
        Ecrire-Choreo 'Dans ce mode, réglez « Avance des mouvements » vers 0,6 s.'
    }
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
        $script:FichierChoreo = $dlg.FileName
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
        $script:FichierChoreo = $dlg.FileName
        $fenChoreo.Text = 'Tux Droid - Chorégraphies - ' + [IO.Path]::GetFileName($dlg.FileName)
    }
}

# ---------- Import des Attitunes de Kysoh (.att) ----------
# Un fichier .att est une archive ZIP : <nom>\scene.xml (la chronologie)
# et <nom>\wavs\*.wav (les sons). On la convertit en chorégraphie.
function Texte-Temps([double]$t) {
    return $t.ToString('0.00', [Globalization.CultureInfo]::InvariantCulture).PadRight(6)
}

function Convertir-Attitune([string]$fichierAtt) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [System.IO.Compression.ZipFile]::OpenRead($fichierAtt)
    try {
        $nomBase = [IO.Path]::GetFileNameWithoutExtension($fichierAtt) -replace '[^\w\-]', '_'
        $dest = Join-Path $Dossier ('attitunes\' + $nomBase)
        [void][IO.Directory]::CreateDirectory($dest)
        $xmlTexte = $null
        foreach ($entree in $zip.Entries) {
            $rel = $entree.FullName.Replace('\', '/')
            $morceaux = $rel.Split('/')
            if ($morceaux.Count -gt 1) { $rel = ($morceaux[1..($morceaux.Count - 1)] -join '/') }
            if ($rel -eq '' -or $rel.EndsWith('/')) { continue }
            $cible = Join-Path $dest ($rel.Replace('/', '\'))
            [void][IO.Directory]::CreateDirectory((Split-Path -Parent $cible))
            $flux = $entree.Open()
            try {
                $sortie = [IO.File]::Create($cible)
                try { $flux.CopyTo($sortie) } finally { $sortie.Dispose() }
            } finally { $flux.Dispose() }
            if ($rel -ieq 'scene.xml') { $xmlTexte = [IO.File]::ReadAllText($cible, [Text.Encoding]::UTF8) }
        }
    } finally { $zip.Dispose() }
    if (-not $xmlTexte) { throw 'scene.xml introuvable dans ce fichier .att' }

    [xml]$x = $xmlTexte
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $nom = $x.scene.header.name.InnerText
    $desc = $x.scene.header.description.InnerText
    $longueur = 0.0
    try { $longueur = [double]::Parse($x.scene.header.length.InnerText, $inv) } catch {}

    $lignes = New-Object System.Collections.ArrayList   # chaque élément : @{T=..; L=..}
    function Ajouter([double]$t, [string]$ligne) { [void]$lignes.Add(@{ T = $t; L = $ligne }) }
    $derniereAile = -10.0

    foreach ($bloc in $x.scene.body.script.timeline.ChildNodes) {
        if ($bloc.NodeType -ne 'Element') { continue }
        $v = @{}
        foreach ($c in $bloc.ChildNodes) { if ($c.NodeType -eq 'Element') { $v[$c.Name] = $c.InnerText } }
        $cmd = ('' + $v['cmd']).ToLower()
        $t = 0.0; try { $t = [double]::Parse($v['start_time'], $inv) } catch {}
        $duree = 0.0; try { $duree = [double]::Parse($v['duration'], $inv) } catch {}
        $nb = 0; try { $nb = [int][Math]::Round([double]::Parse($v['count'], $inv)) } catch {}
        $tt = Texte-Temps $t

        if ($cmd -eq 'wav_play') {
            Ajouter $t ("$tt son       wavs\" + $v['wav_name'])
        }
        elseif ($cmd -like 'tts*') {
            $phrase = $v['text']; if (-not $phrase) { $phrase = $v['sentence'] }
            if ($phrase) { Ajouter $t "$tt dire      $phrase" }
            else { Ajouter $t "# $tt (non converti) $cmd" }
        }
        elseif ($cmd -like 'wing*' -or $cmd -like 'flipper*') {
            if ($cmd -match 'down|off|stop') { continue }   # les ailes retombent seules
            $fois = 1; if ($nb -gt 0) { $fois = [int][Math]::Ceiling($nb / 4.0) }   # 1 « ailes » = 4 mouvements
            for ($i = 0; $i -lt $fois; $i++) {
                $ti = $t + 2.0 * $i
                if ($ti - $derniereAile -ge 1.8) { Ajouter $ti ((Texte-Temps $ti) + ' ailes'); $derniereAile = $ti }
            }
        }
        elseif ($cmd -like 'eye*') {
            if ($cmd -match 'open') { Ajouter $t "$tt yeux      ouvrir" }
            elseif ($cmd -match 'close') { Ajouter $t "$tt yeux      fermer" }
            elseif ($cmd -match 'off|stop') { continue }
            else { $c = [Math]::Max(1, $nb); Ajouter $t "$tt yeux      cligner $c" }
        }
        elseif ($cmd -like 'mouth*') {
            if ($cmd -match 'open') { Ajouter $t "$tt bec       ouvrir" }
            elseif ($cmd -match 'close') { Ajouter $t "$tt bec       fermer" }
            elseif ($cmd -match 'off|stop') { continue }
            else { $c = [Math]::Max(1, $nb); Ajouter $t "$tt bec       bavarder $c" }
        }
        elseif ($cmd -like 'spin*') {
            if ($cmd -match 'off|stop') { continue }
            $sens = 'gauche'; if ($cmd -match 'r(ight)?_|right|spinr') { $sens = 'droite' }
            $deg = 0
            if ($nb -gt 0) { $deg = $nb * 90 } else { $deg = [int]([Math]::Max(0.5, $duree) * 240) }
            Ajouter $t "$tt tourner   $sens $deg"
        }
        elseif ($cmd -like 'led*') {
            $oeil = 'deux'
            if ($cmd -match '^ledl|left') { $oeil = 'gauche' } elseif ($cmd -match '^ledr|right') { $oeil = 'droit' }
            if ($cmd -match 'off') { Ajouter $t "$tt lumiere   $oeil 0" }
            elseif ($cmd -match 'blink|pulse|fade') {
                # Tux ne peut pas recevoir 50 ordres par seconde : un clignotement toutes les 0,4 s
                $pas = 0.4
                $etapes = [int][Math]::Max(2, [Math]::Floor([Math]::Max($duree, 0.8) / $pas))
                if ($nb -gt 0) { $etapes = [Math]::Min($etapes, $nb) }
                for ($i = 0; $i -lt $etapes; $i++) {
                    $ti = $t + $pas * $i
                    $int = 255; if ($i % 2 -eq 1) { $int = 0 }
                    Ajouter $ti ((Texte-Temps $ti) + " lumiere   $oeil $int")
                }
                $tf = $t + $pas * $etapes
                Ajouter $tf ((Texte-Temps $tf) + " lumiere   $oeil 0")
            }
            else { Ajouter $t "$tt lumiere   $oeil 255" }
        }
        else {
            $details = ($v.GetEnumerator() | Where-Object { $_.Key -ne 'cmd' } | ForEach-Object { $_.Key + '=' + $_.Value }) -join ' '
            Ajouter $t "# $tt (non converti) $cmd $details"
        }
    }

    $texte = New-Object System.Text.StringBuilder
    [void]$texte.AppendLine("# Attitune de Kysoh : $nom")
    if ($desc) { [void]$texte.AppendLine("# $desc") }
    [void]$texte.AppendLine('# Convertie automatiquement depuis ' + [IO.Path]::GetFileName($fichierAtt))
    [void]$texte.AppendLine('# Les lignes « non converti » sont des commandes que la télécommande ne sait pas encore jouer.')
    [void]$texte.AppendLine('#')
    foreach ($e in ($lignes | Sort-Object { $_.T })) { [void]$texte.AppendLine($e.L) }
    $tfin = [Math]::Max($longueur, 0) + 0.5
    [void]$texte.AppendLine((Texte-Temps $tfin) + ' bec       fermer')

    $fichierTxt = Join-Path $dest ($nomBase + '.txt')
    [IO.File]::WriteAllText($fichierTxt, $texte.ToString(), (New-Object Text.UTF8Encoding($true)))
    return $fichierTxt
}

Nouveau-BoutonChoreo 'Importer une Attitune (.att)...' 580 490 300 {
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'Attitune Kysoh (*.att)|*.att'
    $dlg.Title = 'Choisissez une Attitune'
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        try {
            $txt = Convertir-Attitune $dlg.FileName
            $editeur.Text = [IO.File]::ReadAllText($txt, [Text.Encoding]::UTF8) -replace "`r?`n", "`r`n"
            $script:DossierChoreo = Split-Path -Parent $txt
            $script:FichierChoreo = $txt
            $fenChoreo.Text = 'Tux Droid - Chorégraphies - ' + [IO.Path]::GetFileName($txt)
            $journalChoreo.Clear()
            Ecrire-Choreo ('Attitune importée et enregistrée dans : ' + $txt)
        } catch {
            Ecrire-Choreo ('Erreur à l''import : ' + $_.Exception.Message)
        }
    }
}

# ---------- Voix renforcées pour le studio HTML ----------
# Le studio ne peut pas renforcer la voix du navigateur. La télécommande fabrique
# donc un fichier son par phrase (voix\<nom>.wav), que le studio joue à la place.
# Le nom vient du texte, avec la même règle que dans le studio.
function Slug-Voix([string]$texte) {
    $d = $texte.Normalize([System.Text.NormalizationForm]::FormD)
    $sb = New-Object System.Text.StringBuilder
    foreach ($c in $d.ToCharArray()) {
        if ([System.Globalization.CharUnicodeInfo]::GetUnicodeCategory($c) -ne [System.Globalization.UnicodeCategory]::NonSpacingMark) { [void]$sb.Append($c) }
    }
    $s = ($sb.ToString().ToLowerInvariant() -creplace '[^a-z0-9]+', '-').Trim('-')
    if ($s.Length -gt 40) { $s = $s.Substring(0, 40) }
    if (-not $s) { $s = 'voix' }
    return $s
}

Nouveau-BoutonChoreo 'Fabriquer les voix pour le studio' 10 435 560 {
    if (-not $script:Voix) { Ecrire-Choreo 'ERREUR : voix de Windows indisponible.'; return }
    if (-not $script:FichierChoreo) {
        Ecrire-Choreo 'Ouvrez d''abord la chorégraphie avec « Ouvrir… » (ou enregistrez-la avec « Enregistrer… »),'
        Ecrire-Choreo 'pour que les voix soient rangées à côté d''elle.'
        return
    }
    $dossier = $script:DossierChoreo
    $nomBase = [IO.Path]::GetFileNameWithoutExtension($script:FichierChoreo)
    $dossierVoix = Join-Path $dossier 'voix'
    [void][IO.Directory]::CreateDirectory($dossierVoix)
    $lignes = $editeur.Text -split "`r?`n"
    $sortie = New-Object System.Collections.ArrayList     # lignes du .txt mis dans le ZIP
    $fichiersZip = @{}                                    # nom dans le ZIP -> fichier sur le disque
    $nb = 0
    $fenChoreo.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    try {
        foreach ($ligne in $lignes) {
            $l = $ligne.Trim()
            $m = $l -split '\s+', 3
            if ($l -ne '' -and -not $l.StartsWith('#') -and $m.Count -ge 3) {
                $action = $m[1].ToLower()
                if ($action -eq 'dire') {
                    $nomVoix = (Slug-Voix $m[2]) + '.wav'
                    $f = Join-Path $dossierVoix $nomVoix
                    Fabriquer-Voix $m[2] $f 0.2
                    $fichiersZip['voix/' + $nomVoix] = $f
                    $nb++
                }
                elseif ($action -eq 'musique' -or $action -eq 'son') {
                    $chemin = $m[2].Trim('"')
                    $complet = $chemin
                    if (-not [IO.Path]::IsPathRooted($chemin)) { $complet = Join-Path $dossier $chemin }
                    if (Test-Path $complet) {
                        if ([IO.Path]::IsPathRooted($chemin)) {
                            # chemin complet : le son est rangé à la racine du ZIP, sous son seul nom
                            $nomZip = [IO.Path]::GetFileName($chemin)
                            $ligne = $m[0] + '  ' + $m[1] + '  ' + $nomZip
                        } else { $nomZip = $chemin.Replace('\', '/') }
                        $fichiersZip[$nomZip] = $complet
                    } else { Ecrire-Choreo ('Son introuvable, non inclus : ' + $complet) }
                }
            }
            [void]$sortie.Add($ligne)
        }

        # ZIP pour le studio : uniquement cette chorégraphie, ses sons et ses voix
        Add-Type -AssemblyName System.IO.Compression
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = Join-Path $dossier ($nomBase + '-avec-voix.zip')
        if (Test-Path $zip) { Remove-Item $zip -Force }
        $archive = [System.IO.Compression.ZipFile]::Open($zip, 'Create')
        try {
            $entree = $archive.CreateEntry($nomBase + '.txt')
            $flux = New-Object System.IO.StreamWriter($entree.Open(), (New-Object System.Text.UTF8Encoding($true)))
            try { $flux.Write(($sortie -join "`r`n") + "`r`n") } finally { $flux.Dispose() }
            foreach ($k in $fichiersZip.Keys) {
                [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $fichiersZip[$k], $k)
            }
        } finally { $archive.Dispose() }
        Ecrire-Choreo ("$nb voix fabriquée(s) dans : $dossierVoix")
        Ecrire-Choreo ('Projet pour le studio : ' + $zip)
        Ecrire-Choreo 'Dans le studio : « Ouvrir… » puis choisissez ce fichier .zip.'
    } catch {
        Ecrire-Choreo ('ERREUR : ' + $_.Exception.Message)
    } finally { $fenChoreo.Cursor = [System.Windows.Forms.Cursors]::Default }
}

$fenChoreo.Controls.Add($editeur)
$fenChoreo.Controls.Add($etiqAide)
$fenChoreo.Controls.Add($etiqTemps)
$fenChoreo.Controls.Add($journalChoreo)
$fenChoreo.Add_FormClosing({ Arreter-Choreo })

$boutonChoreo = Nouveau-Bouton 'Chorégraphies...' 275 478 255 { [void]$fenChoreo.ShowDialog() }
$fenetre.Controls.Add($boutonChoreo)

# ---------- Service de voix pour le studio HTML ----------
# Tant que la télécommande est ouverte, le studio peut lui demander une phrase :
#   http://localhost:8765/voix?texte=...   ->  fichier WAV de la voix renforcée
# Le studio s'en sert tout seul : plus besoin de fabriquer les voix à la main.
$script:Ecoute = $null
$script:TacheEcoute = $null
function Demarrer-ServiceVoix {
    try {
        $script:Ecoute = New-Object System.Net.HttpListener
        $script:Ecoute.Prefixes.Add('http://localhost:8765/')
        $script:Ecoute.Start()
        $script:TacheEcoute = $script:Ecoute.GetContextAsync()
        $minuteurVoix.Start()
        Ecrire-Journal 'Service de voix pour le studio actif.'
    } catch {
        $script:Ecoute = $null
        Ecrire-Journal ('Service de voix pour le studio indisponible : ' + $_.Exception.Message)
    }
}
# ---------- Mouvements demandés par le studio à fond noir ----------
#   /connecter                      -> ouvre la connexion permanente avec Tux
#   /action?type=ailes&param=...    -> fait le mouvement tout de suite
# Les actions de suite (rouvrir les yeux, refermer le bec) partent un peu plus tard.
$script:Differes = New-Object System.Collections.ArrayList
function Differer([double]$secondes, [string]$arguments) {
    [void]$script:Differes.Add(@{ Quand = (Get-Date).AddSeconds($secondes); Args = $arguments })
}
function Lire-Requete($ctx) {
    $r = @{}
    foreach ($morceau in $ctx.Request.Url.Query.TrimStart('?').Split('&')) {
        $i = $morceau.IndexOf('=')
        if ($i -gt 0) { $r[$morceau.Substring(0, $i)] = [System.Uri]::UnescapeDataString($morceau.Substring($i + 1).Replace('+', ' ')) }
    }
    return $r
}
function Action-Studio([string]$type, [string]$param) {
    if (-not (Serveur-Actif)) { [void](Demarrer-Serveur) }
    $p = @($param.ToLower().Trim() -split '\s+')
    $nb = 0; if ($p.Count -ge 2) { try { $nb = [int](Lire-Nombre $p[1]) } catch {} }
    switch ($type.ToLower()) {
        'ailes' { Envoyer-Tux '--flap' }
        'tourner' {
            $dir = 'left'; if ($p[0] -like 'dr*') { $dir = 'right' }
            $deg = 90; if ($nb -gt 0) { $deg = $nb }
            $quarts = [Math]::Max(1, [int][Math]::Round($deg / 90.0))
            if ($caseCame.Checked -and (Serveur-Actif)) { Envoyer-Tux ('--quarts {0} --n {1}' -f $dir, $quarts) }
            else { Envoyer-Tux ('--spin {0} --val {1}' -f $dir, [Math]::Max(1, [int][Math]::Round($deg * $script:ValeurParDegre))) }
        }
        'yeux' {
            switch -Wildcard ($p[0]) {
                'ouv*' { Envoyer-Tux '--eyes true' }
                'fer*' { Envoyer-Tux '--eyes false' }
                default { if ($nb -le 0) { $nb = 3 }; Envoyer-Tux "--blink $nb"; Differer ($nb * 0.4 + 0.3) '--eyes true' }
            }
        }
        'bec' {
            switch -Wildcard ($p[0]) {
                'ouv*' { Envoyer-Tux '--mouth true' }
                'fer*' { Envoyer-Tux '--mouth false' }
                default { if ($nb -le 0) { $nb = 4 }; Envoyer-Tux "--talk $nb"; Differer ($nb * 0.2 + 0.3) '--mouth false' }
            }
        }
        'dire' {
            # la voix est jouée par le studio ; ici, seulement le bec
            $mots = [Math]::Max(2, @($param -split '\s+' | Where-Object { $_ }).Count)
            Envoyer-Tux "--talk $mots"; Differer ($mots * 0.2 + 0.3) '--mouth false'
        }
        { $_ -in 'lumiere', 'lumière' } {
            $oeil = 3; if ($p[0] -like 'g*') { $oeil = 1 } elseif ($p[0] -like 'dr*') { $oeil = 2 }
            $int = 255; if ($p.Count -ge 2) { $int = $nb }
            Envoyer-Tux ('--led {0} --intensity {1}' -f $oeil, [Math]::Min(255, [Math]::Max(0, $int)))
        }
        'animation' { try { Envoyer-Tux ('--combo {0}' -f [int](Lire-Nombre $p[0])) } catch {} }
        default { return $false }
    }
    return $true
}
function Repondre-Studio($ctx) {
    $rep = $ctx.Response
    try {
        $rep.AddHeader('Access-Control-Allow-Origin', '*')
        $rep.AddHeader('Access-Control-Allow-Methods', 'GET, OPTIONS')
        $rep.AddHeader('Access-Control-Allow-Private-Network', 'true')
        $chemin = $ctx.Request.Url.AbsolutePath
        if ($ctx.Request.HttpMethod -eq 'OPTIONS') { $rep.StatusCode = 204; return }
        if ($chemin -eq '/ping') {
            $o = [System.Text.Encoding]::UTF8.GetBytes('ok'); $rep.ContentType = 'text/plain'
            $rep.OutputStream.Write($o, 0, $o.Length); return
        }
        if ($chemin -eq '/connecter') {
            $ok = Demarrer-Serveur
            if ($ok) { Ecrire-Journal 'Studio : connexion permanente avec Tux ouverte.' }
            else { $rep.StatusCode = 503 }
            return
        }
        if ($chemin -eq '/action') {
            $q = Lire-Requete $ctx
            if (-not (Action-Studio ([string]$q['type']) ([string]$q['param']))) { $rep.StatusCode = 400 }
            return
        }
        if ($chemin -eq '/voix' -and $script:Voix) {
            $brut = $ctx.Request.Url.Query.TrimStart('?')
            $texte = ''
            foreach ($morceau in $brut.Split('&')) {
                if ($morceau.StartsWith('texte=')) { $texte = [System.Uri]::UnescapeDataString($morceau.Substring(6).Replace('+', ' ')) }
            }
            if ($texte) {
                $f = Join-Path $env:TEMP ('tux_studio_' + (Slug-Voix $texte) + '.wav')
                Fabriquer-Voix $texte $f 0.2
                $o = [System.IO.File]::ReadAllBytes($f)
                $rep.ContentType = 'audio/wav'
                $rep.OutputStream.Write($o, 0, $o.Length)
                Ecrire-Journal ('Voix envoyée au studio : ' + $texte)
                return
            }
        }
        $rep.StatusCode = 404
    } catch {
        try { $rep.StatusCode = 500 } catch {}
    } finally {
        try { $rep.Close() } catch {}
    }
}
$minuteurVoix = New-Object System.Windows.Forms.Timer
$minuteurVoix.Interval = 100
$minuteurVoix.Add_Tick({
    for ($i = $script:Differes.Count - 1; $i -ge 0; $i--) {
        if ($script:Differes[$i].Quand -le (Get-Date)) { $a = $script:Differes[$i].Args; $script:Differes.RemoveAt($i); Envoyer-Tux $a }
    }
    if ($script:Ecoute -and $script:TacheEcoute -and $script:TacheEcoute.IsCompleted) {
        $ctx = $null
        try { $ctx = $script:TacheEcoute.Result } catch {}
        try { $script:TacheEcoute = $script:Ecoute.GetContextAsync() } catch { $script:TacheEcoute = $null }
        if ($ctx) { Repondre-Studio $ctx }
    }
})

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
    Activer-Eveil $false
    $minuteurVoix.Stop()
    try { if ($script:Ecoute) { $script:Ecoute.Stop(); $script:Ecoute.Close() } } catch {}
    Arreter-Serveur
    if ($script:Voix) { $script:Voix.Dispose() }
})

$fenetre.Add_Shown({ if ($caseEveil.Checked) { Activer-Eveil $true }; Demarrer-ServiceVoix })
[void]$fenetre.ShowDialog()
try { if ($script:VerrouPris) { $script:Verrou.ReleaseMutex() }; $script:Verrou.Dispose() } catch {}
