package lwcct;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * A LogicWorks 4 circuit file as an object model.
 * <p>
 * The model is a read-only view over the lossless {@link Node} tree. To change a file, change the
 * nodes (e.g. {@code device.nameNode().setStr("X")}) and {@link #write} it; everything you did not
 * touch is written back byte for byte. Record layouts: docs/FORMAT.md.
 */
public final class Cct {
    public final Node root;
    private final Map<String, Type> types = new LinkedHashMap<>();
    private final Circuit top;

    public enum Dir { RIGHT, LEFT, DOWN, UP }

    /** Type pin; number is 1-based and is what attaches refer to. */
    public record Pin(int number, String name, int x, int y, int code, Dir dir, int len, boolean inverted) {
        /** Pin drives its net: out, tri-state, source, bus pin, Ground, +5V (codes 1 2 3 7 8 9). */
        public boolean isOutput() {
            return code == 1 || code == 2 || code == 3 || code == 7 || code == 8 || code == 9;
        }
    }

    /** Part type (symbol); key is "group index" as in {@code (U g i)}, referenced by {@code (X g i)}. */
    public record Type(String key, String name, List<Pin> pins, Node node) {}

    /** Placed part. orientation is the raw {@code (I..)} value: "" normal, "A" mirrored, others rotated. */
    public record Device(String id, String typeKey, int x, int y, String orientation, String name, Node node) {
        /** The string node holding the device name, or null if it has none. */
        public Node nameNode() {
            for (Node a : node.kids('\u0083')) {
                Node g = a.kid('G');
                if (g != null && g.atoms().equals("151106") && a.kid('g') != null) return a.kid('g');
            }
            return null;
        }
    }

    /** Straight line, points ascending. flags: 1/2 junction dot at point 1/2, 0x1000/0x2000 bus ends. */
    public record Segment(int x1, int y1, int x2, int y2, int flags) {}

    /** Connection of a device pin to a net or bus; stub = drawn pin line, label = breakout signal name. */
    public record Attach(String device, int pin, String label, Segment stub) {}

    /** Electrical net. level = saved logic level 0/1, or null. */
    public record Net(String id, String name, Integer level, List<Segment> wires, List<Attach> pins, Node node) {}

    /** Bus drawing; its signals are the nets listed in netIds. */
    public record Bus(String id, String name, List<Segment> wires, List<String> netIds, List<Attach> pins, Node node) {}

    public record Circuit(List<Device> devices, List<Net> nets, List<Bus> buses, Node node) {
        public Net net(String id) {
            return nets.stream().filter(n -> n.id.equals(id)).findFirst().orElse(null);
        }

        public Device device(String id) {
            return devices.stream().filter(d -> d.id.equals(id)).findFirst().orElse(null);
        }
    }

    private Cct(Node root) {
        this.root = root;
        Node f = root.kid('F');
        if (f == null) throw new CctFormatException("Kein (F-Record: keine LogicWorks-Datei", 0);
        for (Node t : f.kids('8')) {
            Node u = t.kid('U');
            if (u == null) continue;
            Type type = type(t, key(u));
            types.put(type.key, type);
        }
        Node e = f.kid('E');
        top = e != null ? circuit(e) : new Circuit(List.of(), List.of(), List.of(), null);
    }

    public static Cct parse(byte[] bytes) {
        return new Cct(Node.parse(bytes));
    }

    public static Cct read(Path file) throws IOException {
        return parse(Files.readAllBytes(file));
    }

    public byte[] toBytes() {
        return root.toBytes();
    }

    public void write(Path file) throws IOException {
        Files.write(file, toBytes());
    }

    /** All types of the file by key, in file order. Nameless types (74181 gates) have name "". */
    public Map<String, Type> types() {
        return types;
    }

    public Circuit top() {
        return top;
    }

    public Type typeOf(Device d) {
        return types.get(d.typeKey);
    }

    /**
     * Where a device's type coordinates (pin points, symbol) land in the circuit, as SVG matrix
     * {a, b, c, d, e, f}: x' = a x + c y + e, y' = b x + d y + f. Orientation code I = 8 (mirror top-bottom,
     * applied first) + rotation: 0 = 90° counter-clockwise on screen, 1 = 90° clockwise, 2 = 180°, 3 or missing
     * = none. The type's box (picture frame, rounded up to the 70 grid) is then moved so its top left is W.
     */
    public int[] placement(Device d) {
        int code = d.orientation.isEmpty() ? 3 : Integer.parseInt(d.orientation, 16);
        int[][] rot = {{0, 1, -1, 0}, {0, -1, 1, 0}, {-1, 0, 0, -1}, {1, 0, 0, 1}};   // {a, c, b, d}
        int[] r = rot[code & 3];
        int m = (code & 8) != 0 ? -1 : 1;   // mirror: y -> -y
        int a = r[0], c = r[1] * m, b = r[2], dd = r[3] * m;
        Type t = typeOf(d);
        int[] f = t == null ? null : Pict.frame(t);
        int w = 0, h = 0;
        if (f != null) {
            w = up70(f[2] - f[0]);
            h = up70(f[3] - f[1]);
        }
        // the box corner that ends up top left
        int e = d.x - Math.min(0, a * w) - Math.min(0, c * h), ff = d.y - Math.min(0, b * w) - Math.min(0, dd * h);
        return new int[] {a, b, c, dd, e, ff};
    }

    private static int up70(int v) {
        return (v + 69) / 70 * 70;
    }

    /**
     * Inner circuit of a subcircuit type, or null for library parts. Taken from the type itself,
     * else from an instance copy (files re-saved by LogicWorks may keep it only there).
     */
    public Circuit circuitOf(Type t) {
        Circuit c = withDevices(t.node.kid('E'));
        if (c != null) return c;
        List<Circuit> todo = new ArrayList<>(List.of(top));
        while (!todo.isEmpty()) {
            for (Device d : todo.removeLast().devices) {
                Circuit inner = withDevices(d.node.kid('E'));
                if (inner == null) continue;
                if (d.typeKey.equals(t.key)) return inner;
                todo.add(inner);
            }
        }
        return null;
    }

    private static Circuit withDevices(Node e) {
        if (e == null) return null;
        Circuit c = circuit(e);
        return c.devices.isEmpty() ? null : c;
    }

    private static String key(Node n) {
        return String.join(" ", n.atoms().split("\\s+"));
    }

    private static Type type(Node t, String key) {
        Node j = t.kid('j');
        String name = j == null ? "" : j.str().stripTrailing();
        List<Pin> pins = new ArrayList<>();
        Node list = t.kid('9');
        if (list != null) {
            for (Node p : list.kids('7')) {
                int[] w = ints(p.kid('W'));
                Node code = p.kid('\u0088'), len = p.kid('\u0095'), inv = p.kid('G'), h = p.kid('h');
                pins.add(new Pin(pins.size() + 1, h == null ? "?" : h.str(), w.length > 0 ? w[0] : 0, w.length > 1 ? w[1] : 0,
                        code == null ? 0 : Node.hex(code.atoms()), dir(p.kid('I')),
                        len == null ? 0x8C : Node.hex(len.atoms()), inv != null && inv.atoms().equals("1")));
            }
        }
        return new Type(key, name, List.copyOf(pins), t);
    }

    private static Dir dir(Node i) {
        if (i == null) return Dir.RIGHT;
        return switch (i.atoms()) {
            case "0" -> Dir.UP;
            case "1" -> Dir.DOWN;
            case "2" -> Dir.LEFT;
            default -> throw new CctFormatException("Unbekannte Pin-Richtung (I" + i.atoms() + ")", 0);
        };
    }

    private static Circuit circuit(Node e) {
        List<Device> devices = new ArrayList<>();
        List<Net> nets = new ArrayList<>();
        List<Bus> buses = new ArrayList<>();
        for (Node d : e.kids('<')) {
            Node w = d.kid('W'), x = d.kid('X'), i = d.kid('I');
            if (w == null || x == null) continue;   // instance-copy entries carry no position
            int[] xy = w.ints();
            Device dev = new Device(d.atoms(), key(x), (short) xy[0], (short) xy[1], i == null ? "" : i.atoms(), null, d);
            Node name = dev.nameNode();
            devices.add(name == null ? dev : new Device(dev.id, dev.typeKey, dev.x, dev.y, dev.orientation, name.str(), d));
        }
        for (Node b : e.kids('B')) {
            Node at = b.kid('@');
            if (at == null) continue;
            List<Segment> wires = new ArrayList<>();
            List<Attach> pins = new ArrayList<>();
            String name = groups(at, wires, pins);
            Integer level = null;
            Node bt = b.kid('`');
            if (bt != null) {
                String[] f = bt.atoms().split("\\s+");
                if (f.length > 1 && (f[1].equals("0") || f[1].equals("1"))) level = Integer.parseInt(f[1]);
            }
            nets.add(new Net(b.atoms(), name, level, List.copyOf(wires), List.copyOf(pins), b));
        }
        for (Node c : e.kids('C')) {
            Node at = c.kid('@');
            if (at == null) continue;
            List<Segment> wires = new ArrayList<>();
            List<Attach> pins = new ArrayList<>();
            String name = groups(at, wires, pins);
            Node d = c.kid('D');
            List<String> ids = d == null || d.atoms().isEmpty() ? List.of() : List.of(d.atoms().split("\\s+"));
            buses.add(new Bus(at.atoms(), name, List.copyOf(wires), ids, List.copyOf(pins), c));
        }
        return new Circuit(List.copyOf(devices), List.copyOf(nets), List.copyOf(buses), e);
    }

    /** Reads the drawn groups {@code (? ...)} of a net or bus; returns the first name found. */
    private static String groups(Node at, List<Segment> wires, List<Attach> pins) {
        String name = null;
        for (Node g : at.kids('?')) {
            if (name == null) name = label(g);
            for (Node s : g.kids('=')) {
                Segment seg = segment(s);
                if (seg != null) wires.add(seg);
            }
            for (Node a : g.kids('>')) {
                String[] y = a.kid('Y').atoms().split("\\s+");
                Node stub = a.kid('=');
                pins.add(new Attach(y[0], Node.hex(y[1]), label(a), stub == null ? null : segment(stub)));
            }
        }
        return name;
    }

    private static String label(Node n) {
        for (Node a : n.kids('\u0083')) if (a.kid('g') != null) return a.kid('g').str();
        return null;
    }

    private static Segment segment(Node s) {
        int[] v = s.ints();
        if (v.length != 4) return null;   // shortcut: only straight 2-point segments occur in known files
        Node g = s.kid('G');
        return new Segment((short) v[0], (short) v[1], (short) v[2], (short) v[3], g == null ? 0 : Node.hex(g.atoms()));
    }
    // coordinates are 16 bit: generated files may write -25076 as 9E0C, LogicWorks reads both the same

    private static int[] ints(Node n) {
        return n == null ? new int[0] : n.ints();
    }
}
