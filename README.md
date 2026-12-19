# Tux Droid Revival

Faire revivre un **Tux Droid** (le robot pingouin de Kysoh, 2007) sur un PC récent sous **Windows 11** ou **Linux** (Debian 13 / Emmabuntüs) : mouvements, rotation fluide, voix en français et chorégraphies en musique.

> **À savoir avant de commencer :** je ne suis pas développeur et je ne connais presque rien à la programmation. Le code de ce dépôt a été écrit avec l'aide de Claude (Anthropic), puis testé sur mon propre Tux. Je le partage tel quel, sans garantie, et **je ne pourrai pas apporter d'aide technique** sur le code. N'hésitez pas à l'améliorer vous-même.
>
> *I am not a developer and know almost nothing about coding. This code was written with the help of Claude (Anthropic) and tested on my own Tux. It is shared as is, without warranty, and I will not be able to provide technical support.*

*English summary: a French remote-control app and choreography player for the Tux Droid robot on Windows 11 and Linux (Debian 13), built on top of [ScayTux](https://github.com/Scayar/ScayTux), plus a fix for ScayTux's jerky rotation (the spin command was sent with a motor speed of 0).*

## Contenu du dépôt

```
tuxdroid-revival/
├── telecommande/
│   ├── Tux-Commande.ps1      la télécommande en français (fenêtre à boutons)
│   └── Lancer Tux.bat        double-cliquer ici pour l'ouvrir
├── linux/
│   ├── tux-commande.py       la même télécommande pour Linux (Python)
│   ├── installer-linux.sh    installation en une commande (Debian 13)
│   ├── diagnostic-tux.sh     vérifie le poisson, les droits, le son, Java
│   └── LISEZ-MOI-LINUX.md    le guide Linux complet
├── scaytux-correctifs/
│   ├── TuxDroid.java         rotation corrigée (un seul ordre, avec vitesse)
│   ├── Command.java          ordre de rotation complet : angle + vitesse
│   └── ServeurTux.java       connexion permanente pour les chorégraphies
├── studio/
│   └── tux-attitunes-studio.html   éditeur visuel de chorégraphies (dans le navigateur)
└── choregraphies/
    └── noel.txt              exemple de chorégraphie de Noël
```

## Prérequis

- Un Tux Droid avec son dongle USB « poisson » (identifiant USB `03eb:ff07`)
- Une batterie en état : pack **NiMH 4,8 V, 4 accus AAA** (voir plus bas)
- Windows 10 ou 11
- [ScayTux](https://github.com/Scayar/ScayTux), qui installe lui-même Maven ; Java 8 ou plus doit être présent

## Installation

> **Le plus simple** : téléchargez [ma version de ScayTux](https://github.com/sengol77/ScayTux), qui contient déjà les correctifs ci-dessous et la télécommande. Il suffit alors de compiler une fois avec `START_WINDOWS.bat`, puis de lancer `Lancer Tux.bat`. La méthode manuelle ci-dessous reste valable avec le ScayTux d'origine.

### 1. ScayTux

1. Récupérez ScayTux (`git clone https://github.com/Scayar/ScayTux` ou le ZIP du dépôt).
2. Si Windows bloque les fichiers téléchargés : clic droit → **Propriétés** → cocher **Débloquer**.
3. **Correction de casse** : dans `src\main\java\com\kowalski7cc\jtuxdriver`, le fichier `Tuxdroid.java` doit s'appeler `TuxDroid.java` (D majuscule). Windows ignore un changement de majuscule seul : renommez d'abord en `temp.java`, puis en `TuxDroid.java`.

### Pièges si vous téléchargez ScayTux en ZIP (bouton « Download ZIP »)

Ces problèmes m'ont bloqué en réinstallant ScayTux à partir du ZIP de GitHub. Les commandes sont à taper dans **PowerShell**.

1. **Windows bloque les fichiers téléchargés.** Débloquez le ZIP avant de l'extraire (clic droit → Propriétés → Débloquer), ou débloquez tout le dossier après coup :
   ```powershell
   cd C:\Users\VOUS\Documents\ScayTux-master
   Get-ChildItem -Recurse | Unblock-File
   ```
2. **Un dossier dans un dossier.** L'extraction crée parfois `ScayTux-master\ScayTux-master`. Placez-vous dans le dossier qui contient vraiment `START_WINDOWS.bat`. Pour le retrouver :
   ```powershell
   Get-ChildItem -Recurse -Filter "START_WINDOWS.bat" | Select-Object -ExpandProperty FullName
   ```
3. **Le script se ferme aussitôt ou affiche « 'dy' n'est pas reconnu... ».** Le fichier `START_WINDOWS.bat` a des fins de ligne au format Linux. Convertissez-le au format Windows :
   ```powershell
   $f = "C:\Users\VOUS\Documents\ScayTux-master\START_WINDOWS.bat"
   $t = [IO.File]::ReadAllText($f) -replace "`r?`n", "`r`n"
   [IO.File]::WriteAllText($f, $t, (New-Object Text.UTF8Encoding($false)))
   ```
4. **La majuscule de TuxDroid.java.** Supprimez d'abord le fichier d'origine `Tuxdroid.java` (d minuscule), *puis* copiez le `TuxDroid.java` corrigé. Si vous copiez par-dessus, Windows garde l'ancien nom en minuscule et la compilation échoue.
5. **Pour voir les messages d'erreur**, lancez le script depuis PowerShell plutôt que par double-clic : la fenêtre reste ouverte.
   ```powershell
   cd C:\Users\VOUS\Documents\ScayTux-master
   .\START_WINDOWS.bat
   ```

Remplacez `VOUS` par votre nom d'utilisateur Windows.

### 2. Correctifs et ajout pour ScayTux

1. Dans `src\main\java\com\kowalski7cc\jtuxdriver`, gardez une copie des fichiers d'origine (`TuxDroid.java.original`, `Command.java.original`).
2. Copiez-y `TuxDroid.java` et `Command.java` du dossier `scaytux-correctifs` (correctif de la rotation).
3. Copiez `ServeurTux.java` dans le sous-dossier `cli` (`src\main\java\com\kowalski7cc\jtuxdriver\cli`). C'est une connexion permanente avec le poisson, utilisée par les chorégraphies pour que les mouvements partent sans délai.
4. Supprimez le dossier `target` de ScayTux.
5. Lancez `START_WINDOWS.bat` : ScayTux se recompile avec ces fichiers.

### 3. Télécommande

1. Copiez `Tux-Commande.ps1` et `Lancer Tux.bat` **dans le dossier ScayTux** (à côté de `START_WINDOWS.bat`).
2. Débloquez-les si besoin (clic droit → Propriétés → Débloquer).
3. Allumez Tux (interrupteur sur ON), branchez le poisson, attendez que ses yeux soient **fixes**.
4. Double-cliquez sur **Lancer Tux.bat**.

## Version Linux (Debian 13 / Emmabuntüs)

La télécommande existe aussi pour Linux, réécrite en Python, avec les mêmes fonctions : mouvements, parole, chorégraphies, import d'Attitunes, service de voix pour le studio. Elle utilise une voix française naturelle et hors ligne (**Piper**) avec un réglage de vitesse. Testée sur Emmabuntüs (Debian 13).

Comme la version Windows, elle a été entièrement écrite par Claude (Anthropic), au fil d'une conversation : je ne sais pas programmer, je décrivais ce que je voulais, je testais sur mon Tux et je rapportais ce qui se passait (par exemple : « la voix est un peu rapide »), et Claude corrigeait.

Le plus simple : [ma version de ScayTux](https://github.com/sengol77/ScayTux) contient déjà tout. Dans un terminal :

```bash
sudo apt install git
git clone https://github.com/sengol77/ScayTux
cd ScayTux
bash linux/installer-linux.sh
```

L'installateur installe Java, Maven et les outils son, donne l'accès au poisson USB, construit ScayTux, installe la voix et crée les raccourcis **Tux Droid** et **Tux Droid Studio**. Le studio demande **Chromium** (Firefox ne gère pas WebHID). Guide complet : [linux/LISEZ-MOI-LINUX.md](linux/LISEZ-MOI-LINUX.md).

> Sous Linux comme sous Windows, **ne mettez jamais à jour le firmware de Tux**. Rien dans ce dépôt n'y touche, et les paquets TuxBox de Kysoh (qui contiennent l'outil de mise à jour) ne sont pas nécessaires.

## Utilisation

La télécommande propose :

- **Mouvements** : battre des ailes, tourner à gauche ou à droite (angle en degrés, approximatif)
- **Yeux et bec** : ouvrir, fermer, cligner, bavarder
- **Lumière des yeux** : œil gauche, droit ou les deux, intensité 0 à 255
- **Parole** : Tux dit la phrase tapée avec la voix française de Windows (Microsoft Hortense), en bougeant le bec ; réglage de puissance de la voix
- **Animations** : les 100 animations de ScayTux, danse sur un MP3
- **Chorégraphies** : bouton « Chorégraphies... »

### Format des chorégraphies

Un fichier texte, une ligne par moment : `temps (secondes)  action  paramètres`. Les lignes commençant par `#` sont des commentaires.

| Action | Exemple | Effet |
| --- | --- | --- |
| `musique` | `0 musique Vive le vent.mp3` | joue une musique (chemin absolu ou relatif au fichier) |
| `dire` | `1 dire Joyeux Noël !` | Tux parle en français |
| `ailes` | `4 ailes` | bat des ailes |
| `tourner` | `5 tourner gauche 180` | tourne (gauche/droite, en degrés) |
| `yeux` | `6 yeux cligner 3` | `ouvrir`, `fermer`, `cligner N` |
| `bec` | `10 bec bavarder 4` | `ouvrir`, `fermer`, `bavarder N` |
| `lumiere` | `8 lumiere deux 255` | `gauche`, `droit`, `deux` + intensité 0–255 |
| `animation` | `12 animation 14` | animation ScayTux n°14 |
| `son` | `2 son wavs\jingle.wav` | joue un son en plus de la musique |
| `fin` | `23 fin` | arrête la musique |

Pendant une chorégraphie, la télécommande garde une **connexion permanente** avec Tux (`ServeurTux`), pour que les mouvements restent synchronisés avec la musique. Le réglage **« Avance des mouvements »** (0,2 s par défaut) permet d'affiner la synchronisation.

Le bouton **« Importer une Attitune (.att)... »** convertit une Attitune de Kysoh (archive contenant `scene.xml` et des sons `.wav`) en chorégraphie, avec ses sons.

## Tux Attitunes Studio (éditeur visuel)

`studio/tux-attitunes-studio.html` est un éditeur de chorégraphies inspiré de l'Attitunes Studio de Kysoh. Il s'ouvre par un double-clic, dans n'importe quel navigateur récent, sans installation ni connexion Internet.

- Une **chronologie** avec une piste par élément : sons, parole, ailes, rotation, yeux, bec, lumière, animations ScayTux. Les blocs se placent par double-clic et se déplacent à la souris.
- Un **Tux animé** à l'écran rejoue la chorégraphie avec la musique et la voix française du navigateur.
- **Ouvrir** : chorégraphies `.txt`, projets `.zip` du studio, Attitunes de Kysoh `.att` (sons compris).
- **Enregistrer avec les sons (.zip)** : crée un dossier prêt à l'emploi ; décompressez-le, puis ouvrez le `.txt` dans la télécommande (Chorégraphies → Ouvrir…).
- **Exporter en .att (Kysoh)** : enregistre votre création comme une vraie Attitune au format Kysoh (`<nom>\scene.xml` + `<nom>\wavs\*.wav`). Les sons sont convertis automatiquement en WAV 8000 Hz, 8 bits, mono ; si la télécommande est ouverte, les phrases sont incluses comme sons, avec la voix renforcée. Testé : Attitune de Kysoh modifiée, exportée puis rouverte dans le studio sans perte. Les noms et paramètres des commandes ont été vérifiés dans le code du logiciel TuxBox 2.0 de Kysoh : `wav_play`, `wings_on`, `mouth_on/open/close`, `eyes_on/open/close`, `spinl_on`/`spinr_on` (quarts de tour), `leds_on/off`, `ledl_on`/`ledr_on`, `leds_blink`, `tts_play` (voix Bruno).

L'aperçu est indicatif : sur le vrai Tux, les durées peuvent varier un peu.

## Attitune Studio (nouvel éditeur)

`studio/attitune-studio.html` est un second éditeur, plus simple et à fond sombre : une piste par élément, une piste audio avec forme d'onde que l'on peut couper au début et à la fin, des raccourcis clavier pour poser les mouvements en écoutant la musique (A ailes, G/D tourner, Y yeux, B bec, L lumière), et l'export en `.txt` pour la télécommande.

Comme dans le studio clair, un **petit Tux animé** montre la chorégraphie à l'écran pendant la lecture, et rejoue chaque mouvement posé au clavier.

Si la télécommande Linux est ouverte, la case **« 🐧 Faire bouger Tux »** fait bouger le vrai Tux pendant la lecture et à chaque mouvement posé au clavier.

Son bouton **« Sauver .att »** enregistre la chorégraphie **et la musique** dans un seul fichier. Attention : ce `.att` a son propre format (JSON), différent des Attitunes de Kysoh. Attitune Studio le rouvre, et sous Linux la télécommande sait aussi l'importer pour que Tux le danse ; le studio clair, lui, ne l'ouvre pas.

Attitune Studio ouvre aussi les **vraies Attitunes de Kysoh** (et celles exportées par le studio clair) : les commandes sont traduites et tous les sons réunis sur sa piste audio. Si la musique arrive en retard sur la tête de lecture, réglez **« 🔈 Retard du son »** (environ 0,6 s sur mon PC sous Linux).

## Conseils matériels

- **Batterie** : pack NiMH 4,8 V (4 × AAA en série), 800 à 1000 mAh. **Conservez la thermistance** (3e fil de la fiche, environ 10 kΩ) et placez-la contre les accus.
- **Prises sur la carte**, sans repère imprimé : **H11** = batterie (broche du milieu à la masse), **H9** = chargeur (masse sur une broche du bout), **H10** = interrupteur. Test au multimètre en mode continuité depuis la patte − d'un condensateur chimique.
- **Chargeur** : 7,5 V, 0,5 A, + au centre. Tux ne tourne pas pendant la charge.
- **Son** : le poisson apparaît dans Windows comme **TuxDroid-Audio**. Son faible ou aléatoire → nettoyer les contacts des prises jack de Tux (brancher/débrancher une fiche, ou spray nettoyant contact).
- **Rotation bloquée** : nettoyer et regraisser les engrenages avec une graisse compatible plastique (silicone ou PTFE).
- **Schémas** : documents FCC du Tux Droid sur [fccid.io](https://fccid.io/UYHTD-7UX157EHPWN).

## Le correctif de rotation en détail

Dans ScayTux, `Command.Tux.Spin.left(byte)` construit le paquet `[0x00, 0x83, angle]` et laisse l'octet suivant à 0. Or le firmware d'origine attend `spin_left(angle, pwm)` : la vitesse du moteur reçue est donc **0**. ScayTux compense en renvoyant l'ordre toutes les 20 ms, d'où une rotation saccadée et des angles irréguliers.

Le correctif ajoute la vitesse (`5`) à l'ordre, envoie **un seul** ordre de rotation, attend la durée demandée, puis envoie l'arrêt. Des méthodes `spinLeftQuarts` / `spinRightQuarts` (rotation en quarts de tour comptés par la came) sont aussi ajoutées, pour un usage futur.

## Licences et crédits

- `Command.java` provient de **JTuxDriver**, © 2019 Kowalski7cc, sous licence **GNU LGPL v3** ; l'en-tête d'origine est conservé et les modifications sont signalées en commentaire. `TuxDroid.java` provient du même projet, via ScayTux : voir le fichier LICENSE de ScayTux.
- [ScayTux](https://github.com/Scayar/ScayTux) par Scayar.
- La télécommande et les chorégraphies (`telecommande/`, `choregraphies/`) sont libres de réutilisation.
- Le studio inclut la bibliothèque JSZip (© Stuart Knightley, licence MIT ou GPLv3).
- Réalisé avec l'aide de Claude (Anthropic).
