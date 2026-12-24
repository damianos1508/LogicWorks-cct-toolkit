package lwcct;

import java.io.IOException;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.NoSuchFileException;
import java.nio.file.Path;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.stream.Collectors;

/** Command line: lwcct info|check|write|svg|verilog DATEI.cct [AUSGABE] */
public final class Main {
    private static final int OK = 0, FAILED = 1, BAD_CALL = 2;

    private static final String USAGE = """
            Aufruf: java -jar lwcct.jar <befehl> DATEI.cct [AUSGABE]
              info    DATEI.cct          Typen, Bauteile, Netze und Busse anzeigen
              check   DATEI.cct          Leitungen, die nicht am Pin enden (alle Ebenen); Exit 1 bei Befund
              write   DATEI.cct NEU.cct  ueber das Objektmodell neu schreiben (bytegenau)
              svg     DATEI.cct [X.svg]  Uebersichtsbild; mit X.svg auch X.TYP.svg je Unterschaltung
              verilog DATEI.cct [X.v]    strukturelle Verilog-Netzliste
            Ohne AUSGABE schreiben svg und verilog auf die Standardausgabe.""";

    private Main() {}

    public static void main(String[] args) {
        System.exit(run(args, System.out, System.err));
    }

    static int run(String[] args, PrintStream out, PrintStream err) {
        if (!isValidCall(args)) {
            err.println(USAGE);
            return BAD_CALL;
        }
        Path in = Path.of(args[1]);
        Path target = args.length == 3 ? Path.of(args[2]) : null;
        try {
            if (target != null && Files.exists(target) && Files.isSameFile(in, target)) {
                err.println("Die Eingabedatei wird nicht ueberschrieben: " + target);
                return FAILED;
            }
            return execute(args[0], in, target, out);
        } catch (NoSuchFileException e) {   // its message is only the path
            err.println(e.getFile() + ": nicht gefunden");
        } catch (IOException | RuntimeException e) {
            err.println(in + ": " + (Files.isDirectory(in) ? "ist ein Ordner, keine Datei" : e.getMessage()));
        }
        return FAILED;
    }

    private static boolean isValidCall(String[] args) {
        if (args.length == 0) return false;
        return switch (args[0]) {
            case "info", "check" -> args.length == 2;
            case "write" -> args.length == 3;
            case "svg", "verilog" -> args.length == 2 || args.length == 3;
            default -> false;
        };
    }

    private static int execute(String command, Path in, Path target, PrintStream out) throws IOException {
        Cct cct = Cct.read(in);
        if (cct.top().node() == null && !command.equals("write"))
            throw new CctFormatException("enthaelt keine Schaltung (Bibliothek .clf?)");
        switch (command) {
            case "info" -> info(cct, in, out);
            case "check" -> {
                return check(cct, in, out);
            }
            case "write" -> cct.write(target);
            case "svg" -> {
                emit(SvgExport.toSvg(cct, cct.top()), target, out);
                if (target != null) svgLevels(cct, target, out);
            }
            case "verilog" -> {
                String module = in.getFileName().toString().replaceFirst("\\.[^.]*$", "");
                emit(VerilogExport.toVerilog(cct, module), target, out);
            }
            default -> throw new IllegalArgumentException(command);
        }
        return OK;
    }

    private static int check(Cct cct, Path in, PrintStream out) {
        List<String> findings = Check.stubsOffPin(cct);
        findings.forEach(out::println);
        out.println(in.getFileName() + (findings.isEmpty() ? ": ok" : ": " + findings.size() + " Leitungsenden nicht am Pin"));
        return findings.isEmpty() ? OK : FAILED;
    }

    private static void emit(String text, Path target, PrintStream out) throws IOException {
        if (target == null) out.print(text);
        else Files.writeString(target, text, StandardCharsets.UTF_8);
    }

    /** One more file per subcircuit type next to X.svg: X.TYP.svg. */
    private static void svgLevels(Cct cct, Path target, PrintStream out) throws IOException {
        String base = target.getFileName().toString().replaceFirst("\\.svg$", "");
        Set<String> usedNames = new HashSet<>();
        for (Cct.Type type : cct.types().values()) {
            Cct.Circuit inner = cct.circuitOf(type);
            if (inner == null) continue;
            String name = (type.name().isEmpty() ? "typ" : type.name()).replaceAll("[^A-Za-z0-9_+-]", "_");
            if (!usedNames.add(name)) name += "_" + type.key().replace(' ', '_');
            Path file = target.resolveSibling(base + "." + name + ".svg");
            emit(SvgExport.toSvg(cct, inner), file, out);
            out.println(file);
        }
    }

    private static void info(Cct cct, Path file, PrintStream out) {
        Cct.Circuit c = cct.top();
        out.printf("%s: %d Typen, %d Bauteile, %d Netze, %d Busse%n", file.getFileName(), cct.types().size(),
                c.devices().size(), c.nets().size(), c.buses().size());
        out.println("Typen");
        cct.types().values().forEach(t -> out.println("  " + describe(cct, t)));
        out.println("Bauteile");
        c.devices().forEach(d -> out.println("  " + describe(cct, d)));
        out.println("Netze");
        c.nets().forEach(n -> out.println("  " + describe(cct, c, n)));
        if (!c.buses().isEmpty()) out.println("Busse");
        c.buses().forEach(b -> out.println("  " + describe(c, b)));
    }

    private static String describe(Cct cct, Cct.Type t) {
        String pins = t.pins().stream().map(p -> p.name() + (p.isOutput() ? "(aus)" : "")).collect(Collectors.joining(" "));
        return "[" + t.key() + "] " + (t.name().isEmpty() ? "(ohne Namen)" : t.name())
                + (cct.circuitOf(t) != null ? " (Unterschaltung)" : "") + ": " + pins;
    }

    private static String describe(Cct cct, Cct.Device d) {
        Cct.Type t = cct.typeOf(d);
        return "#" + d.id() + (d.name() != null ? " [" + d.name() + "]" : "") + " " + (t == null ? "?" + d.typeKey() : t.name())
                + " at (" + d.x() + "," + d.y() + ")" + (d.orientation().isEmpty() ? "" : " I" + d.orientation());
    }

    private static String describe(Cct cct, Cct.Circuit c, Cct.Net n) {
        String pins = n.pins().stream().map(a -> pinRef(cct, c, a)).collect(Collectors.joining(" "));
        return "N" + n.id() + " " + orDash(n.name()) + ": " + pins + (n.level() == null ? "" : "  [Pegel " + n.level() + "]");
    }

    private static String describe(Cct.Circuit c, Cct.Bus b) {
        String signals = b.netIds().stream().map(id -> {
            Cct.Net n = c.net(id);
            return n == null || n.name() == null ? "N" + id : n.name();
        }).collect(Collectors.joining(" "));
        return "B" + b.id() + " " + orDash(b.name()) + ": " + signals + " (" + b.pins().size() + " Breakouts)";
    }

    private static String orDash(String name) {
        return name == null ? "-" : name;
    }

    private static String pinRef(Cct cct, Cct.Circuit c, Cct.Attach a) {
        Cct.Device d = c.device(a.device());
        Cct.Type t = d == null ? null : cct.typeOf(d);
        Cct.Pin pin = t == null ? null : t.pin(a.pin());
        return "#" + a.device() + (d != null && d.name() != null ? "[" + d.name() + "]" : "") + "."
                + (pin == null ? "p" + a.pin() : pin.name());
    }
}
