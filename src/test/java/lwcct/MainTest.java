package lwcct;

import static org.junit.jupiter.api.Assertions.*;

import java.io.ByteArrayOutputStream;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

class MainTest {
    final ByteArrayOutputStream out = new ByteArrayOutputStream(), err = new ByteArrayOutputStream();

    int run(String... args) {
        return Main.run(args, new PrintStream(out, true, StandardCharsets.UTF_8),
                new PrintStream(err, true, StandardCharsets.UTF_8));
    }

    String out() {
        return out.toString(StandardCharsets.UTF_8);
    }

    static String ha() {
        return Fixtures.path("Halbaddierer.cct").toString();
    }

    @Test
    void usageOnBadArguments() {
        assertEquals(2, run());
        assertEquals(2, run("frobnicate", ha()));
        assertTrue(err.toString().contains("verilog"));
    }

    @Test
    void missingFileOrFolderGetsAClearMessage(@TempDir Path dir) {
        assertEquals(1, run("info", dir.resolve("gibtsnicht.cct").toString()));
        assertTrue(err.toString(StandardCharsets.UTF_8).contains("nicht gefunden"), err.toString(StandardCharsets.UTF_8));
        assertEquals(1, run("info", dir.toString()));
        assertTrue(err.toString(StandardCharsets.UTF_8).contains("ist ein Ordner"), err.toString(StandardCharsets.UTF_8));
    }

    /** A library (.clf) has types but no circuit; "ok" or an empty list would hide that. */
    @Test
    void fileWithoutCircuitIsAnError(@TempDir Path dir) throws Exception {
        Path library = Files.writeString(dir.resolve("bib.clf"), "(F(8))");
        for (String command : new String[] {"info", "check", "svg", "verilog"}) {
            assertEquals(1, run(command, library.toString()), command);
            assertTrue(err.toString(StandardCharsets.UTF_8).contains("keine Schaltung"), command);
            err.reset();
        }
        assertEquals(0, run("write", library.toString(), dir.resolve("kopie.clf").toString()));
    }

    @Test
    void checkCleanFile() {
        assertEquals(0, run("check", ha()));
        assertTrue(out().contains("ok"), out());
    }

    @Test
    void checkReportsStubOffPin() {
        assertEquals(1, run("check", Fixtures.path("Volladdierer_Port_versetzt.cct").toString()));
        assertTrue(out().contains("HalbAddierer: #4 [b] Port In Pin PIN1"), out());
    }

    @Test
    void infoShowsModel() {
        assertEquals(0, run("info", ha()));
        String s = out();
        assertTrue(s.contains("6 Bauteile, 4 Netze"), s);
        assertTrue(s.contains("#3 [a] Port In"), s);
        assertTrue(s.contains("N1 -: #1.INA #4[b].PIN1 #2.INB"), s);
    }

    @Test
    void writeCopiesByteExactButNeverOverInput(@TempDir Path dir) throws Exception {
        Path copy = dir.resolve("copy.cct");
        assertEquals(0, run("write", ha(), copy.toString()));
        assertArrayEquals(Files.readAllBytes(Path.of(ha())), Files.readAllBytes(copy));
        assertEquals(1, run("write", copy.toString(), copy.toString()));
    }

    @Test
    void noCommandOverwritesItsInput(@TempDir Path dir) throws Exception {
        Path in = Files.copy(Path.of(ha()), dir.resolve("ein.cct"));
        for (String command : new String[] {"write", "svg", "verilog"}) {
            assertEquals(1, run(command, in.toString(), dir.resolve("./ein.cct").toString()), command);
            assertArrayEquals(Files.readAllBytes(Path.of(ha())), Files.readAllBytes(in), command);
        }
        assertTrue(err.toString(StandardCharsets.UTF_8).contains("Eingabedatei wird nicht ueberschrieben"));
    }

    @Test
    void outputFileIsRefusedWhereItWouldBeIgnored() {
        assertEquals(2, run("info", ha(), "x.txt"));
        assertEquals(2, run("check", ha(), "x.txt"));
    }

    @Test
    void svgWritesOneFilePerSubcircuitLevel(@TempDir Path dir) throws Exception {
        Path svg = dir.resolve("va.svg");
        assertEquals(0, run("svg", Fixtures.path("Volladdierer.cct").toString(), svg.toString()));
        String inner = Files.readString(dir.resolve("va.HalbAddierer.svg"));
        assertTrue(inner.startsWith("<svg") && inner.contains("<g transform=\"matrix("), inner);
        assertTrue(out().contains("va.HalbAddierer.svg"), out());
    }

    @Test
    void exportsToFilesOrStdout(@TempDir Path dir) throws Exception {
        Path svg = dir.resolve("x.svg"), v = dir.resolve("x.v");
        assertEquals(0, run("svg", ha(), svg.toString()));
        assertTrue(Files.readString(svg).startsWith("<svg"));
        assertEquals(0, run("verilog", ha(), v.toString()));
        assertTrue(Files.readString(v).contains("module Halbaddierer (a, b, sum, carry);"));
        assertEquals(0, run("verilog", ha()));
        assertTrue(out().contains("endmodule"));
    }

    @Test
    void brokenFileGivesMessageNotStackTrace(@TempDir Path dir) throws Exception {
        Path bad = dir.resolve("bad.cct");
        Files.writeString(bad, "(F(E");
        assertEquals(1, run("info", bad.toString()));
        assertTrue(err.toString().contains("bad.cct"), err.toString());
    }
}
