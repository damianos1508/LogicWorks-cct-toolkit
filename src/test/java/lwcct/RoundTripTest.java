package lwcct;

import static org.junit.jupiter.api.Assertions.assertArrayEquals;
import static org.junit.jupiter.api.Assumptions.assumeTrue;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.stream.Stream;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.MethodSource;

/** Parse + write must give back every byte, for the fixtures and (if present) a whole circuit folder. */
class RoundTripTest {

    /** Optional corpus: -Dlwcct.corpus=C:/Schaltungen (default) */
    static final Path CORPUS = Path.of(System.getProperty("lwcct.corpus", "C:/Schaltungen"));

    static Stream<Path> files() throws IOException {
        Stream<Path> fixtures = Fixtures.all();
        if (!Files.isDirectory(CORPUS)) return fixtures;
        Stream<Path> corpus = Files.walk(CORPUS)
                .filter(p -> p.toString().matches("(?i).*\\.(cct|clf)$"));
        return Stream.concat(fixtures, corpus);
    }

    @ParameterizedTest(name = "{0}")
    @MethodSource("files")
    void byteExact(Path file) throws IOException {
        byte[] in = Files.readAllBytes(file);
        assumeTrue(in.length > 0, "leere Datei");
        assertArrayEquals(in, Node.parse(in).toBytes(), file.toString());
    }

    @ParameterizedTest(name = "{0}")
    @MethodSource("files")
    void modelReadsEveryCircuit(Path file) throws IOException {
        assumeTrue(file.toString().toLowerCase().endsWith(".cct") && Files.size(file) > 0);
        Cct c = Cct.read(file);
        for (Cct.Type t : c.types().values()) c.circuitOf(t);
    }
}
