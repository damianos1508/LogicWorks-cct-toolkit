package lwcct;

import static org.junit.jupiter.api.Assertions.*;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.stream.Stream;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.MethodSource;

/** Part placement (orientation codes) and part symbols (PICT), checked against every file of the corpus. */
class SymbolTest {

    static Stream<Path> files() throws IOException {
        return RoundTripTest.files().filter(p -> p.toString().toLowerCase().endsWith(".cct"));
    }

    /**
     * Corpus files whose stubs are known to be off (path ends with): one marked broken by its owner, one handed in
     * before lw-baustein matched port variants by pin position and kept unchanged on purpose.
     */
    static final List<String> KNOWN_BAD = List.of("eigene_defekt.cct", "eigene_abgabe.cct",
            "Volladdierer_Port_versetzt.cct");   // fixture: broken on purpose for CheckTest

    @Test
    void placementOfMirroredPort() {
        // Volladdierer #5 "c+1": Port Out, code A (mirrored left-right), W (2660,-1330), pin at (210,70) in the type
        Cct c = Fixtures.load("Volladdierer.cct");
        Cct.Device d = c.top().device("5");
        assertEquals("A", d.orientation());
        assertArrayEquals(new int[] {-1, 0, 0, 1, 2660 + 280, -1330}, c.placement(d));
    }

    /** Every pin stub's inner end must be the placed pin point, on all levels: all eight orientation codes appear in the corpus. */
    @ParameterizedTest(name = "{0}")
    @MethodSource("files")
    void stubsSitOnPlacedPins(Path file) throws Exception {
        String p = file.toString().replace('\\', '/');
        if (Files.size(file) == 0 || KNOWN_BAD.stream().anyMatch(p::endsWith)) return;
        assertEquals(List.of(), Check.stubsOffPin(Cct.read(file)));
    }

    @Test
    void andGateSymbolFromPict() {
        Cct c = Fixtures.load("Halbaddierer.cct");
        String svg = Pict.toSvg(c.types().get("1 1"));
        assertNotNull(svg);
        // back edge of the AND body: PICT shortLine (v203,h130) dv 24, picture frame top v200 -> type coordinates (0,42)-(0,378)
        assertTrue(svg.contains("<line x1=\"0\" y1=\"42\" x2=\"0\" y2=\"378\""), svg);
        assertTrue(svg.contains("<path"), svg);   // the rounded front: arcs
    }

    @Test
    void subcircuitSymbolKeepsPinLabels() {
        Cct c = Fixtures.load("Volladdierer.cct");
        String svg = Pict.toSvg(c.types().get("48 1"));
        assertTrue(svg.contains(">carry</text>") && svg.contains(">HalbAddierer</text>"), svg);
        assertTrue(svg.contains("text-anchor=\"end\""), svg);   // "sum" and "carry" are right-aligned
    }

    /** Every part symbol in the corpus decodes (an unknown opcode would fall back to a box). */
    @ParameterizedTest(name = "{0}")
    @MethodSource("files")
    void everyPictDecodes(Path file) throws Exception {
        if (Files.size(file) == 0) return;
        Cct c = Cct.read(file);
        List<String> bad = new ArrayList<>();
        for (Cct.Type t : c.types().values()) {
            if (t.node().kid('c') == null || t.node().kid('c').kid('r') == null) continue;
            String svg = Pict.toSvg(t);
            if (svg == null) bad.add(t.name());
            // gates are painted with a white pen pattern before their outline is framed: never solid black
            else if (t.name().matches("N?(AND|OR)-\\d.*") && svg.contains("fill=\"#000\"")) bad.add(t.name() + " schwarz");
        }
        assertEquals(List.of(), bad);
    }

    @Test
    void svgDrawsSymbolsPlaced() throws Exception {
        Cct c = Fixtures.load("Volladdierer.cct");
        String svg = SvgExport.toSvg(c, c.top());
        assertTrue(svg.contains("transform=\"matrix(-1 0 0 1 2940 -1330)\""), svg);
        assertFalse(SvgExportTest.xml(svg).getDocumentElement().getTextContent().isEmpty());
    }
}
