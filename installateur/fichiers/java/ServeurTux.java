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
 *   --ecoute on|off                 (telecommande infrarouge et boutons des ailes)
 *   quit
 *
 * Pendant l'ecoute, le serveur ecrit une ligne par evenement :
 *   LIAISON 1 | LIAISON 0           (Tux relie ou non au poisson)
 *   TOUCHE 38                       (code RC5 de la touche, en decimal)
 *   AILE gauche | AILE droite
 * Le bouton de la tete est volontairement ignore.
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
        Ecoute ecoute = new Ecoute(tux);
        try {
            tux.setInputListener(ecoute::recevoir);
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
                    if (ligne.toLowerCase().startsWith("--ecoute")) {
                        ecoute.activer(!ligne.toLowerCase().endsWith("off"));
                        continue;
                    }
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
            ecoute.activer(false);
            for (ExecutorService f : files.values()) {
                f.shutdown();
                try { f.awaitTermination(3, TimeUnit.SECONDS); } catch (InterruptedException ignore) { }
            }
            try { tux.close(); } catch (Exception ignore) { }
            System.exit(0);
        }
    }

    /**
     * Ecoute de Tux, d'apres le pilote d'origine de Kysoh (libtuxdriver) :
     * dix fois par seconde on interroge le poisson. Il repond 64 octets :
     *   octet 1 = liaison radio, octet 3 = nombre de trames (15 au plus),
     *   puis des trames de 4 octets. Trame C1 = capteurs, trame C5 = infrarouge.
     */
    static class Ecoute {
        private static final long PERIODE = 100;          // ms, comme Kysoh
        private static final long DELAI_RELIAISON = 10000; // ms entre deux demandes de liaison
        private static final long TOUCHE_RELACHEE = 700;  // ms sans infrarouge

        private final TuxDroid tux;
        private volatile Thread fil;
        private byte[] dernier = new byte[0];
        private volatile int liaison = -1;
        private int ailes, code = -1, bascule = -1;
        private long quand;

        Ecoute(TuxDroid tux) { this.tux = tux; }

        synchronized void activer(boolean oui) {
            if (oui == (fil != null)) { if (oui) dire("ECOUTE on"); return; }
            if (!oui) {
                Thread t = fil;
                fil = null;
                try { t.join(500); } catch (InterruptedException e) { Thread.currentThread().interrupt(); }
                dire("ECOUTE off");
                return;
            }
            dernier = new byte[0]; liaison = -1; ailes = 0; code = -1; bascule = -1;
            fil = new Thread(this::boucle, "Tux-ecoute");
            fil.setDaemon(true);
            dire("ECOUTE on");
            fil.start();
        }

        private void boucle() {
            Thread moi = Thread.currentThread();
            long prochaine = maintenant() + 1500;
            while (fil == moi) {
                try {
                    tux.demanderEtat();
                    if (liaison > 0) {
                        prochaine = maintenant() + 1000;
                    } else if (maintenant() > prochaine) {
                        prochaine = maintenant() + DELAI_RELIAISON;
                        tux.reconnecter();
                    }
                } catch (Exception e) {
                    // poisson debranche : on reessaie, il peut revenir
                    if (liaison != 0) { liaison = 0; dire("LIAISON 0"); }
                }
                try { Thread.sleep(PERIODE); } catch (InterruptedException e) { return; }
            }
        }

        void recevoir(byte[] o) {
            if (fil == null || o == null || o.length < 4 || java.util.Arrays.equals(o, dernier)) return;
            dernier = o.clone();
            int l = o[1] & 0xFF;
            if (l != liaison) {
                liaison = l;
                ailes = 0;
                dire("LIAISON " + (l > 0 ? 1 : 0));
            }
            int nb = o[3] & 0xFF;
            if (nb > 15) return;                          // paquet abime
            for (int i = 4; i < 4 + nb * 4 && i + 1 < o.length; i += 4) {
                int v = o[i + 1] & 0xFF;
                if ((o[i] & 0xFF) == 0xC1) {
                    int nouveaux = v & ~ailes;            // bits qui viennent de passer a 1
                    if ((nouveaux & 1) != 0) dire("AILE gauche");
                    if ((nouveaux & 2) != 0) dire("AILE droite");
                    ailes = v;
                } else if ((o[i] & 0xFF) == 0xC5) {
                    // 6 bits de code ; le bit 6 change a chaque nouvel appui,
                    // il distingue deux appuis d'une touche maintenue
                    int c = v & 0x3F, b = (v >> 6) & 1;
                    long m = maintenant();
                    boolean nouvelAppui = c != code || b != bascule || m - quand > TOUCHE_RELACHEE;
                    code = c; bascule = b; quand = m;
                    if (nouvelAppui) dire("TOUCHE " + c);
                }
            }
        }

        private static long maintenant() { return System.nanoTime() / 1000000L; }

        private static void dire(String s) {
            System.out.println(s);
            System.out.flush();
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
