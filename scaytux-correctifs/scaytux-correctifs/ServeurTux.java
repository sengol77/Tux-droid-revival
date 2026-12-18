package com.kowalski7cc.jtuxdriver.cli;

import com.kowalski7cc.jtuxdriver.TuxCombos;
import com.kowalski7cc.jtuxdriver.TuxDroid;
import com.kowalski7cc.jtuxdriver.core.HidTransport;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

/**
 * Ajout pour la telecommande Tux-Commande (projet Tux-droid-revival).
 *
 * Garde UNE SEULE connexion ouverte avec le poisson et lit les ordres
 * sur l'entree standard, une ligne par ordre, avec la meme syntaxe que
 * la ligne de commande de ScayTux :
 *
 *   --flap
 *   --eyes true|false        --blink 3
 *   --mouth true|false       --talk 4
 *   --spin left|right --val 50      (rotation a la duree)
 *   --quarts left|right --n 2       (rotation en quarts de tour, comptes par la came)
 *   --led 3 --intensity 255
 *   --combo 12
 *   quit
 *
 * Chaque famille de mouvements (ailes, rotation, yeux, bec, lumieres,
 * animations) a sa propre file d'attente : des mouvements differents
 * peuvent donc se faire en meme temps, sans retard.
 *
 * Lancement : java -cp ScayTux.jar com.kowalski7cc.jtuxdriver.cli.ServeurTux
 */
public class ServeurTux {

    private static final Map<String, ExecutorService> files = new HashMap<>();

    private static ExecutorService file(String nom) {
        return files.computeIfAbsent(nom, n -> Executors.newSingleThreadExecutor(r -> {
            Thread t = new Thread(r, "Tux-" + n);
            t.setDaemon(true);
            return t;
        }));
    }

    public static void main(String[] args) {
        TuxDroid tux = new TuxDroid(new HidTransport());
        try {
            tux.open();
            System.out.println("PRET");
            System.out.flush();

            BufferedReader entree = new BufferedReader(new InputStreamReader(System.in, StandardCharsets.UTF_8));
            String ligne;
            while ((ligne = entree.readLine()) != null) {
                ligne = ligne.trim();
                if (ligne.isEmpty()) continue;
                if (ligne.equalsIgnoreCase("quit")) break;
                try {
                    executer(tux, ligne);
                } catch (Exception e) {
                    System.out.println("ERREUR " + ligne + " : " + e.getMessage());
                    System.out.flush();
                }
            }
        } catch (Exception e) {
            System.out.println("ERREUR connexion : " + e.getMessage());
            System.out.flush();
        } finally {
            for (ExecutorService f : files.values()) {
                f.shutdown();
                try { f.awaitTermination(3, TimeUnit.SECONDS); } catch (InterruptedException ignore) { }
            }
            try { tux.close(); } catch (Exception ignore) { }
            System.exit(0);
        }
    }

    private static void executer(TuxDroid tux, String ligne) {
        String[] m = ligne.split("\\s+");
        Map<String, String> o = new HashMap<>();
        for (int i = 0; i < m.length; i++) {
            if (m[i].startsWith("--")) {
                String cle = m[i].substring(2).toLowerCase();
                String val = (i + 1 < m.length && !m[i + 1].startsWith("--")) ? m[i + 1] : "";
                o.put(cle, val);
            }
        }

        if (o.containsKey("flap")) {
            file("ailes").submit(() -> { try { tux.flapWings(); } catch (Exception e) { erreur(ligne, e); } });
        }
        if (o.containsKey("eyes")) {
            boolean v = vrai(o.get("eyes"));
            file("yeux").submit(() -> { try { tux.setEyes(v); } catch (Exception e) { erreur(ligne, e); } });
        }
        if (o.containsKey("blink")) {
            int n = entier(o.get("blink"), 3);
            file("yeux").submit(() -> { try { tux.blinkEyes(n); } catch (Exception e) { erreur(ligne, e); } });
        }
        if (o.containsKey("mouth")) {
            boolean v = vrai(o.get("mouth"));
            file("bec").submit(() -> { try { tux.setMouth(v); } catch (Exception e) { erreur(ligne, e); } });
        }
        if (o.containsKey("talk")) {
            int n = entier(o.get("talk"), 4);
            file("bec").submit(() -> { try { tux.moveMouth(n); } catch (Exception e) { erreur(ligne, e); } });
        }
        if (o.containsKey("spin")) {
            boolean gauche = !"right".equalsIgnoreCase(o.get("spin"));
            int duree = entier(o.get("val"), 20);
            file("rotation").submit(() -> {
                try {
                    if (gauche) tux.spinLeft(duree); else tux.spinRight(duree);
                } catch (Exception e) { erreur(ligne, e); }
            });
        }
        if (o.containsKey("quarts")) {
            // rotation comptee par la came : le firmware s'arrete tout seul
            // apres N quarts de tour (2 = demi-tour, 4 = tour complet)
            boolean gauche = !"right".equalsIgnoreCase(o.get("quarts"));
            int n = Math.max(1, Math.min(40, entier(o.get("n"), 2)));
            file("rotation").submit(() -> {
                try {
                    if (gauche) tux.spinLeftQuarts(n); else tux.spinRightQuarts(n);
                    // laisse le temps a la rotation de se terminer avant la suivante
                    Thread.sleep(n * 450L);
                } catch (Exception e) { erreur(ligne, e); }
            });
        }
        if (o.containsKey("led")) {
            int couleur = entier(o.get("led"), 3);
            int intensite = entier(o.get("intensity"), 255);
            file("lumiere").submit(() -> { try { tux.setLed(couleur, intensite); } catch (Exception e) { erreur(ligne, e); } });
        }
        if (o.containsKey("combo")) {
            int n = entier(o.get("combo"), 1);
            file("animation").submit(() -> { try { new TuxCombos(tux).runCombo(n); } catch (Exception e) { erreur(ligne, e); } });
        }
    }

    private static boolean vrai(String s) {
        return s != null && (s.equalsIgnoreCase("true") || s.equalsIgnoreCase("on")
                || s.equalsIgnoreCase("open") || s.equals("1"));
    }

    private static int entier(String s, int defaut) {
        try { return Integer.parseInt(s); } catch (Exception e) { return defaut; }
    }

    private static void erreur(String ligne, Exception e) {
        System.out.println("ERREUR " + ligne + " : " + e.getMessage());
        System.out.flush();
    }
}
