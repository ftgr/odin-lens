package lexer

import "core:testing"

// has_kind scans src and reports whether a token of kind want is produced.
// It uses next directly instead of tokenize so EOF and comments are observable
// and the test needs no allocations.
has_kind :: proc(src: string, want: Token_Kind, keep_comments := false) -> bool {
	lex := keep_comments ? lexer_init_with_comments(src) : lexer_init(src)
	for {
		tok := next(&lex)
		if tok.kind == .EOF {
			return want == .EOF
		}
		if tok.kind == want {
			return true
		}
	}
}

// token_kind_coverage_test makes every reachable Token_Kind appear at least
// once. Adding a kind without a case, an operator/keyword entry, or a documented
// exemption fails here instead of silently narrowing coverage.
@(test)
token_kind_coverage_test :: proc(t: ^testing.T) {
	covered: [Token_Kind]bool

	cases := []struct {
		kind:          Token_Kind,
		src:           string,
		keep_comments: bool,
	} {
		{.Invalid, "0x", false},
		{.Ident, "x", false},
		{.Integer, "1", false},
		{.Float, "1.0", false},
		{.Imag, "1i", false},
		{.Rune, "'a'", false},
		{.String, `"a"`, false},
		{.Comment, "// c", true},
		{.EOF, "", false},
	}
	for c in cases {
		if !testing.expectf(
			t,
			has_kind(c.src, c.kind, c.keep_comments),
			"no %v token in %q",
			c.kind,
			c.src,
		) {
			continue
		}
		covered[c.kind] = true
	}

	// Every spelled operator must select its own kind through the real scanner.
	for i in int(Token_Kind._OperatorBegin) + 1 ..< int(Token_Kind._OperatorEnd) {
		kind := Token_Kind(i)
		src := token_strings[kind]
		if src == "" {
			continue // sentinel
		}
		if !testing.expectf(t, has_kind(src, kind), "operator %q does not lex as %v", src, kind) {
			continue
		}
		covered[kind] = true
	}

	// Same for keywords: keyword_kind maps spellings, but only next proves the
	// scanner reaches that path.
	for i in int(Token_Kind._KeywordBegin) + 1 ..< int(Token_Kind._KeywordEnd) {
		kind := Token_Kind(i)
		src := token_strings[kind]
		if !testing.expectf(t, has_kind(src, kind), "keyword %q does not lex as %v", src, kind) {
			continue
		}
		covered[kind] = true
	}

	// Completeness: every non-sentinel kind is either covered above or has an
	// explicit, justified exemption here.
	for i in 0 ..< len(token_strings) {
		kind := Token_Kind(i)
		if token_strings[kind] == "" {
			continue // enum range sentinel (_LiteralBegin, _OperatorEnd, ...)
		}
		if kind == .FileTag {
			// File tags (#+build ...) are not lexed as FileTag; see
			// file_tag_not_implemented_test. Keep this exemption explicit so a
			// future implementation forces a coverage update.
			continue
		}
		testing.expectf(t, covered[kind], "token kind %v has no coverage case", kind)
	}
}

@(test)
file_tag_not_implemented_test :: proc(t: ^testing.T) {
	// Current, documented behavior: a file tag lexes as ordinary tokens. This
	// test exists so changing that is a deliberate decision, not an accident.
	lex := lexer_init("#+build linux\n")
	want := []Token_Kind{.Hash, .Add, .Ident, .Ident}
	for kind in want {
		tok := next(&lex)
		testing.expect_value(t, tok.kind, kind, value_expr = string(tok.text))
	}
	testing.expect_value(t, lex.error, Lex_Error.None)
}
