package fixtures

import "core:fmt"
import util "core:strings"
import "vendor:foo/bar"

// Every top-level declaration kind in GUIDE 6.2 appears once in this package.
Thing :: struct {
	field: int,
}

Choice :: union {
	int,
	string,
}

Color :: enum {
	Red,
	Green,
}

Flags :: bit_set[0 ..< 8;u8]

Id :: distinct int
Names :: map[string]int
List :: [dynamic]int
Pointer :: ^int
Answer :: 42
name: string
counter := 0
fast_add :: #force_inline proc(a: int) -> int {return a}

foreign import foreign_lib "lib"

// Nested declarations are ignored: extraction only records depth 0.
add :: proc(a, b: int) -> int {
	Local :: 1
	return a + b
}
