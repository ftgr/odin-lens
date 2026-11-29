package lexer

Token_Kind :: enum u8 {
	Invalid,
	EOF,
	Comment,
	FileTag,
	_LiteralBegin,
	Ident,
	Integer,
	Float,
	Imag,
	Rune,
	String,
	_LiteralEnd,
	_OperatorBegin,
	Eq,
	Not,
	Hash,
	At,
	Dollar,
	Pointer,
	Question,
	Add,
	Sub,
	Mul,
	Quo,
	Mod,
	ModMod,
	And,
	Or,
	Xor,
	AndNot,
	Shl,
	Shr,
	CmpAnd,
	CmpOr,
	MulMul,
	_AssignOpBegin,
	AddEq,
	SubEq,
	MulEq,
	QuoEq,
	ModEq,
	ModModEq,
	AndEq,
	OrEq,
	XorEq,
	AndNotEq,
	ShlEq,
	ShrEq,
	CmpAndEq,
	CmpOrEq,
	_AssignOpEnd,
	Increment,
	Decrement,
	ArrowRight,
	Uninit,
	_ComparisonBegin,
	CmpEq,
	NotEq,
	Lt,
	Gt,
	LtEq,
	GtEq,
	_ComparisonEnd,
	OpenParen,
	CloseParen,
	OpenBracket,
	CloseBracket,
	OpenBrace,
	CloseBrace,
	Colon,
	Semicolon,
	Period,
	Comma,
	Ellipsis,
	RangeFull,
	RangeHalf,
	BackSlash,
	_OperatorEnd,
	_KeywordBegin,
	import_,
	foreign_,
	package_,
	typeid_,
	when_,
	where_,
	if_,
	else_,
	for_,
	switch_,
	in_,
	not_in_,
	do_,
	case_,
	break_,
	continue_,
	fallthrough_,
	defer_,
	return_,
	proc_,
	struct_,
	union_,
	enum_,
	bit_set_,
	bit_field_,
	map_,
	dynamic_,
	auto_cast_,
	cast_,
	transmute_,
	distinct_,
	using_,
	context_,
	or_else_,
	or_return_,
	or_break_,
	or_continue_,
	asm_,
	matrix_,
	_KeywordEnd,
}

// Indexed by Token_Kind. Designated indices keep entries in the right place if
// the enum is reordered; an omitted entry silently defaults to "", so
// keyword_classification_test asserts the keyword span is fully populated.
token_strings := [Token_Kind]string {
	.Invalid          = "Invalid",
	.EOF              = "EOF",
	.Comment          = "Comment",
	.FileTag          = "FileTag",
	._LiteralBegin    = "",
	.Ident            = "identifier",
	.Integer          = "integer",
	.Float            = "float",
	.Imag             = "imaginary",
	.Rune             = "rune",
	.String           = "string",
	._LiteralEnd      = "",
	._OperatorBegin   = "",
	.Eq               = "=",
	.Not              = "!",
	.Hash             = "#",
	.At               = "@",
	.Dollar           = "$",
	.Pointer          = "^",
	.Question         = "?",
	.Add              = "+",
	.Sub              = "-",
	.Mul              = "*",
	.Quo              = "/",
	.Mod              = "%",
	.ModMod           = "%%",
	.And              = "&",
	.Or               = "|",
	.Xor              = "~",
	.AndNot           = "&~",
	.Shl              = "<<",
	.Shr              = ">>",
	.CmpAnd           = "&&",
	.CmpOr            = "||",
	.MulMul           = "**",
	._AssignOpBegin   = "",
	.AddEq            = "+=",
	.SubEq            = "-=",
	.MulEq            = "*=",
	.QuoEq            = "/=",
	.ModEq            = "%=",
	.ModModEq         = "%%=",
	.AndEq            = "&=",
	.OrEq             = "|=",
	.XorEq            = "~=",
	.AndNotEq         = "&~=",
	.ShlEq            = "<<=",
	.ShrEq            = ">>=",
	.CmpAndEq         = "&&=",
	.CmpOrEq          = "||=",
	._AssignOpEnd     = "",
	.Increment        = "++",
	.Decrement        = "--",
	.ArrowRight       = "->",
	.Uninit           = "---",
	._ComparisonBegin = "",
	.CmpEq            = "==",
	.NotEq            = "!=",
	.Lt               = "<",
	.Gt               = ">",
	.LtEq             = "<=",
	.GtEq             = ">=",
	._ComparisonEnd   = "",
	.OpenParen        = "(",
	.CloseParen       = ")",
	.OpenBracket      = "[",
	.CloseBracket     = "]",
	.OpenBrace        = "{",
	.CloseBrace       = "}",
	.Colon            = ":",
	.Semicolon        = ";",
	.Period           = ".",
	.Comma            = ",",
	.Ellipsis         = "..",
	.RangeFull        = "..=",
	.RangeHalf        = "..<",
	.BackSlash        = "\\",
	._OperatorEnd     = "",
	._KeywordBegin    = "",
	.import_          = "import",
	.foreign_         = "foreign",
	.package_         = "package",
	.typeid_          = "typeid",
	.when_            = "when",
	.where_           = "where",
	.if_              = "if",
	.else_            = "else",
	.for_             = "for",
	.switch_          = "switch",
	.in_              = "in",
	.not_in_          = "not_in",
	.do_              = "do",
	.case_            = "case",
	.break_           = "break",
	.continue_        = "continue",
	.fallthrough_     = "fallthrough",
	.defer_           = "defer",
	.return_          = "return",
	.proc_            = "proc",
	.struct_          = "struct",
	.union_           = "union",
	.enum_            = "enum",
	.bit_set_         = "bit_set",
	.bit_field_       = "bit_field",
	.map_             = "map",
	.dynamic_         = "dynamic",
	.auto_cast_       = "auto_cast",
	.cast_            = "cast",
	.transmute_       = "transmute",
	.distinct_        = "distinct",
	.using_           = "using",
	.context_         = "context",
	.or_else_         = "or_else",
	.or_return_       = "or_return",
	.or_break_        = "or_break",
	.or_continue_     = "or_continue",
	.asm_             = "asm",
	.matrix_          = "matrix",
	._KeywordEnd      = "",
}

// Token is one lexical token. text borrows from the source buffer the lexer
// scanned: it is valid only while that buffer is alive. Anything that keeps a
// token beyond the source (an index, a cache) must clone text into an allocator
// it owns.
//
// byte_offset is 0-based; line and column are 1-based.
Token :: struct {
	kind:        Token_Kind,
	text:        string, // borrowed slice into the source; never freed here
	byte_offset: int,
	line:        int,
	column:      int,
}

keyword_kind :: proc(text: string) -> (kind: Token_Kind, ok: bool) {
	switch text {
	case "import":
		return .import_, true
	case "foreign":
		return .foreign_, true
	case "package":
		return .package_, true
	case "typeid":
		return .typeid_, true
	case "when":
		return .when_, true
	case "where":
		return .where_, true
	case "if":
		return .if_, true
	case "else":
		return .else_, true
	case "for":
		return .for_, true
	case "switch":
		return .switch_, true
	case "in":
		return .in_, true
	case "not_in":
		return .not_in_, true
	case "do":
		return .do_, true
	case "case":
		return .case_, true
	case "break":
		return .break_, true
	case "continue":
		return .continue_, true
	case "fallthrough":
		return .fallthrough_, true
	case "defer":
		return .defer_, true
	case "return":
		return .return_, true
	case "proc":
		return .proc_, true
	case "struct":
		return .struct_, true
	case "union":
		return .union_, true
	case "enum":
		return .enum_, true
	case "bit_set":
		return .bit_set_, true
	case "bit_field":
		return .bit_field_, true
	case "map":
		return .map_, true
	case "dynamic":
		return .dynamic_, true
	case "auto_cast":
		return .auto_cast_, true
	case "cast":
		return .cast_, true
	case "transmute":
		return .transmute_, true
	case "distinct":
		return .distinct_, true
	case "using":
		return .using_, true
	case "context":
		return .context_, true
	case "or_else":
		return .or_else_, true
	case "or_return":
		return .or_return_, true
	case "or_break":
		return .or_break_, true
	case "or_continue":
		return .or_continue_, true
	case "asm":
		return .asm_, true
	case "matrix":
		return .matrix_, true
	}
	return .Invalid, false
}
