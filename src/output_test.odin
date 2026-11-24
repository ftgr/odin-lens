package main

import "core:encoding/json"
import "core:strings"
import "core:testing"
import "index"

// Wire_Symbol mirrors the JSON tags on index.Symbol but keeps kind as a string
// so the test proves enum names are emitted instead of numbers.
Wire_Symbol :: struct {
	name:   string `json:"name"`,
	kind:   string `json:"kind"`,
	file:   string `json:"file"`,
	line:   int `json:"line"`,
	column: int `json:"column"`,
}

Wire_Report :: struct {
	root:         string `json:"root"`,
	file_count:   int `json:"file_count"`,
	symbol_count: int `json:"symbol_count"`,
	symbols:      []Wire_Symbol `json:"symbols"`,
}

// free_wire_report releases the strings and slice json.unmarshal allocated
// with context.allocator.
free_wire_report :: proc(report: ^Wire_Report) {
	delete(report.root, context.allocator)
	for sym in report.symbols {
		delete(sym.name, context.allocator)
		delete(sym.kind, context.allocator)
		delete(sym.file, context.allocator)
	}
	delete(report.symbols, context.allocator)
	report^ = {}
}

@(test)
render_symbols_json_envelope_test :: proc(t: ^testing.T) {
	symbols := []index.Symbol {
		{name = "build", kind = .Procedure, file = "src/main.odin", line = 12, column = 1},
		{name = "Flags", kind = .Bit_Set, file = "src/flags.odin", line = 3, column = 7},
	}
	stats := index.Walk_Stats {
		files   = 2,
		symbols = 2,
	}

	first, first_err := render_symbols_json("src", stats, symbols, context.allocator)
	if !testing.expectf(t, first_err == nil, "render_symbols_json: %v", first_err) {
		return
	}
	defer delete(first, context.allocator)

	// Two renders of the same input must be byte-identical (GUIDE M7).
	second, second_err := render_symbols_json("src", stats, symbols, context.allocator)
	if !testing.expectf(t, second_err == nil, "render_symbols_json: %v", second_err) {
		return
	}
	defer delete(second, context.allocator)
	testing.expect_value(t, string(first), string(second))

	report: Wire_Report
	decode_err := json.unmarshal(first, &report, allocator = context.allocator)
	if !testing.expectf(t, decode_err == nil, "json.unmarshal(%s): %v", first, decode_err) {
		return
	}
	defer free_wire_report(&report)

	testing.expect_value(t, report.root, "src")
	testing.expect_value(t, report.file_count, 2)
	testing.expect_value(t, report.symbol_count, 2)
	if !testing.expect_value(t, len(report.symbols), len(symbols)) {
		return
	}

	want_kinds := []string{"Procedure", "Bit_Set"}
	for sym, i in report.symbols {
		testing.expect_value(t, sym.name, symbols[i].name)
		testing.expect_value(t, sym.kind, want_kinds[i])
		testing.expect_value(t, sym.file, symbols[i].file)
		testing.expect_value(t, sym.line, symbols[i].line)
		testing.expect_value(t, sym.column, symbols[i].column)
	}
}

@(test)
render_symbols_json_empty_test :: proc(t: ^testing.T) {
	data, err := render_symbols_json("empty-dir", index.Walk_Stats{}, nil, context.allocator)
	if !testing.expectf(t, err == nil, "render_symbols_json: %v", err) {
		return
	}
	defer delete(data, context.allocator)

	output := string(data)
	// An empty index must not be null, so consumers can iterate the array.
	testing.expect(t, !strings.contains(output, `"symbols": null`), output)
	testing.expect(t, strings.contains(output, `"symbol_count": 0`), output)
}
