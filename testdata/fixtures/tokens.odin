package tokens

// line comment
/* block /* nested */ comment */

main :: proc() {
	x := 1_000 + 0x1F + 0b1010 + 0o755
	y := 1.5e-3 + 0hffff + 3i
	text := "a\"b\n\x41\u00e9"
	raw := `raw\n`
	triple := """one
two"""


	letter := 'é'
	if x < y && y >= 0 {
		x = x + 1
	}
	for i in 0 ..< 10 {
		_ = i
	}
}
