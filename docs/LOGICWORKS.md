# LogicWorks 4 – Praxiswissen

Was beim Erzeugen von Schaltungen für LogicWorks 4 schiefgehen kann und wie man es vermeidet. Alles hier wurde mit
echtem LogicWorks 4 beobachtet. Das Dateiformat steht in [FORMAT.md](FORMAT.md), die Werkzeuge in
[../perl/README.md](../perl/README.md).

## 1. Absturz oder Fehlermeldung beim Öffnen

| Ursache | Meldung | Abhilfe |
|---|---|---|
| Zähler, Register, Schieberegister, PROM, Hex Keyboard oder Hex Display mit offenem Pin (auch einem unbenutzten Ausgang wie `STB`) | „Internal Error, Exception SendUnpackNotifies“ oder „Exception in WinView::OnDraw“ | `lw-build` hängt an jeden offenen Pin solcher Bauteile einen Stummel `<Name>_<Pin>`. Offene Eingänge meldet danach `lw-check`. Ein Hex Keyboard ohne angeschlossenen `STB` setzt `lw-build` gleich als „Hex Keyboard wo/STB“. |
| Breite Gatter (AND-5, OR-8, NOR-4 …) mit offenem Eingang | „SendUnpackNotifies“ | Unbenutzte Eingänge an +5V bzw. Ground (UND: 1, ODER: 0). |
| Signalliste eines Busses passt nicht zu seinen Breakouts | „Serious error … code 3027“ | `lw-check` meldet `BUS-INHALT`. Liste aus den Breakouts neu bilden. |
| Lücken in den Bauteilnummern einer Unterschaltung | „Serious error … code 3217“ | `lw-baustein` nummeriert die Bauteile im Block durch. |
| Koordinaten außerhalb -32768..32767 | Leitungen fehlen, gehen beim Speichern verloren | `lw-check` meldet `KOORDINATE`. Aufbau kompakt halten. |
| Gelöschtes Bauteil, dessen Nummer neu vergeben wird, hatte noch ein Simulator-Ereignis im Netz | „An internal error occurred in the simulator“ | `lw-build` entfernt solche Ereignisse. |

Einfache Gatter (AND-2, XOR-2, XNOR-2), Mux und Binary Probe vertragen offene Pins.

`lw-open-check.ps1` öffnet eine Datei in einem eigenen LogicWorks-Fenster und meldet `OK` oder den Text des
Fehlerdialogs. Es ist die einzige Prüfung, die solche Abstürze sicher findet. Steht im Fenstertitel nur
„Circuit1.cct“, wurde die Datei nicht geladen.

## 2. Simulation: LogicWorks rechnet anders als lw-sim

- **Nichts wird beim Öffnen neu gerechnet.** Jedes Netz behält den gespeicherten Pegel, und ein Bauteil wird erst
  gerechnet, wenn sich einer seiner Eingänge ändert. Eine frisch erzeugte Datei hat keine Pegel, die Anzeigen zeigen „Z“.
  `lw-pegel` speichert einen passenden Anfangszustand. Von Hand: Simulation › Reset Simulation (Strg+F) oder
  Clear Unknowns (Strg+U).
- **Ein nie umgelegter Binary Switch liefert Z, nicht 0.** Alles dahinter bleibt X oder Z. lw-sim nimmt dagegen 0 an.
  Abhilfe: Pegel mit `lw-pegel --set` speichern oder jeden Schalter einmal umlegen.
- **Ein Reset muss als Flanke kommen.** Ein Schalter von Z auf 1 setzt nichts zurück. Den Schalter auf 1 speichern,
  dann löst „auf 0, dann auf 1“ den Reset aus.
- Register und Flipflops starten als X. Ein Haltepfad (Q zurück auf D) bleibt X bis zum ersten Schreiben.
- Ein Mux mit unbestimmtem Select liefert X. Für ein sicheres Rücksetzen ein UND mit /RST verwenden, nicht den Select.
- Ein frisch erzeugter Takt startet nur, wenn der Simulator läuft. Erscheint „Switches do not operate when the
  simulator is not running“, mit OK bestätigen oder den Geschwindigkeitsregler nach rechts schieben.
- Clock-Zeiten über etwa 32000 startet LogicWorks nicht.

## 3. Bauteile

- **Alle Bauteile mit ihren Pinnamen** listet `perl perl/lw-clf.pl list` (ohne Argument: alle Bibliotheken von
  LogicWorks), zum Beispiel `perl perl/lw-clf.pl list | grep "^NOT "` → `INA OUT`.
- **Simulation IO.clf:** Hex Keyboard `Q0..Q3` und `STB` (Ausgänge), Hex Keyboard wo/STB nur `Q0..Q3`,
  Hex Display `D0..D3`, Binary Probe `D0`, Binary Switch `Q0`. Eine Lampe ist eine Binary Probe, ein Schalter ein
  Binary Switch.
- **Simulation Logic.clf:**
  - `Counter-n`: LD low = synchron laden, EN low = zählen, CLR high = asynchron löschen, `UP`, `CO`.
  - `Shift Reg-n`: LD low = parallel laden. Schieben bringt SI nach Q0.
  - D-Flipflop: `R/` und `S/` asynchron, LOW-aktiv. **Ausnahme:** „D Flip Flop n.i. RS“ hat HIGH-aktive S und R,
    obwohl die Pins `S/` und `R/` heißen.
  - Tri-State: `Buffer-4 T.S.` mit `OE/` (LOW-aktiv), `Buffer-1 T.S.` mit `EN/`.
- Clock: Pin `Q0`. Das Attribut „10,10“ ist Hoch- und Tiefzeit. `lw-build` setzt immer 10,10, also Periode 20. In
  lw-sim beginnt der Takt mit 1, die steigenden Flanken liegen bei 20, 40, 60 … Andere Zeiten in LogicWorks am
  Bauteil einstellen.
- Ports: Port In, Port Out und Port Bidir haben je einen Pin `PIN1`, der Port-Name ist der Bauteilname. Es gibt Port In
  und Port Out in zwei Fassungen, mit Pin links oder rechts. `lw-build` wählt mit `gate NAME Typ {Gruppe Nr}` genau eine.
- Jeder Bibliothekstyp trägt seine Wahrheitstabelle als Attribut `TestVectors.Dev`. Das ist die Referenz für sein
  Verhalten.

## 4. Verbindungen

- Pins sind verbunden, wenn sie im selben Netz stehen. Ein Netz kann aus mehreren gezeichneten Teilstücken bestehen,
  die nur über den gleichen Namen zusammengehören (Namensstummel).
- **Zwei getrennte Netze mit gleichem Namen sind in LogicWorks nicht verbunden.**
- **+5V nur über einen Netznamen reißt beim Speichern ab.** Die Pins landen in einem eigenen Netz. Konstante 1 als
  Leitung zeichnen oder aus einem Gatter machen (NAND-2 mit beiden Eingängen an Ground). Ground über den Namen bleibt
  heil.
- „Bussed signals cannot interconnect“: Eine gezeichnete Leitung, die zwei Bus-Signale berührt, wird nicht verbunden.
  `lw-check` zeigt dann `NUR 1 ANSCHLUSS` oder `KEINE QUELLE`.
- **Jedes Signal hat genau einen Weg.** Ein Signal gehört auf genau einen Bus, und jedes gezeichnete Leitungsstück
  hängt an höchstens einem Breakout. Eine Leitung von Breakout zu Breakout, ob am selben oder an einem anderen Bus, ist
  eine zweite, gleichwertige Verbindung. `lw-check` meldet `BUS-DOPPELT` und `BUS-BRUECKE`. Gesehen in einem
  Prüfstand, in dem Takt und Reset auf zwei Bussen lagen; dort passten auch die Signallisten der Busse nicht mehr
  (Fehler 3027 beim Öffnen).
- **Wann ein Bus:** Ab etwa 8 Signalen, die gemeinsam zwischen Blöcken laufen (Datenwort, Adressen, Steuersignale
  eines Bausteins), oder wenn `wire alle` lange Leitungsbündel quer über das Blatt legt. Kleine Schaltungen wie
  Addierer oder Zähler mit wenigen Gattern bleiben ohne Bus. Als Aufbau hat sich ein Kamm-Bus bewährt (`lw-busbau`,
  Blöcke in Spalten nebeneinander), nicht alle Blöcke untereinander in einer Spalte.
- Hilfsnetze in Generatoren eindeutig benennen. Gleichnamige Netze aus zwei Blöcken werden sonst verbunden, und
  `lw-check` meldet `MEHRERE QUELLEN`.

## 5. Unterschaltungen

- Unterschaltungstypen haben in LogicWorks die Typgruppe 48.
- Jedes Bauteil einer Unterschaltung braucht in der Datei eine Instanzkopie ihres Inneren. Ohne sie simuliert
  LogicWorks die Unterschaltung nicht: Die Ausgänge bleiben Z. `lw-build` legt die Kopie an, wenn es den Baustein setzt.
- `lw-teil` und `lw-einsetzen` entfernen die Instanzkopien. Danach rechnet nur lw-sim richtig. Den Prüfstand deshalb
  mit `lw-build` neu bauen oder die Datei einmal in LogicWorks speichern.

## 6. Prüfstände mit Takt

- Reizgeneratoren wie Zähler oder PROM-Adresse mit einem verzögerten Takt betreiben: CLK über eine gerade Zahl
  Inverter (z. B. 4 NAND). Mit ¬CLK ändern sich die Reize mitten in der Schreibphase, mit CLK selbst gibt es ein
  Hold-Rennen.
- Ergebnisse mit einem Flipflop am Schrittende übernehmen, weil der Vergleicher beim Umschalten kurz falsch zeigt.
  Eine Fehlerlampe leuchtet deshalb einen Schritt später.
- Sollwerte immer aus der Spezifikation berechnen, nie aus der Simulation abschreiben.

## 7. PROM (PLA/PROM/RAM Construction Wizard)

- Wizard › PROM › Adressleitungen und Bits je Wort › „Read data from a raw hex file“ › Save to Library.
- Der Inhalt wird eingebrannt. Neuer Inhalt heißt neuer PROM, oder `lw-prom --replace`.
- raw hex: ein Wort je Zeile ab Adresse 0, die rechte Ziffer enthält die Bits 3..0. Jedes Nicht-Hex-Zeichen trennt.
  Keine Kommentare, weil Buchstaben A–F darin als Daten gelesen würden. Kein `0x`. Fehlende Worte werden X.
  Es gibt keine Fehlermeldungen.
- Ein PROM, dessen Adresse ein Flag enthält, braucht nach dem Reset ein festes Flag, sonst wird alles X.

## 8. Ohne Mausklicks prüfen

- `lw-shot.ps1 -Window` fotografiert nur das eigene LogicWorks-Fenster, auch wenn es verdeckt ist.
  `-Menu "Simulation>Clear Unknowns"` führt Menübefehle aus.
- `lw-click.ps1 -Real` klickt mit der echten Maus. Ohne `-Real` schaltet LogicWorks keine Schalter um.
- Speicher-Rundlauf ohne Klick: eine Kopie mit `lw-shot -Menu "File>Save"` speichern lassen und die Leitungsstücke
  vorher und nachher vergleichen.
- Beim Speichern legt LogicWorks `<name>.bak` an. Liegt so eine Datei neben einer erzeugten Datei, hat jemand sie in
  LogicWorks gespeichert, vielleicht mit eigenen Änderungen. Dann nicht einfach überschreiben.
