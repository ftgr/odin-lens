package main

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "index"
import "lexer"

// next_line splits text at the next newline, returning the line and the index
// just after it. It never allocates.
next_line :: proc(text: string, start: int) -> (line: string, next: int) {
	for i in start ..< len(text) {
		if text[i] == '\n' {
			return text[start:i], i + 1
		}
	}
	return text[start:], len(text)
}

// golden_diff describes the first 20 differing lines of want and got. The
// returned string owns the builder's buffer and is freed by the caller.
golden_diff :: proc(want, got: string) -> (diff: string) {
	builder, builder_err := strings.builder_make(context.allocator)
	if builder_err != nil {
		return ""
	}

	want_i, got_i := 0, 0
	line := 1
	shown := 0
	for want_i < len(want) || got_i < len(got) {
		want_line, next_want := next_line(want, want_i)
		got_line, next_got := next_line(got, got_i)
		if want_line != got_line {
			fmt.sbprintf(&builder, "  line %d:\n  - %s\n  + %s\n", line, want_line, got_line)
			shown += 1
			if shown == 20 {
				fmt.sbprintf(&builder, "  ... (more differences omitted)\n")
				break
			}
		}
		want_i = next_want
		got_i = next_got
		line += 1
	}
	return strings.to_string(builder)
}

// expect_golden compares got with the committed expected output. On mismatch it
// fails with a compact line diff instead of printing to stdout.
expect_golden :: proc(t: ^testing.T, path, got: string) {
	want, read_err := os.read_entire_file_from_path(path, context.allocator)
	if !testing.expectf(t, read_err == nil, "read golden %s: %v", path, read_err) {
		return
	}
	defer delete(want, context.allocator)

	if string(want) == got {
		return
	}

	diff := golden_diff(string(want), got)
	defer delete(diff, context.allocator)
	if diff == "" {
		testing.expectf(t, false, "golden mismatch in %s (run make golden)", path)
		return
	}
	testing.expectf(t, false, "golden mismatch in %s (run make golden):\n%s", path, diff)
}

@(test)
symbols_golden_test :: proc(t: ^testing.T) {
	root := "testdata/fixtures/symbols"
	if !testing.expectf(t, os.is_dir(root), "missing fixture directory %s", root) {
		return
	}

	arenas: index.Index_Arenas
	index.index_arenas_init(&arenas, context.allocator)
	defer index.index_arenas_destroy(&arenas)

	index_allocator := index.index_arenas_index_allocator(&arenas)
	idx, init_err := index.index_init(index_allocator)
	if !testing.expectf(t, init_err == nil, "index_init: %v", init_err) {
		return
	}
	defer index.index_destroy(&idx, index_allocator)

	_, walk_err := index.index_path(root, &idx, &arenas)
	if !testing.expectf(t, walk_err == nil, "index_path(%s): %v", root, walk_err) {
		return
	}
	if !testing.expect(t, len(idx.symbols) > 0, "fixture produced no symbols") {
		return
	}

	index.sort_symbols(idx.symbols[:])
	got, render_err := render_symbols_text(idx.symbols[:], context.allocator)
	if !testing.expectf(t, render_err == nil, "render_symbols_text: %v", render_err) {
		return
	}
	defer delete(got, context.allocator)

	expect_golden(t, "testdata/golden/symbols.tsv", got)
}

@(test)
tokens_golden_test :: proc(t: ^testing.T) {
	path := "testdata/fixtures/tokens.odin"
	data, read_err := os.read_entire_file_from_path(path, context.allocator)
	if !testing.expectf(t, read_err == nil, "read %s: %v", path, read_err) {
		return
	}
	defer delete(data, context.allocator)

	lex := lexer.lexer_init(string(data))
	tokens, tokenize_err := lexer.tokenize(&lex, context.allocator)
	if !testing.expectf(t, tokenize_err == nil, "tokenize %s: %v", path, tokenize_err) {
		return
	}
	defer delete(tokens, context.allocator)
	if !testing.expect_value(t, lex.error, lexer.Lex_Error.None) {
		return
	}

	got, render_err := render_tokens_text(tokens, context.allocator)
	if !testing.expectf(t, render_err == nil, "render_tokens_text: %v", render_err) {
		return
	}
	defer delete(got, context.allocator)

	expect_golden(t, "testdata/golden/tokens.tsv", got)
}
