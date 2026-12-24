package lwcct;

import static org.junit.jupiter.api.Assertions.*;

import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.List;
import org.junit.jupiter.api.Test;

class CheckTest {

    @Test
    void cleanFixturesHaveNoStubsOffPin() {
        for (Path f : Fixtures.all().filter(p -> !p.getFileName().toString().contains("versetzt")).toList())
            assertEquals(List.of(), Check.stubsOffPin(Fixtures.load(f.getFileName().toString())), f.toString());
    }

    /** Inner port b of HalbAddierer moved 210 to the right: the wire now ends at its back, as lw-baustein did it. */
    @Test
    void findsMovedPortInsideSubcircuit() {
        List<String> bad = Check.stubsOffPin(Fixtures.load("Volladdierer_Port_versetzt.cct"));
        assertEquals(1, bad.size(), bad.toString());
        String s = bad.getFirst();
        assertTrue(s.startsWith("HalbAddierer: #4 [b] Port In Pin PIN1"), s);
        assertTrue(s.contains("statt"), s);
    }

    /** Two subcircuit types may carry the same name; neither may hide the other's findings. */
    @Test
    void checksEverySubcircuitEvenWithEqualNames() {
        Cct c = Fixtures.load("Volladdierer_Port_versetzt.cct");
        String record = new String(c.types().values().stream().filter(t -> c.circuitOf(t) != null).findFirst().orElseThrow()
                .node().toBytes(), StandardCharsets.ISO_8859_1);
        String twin = record.replaceFirst("\\(U[^)]*\\)", "(U7F 1)");
        String file = new String(c.toBytes(), StandardCharsets.ISO_8859_1).replace(record, record + twin);
        List<String> bad = Check.stubsOffPin(Cct.parse(file.getBytes(StandardCharsets.ISO_8859_1)));
        assertEquals(2, bad.size(), bad.toString());
        assertNotEquals(bad.getFirst(), bad.getLast(), "both levels must be told apart");
    }
}
