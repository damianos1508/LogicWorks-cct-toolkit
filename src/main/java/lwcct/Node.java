package lwcct;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * One record of the LogicWorks S-expression syntax: {@code (} + one tag byte + content + {@code )}.
 * Content is an ordered mix of raw text and child records, so writing a parsed tree gives back
 * the exact input bytes. Bytes are held as ISO-8859-1 chars (one char per byte).
 * See docs/FORMAT.md, section "Syntax".
 */
public final class Node {
    private static final Pattern BLOB = Pattern.compile("^([0-9A-F]+) ");
    private static final Pattern LIB_BLOB = Pattern.compile("^([0-9A-F]+)\"");
    private static final Pattern STRING = Pattern.compile("^( ?)([0-9A-F]+) \"");
    // real files nest under 20 deep; the writer and the model recurse, so stop absurd input here
    private static final int MAX_DEPTH = 1000;

    /** Tag byte; {@code '\0'} for the document root, which has no parentheses. */
    public final char tag;
    private String lead = "";   // optional space before the length of a string
    private String sep;         // text between length and payload: " \"", " " or "\""
    private String payload;     // length-prefixed string or blob, null if none
    private final List<Object> parts = new ArrayList<>();   // String (raw text) or Node

    private Node(char tag) {
        this.tag = tag;
    }

    /** Parses a whole file. The returned root holds the top-level records. */
    public static Node parse(byte[] bytes) {
        String s = new String(bytes, StandardCharsets.ISO_8859_1);
        int len = s.length();
        Node root = new Node('\0');
        List<Node> stack = new ArrayList<>(List.of(root));
        StringBuilder text = new StringBuilder();
        int pos = 0;
        while (pos < len) {
            char c = s.charAt(pos);
            Node cur = stack.getLast();
            if (c == '(' || c == ')') {
                cur.flushText(text);
            }
            if (c == '(') {
                if (pos + 1 >= len) throw new CctFormatException("'(' ohne Tag am Dateiende", pos);
                Node n = new Node(s.charAt(pos + 1));
                cur.parts.add(n);
                pos = n.readPayload(s, pos + 2);
                stack.add(n);
                if (stack.size() > MAX_DEPTH)
                    throw new CctFormatException("zu tief verschachtelt (ueber " + MAX_DEPTH + " Ebenen)", pos);
            } else if (c == ')') {
                if (stack.size() == 1) throw new CctFormatException("')' ohne passende '('", pos);
                stack.removeLast();
                pos++;
                if (stack.size() == 1) {   // end of the file's record: keep any leftover bytes verbatim
                    if (pos < len) root.parts.add(s.substring(pos));
                    return root;
                }
            } else {
                text.append(c);
                pos++;
            }
        }
        if (stack.size() > 1) throw new CctFormatException("Record '" + stack.getLast().tag + "' nicht geschlossen", len);
        root.flushText(text);
        return root;
    }

    private void flushText(StringBuilder text) {
        if (!text.isEmpty()) {
            parts.add(text.toString());
            text.setLength(0);
        }
    }

    /** Reads a length-prefixed payload right after the tag, if there is one; returns the new position. */
    private int readPayload(String s, int pos) {
        String ahead = s.substring(pos, Math.min(s.length(), pos + 16));
        Matcher m;
        int lenGroup;
        if (tag == 'r' && (m = BLOB.matcher(ahead)).find()) {
            sep = " ";
            lenGroup = 1;
        } else if (tag == '\u008B' && (m = LIB_BLOB.matcher(ahead)).find()) {
            sep = "\"";
            lenGroup = 1;
        } else if ((m = STRING.matcher(ahead)).find()) {
            lead = m.group(1);
            sep = " \"";
            lenGroup = 2;
        } else {
            return pos;
        }
        int start = pos + m.end();
        long end = start + Long.parseLong(m.group(lenGroup), 16);   // long: a corrupt length must not wrap around
        if (end > s.length()) throw new CctFormatException("Laengenangabe reicht ueber das Dateiende", pos);
        payload = s.substring(start, (int) end);
        return (int) end;
    }

    /** Serializes this record (for the root: the whole file). */
    public byte[] toBytes() {
        StringBuilder sb = new StringBuilder();
        write(sb);
        return sb.toString().getBytes(StandardCharsets.ISO_8859_1);
    }

    private void write(StringBuilder sb) {
        if (tag != '\0') sb.append('(').append(tag);
        if (payload != null) {
            sb.append(lead).append(Integer.toHexString(payload.length()).toUpperCase()).append(sep).append(payload);
        }
        for (Object p : parts) {
            if (p instanceof Node n) n.write(sb);
            else sb.append((String) p);
        }
        if (tag != '\0') sb.append(')');
    }

    /** Child records in file order. */
    public List<Node> kids() {
        List<Node> out = new ArrayList<>();
        for (Object p : parts) if (p instanceof Node n) out.add(n);
        return out;
    }

    /** Child records with the given tag. */
    public List<Node> kids(char tag) {
        return kids().stream().filter(n -> n.tag == tag).toList();
    }

    /** First child with the given tag, or null. */
    public Node kid(char tag) {
        for (Object p : parts) if (p instanceof Node n && n.tag == tag) return n;
        return null;
    }

    /** All raw text of this record outside child records, trimmed. */
    public String atoms() {
        StringBuilder sb = new StringBuilder();
        for (Object p : parts) if (p instanceof String t) sb.append(t);
        return sb.toString().strip();
    }

    /** The atoms as hex numbers, e.g. coordinates {@code (W8C -46)}. */
    public int[] ints() {
        String a = atoms();
        return a.isEmpty() ? new int[0] : Arrays.stream(a.split("\\s+")).mapToInt(Node::hex).toArray();
    }

    /** Length-prefixed string or blob content, or null. */
    public String str() {
        return payload;
    }

    /** Replaces the string content; the length prefix follows on write. */
    public void setStr(String value) {
        if (payload == null) throw new IllegalStateException("Record '" + tag + "' hat keinen String");
        payload = value;
    }

    /** LogicWorks number: hex, negative with leading "-". */
    public static int hex(String v) {
        try {
            return v.startsWith("-") ? -Integer.parseInt(v.substring(1), 16) : Integer.parseInt(v, 16);
        } catch (NumberFormatException e) {
            throw new CctFormatException("Keine Hexzahl: '" + v + "'");
        }
    }
}
