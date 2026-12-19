# Tux Droid Revival sous Linux (Debian 13 / Emmabuntüs)

> **À savoir avant de commencer :** je ne suis pas développeur et je ne connais presque rien à la programmation. Cette version Linux, comme le reste du projet, a été écrite par Claude, l'assistant d'intelligence artificielle d'Anthropic, à ma demande et en dialoguant avec moi : je décrivais ce que je voulais et ce que je voyais sur mon Tux, Claude écrivait le code et m'expliquait quoi taper. Je l'ai ensuite testée sur mon propre Tux sous Emmabuntüs. Je la partage telle quelle, sans garantie, et **je ne pourrai pas apporter d'aide technique** sur le code. N'hésitez pas à l'améliorer vous-même.
>
> *I am not a developer and know almost nothing about coding. This Linux version, like the rest of the project, was written by Claude, Anthropic's AI assistant, at my request: I described what I wanted and what my Tux was doing, and Claude wrote the code and told me what to type. I then tested it on my own Tux under Emmabuntüs. It is shared as is, without warranty, and I will not be able to provide technical support.*

Version Linux de la télécommande en français, du studio d'Attitunes et des chorégraphies. Testée sur mon Tux sous Emmabuntüs (Debian 13) : mouvements, angles, voix, son, chorégraphies et studio fonctionnent.

> **Ne jamais mettre à jour le firmware de Tux.** Rien dans ce paquet n'y touche : il n'envoie que des mouvements, de la lumière et du son. N'installez pas les paquets TuxBox de Kysoh (ni le `.deb` de tuxdroids.com) : ils contiennent l'outil de mise à jour du firmware et ne fonctionnent de toute façon plus sur Debian 13 (Python 2).

## Ce qu'il y a dedans

```
ScayTux/
├── linux/
│   ├── installer-linux.sh      à lancer UNE fois
│   ├── tux-commande.py         la télécommande (même chose que Tux-Commande.ps1)
│   ├── lancer-tux.sh           ouvre la télécommande
│   ├── lancer-studio.sh        ouvre le studio d'Attitunes (pilote Tux) dans Chromium
│   ├── lancer-attitune-studio.sh  ouvre le nouvel Attitune Studio
│   ├── diagnostic-tux.sh       vérifie tout, sans rien changer
│   └── prononciations.txt      corrections de prononciation de la voix
├── studio/
│   ├── tux-attitunes-studio.html   studio d'Attitunes (fond clair, pilote le vrai Tux)
│   └── attitune-studio.html        Attitune Studio (fond sombre, musique incluse dans le .att)
├── choregraphies/*.txt
└── LISEZ-MOI-LINUX.md
```

## Installation (une seule fois)

Dans un terminal (menu → Terminal) :

```bash
sudo apt install git
cd ~
git clone https://github.com/sengol77/ScayTux
cd ScayTux
bash linux/installer-linux.sh
```

Si git n'est pas installé, le terminal peut afficher un message trompeur comme `bash: /usr/bin/python: Aucun fichier ou dossier de ce nom` : c'est pour cela que la première ligne installe git. Le mot de passe est demandé pour installer les logiciels. L'installateur :

1. installe Java 21, Maven, Python/Tk, `mpv`, `espeak-ng` et les outils son, depuis les dépôts Debian ;
2. donne à votre compte l'accès au poisson USB `03eb:ff07`, grâce à une règle udev ;
3. construit `target/ScayTux.jar`, avec vos correctifs (rotation à vitesse 5, quarts de tour, ServeurTux) ;
4. installe **Piper**, une voix française naturelle et hors ligne : `fr_FR-siwis` (voix de femme, proche d'Hortense) et `fr_FR-tom` (voix d'homme) ;
5. propose d'installer **Chromium** pour le studio, et crée les raccourcis **Tux Droid** et **Tux Droid Studio** dans le menu et sur le bureau.

Ensuite, **débranchez puis rebranchez le poisson** (ou redémarrez l'ordinateur).

## Utilisation

1. Allumez Tux, branchez le poisson, attendez que ses yeux soient **fixes**.
2. Double-cliquez sur **Tux Droid**.
3. Dans **Sortie son (le poisson)**, vérifiez que la sortie TuxDroid est choisie, puis cliquez sur **Tester le son** : un bip doit sortir de Tux.

La télécommande a les mêmes boutons que sous Windows : mouvements, yeux et bec, lumière, animations, danse sur un MP3, parole, chorégraphies, import d'Attitunes `.att` (celles de Kysoh et celles d'Attitune Studio) et voix pour le studio. Le service de voix pour le studio fonctionne toujours sur `localhost:8765`.

Quelques différences avec Windows :

| Windows | Linux |
| --- | --- |
| Voix Hortense | Choix de la voix dans une liste : Piper siwis, Piper tom, eSpeak (et Pico si installé), avec un réglage **Vitesse** (1 = normale, 0,85 par défaut, plus petit = plus lent) |
| « Parler avec la voix de ScayTux » | Retiré (c'était une voix anglaise) |
| Le poisson comme sortie son par défaut de Windows | Case **« Tux = sortie son par défaut »** : activée pendant que la télécommande est ouverte, l'ancienne sortie revient à la fermeture |
| Chemins `wavs\son.wav` | Acceptés tels quels ; les chemins `C:\...` sont cherchés par leur nom à côté de la chorégraphie |

### Le studio d'Attitunes

Il s'ouvre avec le bouton **Studio d'Attitunes**, ou le raccourci **Tux Droid Studio**. Il faut **Chromium** : Firefox ne sait pas parler au poisson (WebHID). Laissez la télécommande ouverte pour avoir les voix renforcées. Le bouton « Connecter le vrai Tux » fonctionne grâce à la règle udev.

### Les deux studios

| | Studio d'Attitunes (fond clair) | Attitune Studio (fond sombre) |
| --- | --- | --- |
| Raccourci | **Tux Droid Studio** | **Attitune Studio** |
| Petit Tux animé à l'écran | Oui | Oui |
| Pilote le vrai Tux | Oui, directement (Chromium) | Oui, par la télécommande ouverte (case « 🐧 Faire bouger Tux ») |
| Enregistre ses `.att` | Au format Kysoh (archive ZIP + sons WAV) | Dans son propre format (JSON, musique incluse) |
| Ouvre les `.att` | Kysoh seulement | **Les deux** : les siens et les vraies Attitunes Kysoh |
| Navigateur | Chromium | Chromium ou Firefox |

Dans Attitune Studio, Tux bouge pendant la lecture et à chaque mouvement posé au clavier (A, G, D, Y, B, L), à condition que la télécommande soit ouverte ; le bouton « 🐧 Tester sur Tux » essaie un bloc. Les phrases utilisent alors la voix française de la télécommande.

**Attitune Studio ouvre aussi les vraies Attitunes Kysoh** et celles du studio clair : les commandes sont traduites, et tous les sons sont réunis sur sa piste audio. Un message en haut résume ce qui a été converti. « 📦 Sauver .att » les enregistre ensuite dans son propre format. Le studio clair, lui, n'ouvre pas les `.att` d'Attitune Studio.

**Musique en retard sur la tête de lecture rouge ?** Le son met un peu de temps à sortir du poisson. Indiquez ce retard dans **« 🔈 Retard du son »** (environ 0,6 s sur mon PC) : la tête de lecture, la pose au clavier et les mouvements de Tux se calent alors sur ce que vous entendez. Le réglage est retenu. La télécommande, elle, importe les deux (Chorégraphies → « Ouvrir... » ou « Importer une Attitune (.att)... ») : elle extrait la musique, la coupe comme dans le studio (grâce à ffmpeg) et prépare la chorégraphie pour que Tux la danse.

### Les deux sorties son du poisson

Linux voit le poisson comme la carte **TuxDroid** avec deux sorties (0 et 1), sans doute les canaux « Audio » et « TTS » de Kysoh. La télécommande choisit la sortie normale de PipeWire. Si le son ne sort pas, essayez dans la liste « TuxDroid, sortie 0 (ALSA direct) » puis « sortie 1 ».

## En cas de problème

```bash
bash ~/ScayTux/linux/diagnostic-tux.sh
```

Le diagnostic vérifie le poisson, les droits USB, les cartes son, Java, ScayTux et les voix, puis tente une connexion. Les messages d'erreur de la télécommande sont aussi enregistrés dans `/tmp/tux-commande-<votre nom>.log`.

- **« Permission » ou « Failed to open »** : rebranchez le poisson ; sinon fermez la session et reconnectez-vous (groupe `plugdev`).
- **Le son est faible au début des phrases** : gardez la case « Garder le son de Tux éveillé » cochée ; augmentez « Silence avant ».
- **Rotation trop longue ou trop courte** : dans `tux-commande.py`, ajustez `VALEUR_PAR_DEGRE` (plus grand = tourne plus).
- **Reconstruire ScayTux** après une modification du code Java : `bash linux/installer-linux.sh --reconstruire`.

## Et la TuxBox d'origine (tuxdroids.com, procédure JeremTux) ?

Elle dépend de Python 2, absent de Debian 13. Le chemin proposé ici (ScayTux en Java + télécommande en Python 3) la remplace sans rien installer de Kysoh. Si vous voulez quand même examiner votre `tuxbox-French-TTS-3.1.4`, ouvrez-le **sans l'installer** :

```bash
mkdir ~/tts-kysoh && dpkg-deb -x tuxbox-French-TTS-3.1.4-amd64.deb ~/tts-kysoh
```

## Crédits

Même licence et mêmes crédits que le dépôt [Tux-droid-revival](https://github.com/sengol77/Tux-droid-revival) : ScayTux par Scayar (LGPL-3.0), JTuxDriver © 2019 Kowalski7cc (LGPL v3). [Piper](https://github.com/OHF-Voice/piper1-gpl) est sous GPL-3.0 ; les voix siwis et tom ont leurs propres licences (voir leurs fiches sur Hugging Face). Code écrit par Claude (Anthropic) ; idées, essais sur le vrai Tux et retours : sengol77.
