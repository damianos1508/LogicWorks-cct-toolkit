package lwcct;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assumptions.assumeTrue;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
import java.util.stream.Stream;
import org.junit.jupiter.api.parallel.Execution;
import org.junit.jupiter.api.parallel.ExecutionMode;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.MethodSource;

/**
 * The Perl tools (perl/LWcct.pm) and this library parse the format independently. Both must read the same
 * netlist from every file: devices (id, type, position, name) and nets (name, saved level, pins), on the top
 * level and in every subcircuit type. Skipped when perl is not on the PATH.
 */
@Execution(ExecutionMode.CONCURRENT)
class ParserAgreementTest {

    static Stream<Path> files() throws IOException {
        return RoundTripTest.files().filter(p -> p.toString().toLowerCase().endsWith(".cct"));
    }

    @ParameterizedTest(name = "{0}")
    @MethodSource("files")
    void perlAndJavaReadTheSameNetlist(Path file) throws IOException, InterruptedException {
        String perl = perl(file);
        assumeTrue(perl != null, "perl nicht im PATH");
        assertEquals(canonical(perl), java(Cct.read(file)), file.toString());
    }

    /** Same lines as perl/t/netzliste.pl: per circuit "C owner", "D id type x y name", "N name level dev.pin..". */
    static String java(Cct cct) {
        Map<String, List<String>> out = new TreeMap<>();
        out.put("top", lines(cct.top()));
        for (Cct.Type t : cct.types().values()) {
            Node e = t.node().kid('E');
            if (e == null) continue;
            Cct.Circuit c = cct.circuitOf(t);
            if (c != null && c.node() == e) out.put("type:" + t.key(), lines(c));
        }
        return render(out);
    }

    private static List<String> lines(Cct.Circuit c) {
        List<String> l = new ArrayList<>();
        for (Cct.Device d : c.devices())
            l.add(String.join(" ", "D", d.id(), d.typeKey(), "" + d.x(), "" + d.y(), d.name() == null ? "-" : d.name()));
        for (Cct.Net n : c.nets()) {
            List<String> pins = new ArrayList<>();
            for (Cct.Attach a : n.pins()) pins.add(a.device() + "." + a.pin());
            pins.sort(null);
            l.add("N " + (n.name() == null ? "-" : n.name()) + " " + (n.level() == null ? "-" : n.level())
                    + (pins.isEmpty() ? "" : " " + String.join(" ", pins)));
        }
        l.sort(null);
        return l;
    }

    static String canonical(String perlOut) {
        Map<String, List<String>> out = new TreeMap<>();
        List<String> cur = null;
        for (String line : perlOut.split("\\R")) {
            if (line.startsWith("C ")) out.put(line.substring(2), cur = new ArrayList<>());
            else if (!line.isEmpty()) cur.add(line);
        }
        out.values().forEach(l -> l.sort(null));
        return render(out);
    }

    private static String render(Map<String, List<String>> m) {
        StringBuilder sb = new StringBuilder();
        m.forEach((k, v) -> sb.append("C ").append(k).append('\n').append(String.join("\n", v)).append('\n'));
        return sb.toString();
    }

    private static String perl(Path file) throws InterruptedException {
        try {
            Process p = new ProcessBuilder("perl", "perl/t/netzliste.pl", file.toString()).start();
            String out = new String(p.getInputStream().readAllBytes(), StandardCharsets.ISO_8859_1);
            String err = new String(p.getErrorStream().readAllBytes(), StandardCharsets.ISO_8859_1);
            if (p.waitFor() != 0) throw new AssertionError("Perl-Parser: " + err);
            return out;
        } catch (IOException e) {
            return null;
        }
    }
}
