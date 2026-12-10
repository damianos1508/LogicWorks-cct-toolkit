package lwcct;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assumptions.assumeTrue;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import org.junit.jupiter.api.Test;

/** Runs the Perl tool tests (perl/t/werkzeuge.t) as part of mvn test; skipped when perl is not on the PATH. */
class PerlToolsTest {

    @Test
    void perlToolsPass() throws IOException, InterruptedException {
        assumeTrue(runs("perl", "-v"), "perl nicht im PATH");
        Process p = new ProcessBuilder("perl", "perl/t/werkzeuge.t").redirectErrorStream(true).start();
        String out = new String(p.getInputStream().readAllBytes(), StandardCharsets.UTF_8);
        assertEquals(0, p.waitFor(), out);
    }

    private static boolean runs(String... cmd) {
        try {
            Process p = new ProcessBuilder(cmd).redirectErrorStream(true).start();
            p.getInputStream().readAllBytes();
            return p.waitFor() == 0;
        } catch (IOException | InterruptedException e) {
            return false;
        }
    }
}
