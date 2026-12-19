#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# ============================================================
#  Tux-Commande pour Linux : interface en français pour piloter Tux Droid
#  Version Linux (Debian 13 / Emmabuntüs) de Tux-Commande.ps1.
#  Utilise ScayTux (target/ScayTux.jar) en coulisses.
#  À placer dans le dossier ScayTux/linux/ (lancé par lancer-tux.sh).
#
#  Ce programme ne touche JAMAIS au firmware de Tux ni du poisson :
#  il n'envoie que des ordres de mouvement, de lumière et du son.
#
#  Écrit par Claude (Anthropic) pour sengol77, qui n'est pas programmeur :
#  il a décrit ce qu'il voulait et testé chaque version sur son propre Tux.
#  Partagé tel quel, sans garantie ni support technique.
# ============================================================

import array
import fcntl
import json
import math
import os
import queue
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import unicodedata
import urllib.parse
import wave
import xml.etree.ElementTree as ET
import zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import tkinter as tk
from tkinter import ttk, filedialog, messagebox

# ---------- Emplacements ----------
ICI = os.path.dirname(os.path.abspath(__file__))
DOSSIER = os.path.dirname(ICI)                          # le dossier ScayTux
JAR = os.path.join(DOSSIER, "target", "ScayTux.jar")
DONNEES = os.path.join(os.path.expanduser("~"), ".local", "share", "tux-droid")
TEMP = os.path.join(tempfile.gettempdir(), "tux-" + os.environ.get("USER", "moi"))
os.makedirs(TEMP, exist_ok=True)
FICHIER_REGLAGES = os.path.join(DONNEES, "reglages.json")
FICHIER_PRONONCIATIONS = os.path.join(ICI, "prononciations.txt")

# Étalonnage mesuré sur le Tux de Windows (avec la vitesse corrigée dans ScayTux).
# Si les angles ne tombent pas juste, ajustez ce nombre (plus grand = tourne plus).
VALEUR_PAR_DEGRE = 100.0 / 475.0

# ---------- Une seule télécommande à la fois ----------
_verrou = open(os.path.join(TEMP, "telecommande.lock"), "w")
try:
    fcntl.flock(_verrou, fcntl.LOCK_EX | fcntl.LOCK_NB)
except OSError:
    r = tk.Tk(); r.withdraw()
    messagebox.showinfo("Tux Droid", "La télécommande est déjà ouverte.\n\nCherchez sa fenêtre dans la barre des tâches.")
    sys.exit(0)


def commande_existe(nom):
    return shutil.which(nom) is not None


def lire_reglages():
    try:
        with open(FICHIER_REGLAGES, encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return {}


def ecrire_reglages(r):
    try:
        os.makedirs(DONNEES, exist_ok=True)
        with open(FICHIER_REGLAGES, "w", encoding="utf-8") as f:
            json.dump(r, f, ensure_ascii=False, indent=1)
    except Exception:
        pass


# ============================================================
#  Son : trouver la sortie du poisson (PipeWire / PulseAudio, ou ALSA direct)
# ============================================================
class Son:
    def __init__(self):
        self.sorties = []          # liste de (nom affiché, identifiant)
        self.sortie = None         # identifiant choisi : "pulse:<nom>" ou "alsa:<périphérique>"
        self.ancien_defaut = None
        self.eveil = None
        self.rafraichir()

    def rafraichir(self):
        self.sorties = []
        if commande_existe("pactl"):
            try:
                txt = subprocess.run(["pactl", "-f", "json", "list", "sinks"], capture_output=True,
                                     text=True, timeout=5).stdout
                for s in json.loads(txt or "[]"):
                    nom = s.get("name", "")
                    desc = s.get("description", nom)
                    self.sorties.append((desc + "  [" + nom + "]", "pulse:" + nom))
            except Exception:
                try:
                    txt = subprocess.run(["pactl", "list", "short", "sinks"], capture_output=True,
                                         text=True, timeout=5).stdout
                    for ligne in txt.splitlines():
                        m = ligne.split("\t")
                        if len(m) >= 2:
                            self.sorties.append((m[1], "pulse:" + m[1]))
                except Exception:
                    pass
        # sorties ALSA directes du poisson (si PipeWire n'est pas là, ou en secours)
        try:
            with open("/proc/asound/cards") as f:
                if "TuxDroid" in f.read():
                    self.sorties.append(("TuxDroid, sortie 0 (ALSA direct)", "alsa:plughw:CARD=TuxDroid,DEV=0"))
                    self.sorties.append(("TuxDroid, sortie 1 (ALSA direct)", "alsa:plughw:CARD=TuxDroid,DEV=1"))
        except Exception:
            pass

    def sortie_tux_probable(self):
        tux = [s for s in self.sorties if s[1].startswith("pulse:") and "tux" in s[0].lower()]
        # le canal « TTS » du poisson n'est pas celui utilisé sous Windows : on l'évite
        sans_tts = [s for s in tux if "tts" not in s[0].lower()]
        if sans_tts:
            return sans_tts[0][1]
        if tux:
            return tux[0][1]
        alsa = [s for s in self.sorties if s[1].startswith("alsa:")]
        return alsa[0][1] if alsa else None

    def _env_pulse(self):
        env = dict(os.environ)
        if self.sortie and self.sortie.startswith("pulse:"):
            env["PULSE_SINK"] = self.sortie[6:]
            env["SDL_AUDIODRIVER"] = "pulseaudio"
        return env

    def jouer(self, fichier):
        """Joue un fichier son (wav, mp3, ogg...) vers la sortie choisie. Renvoie le processus."""
        s = self.sortie or ""
        wav = fichier.lower().endswith(".wav")
        if s.startswith("alsa:"):
            dev = s[5:]
            if wav and commande_existe("aplay"):
                return subprocess.Popen(["aplay", "-q", "-D", dev, fichier])
            if commande_existe("mpv"):
                return subprocess.Popen(["mpv", "--no-video", "--really-quiet", "--audio-device=alsa/" + dev, fichier])
            if commande_existe("mpg123"):
                return subprocess.Popen(["mpg123", "-q", "-o", "alsa", "-a", dev, fichier])
        if wav and commande_existe("paplay"):
            cmd = ["paplay"]
            if s.startswith("pulse:"):
                cmd += ["-d", s[6:]]
            return subprocess.Popen(cmd + [fichier])
        if commande_existe("mpv"):
            cmd = ["mpv", "--no-video", "--really-quiet"]
            if s.startswith("pulse:"):
                cmd.append("--audio-device=pulse/" + s[6:])
            return subprocess.Popen(cmd + [fichier])
        if commande_existe("ffplay"):
            return subprocess.Popen(["ffplay", "-nodisp", "-autoexit", "-loglevel", "quiet", fichier], env=self._env_pulse())
        if commande_existe("mpg123"):
            return subprocess.Popen(["mpg123", "-q", fichier], env=self._env_pulse())
        if wav and commande_existe("aplay"):
            return subprocess.Popen(["aplay", "-q", fichier])
        raise RuntimeError("aucun lecteur de son trouvé (installez mpv : sudo apt install mpv)")

    # Le poisson devient la sortie son par défaut tant que la télécommande est
    # ouverte : comme sous Windows, la danse de ScayTux et le studio sonnent dans Tux.
    def tux_par_defaut(self, actif):
        if not commande_existe("pactl"):
            return
        try:
            if actif and self.sortie and self.sortie.startswith("pulse:"):
                if self.ancien_defaut is None:
                    self.ancien_defaut = subprocess.run(["pactl", "get-default-sink"], capture_output=True,
                                                        text=True, timeout=5).stdout.strip()
                subprocess.run(["pactl", "set-default-sink", self.sortie[6:]], timeout=5)
            elif not actif and self.ancien_defaut:
                subprocess.run(["pactl", "set-default-sink", self.ancien_defaut], timeout=5)
                self.ancien_defaut = None
        except Exception:
            pass

    # Quand rien ne joue, PipeWire met la sortie du poisson en veille : au réveil,
    # le début du son suivant sort très faible. On lui envoie donc du silence en continu.
    def garder_eveille(self, actif):
        self.arreter_eveil()
        if not actif or not self.sortie:
            return
        try:
            zero = open("/dev/zero", "rb")
            if self.sortie.startswith("pulse:") and commande_existe("pacat"):
                self.eveil = subprocess.Popen(["pacat", "--playback", "-d", self.sortie[6:], "--format=s16le",
                                               "--rate=8000", "--channels=1", "--latency-msec=500"],
                                              stdin=zero, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except Exception:
            self.eveil = None

    def arreter_eveil(self):
        if self.eveil:
            try:
                self.eveil.terminate()
            except Exception:
                pass
            self.eveil = None


# ============================================================
#  Voix française
# ============================================================
def renforcer(chemin, puissance, silence_avant=0.0, silence_apres=0.3):
    """Normalise la voix puis la compresse doucement (comme le son d'une radio),
    pour qu'elle reste bien audible malgré le format 8 bits du poisson.
    Le résultat est un WAV mono 16 bits, avec un peu de silence avant et après."""
    with wave.open(chemin, "rb") as w:
        canaux, largeur, taux, n = w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes()
        brut = w.readframes(n)
    if largeur == 2:
        ech = array.array("h", brut)
        if sys.byteorder == "big":
            ech.byteswap()
        valeurs = list(ech)
    elif largeur == 1:
        valeurs = [(b - 128) * 256 for b in brut]
    else:
        return                                  # format inattendu : on laisse le fichier tel quel
    if canaux > 1:
        valeurs = [sum(valeurs[i:i + canaux]) // canaux for i in range(0, len(valeurs), canaux)]
    crete = max(1, max((abs(v) for v in valeurs), default=1))
    g = max(0.5, puissance)
    norme = math.tanh(g)
    sortie = array.array("h", [0] * int(taux * silence_avant))
    sortie.extend(int(round(math.tanh(g * v / crete) / norme * 0.95 * 32767)) for v in valeurs)
    sortie.extend([0] * int(taux * silence_apres))
    if sys.byteorder == "big":
        sortie.byteswap()
    with wave.open(chemin, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(taux)
        w.writeframes(sortie.tobytes())


def lire_prononciations():
    regles = []
    try:
        with open(FICHIER_PRONONCIATIONS, encoding="utf-8") as f:
            for ligne in f:
                ligne = ligne.strip()
                if not ligne or ligne.startswith("#") or "=" not in ligne:
                    continue
                mot, dit = (x.strip() for x in ligne.split("=", 1))
                if mot:
                    regles.append((re.compile(r"\b" + re.escape(mot) + r"\b"), dit))
    except Exception:
        pass
    return regles


class Voix:
    """Trois moteurs possibles, du plus naturel au plus robotique :
       Piper (voix neuronale, installée par installer-linux.sh), pico2wave, espeak-ng."""

    def __init__(self):
        self.verrou = threading.Lock()
        self.moteurs = {}
        piper = os.path.join(DONNEES, "piper", "bin", "piper")
        modeles = []
        dossier_voix = os.path.join(DONNEES, "voix")
        if os.path.isdir(dossier_voix):
            modeles = sorted(f for f in os.listdir(dossier_voix) if f.endswith(".onnx"))
        if os.path.exists(piper):
            for m in modeles:
                self.moteurs["Piper - " + m[:-5]] = ("piper", piper, os.path.join(dossier_voix, m))
        if commande_existe("pico2wave"):
            self.moteurs["Pico (fr-FR)"] = ("pico", "pico2wave", None)
        for e in ("espeak-ng", "espeak"):
            if commande_existe(e):
                self.moteurs["eSpeak (robotique)"] = ("espeak", e, None)
                break
        self.choisi = next(iter(self.moteurs), None)
        self.debit = 0.85      # vitesse de parole : 1 = normale, plus petit = plus lent
        self.prononciations = lire_prononciations()

    def disponible(self):
        return self.choisi is not None

    def prononcer(self, texte):
        for motif, dit in self.prononciations:
            texte = motif.sub(dit, texte)
        return texte

    def fabriquer(self, texte, fichier, silence_avant, puissance):
        if not self.choisi:
            raise RuntimeError("aucune voix française installée (lancez installer-linux.sh)")
        type_, prog, modele = self.moteurs[self.choisi]
        t = self.prononcer(texte)
        with self.verrou:
            if type_ == "piper":
                lenteur = "%.2f" % (1.0 / max(0.4, self.debit))
                r = subprocess.run([prog, "-m", modele, "-f", fichier, "--length-scale", lenteur], input=t, text=True,
                                   capture_output=True, timeout=120)
            elif type_ == "pico":
                # pico2wave exige un nom de fichier en .wav
                r = subprocess.run([prog, "-l", "fr-FR", "-w", fichier, t], capture_output=True, text=True, timeout=60)
            else:
                r = subprocess.run([prog, "-v", "fr", "-s", str(int(170 * self.debit)), "-w", fichier, t], capture_output=True,
                                   text=True, timeout=60)
            if r.returncode != 0 or not os.path.exists(fichier):
                raise RuntimeError((r.stderr or "").strip()[-300:] or "la synthèse vocale a échoué")
            renforcer(fichier, puissance, silence_avant, 0.3)


def slug_voix(texte):
    """Même règle que dans le studio : nom de fichier tiré du texte."""
    d = unicodedata.normalize("NFD", texte)
    d = "".join(c for c in d if unicodedata.category(c) != "Mn")
    s = re.sub(r"[^a-z0-9]+", "-", d.lower()).strip("-")[:40]
    return s or "voix"


def lire_nombre(s):
    return float(s.replace(",", "."))


def chemin_son(param, dossier):
    """Chemins des chorégraphies faites sous Windows : wavs\\son.wav -> wavs/son.wav,
    C:\\...\\musique.mp3 -> cherchée par son nom à côté de la chorégraphie."""
    f = param.strip().strip('"')
    if re.match(r"^[A-Za-z]:[\\/]", f):
        nom = re.split(r"[\\/]", f)[-1]
        for essai in (os.path.join(dossier, nom), os.path.join(DOSSIER, "assets", "audio", nom)):
            if os.path.exists(essai):
                return essai
        return f
    f = f.replace("\\", "/")
    if not os.path.isabs(f):
        f = os.path.join(dossier, f)
    return f


# ============================================================
#  Conversion d'une Attitune de Kysoh (.att) en chorégraphie
# ============================================================
def texte_temps(t):
    return ("%.2f" % t).ljust(6)


def convertir_attitune(fichier_att, dossier_dest_base):
    nom_base = re.sub(r"[^\w\-]", "_", os.path.splitext(os.path.basename(fichier_att))[0])
    dest = os.path.join(dossier_dest_base, nom_base)
    os.makedirs(dest, exist_ok=True)
    xml_texte = None
    with zipfile.ZipFile(fichier_att) as z:
        for info in z.infolist():
            rel = info.filename.replace("\\", "/")
            morceaux = rel.split("/")
            if len(morceaux) > 1:
                rel = "/".join(morceaux[1:])
            if not rel or rel.endswith("/") or ".." in rel.split("/"):
                continue
            cible = os.path.join(dest, *rel.split("/"))
            os.makedirs(os.path.dirname(cible), exist_ok=True)
            with z.open(info) as src, open(cible, "wb") as out:
                shutil.copyfileobj(src, out)
            if rel.lower() == "scene.xml":
                with open(cible, "rb") as f:
                    xml_texte = f.read()
    if not xml_texte:
        raise RuntimeError("scene.xml introuvable dans ce fichier .att")

    racine = ET.fromstring(xml_texte)

    def txt(chemin):
        e = racine.find(chemin)
        return (e.text or "").strip() if e is not None and e.text else ""

    nom, desc = txt("header/name"), txt("header/description")
    try:
        longueur = float(txt("header/length"))
    except ValueError:
        longueur = 0.0

    lignes = []

    def ajouter(t, l):
        lignes.append((t, l))

    derniere_aile = -10.0
    timeline = racine.find("body/script/timeline")
    for bloc in (list(timeline) if timeline is not None else []):
        v = {c.tag: (c.text or "") for c in bloc}
        cmd = v.get("cmd", "").lower()

        def nombre(k, defaut=0.0):
            try:
                return float(v.get(k, ""))
            except ValueError:
                return defaut

        t, duree, nb = nombre("start_time"), nombre("duration"), int(round(nombre("count")))
        tt = texte_temps(t)
        if cmd == "wav_play":
            ajouter(t, "%s son       wavs/%s" % (tt, v.get("wav_name", "")))
        elif cmd.startswith("tts"):
            phrase = v.get("text") or v.get("sentence")
            ajouter(t, "%s dire      %s" % (tt, phrase) if phrase else "# %s (non converti) %s" % (tt, cmd))
        elif cmd.startswith("wing") or cmd.startswith("flipper"):
            if re.search("down|off|stop", cmd):
                continue                                         # les ailes retombent seules
            fois = int(math.ceil(nb / 4.0)) if nb > 0 else 1     # 1 « ailes » = 4 mouvements
            for i in range(fois):
                ti = t + 2.0 * i
                if ti - derniere_aile >= 1.8:
                    ajouter(ti, texte_temps(ti) + " ailes")
                    derniere_aile = ti
        elif cmd.startswith("eye"):
            if "open" in cmd: ajouter(t, tt + " yeux      ouvrir")
            elif "close" in cmd: ajouter(t, tt + " yeux      fermer")
            elif re.search("off|stop", cmd): continue
            else: ajouter(t, "%s yeux      cligner %d" % (tt, max(1, nb)))
        elif cmd.startswith("mouth"):
            if "open" in cmd: ajouter(t, tt + " bec       ouvrir")
            elif "close" in cmd: ajouter(t, tt + " bec       fermer")
            elif re.search("off|stop", cmd): continue
            else: ajouter(t, "%s bec       bavarder %d" % (tt, max(1, nb)))
        elif cmd.startswith("spin"):
            if re.search("off|stop", cmd):
                continue
            sens = "droite" if re.search(r"r(ight)?_|right|spinr", cmd) else "gauche"
            deg = nb * 90 if nb > 0 else int(max(0.5, duree) * 240)
            ajouter(t, "%s tourner   %s %d" % (tt, sens, deg))
        elif cmd.startswith("led"):
            oeil = "deux"
            if re.search("^ledl|left", cmd): oeil = "gauche"
            elif re.search("^ledr|right", cmd): oeil = "droit"
            if "off" in cmd:
                ajouter(t, "%s lumiere   %s 0" % (tt, oeil))
            elif re.search("blink|pulse|fade", cmd):
                # Tux ne peut pas recevoir 50 ordres par seconde : un clignotement toutes les 0,4 s
                pas = 0.4
                etapes = int(max(2, math.floor(max(duree, 0.8) / pas)))
                if nb > 0:
                    etapes = min(etapes, nb)
                for i in range(etapes):
                    ti = t + pas * i
                    ajouter(ti, "%s lumiere   %s %d" % (texte_temps(ti), oeil, 0 if i % 2 else 255))
                tf = t + pas * etapes
                ajouter(tf, "%s lumiere   %s 0" % (texte_temps(tf), oeil))
            else:
                ajouter(t, "%s lumiere   %s 255" % (tt, oeil))
        else:
            details = " ".join("%s=%s" % (k, x) for k, x in v.items() if k != "cmd")
            ajouter(t, "# %s (non converti) %s %s" % (tt, cmd, details))

    sortie = ["# Attitune de Kysoh : " + nom]
    if desc:
        sortie.append("# " + desc)
    sortie.append("# Convertie automatiquement depuis " + os.path.basename(fichier_att))
    sortie.append("# Les lignes « non converti » sont des commandes que la télécommande ne sait pas encore jouer.")
    sortie.append("#")
    sortie += [l for _, l in sorted(lignes, key=lambda x: x[0])]
    sortie.append(texte_temps(max(longueur, 0) + 0.5) + " bec       fermer")
    fichier_txt = os.path.join(dest, nom_base + ".txt")
    with open(fichier_txt, "w", encoding="utf-8") as f:
        f.write("\n".join(sortie) + "\n")
    return fichier_txt


def couper_audio(source, cible, debut, fin):
    """Garde le morceau [debut, fin] (secondes) d'un son. Renvoie True si réussi."""
    duree = max(0.5, fin - debut)
    essais = []
    if commande_existe("ffmpeg"):
        essais.append(["ffmpeg", "-y", "-loglevel", "error", "-ss", "%.2f" % debut, "-i", source,
                       "-t", "%.2f" % duree, "-vn", cible])
    if commande_existe("mpv"):
        essais.append(["mpv", "--no-config", "--really-quiet", "--no-video", "--start=%.2f" % debut,
                       "--end=%.2f" % fin, "--o=" + cible, source])
    for cmd in essais:
        try:
            if subprocess.run(cmd, capture_output=True, timeout=300).returncode == 0 and os.path.getsize(cible) > 1000:
                return True
        except Exception:
            pass
    return False


def convertir_attitune_studio(fichier_att, dossier_dest_base):
    """Les .att du nouvel « Attitune Studio » : du JSON (version, totalDuration, events,
    audio avec la musique encodée dedans). On en fait un dossier : musique + chorégraphie .txt."""
    with open(fichier_att, encoding="utf-8-sig") as f:
        projet = json.load(f)
    nom_base = re.sub(r"[^\w\-]", "_", os.path.splitext(os.path.basename(fichier_att))[0])
    dest = os.path.join(dossier_dest_base, nom_base)
    os.makedirs(dest, exist_ok=True)
    lignes = ["# Attitune Studio : " + os.path.basename(fichier_att),
              "# Convertie automatiquement par la télécommande.", "#"]
    fin_audio = 0.0
    audio = projet.get("audio") or None
    if audio and str(audio.get("dataUrl") or "").startswith("data:"):
        import base64
        entete, _, donnees = audio["dataUrl"].partition(",")
        brut = base64.b64decode(donnees) if ";base64" in entete else urllib.parse.unquote_to_bytes(donnees)
        nom_audio = re.sub(r"[^\w\-. ]", "_", os.path.basename(audio.get("fileName") or "musique.mp3")) or "musique.mp3"
        chemin_audio = os.path.join(dest, nom_audio)
        with open(chemin_audio, "wb") as f:
            f.write(brut)
        debut_piste = float(audio.get("startTime") or 0)
        t_in, t_out = float(audio.get("trimIn") or 0), float(audio.get("trimOut") or 0)
        if t_out > t_in:
            # le studio a pu couper le début ou la fin de la musique : on fait pareil
            base, ext = os.path.splitext(nom_audio)
            coupe = base + "_coupe" + (ext if ext.lower() in (".mp3", ".wav", ".ogg", ".flac") else ".wav")
            if couper_audio(chemin_audio, os.path.join(dest, coupe), t_in, t_out):
                nom_audio = coupe
            elif t_in > 0.05:
                lignes.append("# Attention : la musique n'a pas pu être coupée (installez ffmpeg) ; elle démarre au début.")
            fin_audio = debut_piste + (t_out - t_in)
        lignes.append("%s musique   %s" % (texte_temps(debut_piste), nom_audio))
    connus = ("dire", "ailes", "tourner", "yeux", "bec", "lumiere", "lumière", "animation", "son", "fin")
    evts = sorted(projet.get("events") or [], key=lambda e: float(e.get("time") or 0))
    dernier = 0.0
    for e in evts:
        t = float(e.get("time") or 0)
        type_ = str(e.get("type") or "").strip()
        param = str(e.get("param") or "").strip()
        dernier = max(dernier, t)
        ligne = ("%s %-9s %s" % (texte_temps(t), type_, param)).rstrip()
        lignes.append(ligne if type_.lower() in connus else "# (non converti) " + ligne)
    lignes.append(texte_temps(max(fin_audio, dernier + 1.0)) + " fin")
    fichier_txt = os.path.join(dest, nom_base + ".txt")
    with open(fichier_txt, "w", encoding="utf-8") as f:
        f.write("\n".join(lignes) + "\n")
    return fichier_txt


def importer_attitune(fichier_att, dossier_dest_base):
    """Reconnaît le format : vraie Attitune Kysoh (ZIP) ou Attitune Studio (JSON)."""
    with open(fichier_att, "rb") as f:
        debut = f.read(16).lstrip(b"\xef\xbb\xbf \t\r\n")
    if debut.startswith(b"PK"):
        return convertir_attitune(fichier_att, dossier_dest_base)
    if debut.startswith(b"{"):
        return convertir_attitune_studio(fichier_att, dossier_dest_base)
    raise RuntimeError("ce fichier n'est ni une Attitune Kysoh (ZIP) ni une Attitune Studio (JSON)")


# ============================================================
#  Analyse d'une chorégraphie (texte -> liste d'événements)
# ============================================================
def analyser_choreo(texte, dossier, voix, puissance, avance, journal):
    """Renvoie la liste des événements triés. voix=None : pas de fabrication de voix (test)."""
    liste = []
    num_voix = 0
    for n, ligne in enumerate(texte.splitlines(), 1):
        l = ligne.strip().lstrip("\ufeff")
        if not l or l.startswith("#"):
            continue
        m = l.split(None, 2)
        if len(m) < 2:
            journal("Ligne %d ignorée (incomplète) : %s" % (n, l)); continue
        try:
            t = lire_nombre(m[0])
        except ValueError:
            journal("Ligne %d ignorée (temps illisible) : %s" % (n, l)); continue
        action = m[1].lower()
        param = m[2].strip() if len(m) >= 3 else ""
        p = param.lower().split() or [""]
        evt = {"temps": t, "type": "tux", "args": "", "texte": l, "fichier": ""}
        try:
            if action == "ailes":
                evt["args"] = "--flap"
            elif action == "tourner":
                sens = "right" if p[0].startswith("dr") else "left"
                deg = lire_nombre(p[1]) if len(p) >= 2 else 180
                evt["args"] = "--spin %s --val %d" % (sens, max(1, round(deg * VALEUR_PAR_DEGRE)))
                evt["args_serveur"] = "--quarts %s --n %d" % (sens, max(1, round(deg / 90.0)))
            elif action == "yeux":
                if p[0].startswith("ouv"): evt["args"] = "--eyes true"
                elif p[0].startswith("fer"): evt["args"] = "--eyes false"
                else:
                    nb = int(lire_nombre(p[1])) if len(p) >= 2 else 3
                    evt["args"] = "--blink %d" % nb
                    # puis Tux rouvre les yeux à la fin du clignement
                    liste.append({"temps": t + max(1, nb) * 0.4 + 0.3, "type": "tux", "args": "--eyes true",
                                  "texte": "(yeux ouverts)", "fichier": ""})
            elif action == "bec":
                if p[0].startswith("ouv"): evt["args"] = "--mouth true"
                elif p[0].startswith("fer"): evt["args"] = "--mouth false"
                else:
                    nb = int(lire_nombre(p[1])) if len(p) >= 2 else 4
                    evt["args"] = "--talk %d" % nb
                    liste.append({"temps": t + max(1, nb) * 0.2 + 0.3, "type": "tux", "args": "--mouth false",
                                  "texte": "(bec fermé)", "fichier": ""})
            elif action in ("lumiere", "lumière"):
                oeil = 1 if p[0].startswith("g") else 2 if p[0].startswith("dr") else 3
                inten = int(lire_nombre(p[1])) if len(p) >= 2 else 255
                evt["args"] = "--led %d --intensity %d" % (oeil, min(255, max(0, inten)))
            elif action == "animation":
                evt["args"] = "--combo %d" % int(lire_nombre(p[0]))
            elif action in ("musique", "son"):
                f = chemin_son(param, dossier)
                if not os.path.exists(f):
                    journal("Ligne %d : %s introuvable : %s" % (n, action, f)); continue
                evt["type"], evt["fichier"] = action, f
            elif action == "dire":
                mots = max(2, len(param.split()))
                if voix is not None:
                    if not voix.disponible():
                        journal("Ligne %d : voix indisponible" % n); continue
                    num_voix += 1
                    f = os.path.join(TEMP, "choreo_%d.wav" % num_voix)
                    journal("Préparation de la phrase : " + param)
                    voix.fabriquer(param, f, 0, puissance)
                    evt["fichier"] = f
                evt["type"] = "voix"
                # le bec bouge pendant la phrase
                liste.append({"temps": t, "type": "tux", "args": "--talk %d" % mots, "texte": "(bec)", "fichier": ""})
                liste.append({"temps": t + mots * 0.2 + 0.3, "type": "tux", "args": "--mouth false",
                              "texte": "(bec fermé)", "fichier": ""})
            elif action == "fin":
                evt["type"] = "fin"
            else:
                journal("Ligne %d ignorée (action inconnue « %s ») : %s" % (n, action, l)); continue
        except (ValueError, IndexError):
            journal("Ligne %d ignorée (paramètre illisible) : %s" % (n, l)); continue
        except Exception as e:
            journal("Ligne %d : erreur : %s" % (n, e)); continue
        liste.append(evt)
    # Les mouvements partent un peu en avance pour compenser le délai de Tux
    for e in liste:
        e["declenche"] = max(0.0, e["temps"] - avance) if e["type"] == "tux" else e["temps"]
    return sorted(liste, key=lambda e: e["declenche"])


# ============================================================
#  L'application
# ============================================================
class Telecommande:
    def __init__(self):
        self.reglages = lire_reglages()
        self.java = shutil.which("java")
        self.son = Son()
        self.voix = Voix()
        self.file_messages = queue.Queue()
        self.processus = None          # commande ScayTux en cours (boutons)
        self.serveur = None            # ServeurTux (connexion permanente)
        self.serveur_pret = threading.Event()
        self.verrou_serveur = threading.Lock()
        self.lecteurs = []             # sons en cours pendant une chorégraphie
        self.musique = None
        self.http = None
        self.oeil_allume = 0
        self.id_lum = None
        self.lecteur_voix = None

        r = self.racine = tk.Tk()
        r.title("Tux Droid - Télécommande")
        r.resizable(False, False)
        style = ttk.Style()
        try:
            style.theme_use("clam")
        except tk.TclError:
            pass
        police = ("DejaVu Sans", 11)
        style.configure(".", font=police)
        style.configure("TButton", padding=8)
        style.configure("TLabelframe.Label", font=("DejaVu Sans", 11, "bold"))
        self.construire()
        r.protocol("WM_DELETE_WINDOW", self.fermer)
        r.after(100, self.vider_messages)
        r.after(300, self.demarrage)

    # ---------- journal (sûr depuis n'importe quel fil) ----------
    def journal(self, texte, zone="principal"):
        self.file_messages.put((zone, texte))

    def vider_messages(self):
        try:
            while True:
                zone, texte = self.file_messages.get_nowait()
                fen = getattr(self, "fen_choreo", None)
                if zone == "choreo" and fen is not None and fen.winfo_exists():
                    w = self.journal_choreo
                    ligne = texte
                else:
                    w = self.zone_journal
                    ligne = "[%s] %s" % (time.strftime("%H:%M:%S"), texte)
                w.configure(state="normal")
                w.insert("end", ligne + "\n")
                w.see("end")
                w.configure(state="disabled")
        except queue.Empty:
            pass
        self.racine.after(100, self.vider_messages)

    # ---------- interface principale ----------
    def construire(self):
        r = self.racine
        cadre = ttk.Frame(r, padding=10)
        cadre.grid(sticky="nsew")

        # Mouvements
        g = ttk.LabelFrame(cadre, text="Mouvements", padding=8)
        g.grid(row=0, column=0, sticky="nsew", padx=4, pady=4)
        ttk.Button(g, text="Battre des ailes", width=18,
                   command=lambda: self.lancer_tux("--flap", "Battre des ailes")).grid(row=0, column=0, padx=3, pady=3)
        ttk.Label(g, text="Angle (°) :").grid(row=0, column=1, sticky="e")
        self.angle = tk.IntVar(value=180)
        ttk.Spinbox(g, from_=45, to=1080, increment=45, textvariable=self.angle, width=6).grid(row=0, column=2)
        ttk.Button(g, text="Tourner à gauche", width=18, command=lambda: self.tourner("left")).grid(row=1, column=0, padx=3, pady=3)
        ttk.Button(g, text="Tourner à droite", width=18, command=lambda: self.tourner("right")).grid(row=1, column=1, columnspan=2, padx=3, pady=3)

        # Yeux et bouche
        g = ttk.LabelFrame(cadre, text="Yeux et bouche", padding=8)
        g.grid(row=0, column=1, sticky="nsew", padx=4, pady=4)
        boutons = [("Ouvrir les yeux", "--eyes true", None), ("Fermer les yeux", "--eyes false", None),
                   ("Cligner", "--blink 3", ("--eyes true", 3 * 0.4 + 0.3)),
                   ("Ouvrir le bec", "--mouth true", None), ("Fermer le bec", "--mouth false", None),
                   ("Bavarder", "--talk 5", ("--mouth false", 5 * 0.2 + 0.3))]
        for i, (txt, args, suite) in enumerate(boutons):
            ttk.Button(g, text=txt, width=14, command=lambda t=txt, a=args, s=suite: self.lancer_tux(a, t, suite=s)
                       ).grid(row=i // 3, column=i % 3, padx=3, pady=3)

        # Lumière des yeux
        g = ttk.LabelFrame(cadre, text="Lumière des yeux", padding=8)
        g.grid(row=1, column=0, sticky="nsew", padx=4, pady=4)
        self.choix_oeil = ttk.Combobox(g, values=["Les deux yeux", "Œil gauche", "Œil droit"], state="readonly", width=14)
        self.choix_oeil.current(0)
        self.choix_oeil.grid(row=0, column=0, padx=3)
        self.intensite = tk.IntVar(value=200)
        self.etiq_int = ttk.Label(g, text="Intensité : 200")
        self.etiq_int.grid(row=0, column=1)
        ttk.Scale(g, from_=0, to=255, variable=self.intensite, length=200, command=self.curseur_bouge
                  ).grid(row=1, column=1, padx=3)
        ttk.Button(g, text="Allumer", width=12, command=self.allumer).grid(row=2, column=0, pady=3)
        ttk.Button(g, text="Éteindre", width=12, command=self.eteindre).grid(row=2, column=1, pady=3)

        # Animations et musique
        g = ttk.LabelFrame(cadre, text="Animations et musique", padding=8)
        g.grid(row=1, column=1, sticky="nsew", padx=4, pady=4)
        ttk.Label(g, text="Animation n°").grid(row=0, column=0)
        self.num_anim = tk.IntVar(value=1)
        ttk.Spinbox(g, from_=1, to=100, textvariable=self.num_anim, width=5).grid(row=0, column=1)
        ttk.Button(g, text="Lancer l'animation",
                   command=lambda: self.lancer_tux("--combo %d" % self.num_anim.get(), "Animation n°%d" % self.num_anim.get())
                   ).grid(row=0, column=2, padx=3, pady=3)
        ttk.Button(g, text="Danser sur une musique (MP3)...", command=self.danser).grid(row=1, column=0, columnspan=3, sticky="ew", pady=3)

        # Parole
        g = ttk.LabelFrame(cadre, text="Faire parler Tux", padding=8)
        g.grid(row=2, column=0, columnspan=2, sticky="nsew", padx=4, pady=4)
        ligne = ttk.Frame(g)
        ligne.grid(row=0, column=0, sticky="w")
        ttk.Label(ligne, text="Voix :").pack(side="left")
        self.choix_voix = ttk.Combobox(ligne, values=list(self.voix.moteurs), state="readonly", width=26)
        if self.voix.moteurs:
            noms = list(self.voix.moteurs)
            pref = self.reglages.get("voix")
            self.choix_voix.current(noms.index(pref) if pref in noms else 0)
            self.voix.choisi = self.choix_voix.get()
        self.choix_voix.bind("<<ComboboxSelected>>", self.voix_changee)
        self.choix_voix.pack(side="left", padx=(3, 12))
        ttk.Label(ligne, text="Puissance :").pack(side="left")
        self.puissance = tk.DoubleVar(value=self.reglages.get("puissance", 3.0))
        ttk.Spinbox(ligne, from_=1, to=6, increment=0.5, textvariable=self.puissance, width=4).pack(side="left", padx=(3, 12))
        ttk.Label(ligne, text="Vitesse :").pack(side="left")
        self.debit = tk.DoubleVar(value=self.reglages.get("vitesse", 0.85))
        self.voix.debit = self.debit.get()
        ttk.Spinbox(ligne, from_=0.5, to=1.3, increment=0.05, textvariable=self.debit, width=5,
                    command=self.vitesse_changee).pack(side="left", padx=(3, 12))
        ttk.Label(ligne, text="Silence avant (s) :").pack(side="left")
        self.silence = tk.DoubleVar(value=0.5)
        ttk.Spinbox(ligne, from_=0, to=5, increment=0.5, textvariable=self.silence, width=4).pack(side="left", padx=(3, 12))
        self.bec_parle = tk.BooleanVar(value=True)
        ttk.Checkbutton(ligne, text="Bouger le bec en parlant", variable=self.bec_parle).pack(side="left")
        self.texte = ttk.Entry(g, width=95)
        self.texte.insert(0, "Bonjour, je suis Tux et je suis de retour !")
        self.texte.grid(row=1, column=0, sticky="ew", pady=6)
        self.texte.bind("<Return>", lambda e: self.parler())
        ttk.Button(g, text="Parler en français", command=self.parler).grid(row=2, column=0, sticky="w")

        # Son
        g = ttk.LabelFrame(cadre, text="Sortie son (le poisson)", padding=8)
        g.grid(row=3, column=0, columnspan=2, sticky="nsew", padx=4, pady=4)
        self.choix_sortie = ttk.Combobox(g, state="readonly", width=70)
        self.choix_sortie.grid(row=0, column=0, columnspan=2, sticky="w")
        self.choix_sortie.bind("<<ComboboxSelected>>", self.sortie_changee)
        ttk.Button(g, text="Actualiser", command=self.remplir_sorties).grid(row=0, column=2, padx=6)
        ttk.Button(g, text="Tester le son", command=self.tester_son).grid(row=0, column=3)
        self.eveil = tk.BooleanVar(value=True)
        ttk.Checkbutton(g, text="Garder le son de Tux éveillé", variable=self.eveil,
                        command=lambda: self.son.garder_eveille(self.eveil.get())).grid(row=1, column=0, sticky="w", pady=4)
        self.defaut = tk.BooleanVar(value=True)
        ttk.Checkbutton(g, text="Tux = sortie son par défaut (pour la danse et le studio)", variable=self.defaut,
                        command=lambda: self.son.tux_par_defaut(self.defaut.get())).grid(row=1, column=1, columnspan=3, sticky="w")

        # Connexion + statut
        bas = ttk.Frame(cadre)
        bas.grid(row=4, column=0, columnspan=2, sticky="ew", pady=4)
        ttk.Button(bas, text="Vérifier la connexion",
                   command=lambda: self.lancer_tux("--list", "Vérification de la connexion", montrer=True)).pack(side="left", padx=4)
        ttk.Button(bas, text="Chorégraphies...", command=self.ouvrir_choreo).pack(side="left", padx=4)
        ttk.Button(bas, text="Studio d'Attitunes", command=self.ouvrir_studio).pack(side="left", padx=4)
        ttk.Button(bas, text="Attitune Studio", command=lambda: self.ouvrir_studio("lancer-attitune-studio.sh")
                   ).pack(side="left", padx=4)
        self.statut = ttk.Label(bas, text="Prêt", font=("DejaVu Sans", 11, "bold"))
        self.statut.pack(side="left", padx=20)

        self.zone_journal = tk.Text(cadre, height=9, width=100, font=("DejaVu Sans Mono", 10), state="disabled")
        self.zone_journal.grid(row=5, column=0, columnspan=2, sticky="ew", pady=4)
        self.remplir_sorties()

    # ---------- sortie son ----------
    def remplir_sorties(self):
        self.son.rafraichir()
        noms = [s[0] for s in self.son.sorties]
        self.choix_sortie["values"] = noms
        pref = self.reglages.get("sortie")
        ids = [s[1] for s in self.son.sorties]
        choisi = pref if pref in ids else self.son.sortie_tux_probable()
        if choisi in ids:
            self.choix_sortie.current(ids.index(choisi))
            self.son.sortie = choisi
        elif noms:
            self.choix_sortie.current(0)
            self.son.sortie = ids[0]

    def sortie_changee(self, _=None):
        i = self.choix_sortie.current()
        if i < 0:
            return
        self.son.sortie = self.son.sorties[i][1]
        self.reglages["sortie"] = self.son.sortie
        ecrire_reglages(self.reglages)
        self.son.garder_eveille(self.eveil.get())
        if self.defaut.get():
            self.son.tux_par_defaut(True)
        self.journal("Sortie son : " + self.son.sorties[i][0])

    def vitesse_changee(self, _=None):
        try:
            v = min(1.3, max(0.5, float(self.debit.get())))
        except (tk.TclError, ValueError):
            return
        self.voix.debit = v
        self.reglages["vitesse"] = v
        ecrire_reglages(self.reglages)

    def voix_changee(self, _=None):
        self.voix.choisi = self.choix_voix.get()
        self.reglages["voix"] = self.voix.choisi
        ecrire_reglages(self.reglages)

    def tester_son(self):
        f = os.path.join(TEMP, "test.wav")
        taux = 16000
        ech = array.array("h", (int(12000 * math.sin(2 * math.pi * 660 * i / taux)) for i in range(int(taux * 0.6))))
        with wave.open(f, "wb") as w:
            w.setnchannels(1); w.setsampwidth(2); w.setframerate(taux); w.writeframes(ech.tobytes())
        try:
            self.son.jouer(f)
            self.journal("Bip envoyé vers : " + (self.choix_sortie.get() or "sortie par défaut"))
        except Exception as e:
            self.journal("ERREUR de lecture du son : %s" % e)

    # ---------- commandes ScayTux (un programme Java par clic) ----------
    def pret_pour_java(self):
        if not self.java:
            self.journal("ERREUR : Java est introuvable. Lancez installer-linux.sh une fois.")
            return False
        if not os.path.exists(JAR):
            self.journal("ERREUR : ScayTux.jar est introuvable (%s)." % JAR)
            self.journal("Lancez installer-linux.sh une fois pour le construire.")
            return False
        return True

    def lancer_tux(self, arguments, description, montrer=False, suite=None):
        if self.serveur_actif():
            # pendant une chorégraphie, la connexion permanente sert aussi aux boutons
            self.envoyer_serveur(arguments)
            self.journal(description + " (connexion permanente)")
            return
        if self.processus and self.processus.poll() is None:
            self.journal("Tux est encore occupé, patientez un instant...")
            return
        if not self.pret_pour_java():
            return
        self.journal(description + "...")
        self.statut.configure(text="Tux travaille...")
        try:
            self.processus = subprocess.Popen([self.java, "-jar", JAR] + arguments.split(), cwd=DOSSIER,
                                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        except Exception as e:
            self.journal("ERREUR au lancement : %s" % e)
            self.statut.configure(text="Prêt")
            return

        proc = self.processus

        def attendre():
            sortie = proc.communicate()[0] or ""
            lignes = [l.strip() for l in sortie.splitlines() if l.strip()]
            erreurs = [l for l in lignes if re.search("ERROR|Exception|failure|failed|Permission|not found", l)]
            if erreurs:
                self.journal(description + " : PROBLÈME")
                for l in erreurs[:6]:
                    self.journal("   " + l)
                self.journal("   -> Tux est-il allumé ? Les yeux du poisson sont-ils fixes ?")
                self.journal("   -> Sinon, lancez diagnostic-tux.sh dans un terminal.")
            else:
                if montrer:
                    for l in lignes:
                        self.journal("   " + l)
                self.journal(description + " : terminé.")
            self.racine.after(0, lambda: self.statut.configure(text="Prêt"))
            if suite:
                args_suite, delai = suite
                self.racine.after(int(max(0.3, delai) * 1000),
                                  lambda: self.lancer_tux(args_suite, "(remise en place)"))

        threading.Thread(target=attendre, daemon=True).start()

    def tourner(self, sens):
        try:
            deg = int(self.angle.get())
        except (tk.TclError, ValueError):
            deg = 180
        val = max(1, round(deg * VALEUR_PAR_DEGRE))
        self.lancer_tux("--spin %s --val %d" % (sens, val),
                        "Tourner à %s de %d°" % ("gauche" if sens == "left" else "droite", deg))

    def numero_oeil(self):
        return {1: 1, 2: 2}.get(self.choix_oeil.current(), 3)

    def curseur_bouge(self, _=None):
        v = int(float(self.intensite.get()))
        self.etiq_int.configure(text="Intensité : %d" % v)
        if self.oeil_allume:
            if self.id_lum:
                self.racine.after_cancel(self.id_lum)
            self.id_lum = self.racine.after(350, self.appliquer_intensite)

    def appliquer_intensite(self):
        self.id_lum = None
        if self.processus and self.processus.poll() is None and not self.serveur_actif():
            self.id_lum = self.racine.after(300, self.appliquer_intensite)   # Tux occupé : on réessaie
            return
        if self.oeil_allume:
            v = int(float(self.intensite.get()))
            self.lancer_tux("--led %d --intensity %d" % (self.oeil_allume, v), "Intensité des yeux : %d" % v)

    def allumer(self):
        self.oeil_allume = self.numero_oeil()
        self.lancer_tux("--led %d --intensity %d" % (self.oeil_allume, int(float(self.intensite.get()))), "Allumer les yeux")

    def eteindre(self):
        self.oeil_allume = 0
        self.lancer_tux("--led %d --intensity 0" % self.numero_oeil(), "Éteindre les yeux")

    def danser(self):
        f = filedialog.askopenfilename(title="Choisissez une musique pour Tux",
                                       filetypes=[("Musique MP3", "*.mp3 *.MP3"), ("Tous les fichiers", "*")],
                                       initialdir=os.path.join(DOSSIER, "assets", "audio"))
        if f:
            self.lancer_tux_fichier("--play", f, "Danse sur " + os.path.basename(f))

    def lancer_tux_fichier(self, option, fichier, description):
        # comme lancer_tux, mais le nom du fichier peut contenir des espaces
        if (self.processus and self.processus.poll() is None) or not self.pret_pour_java():
            return
        self.journal(description + "...")
        try:
            self.processus = subprocess.Popen([self.java, "-jar", JAR, option, fichier], cwd=DOSSIER,
                                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except Exception as e:
            self.journal("ERREUR au lancement : %s" % e)

    # ---------- parole ----------
    def parler(self):
        self.vitesse_changee()
        t = self.texte.get().strip()
        if not t:
            return
        if not self.voix.disponible():
            self.journal("ERREUR : aucune voix française installée (lancez installer-linux.sh).")
            return
        self.journal("Préparation de la voix...")
        puissance, silence, bec = float(self.puissance.get()), float(self.silence.get()), self.bec_parle.get()
        self.reglages["puissance"] = puissance
        ecrire_reglages(self.reglages)

        def travail():
            f = os.path.join(TEMP, "voix.wav")
            try:
                self.voix.fabriquer(t, f, silence, puissance)
            except Exception as e:
                self.journal("ERREUR de synthèse vocale : %s" % e)
                return
            try:
                if self.lecteur_voix and self.lecteur_voix.poll() is None:
                    self.lecteur_voix.terminate()
                self.lecteur_voix = self.son.jouer(f)
                self.journal("Tux dit : " + t)
            except Exception as e:
                self.journal("ERREUR de lecture du son : %s" % e)
                return
            if bec:
                nb = max(2, len(t.split()))
                self.racine.after(int(silence * 1000), lambda: self.lancer_tux(
                    "--talk %d" % nb, "Mouvement du bec", suite=("--mouth false", nb * 0.2 + 0.3)))

        threading.Thread(target=travail, daemon=True).start()

    # ---------- connexion permanente (ServeurTux) ----------
    def serveur_actif(self):
        return self.serveur is not None and self.serveur.poll() is None and self.serveur_pret.is_set()

    def demarrer_serveur(self):
        with self.verrou_serveur:
            return self._demarrer_serveur()

    def _demarrer_serveur(self):
        if self.serveur_actif():
            return True
        if not self.pret_pour_java():
            return False
        self.serveur_pret.clear()
        try:
            self.serveur = subprocess.Popen([self.java, "-cp", JAR, "com.kowalski7cc.jtuxdriver.cli.ServeurTux"],
                                            cwd=DOSSIER, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                            stderr=subprocess.STDOUT, text=True, bufsize=1)
        except Exception as e:
            self.journal("ServeurTux : %s" % e, "choreo")
            self.serveur = None
            return False

        srv = self.serveur

        def lire():
            for ligne in srv.stdout:
                ligne = ligne.strip()
                if ligne == "PRET":
                    self.serveur_pret.set()
                elif ligne.startswith("ERREUR"):
                    self.journal(ligne, "choreo")
            self.serveur_pret.clear()

        threading.Thread(target=lire, daemon=True).start()
        self.serveur_pret.wait(8)      # le temps de se connecter au poisson
        return self.serveur_actif()

    def arreter_serveur(self):
        srv, self.serveur = self.serveur, None
        self.serveur_pret.clear()
        if not srv:
            return
        try:
            srv.stdin.write("quit\n"); srv.stdin.flush()
            srv.wait(2)
        except Exception:
            try:
                srv.kill()
            except Exception:
                pass

    def envoyer_serveur(self, arguments):
        try:
            self.serveur.stdin.write(arguments + "\n")
            self.serveur.stdin.flush()
            return True
        except Exception:
            return False

    def envoyer_tux(self, arguments):
        if self.serveur_actif() and self.envoyer_serveur(arguments):
            return
        if self.pret_pour_java():      # mode lent : un programme Java par ordre
            try:
                self.lecteurs.append(subprocess.Popen([self.java, "-jar", JAR] + arguments.split(), cwd=DOSSIER,
                                                      stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
            except Exception as e:
                self.journal("Erreur au lancement : %s" % e, "choreo")

    # ============================================================
    #  Fenêtre des chorégraphies
    # ============================================================
    EXEMPLE = """# Chorégraphie de Noël pour Tux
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
"""
    AIDE = """ACTIONS POSSIBLES (temps en secondes, ex. 2.5) :
  musique  chanson.mp3       joue une musique
  dire     Bonjour !         Tux parle
  ailes                      bat des ailes
  tourner  gauche 180        tourne (degrés)
  yeux     ouvrir | fermer | cligner 3
  bec      ouvrir | fermer | bavarder 4
  lumiere  gauche|droit|deux 200
                             (0 = éteint, 255 = max)
  animation 12               animation ScayTux n°12
  son      wavs/bruit.wav    son en plus
  fin                        arrête la musique"""

    def ouvrir_choreo(self):
        if getattr(self, "fen_choreo", None) and self.fen_choreo.winfo_exists():
            self.fen_choreo.lift()
            return
        f = self.fen_choreo = tk.Toplevel(self.racine)
        f.title("Tux Droid - Chorégraphies")
        self.dossier_choreo = os.path.join(DOSSIER, "choregraphies")
        if not os.path.isdir(self.dossier_choreo):
            self.dossier_choreo = DOSSIER
        self.fichier_choreo = None
        self.evenements, self.index_evt, self.debut, self.id_choreo = [], 0, 0.0, None

        self.editeur = tk.Text(f, width=62, height=22, font=("DejaVu Sans Mono", 11), wrap="none", undo=True)
        self.editeur.grid(row=0, column=0, rowspan=6, padx=8, pady=8, sticky="nsew")
        self.editeur.insert("1.0", self.EXEMPLE)
        cote = ttk.Frame(f)
        cote.grid(row=0, column=1, sticky="n", padx=8, pady=8)
        ttk.Label(cote, text=self.AIDE, font=("DejaVu Sans Mono", 9), justify="left").pack(anchor="w")
        self.etiq_temps = ttk.Label(cote, text="Arrêté", font=("DejaVu Sans", 16, "bold"))
        self.etiq_temps.pack(anchor="w", pady=10)
        l = ttk.Frame(cote); l.pack(anchor="w")
        ttk.Label(l, text="Avance des mouvements (s) :").pack(side="left")
        self.avance = tk.DoubleVar(value=0.2)
        ttk.Spinbox(l, from_=0, to=3, increment=0.1, textvariable=self.avance, width=5).pack(side="left", padx=4)
        self.came = tk.BooleanVar(value=True)
        ttk.Checkbutton(cote, text="Rotations en quarts de tour (came)", variable=self.came).pack(anchor="w", pady=4)
        l = ttk.Frame(cote); l.pack(anchor="w", pady=4)
        ttk.Button(l, text="Ouvrir...", command=self.choreo_ouvrir).pack(side="left", padx=2)
        ttk.Button(l, text="Enregistrer...", command=self.choreo_enregistrer).pack(side="left", padx=2)

        boutons = ttk.Frame(f)
        boutons.grid(row=6, column=0, columnspan=2, sticky="w", padx=8)
        ttk.Button(boutons, text="▶  Jouer", command=self.choreo_jouer).pack(side="left", padx=2)
        ttk.Button(boutons, text="■  Arrêter", command=lambda: (self.choreo_arreter(), self.journal("Arrêté.", "choreo"))
                   ).pack(side="left", padx=2)
        ttk.Button(boutons, text="Insérer une musique...", command=self.choreo_musique).pack(side="left", padx=2)
        ttk.Button(boutons, text="Importer une Attitune (.att)...", command=self.choreo_importer).pack(side="left", padx=2)
        ttk.Button(boutons, text="Fabriquer les voix pour le studio", command=self.choreo_voix_studio).pack(side="left", padx=2)

        self.journal_choreo = tk.Text(f, height=9, width=110, font=("DejaVu Sans Mono", 10), state="disabled")
        self.journal_choreo.grid(row=7, column=0, columnspan=2, padx=8, pady=8, sticky="ew")
        f.protocol("WM_DELETE_WINDOW", lambda: (self.choreo_arreter(), self.arreter_serveur(), f.destroy()))

    def vider_journal_choreo(self):
        self.journal_choreo.configure(state="normal")
        self.journal_choreo.delete("1.0", "end")
        self.journal_choreo.configure(state="disabled")

    def choreo_titre(self, chemin):
        self.fichier_choreo = chemin
        self.dossier_choreo = os.path.dirname(chemin)
        self.fen_choreo.title("Tux Droid - Chorégraphies - " + os.path.basename(chemin))

    def choreo_ouvrir(self):
        f = filedialog.askopenfilename(parent=self.fen_choreo, initialdir=self.dossier_choreo,
                                       filetypes=[("Chorégraphie ou Attitune", "*.txt *.att *.ATT"),
                                                  ("Chorégraphie Tux", "*.txt"), ("Attitune", "*.att *.ATT"),
                                                  ("Tous les fichiers", "*")])
        if f and f.lower().endswith(".att"):
            self.choreo_importer(f)
        elif f:
            with open(f, encoding="utf-8-sig", errors="replace") as h:
                contenu = h.read().replace("\r\n", "\n")
            self.editeur.delete("1.0", "end")
            self.editeur.insert("1.0", contenu)
            self.choreo_titre(f)

    def choreo_enregistrer(self):
        f = filedialog.asksaveasfilename(parent=self.fen_choreo, initialdir=self.dossier_choreo,
                                         initialfile=os.path.basename(self.fichier_choreo or "choregraphie.txt"),
                                         defaultextension=".txt", filetypes=[("Chorégraphie Tux", "*.txt")])
        if f:
            with open(f, "w", encoding="utf-8") as h:
                h.write(self.editeur.get("1.0", "end-1c"))
            self.choreo_titre(f)

    def choreo_musique(self):
        f = filedialog.askopenfilename(parent=self.fen_choreo, title="Choisissez la musique de la chorégraphie",
                                       filetypes=[("Musique", "*.mp3 *.wav *.ogg *.flac *.MP3 *.WAV")])
        if not f:
            return
        lignes = self.editeur.get("1.0", "end-1c").split("\n")
        i = 0
        while i < len(lignes) and lignes[i].strip().startswith("#"):
            i += 1
        lignes.insert(i, "0     musique   " + f)
        self.editeur.delete("1.0", "end")
        self.editeur.insert("1.0", "\n".join(lignes))

    def choreo_importer(self, f=None):
        if not f:
            f = filedialog.askopenfilename(parent=self.fen_choreo, title="Choisissez une Attitune",
                                           filetypes=[("Attitune (Kysoh ou Attitune Studio)", "*.att *.ATT")])
        if not f:
            return
        self.vider_journal_choreo()
        self.journal("Import de " + os.path.basename(f) + "...", "choreo")
        self.fen_choreo.configure(cursor="watch")

        # l'import se fait à côté : la fenêtre ne se bloque plus pendant ce temps
        def travail():
            try:
                txt = importer_attitune(f, os.path.join(DOSSIER, "attitunes"))
                with open(txt, encoding="utf-8") as h:
                    contenu = h.read()
            except Exception as e:
                self.journal("Erreur à l'import : %s" % e, "choreo")
                self.racine.after(0, lambda: self.fen_choreo.configure(cursor=""))
                return

            def afficher():
                self.fen_choreo.configure(cursor="")
                self.editeur.delete("1.0", "end")
                self.editeur.insert("1.0", contenu)
                self.choreo_titre(txt)
                self.journal("Attitune importée et enregistrée dans : " + txt, "choreo")

            self.racine.after(0, afficher)

        threading.Thread(target=travail, daemon=True).start()

    def choreo_jouer(self):
        self.vitesse_changee()
        self.choreo_arreter()
        self.vider_journal_choreo()
        if not self.pret_pour_java():
            self.journal("ERREUR : Java ou ScayTux.jar introuvable.", "choreo")
            return
        texte = self.editeur.get("1.0", "end-1c")
        puissance, avance = float(self.puissance.get()), float(self.avance.get())
        self.fen_choreo.configure(cursor="watch")

        def preparer():
            evts = analyser_choreo(texte, self.dossier_choreo, self.voix, puissance, avance,
                                   lambda m: self.journal(m, "choreo"))
            if not evts:
                self.journal("Rien à jouer.", "choreo")
                self.racine.after(0, lambda: self.fen_choreo.configure(cursor=""))
                return
            if self.demarrer_serveur():
                self.journal("Connexion permanente avec Tux établie : les mouvements partent sans délai.", "choreo")
            else:
                self.journal("Connexion permanente indisponible (ScayTux recompilé avec ServeurTux.java ?) : mode lent.", "choreo")
                self.journal("Dans ce mode, réglez « Avance des mouvements » vers 0,6 s.", "choreo")
            self.journal("%d actions prêtes. C'est parti !" % len(evts), "choreo")

            def partir():
                self.fen_choreo.configure(cursor="")
                self.evenements, self.index_evt = evts, 0
                self.debut = time.monotonic()
                self.choreo_tic()

            self.racine.after(0, partir)

        threading.Thread(target=preparer, daemon=True).start()

    def choreo_tic(self):
        s = time.monotonic() - self.debut
        self.etiq_temps.configure(text="Lecture : %.1f s" % s)
        while self.index_evt < len(self.evenements) and self.evenements[self.index_evt]["declenche"] <= s:
            e = self.evenements[self.index_evt]
            self.index_evt += 1
            try:
                if e["type"] == "tux":
                    if e.get("args_serveur") and self.came.get() and self.serveur_actif():
                        self.envoyer_tux(e["args_serveur"])
                    else:
                        self.envoyer_tux(e["args"])
                elif e["type"] in ("voix", "son"):
                    self.lecteurs.append(self.son.jouer(e["fichier"]))
                elif e["type"] == "musique":
                    if self.musique and self.musique.poll() is None:
                        self.musique.terminate()
                    self.musique = self.son.jouer(e["fichier"])
                elif e["type"] == "fin":
                    if self.musique and self.musique.poll() is None:
                        self.musique.terminate()
            except Exception as ex:
                self.journal("Erreur %s : %s" % (e["type"], ex), "choreo")
            self.journal("%6.1f s  %s" % (s, e["texte"]), "choreo")
        if self.index_evt >= len(self.evenements):
            en_cours = (self.musique and self.musique.poll() is None) or any(
                p.poll() is None for p in self.lecteurs if p.args and p.args[0] != self.java)
            if not en_cours and s > self.evenements[-1]["temps"] + 3:
                self.id_choreo = None
                self.etiq_temps.configure(text="Terminé")
                self.journal("Chorégraphie terminée.", "choreo")
                return
        self.id_choreo = self.racine.after(40, self.choreo_tic)

    def choreo_arreter(self):
        if getattr(self, "id_choreo", None):
            self.racine.after_cancel(self.id_choreo)
            self.id_choreo = None
        for p in self.lecteurs + ([self.musique] if self.musique else []):
            try:
                if p.poll() is None:
                    p.terminate()
            except Exception:
                pass
        self.lecteurs, self.musique = [], None
        if getattr(self, "etiq_temps", None):
            self.etiq_temps.configure(text="Arrêté")

    # ---------- voix renforcées pour le studio HTML ----------
    def choreo_voix_studio(self):
        if not self.voix.disponible():
            self.journal("ERREUR : aucune voix française installée.", "choreo"); return
        if not self.fichier_choreo:
            self.journal("Ouvrez d'abord la chorégraphie avec « Ouvrir… » (ou enregistrez-la avec « Enregistrer… »),", "choreo")
            self.journal("pour que les voix soient rangées à côté d'elle.", "choreo")
            return
        dossier = self.dossier_choreo
        nom_base = os.path.splitext(os.path.basename(self.fichier_choreo))[0]
        texte = self.editeur.get("1.0", "end-1c")
        puissance = float(self.puissance.get())

        def travail():
            dossier_voix = os.path.join(dossier, "voix")
            os.makedirs(dossier_voix, exist_ok=True)
            sortie, fichiers, nb = [], {}, 0
            try:
                for ligne in texte.split("\n"):
                    l = ligne.strip()
                    m = l.split(None, 2)
                    if l and not l.startswith("#") and len(m) >= 3:
                        action = m[1].lower()
                        if action == "dire":
                            nom = slug_voix(m[2]) + ".wav"
                            f = os.path.join(dossier_voix, nom)
                            self.voix.fabriquer(m[2], f, 0.2, puissance)
                            fichiers["voix/" + nom] = f
                            nb += 1
                        elif action in ("musique", "son"):
                            complet = chemin_son(m[2], dossier)
                            if os.path.exists(complet):
                                brut = m[2].strip().strip('"')
                                if os.path.isabs(brut) or re.match(r"^[A-Za-z]:[\\/]", brut):
                                    nom_zip = os.path.basename(complet)
                                    ligne = m[0] + "  " + m[1] + "  " + nom_zip
                                else:
                                    nom_zip = brut.replace("\\", "/")
                                fichiers[nom_zip] = complet
                            else:
                                self.journal("Son introuvable, non inclus : " + complet, "choreo")
                    sortie.append(ligne)
                zip_ = os.path.join(dossier, nom_base + "-avec-voix.zip")
                with zipfile.ZipFile(zip_, "w", zipfile.ZIP_DEFLATED) as z:
                    z.writestr(nom_base + ".txt", "\ufeff" + "\r\n".join(sortie) + "\r\n")
                    for k, f in fichiers.items():
                        z.write(f, k)
                self.journal("%d voix fabriquée(s) dans : %s" % (nb, dossier_voix), "choreo")
                self.journal("Projet pour le studio : " + zip_, "choreo")
                self.journal("Dans le studio : « Ouvrir… » puis choisissez ce fichier .zip.", "choreo")
            except Exception as e:
                self.journal("ERREUR : %s" % e, "choreo")

        threading.Thread(target=travail, daemon=True).start()

    # ---------- studio ----------
    def ouvrir_studio(self, script="lancer-studio.sh"):
        lanceur = os.path.join(ICI, script)
        try:
            subprocess.Popen(["bash", lanceur], cwd=DOSSIER)
            self.journal("Ouverture du studio...")
        except Exception as e:
            self.journal("Studio : %s" % e)

    # ---------- mouvements envoyés par Attitune Studio ----------
    # Le studio envoie une action au format des chorégraphies (type + paramètre),
    # par exemple « tourner » + « gauche 90 ». On la traduit comme une ligne de
    # chorégraphie (avec la réouverture des yeux, la fermeture du bec, etc.)
    # et on l'envoie à Tux par la connexion permanente.
    def action_studio(self, type_, param):
        if not self.pret_pour_java():
            return False
        if not self.serveur_actif() and not self.demarrer_serveur():
            self.journal("Studio : connexion permanente impossible, Tux est-il allumé ?")
        evts = analyser_choreo("0 %s %s" % (type_, param), DOSSIER, None, 3.0, 0.0, lambda m: None)
        for e in evts:
            if e["type"] != "tux":
                continue
            args = e["args_serveur"] if e.get("args_serveur") and self.serveur_actif() else e["args"]
            if e["temps"] <= 0.01:
                self.envoyer_tux(args)
            else:
                threading.Timer(e["temps"], self.envoyer_tux, [args]).start()
        return True

    # ---------- service de voix pour le studio HTML ----------
    # Tant que la télécommande est ouverte, le studio peut lui demander une phrase :
    #   http://localhost:8765/voix?texte=...   ->  fichier WAV de la voix renforcée
    def demarrer_service_voix(self):
        appli = self

        class Gestion(BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def entetes(self, code, type_=None, longueur=0):
                self.send_response(code)
                self.send_header("Access-Control-Allow-Origin", "*")
                self.send_header("Access-Control-Allow-Methods", "GET, OPTIONS")
                self.send_header("Access-Control-Allow-Private-Network", "true")
                if type_:
                    self.send_header("Content-Type", type_)
                self.send_header("Content-Length", str(longueur))
                self.end_headers()

            def do_OPTIONS(self):
                self.entetes(204)

            def do_GET(self):
                u = urllib.parse.urlparse(self.path)
                if u.path == "/ping":
                    self.entetes(200, "text/plain", 2); self.wfile.write(b"ok"); return
                if u.path == "/connecter":
                    ok = appli.pret_pour_java() and appli.demarrer_serveur()
                    rep = b"ok" if ok else b"non"
                    self.entetes(200, "text/plain", len(rep)); self.wfile.write(rep); return
                if u.path == "/action":
                    q = urllib.parse.parse_qs(u.query)
                    type_ = q.get("type", [""])[0].strip().lower()
                    param = q.get("param", [""])[0].strip()
                    if type_ in ("ailes", "tourner", "yeux", "bec", "lumiere", "lumière", "animation", "dire"):
                        ok = appli.action_studio(type_, param)
                        rep = b"ok" if ok else b"non"
                        self.entetes(200, "text/plain", len(rep)); self.wfile.write(rep); return
                if u.path == "/voix" and appli.voix.disponible():
                    texte = urllib.parse.parse_qs(u.query).get("texte", [""])[0]
                    if texte:
                        f = os.path.join(TEMP, "studio_" + slug_voix(texte) + ".wav")
                        try:
                            appli.voix.fabriquer(texte, f, 0.2, float(appli.reglages.get("puissance", 3.0)))
                            with open(f, "rb") as h:
                                donnees = h.read()
                            self.entetes(200, "audio/wav", len(donnees)); self.wfile.write(donnees)
                            appli.journal("Voix envoyée au studio : " + texte)
                        except Exception:
                            self.entetes(500)
                        return
                self.entetes(404)

        for hote in ("127.0.0.1",):
            try:
                self.http = ThreadingHTTPServer((hote, 8765), Gestion)
                threading.Thread(target=self.http.serve_forever, daemon=True).start()
                self.journal("Service de voix pour le studio actif.")
                return
            except OSError as e:
                self.journal("Service de voix pour le studio indisponible : %s" % e)

    # ---------- démarrage / fermeture ----------
    def demarrage(self):
        self.journal("Bienvenue ! Allumez Tux et attendez que les yeux du poisson soient fixes.")
        self.journal(("Java trouvé : " + self.java) if self.java else "ATTENTION : Java introuvable.")
        self.journal("ScayTux trouvé." if os.path.exists(JAR)
                     else "ATTENTION : target/ScayTux.jar introuvable. Lancez installer-linux.sh une fois.")
        self.journal(("Voix française : " + self.voix.choisi) if self.voix.choisi
                     else "ATTENTION : aucune voix française (lancez installer-linux.sh).")
        if self.son.sortie:
            self.journal("Sortie son : " + self.choix_sortie.get())
        else:
            self.journal("ATTENTION : sortie son du poisson introuvable. Branchez-le puis « Actualiser ».")
        if self.defaut.get():
            self.son.tux_par_defaut(True)
        if self.eveil.get():
            self.son.garder_eveille(True)
        self.demarrer_service_voix()

    def fermer(self):
        try:
            self.choreo_arreter()
        except Exception:
            pass
        self.arreter_serveur()
        self.son.arreter_eveil()
        self.son.tux_par_defaut(False)
        if self.http:
            threading.Thread(target=self.http.shutdown, daemon=True).start()
        self.racine.destroy()

    def lancer(self):
        self.racine.mainloop()


if __name__ == "__main__":
    Telecommande().lancer()
