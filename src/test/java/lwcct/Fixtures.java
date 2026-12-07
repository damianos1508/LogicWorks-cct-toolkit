package lwcct;

import java.io.IOException;
import java.io.UncheckedIOException;
import java.net.URISyntaxException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.stream.Stream;

final class Fixtures {
    static Path path(String name) {
        try {
            return Path.of(Fixtures.class.getResource("/" + name).toURI());
        } catch (URISyntaxException | NullPointerException e) {
            throw new IllegalArgumentException("Fixture fehlt: " + name, e);
        }
    }

    static Stream<Path> all() {
        try {
            return Files.list(path("Halbaddierer.cct").getParent()).filter(p -> p.toString().endsWith(".cct"));
        } catch (IOException e) {
            throw new UncheckedIOException(e);
        }
    }

    static Cct load(String name) {
        try {
            return Cct.read(path(name));
        } catch (IOException e) {
            throw new UncheckedIOException(e);
        }
    }
}
