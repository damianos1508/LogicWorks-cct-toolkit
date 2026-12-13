package lwcct;

import static org.junit.jupiter.api.Assertions.*;

import java.nio.charset.StandardCharsets;
import org.junit.jupiter.api.Test;

class NodeTest {

    static Node parse(String s) {
        return Node.parse(s.getBytes(StandardCharsets.ISO_8859_1));
    }

    static String write(Node n) {
        return new String(n.toBytes(), StandardCharsets.ISO_8859_1);
    }

    @Test
    void tagAtomsAndChildren() {
        Node root = parse("(A12 -3F(B)(C7))");
        Node a = root.kid('A');
        assertEquals("12 -3F", a.atoms());
        assertEquals(2, a.kids().size());
        assertEquals("7", a.kid('C').atoms());
        assertEquals(-0x3F, Node.hex("-3F"));
    }

    @Test
    void hugeLengthIsAFormatErrorNotACrash() {
        for (String s : new String[] {"(g7FFFFFFF \"abc)", "(gFFFFFFFF \"abc)", "(r7FFFFFFF abc)"}) {
            CctFormatException e = assertThrows(CctFormatException.class, () -> parse(s), s);
            assertTrue(e.getMessage().contains("Laengenangabe"), e.getMessage());
        }
    }

    @Test
    void absurdNestingIsAFormatErrorNotAStackOverflow() {
        String s = "(F" + "(a".repeat(100_000) + ")".repeat(100_001);
        CctFormatException e = assertThrows(CctFormatException.class, () -> parse(s));
        assertTrue(e.getMessage().contains("verschachtelt"), e.getMessage());
        assertDoesNotThrow(() -> write(parse("(F" + "(a".repeat(200) + ")".repeat(201))));
    }

    @Test
    void lengthPrefixedStringMayContainParens() {
        Node g = parse("(g3 \"a)b)").kid('g');
        assertEquals("a)b", g.str());
    }

    @Test
    void stringWithSpaceBeforeLengthRoundTrips() {
        String s = "(j 3 \"abc)";
        assertEquals("abc", parse(s).kid('j').str());
        assertEquals(s, write(parse(s)));
    }

    @Test
    void blobsAreSkippedByLength() {
        Node r = parse("(r4 (()))").kid('r');
        assertEquals("(())", r.str());
        Node lib = parse("(\u008B3\"x)y)").kid('\u008B');
        assertEquals("x)y", lib.str());
    }

    @Test
    void roundTripKeepsEveryByte() {
        String s = "(F1 D(V(gA \"LogicWorks))\r\n(8(r2 \u0000ÿ)(h1 \"a))\u0000)\r\n";
        assertEquals(s, write(parse(s)));
    }

    @Test
    void changedStringGetsNewLength() {
        Node root = parse("(g3 \"abc)");
        root.kid('g').setStr("hello");
        assertEquals("(g5 \"hello)", write(root));
    }

    @Test
    void bytesAfterTheFirstRecordAreKeptAsTrailer() {
        // seen in .clf files: LogicWorks overwrites without truncating, old bytes stay behind
        String s = "(F(t(u)))0)(g2 \"xy)(~1)) )";
        Node root = parse(s);
        assertEquals(1, root.kids().size());
        assertEquals(s, write(root));
    }

    @Test
    void malformedInputIsRejected() {
        assertThrows(CctFormatException.class, () -> parse("(A(B)"));
        assertThrows(CctFormatException.class, () -> parse(")(A)"));
        assertThrows(CctFormatException.class, () -> parse("(g9 \"abc)"));
        assertThrows(CctFormatException.class, () -> parse("("));
    }
}
