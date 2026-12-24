package lwcct;

import static org.junit.jupiter.api.Assertions.*;

import java.io.IOException;
import java.nio.file.Files;
import java.util.Random;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;

/** Damaged files: a clear {@link CctFormatException}, never an internal error. */
class RobustnessTest {

    @ParameterizedTest
    @ValueSource(strings = {"Halbaddierer.cct", "Volladdierer.cct", "MultPromTest.cct"})
    void randomlyDamagedFileGivesFormatErrorOnly(String fixture) throws IOException {
        byte[] good = Files.readAllBytes(Fixtures.path(fixture));
        Random random = new Random(1);
        for (int run = 0; run < 1500; run++) {
            byte[] bad = good.clone();
            for (int k = random.nextInt(4); k >= 0; k--) bad[random.nextInt(bad.length)] = (byte) random.nextInt(256);
            try {
                Cct c = Cct.parse(bad);
                Check.stubsOffPin(c);
                SvgExport.toSvg(c, c.top());
                VerilogExport.toVerilog(c, "top");
            } catch (CctFormatException expected) {
                assertNotNull(expected.getMessage());
            } catch (RuntimeException e) {
                fail(fixture + ", Lauf " + run + ": " + e, e);
            }
        }
    }

    @Test
    void attachWithoutPinReferenceIsNamed() {
        String s = "(F(E(B1 (@(?(>))))))";
        CctFormatException e = assertThrows(CctFormatException.class, () -> Cct.parse(s.getBytes()));
        assertTrue(e.getMessage().contains("'Y'"), e.getMessage());
    }

    @ParameterizedTest
    @ValueSource(ints = {13, 20, 40, 60})
    void truncatedPictureFallsBackToBox(int length) {
        Cct c = Fixtures.load("Halbaddierer.cct");
        Cct.Type gate = c.typeOf(c.top().device("1"));
        assertNotNull(Pict.toSvg(gate));
        Node picture = gate.node().kid('c').kid('r');
        picture.setStr(picture.str().substring(0, length));
        assertNull(Pict.toSvg(gate));
        assertTrue(SvgExport.toSvg(c, c.top()).contains("<rect"));
    }
}
