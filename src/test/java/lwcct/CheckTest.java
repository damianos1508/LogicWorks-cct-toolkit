package lwcct;

import static org.junit.jupiter.api.Assertions.*;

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
}
