package main

import "core:log"
import "core:os"
import "core:testing"

@(test)
count_lines_cases :: proc(t: ^testing.T) {
	cases := []struct {
		input: string,
		want:  int,
	} {
		{"", 0},
		{"a", 1},
		{"a\n", 1},
		{"a\nb", 2},
		{"a\n\n", 2},
		{"\n", 1},
		{"a\nb\nc", 3},
		// CRLF counts as one line break; a lone '\r' counts as none.
		{"a\r\nb", 2},
		{"a\r\n", 1},
		{"a\r\nb\r\n", 2},
		{"a\rb", 1},
	}

	buffer: [64]byte
	for c in cases {
		n := copy(buffer[:], c.input)
		got := count_lines(buffer[:n])
		testing.expect_value(t, got, c.want, value_expr = c.input)
	}
}

@(test)
read_source_reads_file :: proc(t: ^testing.T) {
	path := ".odin-source-indexer-read-source.tmp"
	payload := "one\ntwo\nthree\n"

	write_err := os.write_entire_file_from_string(path, payload)
	defer os.remove(path)
	if !testing.expectf(t, write_err == nil, "could not write fixture %s: %v", path, write_err) {
		return
	}

	data, size, err := read_source(path, context.allocator)
	if !testing.expectf(t, err == nil, "read_source(%s): %v", path, err) {
		return
	}
	defer delete(data, context.allocator)

	testing.expect_value(t, size, i64(len(payload)))
	testing.expect_value(t, string(data), payload)
	testing.expect_value(t, count_lines(data), 3)
}

@(test)
read_source_missing_path :: proc(t: ^testing.T) {
	data, size, err := read_source(".odin-source-indexer-does-not-exist.tmp", context.allocator)
	testing.expect(t, err != nil, "a missing path must return an error")
	testing.expect(t, data == nil, "no data is returned on error")
	testing.expect_value(t, size, i64(0))
}

@(test)
read_source_empty_file :: proc(t: ^testing.T) {
	path := ".odin-source-indexer-empty.tmp"

	write_err := os.write_entire_file_from_string(path, "")
	defer os.remove(path)
	if !testing.expectf(t, write_err == nil, "could not write fixture %s: %v", path, write_err) {
		return
	}

	data, size, err := read_source(path, context.allocator)
	if !testing.expectf(t, err == nil, "read_source(%s): %v", path, err) {
		return
	}
	defer delete(data, context.allocator)

	testing.expect_value(t, size, i64(0))
	testing.expect_value(t, len(data), 0)
	testing.expect_value(t, count_lines(data), 0)
}

@(test)
run_tokens_exit_codes :: proc(t: ^testing.T) {
	// These calls report the expected failures through the logger; silence it
	// so the test output only shows real problems.
	old_logger := context.logger
	context.logger = log.nil_logger()
	defer context.logger = old_logger

	usage_code := run_tokens([]string{"odin-source-indexer", "tokens"}, context.allocator)
	testing.expect_value(t, usage_code, 2)

	io_code := run_tokens(
		[]string{"odin-source-indexer", "tokens", ".odin-source-indexer-does-not-exist.tmp"},
		context.allocator,
	)
	testing.expect_value(t, io_code, 1)

	// A readable file with a lexical error still exits 0: the token dump is
	// complete and the error is only a diagnostic on stderr.
	lex_path := ".odin-source-indexer-lex-error.tmp"
	write_err := os.write_entire_file_from_string(lex_path, "\"\\q\"")
	defer os.remove(lex_path)
	if !testing.expectf(
		t,
		write_err == nil,
		"could not write fixture %s: %v",
		lex_path,
		write_err,
	) {
		return
	}
	lex_code := run_tokens([]string{"odin-source-indexer", "tokens", lex_path}, context.allocator)
	testing.expect_value(t, lex_code, 0)
}

@(test)
run_symbols_exit_codes :: proc(t: ^testing.T) {
	// Expected failures are logged; silence the logger so only real test
	// problems appear in the output.
	old_logger := context.logger
	context.logger = log.nil_logger()
	defer context.logger = old_logger

	usage_code := run_symbols([]string{"odin-source-indexer", "symbols"}, context.allocator)
	testing.expect_value(t, usage_code, 2)

	io_code := run_symbols(
		[]string{"odin-source-indexer", "symbols", ".odin-source-indexer-does-not-exist.tmp"},
		context.allocator,
	)
	testing.expect_value(t, io_code, 1)

	symbol_path := ".odin-source-indexer-symbols.tmp"
	write_err := os.write_entire_file_from_string(
		symbol_path,
		"package demo\n\nName :: struct {}\n",
	)
	defer os.remove(symbol_path)
	if !testing.expectf(
		t,
		write_err == nil,
		"could not write fixture %s: %v",
		symbol_path,
		write_err,
	) {
		return
	}
	ok_code := run_symbols(
		[]string{"odin-source-indexer", "symbols", symbol_path},
		context.allocator,
	)
	testing.expect_value(t, ok_code, 0)

	// An empty file indexes nothing, which GUIDE 6.1 treats as failure.
	empty_path := ".odin-source-indexer-symbols-empty.tmp"
	empty_err := os.write_entire_file_from_string(empty_path, "")
	defer os.remove(empty_path)
	if !testing.expectf(
		t,
		empty_err == nil,
		"could not write fixture %s: %v",
		empty_path,
		empty_err,
	) {
		return
	}
	empty_code := run_symbols(
		[]string{"odin-source-indexer", "symbols", empty_path},
		context.allocator,
	)
	testing.expect_value(t, empty_code, 1)

	// JSON mode still emits a valid envelope, but an empty index is failure.
	empty_json_code := run_symbols(
		[]string{"odin-source-indexer", "symbols", empty_path, "--json"},
		context.allocator,
	)
	testing.expect_value(t, empty_json_code, 1)

	// A directory tree is indexed the same way as a single file.
	temp, temp_err := os.temp_directory(context.allocator)
	if !testing.expectf(t, temp_err == nil, "temp_directory: %v", temp_err) {
		return
	}
	defer delete(temp, context.allocator)

	dir_path, join_err := os.join_path(
		{temp, "odin-source-indexer-symbols-dir"},
		context.allocator,
	)
	if !testing.expectf(t, join_err == nil, "join_path: %v", join_err) {
		return
	}
	defer delete(dir_path, context.allocator)
	_ = os.remove_all(dir_path)
	if make_err := os.make_directory_all(dir_path); make_err != nil {
		testing.expectf(t, false, "make_directory_all(%s): %v", dir_path, make_err)
		return
	}
	defer os.remove_all(dir_path)

	dir_file, file_err := os.join_path({dir_path, "a.odin"}, context.allocator)
	if !testing.expectf(t, file_err == nil, "join_path(a.odin): %v", file_err) {
		return
	}
	defer delete(dir_file, context.allocator)
	if dir_write_err := os.write_entire_file_from_string(dir_file, "package demo\n\nDir :: 1\n");
	   dir_write_err != nil {
		testing.expectf(t, false, "write %s: %v", dir_file, dir_write_err)
		return
	}

	dir_code := run_symbols(
		[]string{"odin-source-indexer", "symbols", dir_path},
		context.allocator,
	)
	testing.expect_value(t, dir_code, 0)
}

@(test)
parse_symbols_args_test :: proc(t: ^testing.T) {
	cases := []struct {
		args:      []string,
		want_path: string,
		want_json: bool,
		want_ok:   bool,
	} {
		{[]string{"src"}, "src", false, true},
		{[]string{"src", "--json"}, "src", true, true},
		{[]string{"--json", "src"}, "src", true, true},
		{[]string{}, "", false, false},
		{[]string{"--json"}, "", true, false},
		{[]string{"a", "b"}, "", false, false},
		{[]string{"a", "--jsn"}, "", false, false},
		{[]string{"a", "--json", "--json"}, "", false, false},
	}
	for c in cases {
		path, json_output, ok := parse_symbols_args(c.args)
		testing.expectf(
			t,
			path == c.want_path && json_output == c.want_json && ok == c.want_ok,
			"parse_symbols_args(%v) = (%q, %v, %v), want (%q, %v, %v)",
			c.args,
			path,
			json_output,
			ok,
			c.want_path,
			c.want_json,
			c.want_ok,
		)
	}
}

@(test)
run_symbols_json_flag_test :: proc(t: ^testing.T) {
	old_logger := context.logger
	context.logger = log.nil_logger()
	defer context.logger = old_logger

	path := ".odin-source-indexer-symbols-json.tmp"
	write_err := os.write_entire_file_from_string(path, "package demo\n\nName :: struct {}\n")
	defer os.remove(path)
	if !testing.expectf(t, write_err == nil, "could not write fixture %s: %v", path, write_err) {
		return
	}

	// The flag is accepted on either side of the path.
	arg_sets := [][]string {
		{"odin-source-indexer", "symbols", path, "--json"},
		{"odin-source-indexer", "symbols", "--json", path},
	}
	for args in arg_sets {
		code := run_symbols(args, context.allocator)
		testing.expectf(t, code == 0, "run_symbols(%v) = %d, want 0", args, code)
	}

	bad_code := run_symbols(
		[]string{"odin-source-indexer", "symbols", path, "--jsn"},
		context.allocator,
	)
	testing.expect_value(t, bad_code, 2)
}

@(test)
run_serve_rejects_arguments :: proc(t: ^testing.T) {
	old_logger := context.logger
	context.logger = log.nil_logger()
	defer context.logger = old_logger

	code := run_serve([]string{"odin-source-indexer", "serve", "extra"}, context.allocator)
	testing.expect_value(t, code, 2)
}
