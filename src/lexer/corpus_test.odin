package lexer

import "core:os"
import "core:strings"
import "core:testing"

// ODIN_CORPUS is supplied by the Makefile from `odin root`; see `make test`.
CORPUS_PATH :: #config(ODIN_CORPUS, "")

Corpus_Stats :: struct {
	files:  int,
	tokens: int,
}

// check_corpus_file reads and tokenizes one file, reporting the first problem
// with its position. Defers are scoped to this helper so the walk does not hold
// every file's buffer until the end.
check_corpus_file :: proc(t: ^testing.T, path: string) -> (tokens: int, ok: bool) {
	data, read_err := os.read_entire_file_from_path(path, context.allocator)
	if !testing.expectf(t, read_err == nil, "read %s: %v", path, read_err) {
		return 0, false
	}
	defer delete(data, context.allocator)

	lex := lexer_init(string(data))
	toks, tokenize_err := tokenize(&lex, context.allocator)
	if !testing.expectf(t, tokenize_err == nil, "tokenize %s: %v", path, tokenize_err) {
		return 0, false
	}
	defer delete(toks, context.allocator)

	if lex.error != .None {
		return 0, testing.expectf(
			t,
			false,
			"%s:%d:%d: %v",
			path,
			lex.error_line,
			lex.error_column,
			lex.error,
		)
	}

	for tok in toks {
		if tok.kind == .Invalid {
			return 0, testing.expectf(
				t,
				false,
				"%s:%d:%d: invalid token %q",
				path,
				tok.line,
				tok.column,
				tok.text,
			)
		}
	}
	return len(toks), true
}

walk_corpus_entry :: proc(
	t: ^testing.T,
	path: string,
	kind: os.File_Type,
) -> (
	stats: Corpus_Stats,
	ok: bool,
) {
	#partial switch kind {
	case .Directory:
		return walk_corpus(t, path)
	case .Regular:
		if !strings.has_suffix(path, ".odin") {
			return {}, true
		}
		tokens, file_ok := check_corpus_file(t, path)
		return Corpus_Stats{files = 1, tokens = tokens}, file_ok
	}
	return {}, true
}

// walk_corpus tokenizes every .odin file under dir. It mirrors the production
// walker: hidden entries and symlinks are skipped so a symlink cycle cannot
// recurse forever.
walk_corpus :: proc(t: ^testing.T, dir: string) -> (stats: Corpus_Stats, ok: bool) {
	f, open_err := os.open(dir, os.O_RDONLY)
	if !testing.expectf(t, open_err == nil, "open %s: %v", dir, open_err) {
		return {}, false
	}
	defer {
		if close_err := os.close(f); close_err != nil {
			testing.expectf(t, false, "close %s: %v", dir, close_err)
		}
	}

	it := os.read_directory_iterator_create(f)
	defer os.read_directory_iterator_destroy(&it)

	for fi in os.read_directory_iterator(&it) {
		if err_path, iter_err := os.read_directory_iterator_error(&it); iter_err != nil {
			return stats, testing.expectf(t, false, "read %s: %v", err_path, iter_err)
		}
		if len(fi.name) == 0 || fi.name[0] == '.' || fi.type == .Symlink {
			continue
		}

		child, join_err := os.join_path({dir, fi.name}, context.allocator)
		if !testing.expectf(t, join_err == nil, "join %s/%s: %v", dir, fi.name, join_err) {
			return stats, false
		}

		entry, entry_ok := walk_corpus_entry(t, child, fi.type)
		delete(child, context.allocator)
		if !entry_ok {
			return stats, false
		}
		stats.files += entry.files
		stats.tokens += entry.tokens
	}

	if _, iter_err := os.read_directory_iterator_error(&it); iter_err != nil {
		return stats, testing.expectf(t, false, "read %s: %v", dir, iter_err)
	}
	return stats, true
}

@(test)
stdlib_corpus_test :: proc(t: ^testing.T) {
	env_corpus := ""
	defer delete(env_corpus, context.allocator)

	corpus := CORPUS_PATH
	if corpus == "" {
		env_corpus = os.get_env("ODIN_CORPUS", context.allocator)
		corpus = env_corpus
	}
	if !testing.expectf(
		t,
		corpus != "",
		"ODIN_CORPUS is not set; run make test or pass -define:ODIN_CORPUS=<stdlib>/core",
	) {
		return
	}
	if !testing.expectf(t, os.is_dir(corpus), "corpus is not a directory: %s", corpus) {
		return
	}

	stats, ok := walk_corpus(t, corpus)
	if !ok {
		return
	}

	// A loose floor catches a silently empty or wrong path without pinning the
	// test to today's exact stdlib size.
	testing.expectf(
		t,
		stats.files > 100,
		"corpus walk found only %d .odin file(s) under %s",
		stats.files,
		corpus,
	)
	testing.expectf(t, stats.tokens > 0, "corpus walk produced no tokens under %s", corpus)
}
