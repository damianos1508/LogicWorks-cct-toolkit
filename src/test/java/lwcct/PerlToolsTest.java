package lwcct;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assumptions.assumeTrue;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;
import java.util.stream.Stream;
import org.junit.jupiter.api.parallel.Execution;
import org.junit.jupiter.api.parallel.ExecutionMode;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.MethodSource;

/** Runs the Perl tool tests (perl/t/*.t) side by side as part of mvn test; skipped when perl is not on the PATH. */
@Execution(ExecutionMode.CONCURRENT)
class PerlToolsTest {

    static List<Path> testFiles() throws IOException {
        try (Stream<Path> files = Files.list(Path.of("perl", "t"))) {
            return files.filter(p -> p.toString().endsWith(".t")).sorted().toList();
        }
    }

    @ParameterizedTest(name = "{0}")
    @MethodSource("testFiles")
    void perlTestPasses(Path file) throws IOException, InterruptedException {
        assumeTrue(perlIsInstalled(), "perl nicht im PATH");
        Process p = new ProcessBuilder("perl", file.toString().replace('\\', '/')).redirectErrorStream(true).start();
        String out = new String(p.getInputStream().readAllBytes(), StandardCharsets.UTF_8);
        assertEquals(0, p.waitFor(), out);
    }

    private static boolean perlIsInstalled() throws InterruptedException {
        try {
            Process p = new ProcessBuilder("perl", "-v").redirectErrorStream(true).start();
            p.getInputStream().readAllBytes();
            return p.waitFor() == 0;
        } catch (IOException e) {
            return false;
        }
    }
}
