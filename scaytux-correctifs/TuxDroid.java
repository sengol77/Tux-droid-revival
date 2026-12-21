package com.kowalski7cc.jtuxdriver;

import com.kowalski7cc.jtuxdriver.core.UsbTransport;

import java.io.Closeable;
import java.io.IOException;

public class TuxDroid implements Closeable {

    private final UsbTransport transport;
    private final Object writeLock = new Object();

    public TuxDroid(UsbTransport transport) {
        this.transport = transport;
    }

    private void write(byte[] packet) throws IOException {
        synchronized (writeLock) {
            transport.write(packet);
        }
    }

    public void open() throws IOException {
        transport.open();
        write(Command.Dongle.connect());
    }

    public void setInputListener(java.util.function.Consumer<byte[]> listener) {
        transport.setEventListener(listener);
    }

    /**
     * Ajout : demande au poisson ce qu'il a recu de Tux (touches, ailes, liaison).
     * Le poisson ne repond que si on le lui demande ; la reponse arrive au
     * "listener". Meme message que le pilote d'origine : 01 01 00 00.
     */
    public void demanderEtat() throws IOException {
        write(java.util.Arrays.copyOf(USBDefines.STATUS_REQUEST, USBDefines.PACKET_LENGTH));
    }

    /** Ajout : redemande au poisson de se relier a Tux (liaison radio coupee). */
    public void reconnecter() throws IOException {
        write(Command.Dongle.connect());
    }

    @Override
    public void close() {
        try {
            if (transport.isOpen()) {
                write(Command.Dongle.disconnect());
            }
        } catch (Exception e) {
            System.err.println("[TuxDroid] Error during disconnect: " + e.getMessage());
        } finally {
            try {
                transport.close();
            } catch (Exception e) {
                System.err.println("[TuxDroid] Error closing transport: " + e.getMessage());
            }
        }
    }

    public void flapWings() throws IOException {
        write(Command.Tux.Flippers.raise());
        sleep(500);
        write(Command.Tux.Flippers.lower());
        sleep(500);
        write(Command.Tux.Flippers.raise());
        sleep(500);
        write(Command.Tux.Flippers.lower());
    }

    public void setEyes(boolean on) throws IOException {
        if (on)
            write(Command.Tux.Eyes.open());
        else
            write(Command.Tux.Eyes.close());
    }

    public void blinkEyes(int times) throws IOException {
        write(Command.Tux.Eyes.blink((byte) times));
    }

    public void setMouth(boolean open) throws IOException {
        if (open)
            write(Command.Tux.Mouth.open());
        else
            write(Command.Tux.Mouth.close());
    }

    public void moveMouth(int times) throws IOException {
        write(Command.Tux.Mouth.move((byte) times));
    }

    public void openMouth() throws IOException {
        write(Command.Tux.Mouth.open());
    }

    public void closeMouth() throws IOException {
        write(Command.Tux.Mouth.close());
    }

    // Vitesse du moteur de rotation envoyee au firmware (1 a 5).
    private static final byte VITESSE_ROTATION = 5;

    public void spinLeft() throws IOException {
        spinLeft(20);
    }

    public void spinLeft(int duration) throws IOException {
        // Modification : un seul ordre, avec une vitesse explicite.
        // L'original renvoyait toutes les 20 ms un ordre SANS vitesse (0).
        // "duration" garde la meme unite qu'avant : 1 = environ 20 ms.
        write(Command.Tux.Spin.left((byte) 0xFF, VITESSE_ROTATION));
        sleep(duration * 20L);
        write(Command.Tux.Spin.stop());
        // l'ordre d'arret est envoye deux fois : s'il se perd dans la liaison
        // radio (autres mouvements en meme temps), Tux continuerait de tourner
        sleep(60);
        write(Command.Tux.Spin.stop());
    }

    /** Ajout : tourne d'un nombre de quarts de tour (2 = demi-tour, 4 = tour). */
    public void spinLeftQuarts(int quarts) throws IOException {
        write(Command.Tux.Spin.left((byte) quarts, VITESSE_ROTATION));
    }

    public void spinRight() throws IOException {
        spinRight(20);
    }

    public void spinRight(int duration) throws IOException {
        // Modification : un seul ordre, avec une vitesse explicite.
        // L'original renvoyait toutes les 20 ms un ordre SANS vitesse (0).
        // "duration" garde la meme unite qu'avant : 1 = environ 20 ms.
        write(Command.Tux.Spin.right((byte) 0xFF, VITESSE_ROTATION));
        sleep(duration * 20L);
        write(Command.Tux.Spin.stop());
        // l'ordre d'arret est envoye deux fois : s'il se perd dans la liaison
        // radio (autres mouvements en meme temps), Tux continuerait de tourner
        sleep(60);
        write(Command.Tux.Spin.stop());
    }

    /** Ajout : tourne d'un nombre de quarts de tour (2 = demi-tour, 4 = tour). */
    public void spinRightQuarts(int quarts) throws IOException {
        write(Command.Tux.Spin.right((byte) quarts, VITESSE_ROTATION));
    }

    public void setLed(int color, int intensity) throws IOException {
        write(Command.Tux.Led.set((byte) color, (byte) intensity));
    }

    private void sleep(long ms) {
        try {
            Thread.sleep(ms);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
    }
}
