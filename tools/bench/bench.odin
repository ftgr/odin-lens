package main

import "../../src/index"
import "../../src/lexer"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"

PATH_BUFFER_SIZE :: 4096

main :: proc() {
	if len(os.args) < 3 {
		fmt.eprintln("usage: bench <lex|index|all> <root>")
		os.exit(2)
	}
	mode := os.args[1]
	root := os.args[2]

	switch mode {
	case "lex":
		run_lex(root)
	case "index":
		run_index(root)
	case "all":
		run_lex(root)
		run_index(root)
	case:
		fmt.eprintfln("bench: unknown mode %q", mode)
		os.exit(2)
	}
}

run_lex :: proc(root: string) {
	start := time.tick_now()
	files, bytes, tokens, ok := lex_tree(root)
	elapsed := time.duration_seconds(time.tick_since(start))
	if !ok {
		os.exit(1)
	}
	if elapsed > 0 {
		fmt.printf(
			"lex files=%d bytes=%d tokens=%d seconds=%.3f mb_per_s=%.1f tokens_per_s=%.0f\n",
			files,
			bytes,
			tokens,
			elapsed,
			f64(bytes) / (1024 * 1024) / elapsed,
			f64(tokens) / elapsed,
		)
	}
}

lex_tree :: proc(root: string) -> (files, bytes, tokens: int, ok: bool) {
	if !os.is_dir(root) {
		count, n, tok, file_ok := lex_file(root)
		return count, n, tok, file_ok
	}

	f, open_err := os.open(root, os.O_RDONLY)
	if open_err != nil {
		fmt.eprintfln("bench: open %s: %v", root, open_err)
		return 0, 0, 0, false
	}
	defer os.close(f)

	it := os.read_directory_iterator_create(f)
	defer os.read_directory_iterator_destroy(&it)

	for fi in os.read_directory_iterator(&it) {
		if err_path, iter_err := os.read_directory_iterator_error(&it); iter_err != nil {
			fmt.eprintfln("bench: %s: %v", err_path, iter_err)
			return files, bytes, tokens, false
		}
		if len(fi.name) == 0 || fi.name[0] == '.' || fi.type == .Symlink {
			continue
		}
		child_buf: [PATH_BUFFER_SIZE]u8
		child, child_ok := join_child(root, fi.name, child_buf[:])
		if !child_ok {
			fmt.eprintfln("bench: path too long under %s", root)
			return files, bytes, tokens, false
		}
		#partial switch fi.type {
		case .Directory:
			sub_files, sub_bytes, sub_tokens, sub_ok := lex_tree(child)
			if !sub_ok {
				return files, bytes, tokens, false
			}
			files += sub_files
			bytes += sub_bytes
			tokens += sub_tokens
		case .Regular:
			if !strings.has_suffix(fi.name, ".odin") {
				continue
			}
			one, n, tok, file_ok := lex_file(child)
			if !file_ok {
				return files, bytes, tokens, false
			}
			files += one
			bytes += n
			tokens += tok
		}
	}
	return files, bytes, tokens, true
}

lex_file :: proc(path: string) -> (files, bytes, tokens: int, ok: bool) {
	data, read_err := os.read_entire_file_from_path(path, context.temp_allocator)
	if read_err != nil {
		fmt.eprintfln("bench: read %s: %v", path, read_err)
		return 0, 0, 0, false
	}

	lex := lexer.lexer_init(string(data))
	count := 0
	for {
		tok := lexer.next(&lex)
		if tok.kind == .EOF {
			break
		}
		count += 1
	}
	if lex.error != .None {
		fmt.eprintfln("bench: lex %s: %v", path, lex.error)
		return 0, 0, 0, false
	}
	n := len(data)
	free_all(context.temp_allocator)
	return 1, n, count, true
}

run_index :: proc(root: string) {
	arenas: index.Index_Arenas
	index.index_arenas_init(&arenas, context.allocator)
	defer index.index_arenas_destroy(&arenas)

	idx, init_err := index.index_init(index.index_arenas_index_allocator(&arenas))
	if init_err != nil {
		fmt.eprintfln("bench: index_init: %v", init_err)
		os.exit(1)
	}
	defer index.index_destroy(&idx, index.index_arenas_index_allocator(&arenas))

	start := time.tick_now()
	stats, walk_err := index.index_path(root, &idx, &arenas)
	elapsed := time.duration_seconds(time.tick_since(start))
	if walk_err != nil {
		fmt.eprintfln("bench: index %s: %v", root, walk_err)
		os.exit(1)
	}
	if elapsed > 0 {
		fmt.printf(
			"index files=%d symbols=%d seconds=%.3f files_per_s=%.0f symbols_per_s=%.0f\n",
			stats.files,
			stats.symbols,
			elapsed,
			f64(stats.files) / elapsed,
			f64(stats.symbols) / elapsed,
		)
	}
}

join_child :: proc(parent, name: string, buf: []byte) -> (path: string, ok: bool) {
	separator := os.Path_Separator_String
	need := len(parent) + len(name)
	if len(parent) == 0 || parent[len(parent) - 1] != separator[0] {
		need += len(separator)
	}
	if need > len(buf) {
		return "", false
	}
	n := copy(buf, parent)
	if len(parent) == 0 || parent[len(parent) - 1] != separator[0] {
		n += copy(buf[n:], separator)
	}
	n += copy(buf[n:], name)
	return string(buf[:n]), true
}
