package index

import "core:mem"
import "core:slice"
import "core:strings"

// Symbol_Kind is the declaration category recorded at brace depth 0.
Symbol_Kind :: enum u8 {
	Package,
	Import,
	Procedure,
	Struct,
	Union,
	Enum,
	Bit_Set,
	Type,
	Constant,
	Variable,
}

// Symbol is one top-level declaration. name and file are owned by the Index
// that produced them; index_destroy frees both.
Symbol :: struct {
	name:   string `json:"name"`,
	kind:   Symbol_Kind `json:"kind"`,
	file:   string `json:"file"`,
	line:   int `json:"line"`,
	column: int `json:"column"`,
}

// sort_symbols puts symbols into the output contract's order: file, then line,
// then name, then column. The column tiebreak keeps the order total when one
// line declares the same name twice, so two runs over the same tree cannot
// disagree. The sort is in place because the Index owns the slice.
sort_symbols :: proc(symbols: []Symbol) {
	slice.sort_by(symbols, proc(a, b: Symbol) -> bool {
		if a.file != b.file {
			return a.file < b.file
		}
		if a.line != b.line {
			return a.line < b.line
		}
		if a.name != b.name {
			return a.name < b.name
		}
		return a.column < b.column
	})
}

// Index is an append-only collection of symbols. allocator owns the symbol
// slice, every name, and every file path; free it with index_destroy using the
// same allocator. With a region allocator (see Index_Arenas), index_destroy
// only zeroes the Index; destroy the arena to release the memory.
Index :: struct {
	symbols: [dynamic]Symbol,
}

// index_init returns an empty Index. The caller owns it and frees it with
// index_destroy(&idx, allocator), or with the owning arena.
index_init :: proc(allocator: mem.Allocator) -> (idx: Index, err: mem.Allocator_Error) {
	idx.symbols, err = make([dynamic]Symbol, allocator)
	return
}

// index_add clones name and file into allocator and appends a Symbol. On
// failure nothing is appended and no memory is leaked.
index_add :: proc(
	idx: ^Index,
	name: string,
	kind: Symbol_Kind,
	file: string,
	line, column: int,
	allocator: mem.Allocator,
) -> mem.Allocator_Error {
	owned_name, name_err := strings.clone(name, allocator)
	if name_err != nil {
		return name_err
	}
	owned_file, file_err := strings.clone(file, allocator)
	if file_err != nil {
		delete(owned_name, allocator)
		return file_err
	}

	_, append_err := append(
		&idx.symbols,
		Symbol{name = owned_name, kind = kind, file = owned_file, line = line, column = column},
	)
	if append_err != nil {
		delete(owned_name, allocator)
		delete(owned_file, allocator)
		return append_err
	}
	return nil
}

// index_destroy releases every owned string and the symbol slice. allocator
// must be the one passed to index_init and index_add.
//
// Region allocators (mem.Arena, mem.Dynamic_Arena) do not support individual
// frees. When allocator reports no .Free feature, this procedure only zeroes
// the Index; destroy the arena to release the memory.
index_destroy :: proc(idx: ^Index, allocator: mem.Allocator) {
	if .Free in mem.query_features(allocator) {
		for sym in idx.symbols {
			delete(sym.name, allocator)
			delete(sym.file, allocator)
		}
		// A dynamic array remembers the allocator it was created with.
		delete(idx.symbols)
	}
	idx^ = {}
}
