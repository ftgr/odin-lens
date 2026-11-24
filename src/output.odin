package main

import "core:encoding/json"
import "core:fmt"
import "core:mem"
import "core:strings"
import "index"
import "lexer"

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

// render_symbols_text formats symbols as `file:line:column<TAB>kind<TAB>name`,
// one per line, matching the text output contract in GUIDE 6.1. text is
// allocated with allocator and the caller frees it with delete(text, allocator).
render_symbols_text :: proc(
	symbols: []index.Symbol,
	allocator: mem.Allocator,
) -> (
	text: string,
	err: mem.Allocator_Error,
) {
	builder, builder_err := strings.builder_make(allocator)
	if builder_err != nil {
		return "", builder_err
	}

	for sym in symbols {
		fmt.sbprintf(
			&builder,
			"%s:%d:%d\t%v\t%s\n",
			sym.file,
			sym.line,
			sym.column,
			sym.kind,
			sym.name,
		)
	}
	return strings.to_string(builder), nil
}

// render_tokens_text formats tokens as `line:column<TAB>kind<TAB>quoted text`,
// one per line, matching the `tokens` output contract in GUIDE 6.1. text is
// allocated with allocator and the caller frees it with delete(text, allocator).
render_tokens_text :: proc(
	tokens: []lexer.Token,
	allocator: mem.Allocator,
) -> (
	text: string,
	err: mem.Allocator_Error,
) {
	builder, builder_err := strings.builder_make(allocator)
	if builder_err != nil {
		return "", builder_err
	}

	for tok in tokens {
		fmt.sbprintf(&builder, "%d:%d\t%v\t%q\n", tok.line, tok.column, tok.kind, tok.text)
	}
	return strings.to_string(builder), nil
}
