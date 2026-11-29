package main

import "core:bytes"
import "core:fmt"
import "core:log"
import "core:mem"
import "core:os"
import "core:strings"
import "index"
import "lexer"

// read_source reads the whole file at path into a buffer allocated with
// allocator. The caller owns data on success and frees it with
// delete(data, allocator). size is the length the OS reports for the file and
// equals len(data) when the whole read succeeds.
read_source :: proc(
	path: string,
	allocator: mem.Allocator,
) -> (
	data: []byte,
	size: i64,
	err: os.Error,
) {
	// 1. Open for reading.
	f, open_err := os.open(path, os.O_RDONLY)
	if open_err != nil {
		return nil, 0, open_err
	}

	// 2. Always close the handle. A close failure after a successful read must
	//    not leak the buffer, so free it here and still report an error.
	defer {
		if close_err := os.close(f); close_err != nil && err == nil {
			delete(data, allocator)
			data = nil
			size = 0
			err = close_err
		}
	}

	// 3. Ask the OS for the exact byte length.
	size, err = os.file_size(f)
	if err != nil {
		return nil, 0, err
	}
	// A negative size, or one that cannot be represented as int, is not a file
	// we can allocate for.
	if size < 0 || i64(int(size)) != size {
		return nil, 0, os.General_Error.Invalid_File
	}

	// 4. Allocate exactly that many bytes on the caller's allocator.
	buffer, alloc_err := make([]byte, int(size), allocator)
	if alloc_err != nil {
		return nil, 0, alloc_err
	}

	// 5. Read until the buffer is full; free it if the read fails.
	ok := false
	defer if !ok {
		delete(buffer, allocator)
	}

	bytes_read, read_err := os.read_full(f, buffer)
	if read_err != nil {
		return nil, 0, read_err
	}

	ok = true
	return buffer[:bytes_read], size, nil
}

// count_lines counts newline-terminated lines: an empty buffer has 0 lines,
// "a" has 1, "a\n" has 1 (no phantom line after the trailing newline), and
// "a\n\n" has 2. Only '\n' terminates a line, so each "\r\n" counts once and a
// lone '\r' is not a line break.
count_lines :: proc(data: []byte) -> int {
	if len(data) == 0 {
		return 0
	}

	newlines := bytes.count(data, []byte{'\n'})
	if data[len(data) - 1] != '\n' {
		return newlines + 1
	}
	return newlines
}

// run_tokens implements `tokens <file>`: read the file and dump its token
// stream as `line:column kind text`, one token per line. Exit codes follow
// GUIDE 6.1: 0 when the file was read and tokenized (even if the lexer recorded
// a lexical error), 1 when the file cannot be read, 2 for a usage error.
run_tokens :: proc(command: []string, allocator: mem.Allocator) -> int {
	// 1. Validate CLI arity: expects e.g. ["prog", "tokens", "<filepath>"].
	if len(command) != 3 {
		prog := len(command) > 0 ? command[0] : "odin-source-indexer"
		fmt.eprintfln("usage: %s tokens <file>", prog)
		return 2
	}

	filepath := command[2]

	// 2. Read the source file using the caller-supplied allocator.
	data, _, err := read_source(filepath, allocator)
	if err != nil {
		log.errorf("tokens: %s: %v", filepath, err)
		return 1
	}
	// Placed strictly after the error check so we never free a failed read.
	defer delete(data, allocator)

	// 3. Tokenize. string(data) is a view, not a copy, so every Token.text
	//    borrows this buffer and stays valid until the deferred delete.
	lex := lexer.lexer_init(string(data))

	// 4. Stream tokens through a bounded chunk buffer. This keeps peak memory
	//    low for large files without paying a write per token. The output
	//    contract is unchanged.
	builder, builder_err := strings.builder_make(allocator)
	if builder_err != nil {
		log.errorf("tokens: %s: %v", filepath, builder_err)
		return 1
	}
	defer strings.builder_destroy(&builder)
	for {
		tok := lexer.next(&lex)
		if tok.kind == .EOF {
			break
		}
		fmt.sbprintf(&builder, "%d:%d\t%v\t%q\n", tok.line, tok.column, tok.kind, tok.text)
		if strings.builder_len(builder) >= 256 * 1024 {
			if _, write_err := os.write_string(os.stdout, strings.to_string(builder));
			   write_err != nil {
				log.errorf("tokens: %s: %v", filepath, write_err)
				return 1
			}
			strings.builder_reset(&builder)
		}
	}
	if strings.builder_len(builder) > 0 {
		if _, write_err := os.write_string(os.stdout, strings.to_string(builder));
		   write_err != nil {
			log.errorf("tokens: %s: %v", filepath, write_err)
			return 1
		}
	}

	// 5. Lexical problems do not stop the scan: the invalid token is already in
	//    the stream, so report the first one on stderr and still succeed. The
	//    token dump is complete; GUIDE 6.1 reserves exit 1 for unreadable input.
	if lex.error != .None {
		log.errorf("tokens: %s:%d:%d: %v", filepath, lex.error_line, lex.error_column, lex.error)
	}

	return 0
}

// symbols_walk_error logs recoverable batch-index problems. It is the CLI
// boundary for the index package's error callback.
symbols_walk_error :: proc(
	user_data: rawptr,
	path: string,
	line, column: int,
	err: index.Index_Error,
) {
	_ = user_data
	if line > 0 {
		log.warnf("symbols: %s:%d:%d: %v", path, line, column, err)
	} else {
		log.warnf("symbols: %s: %v", path, err)
	}
}

// run_symbols implements `symbols <file-or-dir> [--json]`: index top-level
// declarations and print them as text (`file:line:column<TAB>kind<TAB>name`) or
// as the GUIDE 6.3 JSON envelope. Both modes sort by file, line, name, then
// column. Counters and warnings go to stderr. Exit codes: 0 when at least one
// symbol was found, 1 for an unreadable root or an empty index, 2 for a usage
// error.
run_symbols :: proc(command: []string, allocator: mem.Allocator) -> int {
	prog := len(command) > 0 ? command[0] : "odin-source-indexer"
	if len(command) < 2 {
		fmt.eprintfln("usage: %s symbols <file-or-dir> [--json]", prog)
		return 2
	}

	filepath, json_output, args_ok := parse_symbols_args(command[2:])
	if !args_ok {
		fmt.eprintfln("usage: %s symbols <file-or-dir> [--json]", prog)
		return 2
	}

	arenas: index.Index_Arenas
	index.index_arenas_init(&arenas, allocator)
	defer index.index_arenas_destroy(&arenas)

	index_allocator := index.index_arenas_index_allocator(&arenas)
	idx, index_err := index.index_init(index_allocator)
	if index_err != nil {
		log.errorf("symbols: %s: %v", filepath, index_err)
		return 1
	}
	defer index.index_destroy(&idx, index_allocator)

	stats, walk_err := index.index_path(
		filepath,
		&idx,
		&arenas,
		index.Walk_Options{on_error = symbols_walk_error},
	)
	if walk_err != nil {
		log.errorf("symbols: %s: %v", filepath, walk_err)
		return 1
	}

	index.sort_symbols(idx.symbols[:])

	if json_output {
		data, json_err := render_symbols_json(filepath, stats, idx.symbols[:], allocator)
		if json_err != nil {
			log.errorf("symbols: %s: %v", filepath, json_err)
			return 1
		}
		defer delete(data, allocator)
		fmt.printf("%s\n", string(data))
	} else {
		text, render_err := render_symbols_text(idx.symbols[:], allocator)
		if render_err != nil {
			log.errorf("symbols: %s: %v", filepath, render_err)
			return 1
		}
		defer delete(text, allocator)
		fmt.print(text)
	}

	log.infof("symbols: indexed %d file(s), %d symbol(s)", stats.files, stats.symbols)
	if stats.failures > 0 {
		log.warnf("symbols: %d file(s) or directory entries failed", stats.failures)
	}

	if len(idx.symbols) == 0 {
		log.errorf("symbols: %s: no declarations found", filepath)
		return 1
	}
	return 0
}
