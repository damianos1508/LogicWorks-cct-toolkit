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
    // record tags outside ASCII; the printable ones are used literally
    private static final char TAG_NAME_POSITION = '\u0082';
    private static final char TAG_ATTRIBUTE = '\u0083';
    private static final char TAG_ATTRIBUTE_ID = '\u0084';
    private static final char TAG_PIN_CODE = '\u0088';
    private static final char TAG_JUSTIFICATION = '\u0091';
    private static final char TAG_PIN_LENGTH = '\u0095';

    /** Marks the attribute record that holds the visible device name. */
    private static final String DEVICE_NAME = "151106";
    private static final int DEFAULT_PIN_LENGTH = 0x8C;

    public final Node root;
    private final Map<String, Type> types = new LinkedHashMap<>();
    private final Circuit top;

    public enum Dir { RIGHT, LEFT, DOWN, UP }

    public record Point(int x, int y) {}

    /** Where type coordinates land in the circuit, as SVG matrix: x' = a x + c y + e, y' = b x + d y + f. */
    public record Placement(int a, int b, int c, int d, int e, int f) {
        public Point apply(int x, int y) {
            return new Point(a * x + c * y + e, b * x + d * y + f);
        }
    }

    /** Type pin; number is 1-based and is what attaches refer to. code: docs/FORMAT.md, table of pin codes. */
    public record Pin(int number, String name, int x, int y, int code, Dir dir, int len, boolean inverted) {
        static final int INPUT = 0, OUTPUT = 1, TRI_STATE = 2, SOURCE = 3, BUS = 7, GROUND = 8, PLUS_5V = 9;

        /** Pin drives its net. */
        public boolean isOutput() {
            return switch (code) {
                case OUTPUT, TRI_STATE, SOURCE, BUS, GROUND, PLUS_5V -> true;
                default -> false;
            };
        }

        /** Pin of a Ground or +5V symbol. */
        public boolean isSupply() {
            return code == GROUND || code == PLUS_5V;
        }
    }

    /** Part type (symbol); key is "group index" as in {@code (U g i)}, referenced by {@code (X g i)}. */
    public record Type(String key, String name, List<Pin> pins, Node node) {
        /** Pin by its 1-based number, or null. */
        public Pin pin(int number) {
            return number >= 1 && number <= pins.size() ? pins.get(number - 1) : null;
        }

        /** Breakouts only draw the way from a bus to its signals. */
        public boolean isBreakout() {
            return pins.stream().anyMatch(p -> p.code == Pin.BUS);
        }
    }

    /** Placed part. orientation is the raw {@code (I..)} value: "" normal, "A" mirrored, others rotated. */
    public record Device(String id, String typeKey, int x, int y, String orientation, String name, Node node) {
        /** The string node holding the device name, or null if it has none. */
        public Node nameNode() {
            Node attribute = nameAttribute(node);
            return attribute == null ? null : attribute.kid('g');
        }

        /** Where LogicWorks draws the name, or null if the file stores no position. */
        NameSpot nameSpot() {
            Node attribute = nameAttribute(node);
            Node position = attribute == null ? null : attribute.kid(TAG_NAME_POSITION);
            Node box = position == null ? null : position.kid('^');
            if (box == null || box.kid('W') == null || box.kid(TAG_JUSTIFICATION) == null) return null;
            return new NameSpot(point(box.kid('W')), Node.hex(box.kid(TAG_JUSTIFICATION).atoms()));
        }

        /** Attribute value by attribute id (hex, e.g. "37" = Delay.Dev), or null. */
        String attribute(String attributeId) {
            for (Node a : node.kids(TAG_ATTRIBUTE)) {
                Node idNode = a.kid(TAG_ATTRIBUTE_ID);
                if (idNode != null && idNode.atoms().equals(attributeId) && a.kid('g') != null) return a.kid('g').str();
            }
            return null;
        }
    }

    /** Position of a drawn name. justification: bit 0 = centred vertically, 2 = left, 4 = right, both = centred. */
    record NameSpot(Point at, int justification) {}

    /** Straight line, points ascending. flags: 1/2 junction dot at point 1/2, 0x1000/0x2000 bus ends. */
    public record Segment(int x1, int y1, int x2, int y2, int flags) {
        private static final int DOT_AT_1 = 1, DOT_AT_2 = 2, BODY_AT_2 = 0x10;

        /** Ends of the line that carry a junction dot. */
        public List<Point> dots() {
            List<Point> dots = new ArrayList<>();
            if ((flags & DOT_AT_1) != 0) dots.add(new Point(x1, y1));
            if ((flags & DOT_AT_2) != 0) dots.add(new Point(x2, y2));
            return dots;
        }

        /** For a pin stub: the end at the part. */
        public Point bodyEnd() {
            return (flags & BODY_AT_2) != 0 ? new Point(x2, y2) : new Point(x1, y1);
        }

        /** For a pin stub: the end where the wire starts. */
        public Point tip() {
            return (flags & BODY_AT_2) != 0 ? new Point(x1, y1) : new Point(x2, y2);
        }
    }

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

    /** What a net or bus draws: first label, lines and connected pins. */
    private record Drawing(String name, List<Segment> wires, List<Attach> pins) {}

    private Cct(Node root) {
        this.root = root;
        Node file = root.kid('F');
        if (file == null) throw new CctFormatException("Kein (F-Record: keine LogicWorks-Datei");
        for (Node t : file.kids('8')) {
            Node u = t.kid('U');
            if (u == null) continue;
            Type type = type(t, key(u));
            types.put(type.key, type);
        }
        Node circuit = file.kid('E');
        top = circuit != null ? circuit(circuit) : new Circuit(List.of(), List.of(), List.of(), null);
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
     * Where a device's type coordinates (pin points, symbol) land in the circuit. Orientation code I = 8 (mirror
     * top-bottom, applied first) + rotation: 0 = 90° counter-clockwise on screen, 1 = 90° clockwise, 2 = 180°,
     * 3 or missing = none. The type's box (picture frame, rounded up to the 70 grid) is then moved so its top left
     * is the device position.
     */
    public Placement placement(Device device) {
        int code = device.orientation.isEmpty() ? 3 : Node.hex(device.orientation);
        int mirror = (code & 8) != 0 ? -1 : 1;
        Placement turned = switch (code & 3) {
            case 0 -> new Placement(0, -1, mirror, 0, 0, 0);
            case 1 -> new Placement(0, 1, -mirror, 0, 0, 0);
            case 2 -> new Placement(-1, 0, 0, -mirror, 0, 0);
            default -> new Placement(1, 0, 0, mirror, 0, 0);
        };
        Type type = typeOf(device);
        int[] frame = type == null ? null : Pict.frame(type);
        int width = frame == null ? 0 : roundUpToGrid(frame[2] - frame[0]);
        int height = frame == null ? 0 : roundUpToGrid(frame[3] - frame[1]);
        Point corner = turned.apply(width, height);   // opposite the origin; right angles only, so x and y are independent
        return new Placement(turned.a, turned.b, turned.c, turned.d,
                device.x - Math.min(0, corner.x), device.y - Math.min(0, corner.y));
    }

    private static int roundUpToGrid(int v) {
        return (v + 69) / 70 * 70;
    }

    /**
     * Inner circuit of a subcircuit type, or null for library parts. Taken from the type itself,
     * else from an instance copy (files re-saved by LogicWorks may keep it only there).
     */
    public Circuit circuitOf(Type type) {
        Circuit own = circuitWithDevices(type.node.kid('E'));
        if (own != null) return own;
        List<Circuit> todo = new ArrayList<>(List.of(top));
        while (!todo.isEmpty()) {
            for (Device d : todo.removeLast().devices) {
                Circuit inner = circuitWithDevices(d.node.kid('E'));
                if (inner == null) continue;
                if (d.typeKey.equals(type.key)) return inner;
                todo.add(inner);
            }
        }
        return null;
    }

    private static Circuit circuitWithDevices(Node e) {
        if (e == null) return null;
        Circuit c = circuit(e);
        return c.devices.isEmpty() ? null : c;
    }

    // ------------------------------------------------------------------ records -> model

    private static Type type(Node t, String key) {
        Node name = t.kid('j');
        Node list = t.kid('9');
        List<Pin> pins = new ArrayList<>();
        if (list != null) for (Node p : list.kids('7')) pins.add(pin(p, pins.size() + 1));
        return new Type(key, name == null ? "" : string(name).stripTrailing(), List.copyOf(pins), t);
    }

    private static Pin pin(Node p, int number) {
        Node name = p.kid('h'), position = p.kid('W'), inverted = p.kid('G');
        Node code = p.kid(TAG_PIN_CODE), length = p.kid(TAG_PIN_LENGTH);
        Point at = position == null ? new Point(0, 0) : point(position);
        return new Pin(number, name == null ? "?" : string(name), at.x, at.y,
                code == null ? Pin.INPUT : Node.hex(code.atoms()), direction(p.kid('I')),
                length == null ? DEFAULT_PIN_LENGTH : Node.hex(length.atoms()), inverted != null && inverted.atoms().equals("1"));
    }

    private static Dir direction(Node i) {
        if (i == null) return Dir.RIGHT;
        return switch (i.atoms()) {
            case "0" -> Dir.UP;
            case "1" -> Dir.DOWN;
            case "2" -> Dir.LEFT;
            default -> throw new CctFormatException("Unbekannte Pin-Richtung (I" + i.atoms() + ")");
        };
    }

    private static Circuit circuit(Node e) {
        List<Device> devices = new ArrayList<>();
        for (Node d : e.kids('<'))
            if (d.kid('W') != null && d.kid('X') != null) devices.add(device(d));   // instance-copy entries carry no position
        List<Net> nets = new ArrayList<>();
        for (Node b : e.kids('B')) if (b.kid('@') != null) nets.add(net(b));
        List<Bus> buses = new ArrayList<>();
        for (Node c : e.kids('C')) if (c.kid('@') != null) buses.add(bus(c));
        return new Circuit(List.copyOf(devices), List.copyOf(nets), List.copyOf(buses), e);
    }

    private static Device device(Node d) {
        Point at = point(d.kid('W'));
        Node orientation = d.kid('I'), name = nameAttribute(d);
        return new Device(d.atoms(), key(d.kid('X')), at.x, at.y, orientation == null ? "" : orientation.atoms(),
                name == null ? null : string(name.kid('g')), d);
    }

    private static Node nameAttribute(Node device) {
        for (Node a : device.kids(TAG_ATTRIBUTE)) {
            Node g = a.kid('G');
            if (g != null && g.atoms().equals(DEVICE_NAME) && a.kid('g') != null) return a;
        }
        return null;
    }

    private static Net net(Node b) {
        Drawing drawing = drawing(b.kid('@'));
        return new Net(b.atoms(), drawing.name, savedLevel(b.kid('`')), drawing.wires, drawing.pins, b);
    }

    private static Integer savedLevel(Node state) {
        if (state == null) return null;
        String[] fields = state.atoms().split("\\s+");
        return fields.length > 1 && fields[1].matches("[01]") ? Integer.valueOf(fields[1]) : null;
    }

    private static Bus bus(Node c) {
        Node at = c.kid('@'), signals = c.kid('D');
        Drawing drawing = drawing(at);
        List<String> netIds = signals == null || signals.atoms().isEmpty() ? List.of() : List.of(signals.atoms().split("\\s+"));
        return new Bus(at.atoms(), drawing.name, drawing.wires, netIds, drawing.pins, c);
    }

    /** Reads the drawn groups {@code (? ...)} of a net or bus. */
    private static Drawing drawing(Node at) {
        String name = null;
        List<Segment> wires = new ArrayList<>();
        List<Attach> pins = new ArrayList<>();
        for (Node group : at.kids('?')) {
            if (name == null) name = label(group);
            for (Node s : group.kids('=')) {
                Segment wire = segment(s);
                if (wire != null) wires.add(wire);
            }
            for (Node a : group.kids('>')) pins.add(attach(a));
        }
        return new Drawing(name, List.copyOf(wires), List.copyOf(pins));
    }

    private static Attach attach(Node a) {
        Node reference = a.kid('Y'), stub = a.kid('=');
        String[] deviceAndPin = reference == null ? new String[0] : reference.atoms().split("\\s+");
        if (deviceAndPin.length < 2) throw new CctFormatException("Anschluss ohne Bauteil und Pin im Record 'Y'");
        return new Attach(deviceAndPin[0], Node.hex(deviceAndPin[1]), label(a), stub == null ? null : segment(stub));
    }

    private static String label(Node n) {
        for (Node a : n.kids(TAG_ATTRIBUTE)) if (a.kid('g') != null) return string(a.kid('g'));
        return null;
    }

    private static Segment segment(Node s) {
        int[] v = s.ints();
        if (v.length != 4) return null;   // shortcut: only straight 2-point segments occur in known files
        Node flags = s.kid('G');
        return new Segment((short) v[0], (short) v[1], (short) v[2], (short) v[3], flags == null ? 0 : Node.hex(flags.atoms()));
    }

    /** Coordinates are 16 bit: generated files may write -25076 as 9E0C, LogicWorks reads both the same. */
    private static Point point(Node w) {
        int[] v = w.ints();
        if (v.length < 2) throw new CctFormatException("Koordinate unvollstaendig: '" + w.atoms() + "'");
        return new Point((short) v[0], (short) v[1]);
    }

    private static String string(Node n) {
        if (n.str() == null) throw new CctFormatException("Record '" + n.tag + "' ohne Text");
        return n.str();
    }

    private static String key(Node n) {
        return String.join(" ", n.atoms().split("\\s+"));
    }
}
