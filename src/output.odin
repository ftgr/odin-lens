package main

import "core:encoding/json"
import "core:mem"
import "index"

// Symbols_Report is the JSON envelope from GUIDE 6.3. root is the path exactly
// as the user gave it, not a cleaned or absolute path.
Symbols_Report :: struct {
	root:         string `json:"root"`,
	file_count:   int `json:"file_count"`,
	symbol_count: int `json:"symbol_count"`,
	symbols:      []index.Symbol `json:"symbols"`,
}

// render_symbols_json encodes a Symbols_Report, pretty-printed, with enum names
// so kind is "Procedure" rather than its numeric value. data is allocated with
// allocator and the caller frees it with delete(data, allocator).
render_symbols_json :: proc(
	root: string,
	stats: index.Walk_Stats,
	symbols: []index.Symbol,
	allocator: mem.Allocator,
) -> (
	data: []byte,
	err: json.Marshal_Error,
) {
	report := Symbols_Report {
		root         = root,
		file_count   = stats.files,
		symbol_count = len(symbols),
		symbols      = symbols,
	}
	options := json.Marshal_Options {
		pretty         = true,
		use_enum_names = true,
	}
	return json.marshal(report, options, allocator)
}
