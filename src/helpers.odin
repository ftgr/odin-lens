package main

import "core:fmt"
import "core:log"
import "core:mem"
import "core:os"

// usage writes the command help. out is a pointer because fmt.fprintln takes
// ^os.File; usage itself never mutates it (see AGENTS.md, parameters).
usage :: proc(out: ^os.File) {
	fmt.fprintln(out, "symbols <file-or-dir> [--json]")
	fmt.fprintln(out, "tokens <file>")
	fmt.fprintln(out, "serve")
	fmt.fprintln(out, "help, -h, --help")
}

// parse_symbols_args parses the arguments after `symbols`: one path and an
// optional --json flag. The flag may come before or after the path. Unknown
// flags, duplicate flags, and a second path are usage errors (ok = false).
parse_symbols_args :: proc(args: []string) -> (path: string, json_output: bool, ok: bool) {
	for arg in args {
		switch {
		case arg == "--json":
			if json_output {
				return "", false, false
			}
			json_output = true
		case len(arg) > 0 && arg[0] == '-':
			return "", false, false
		case path != "":
			return "", false, false
		case:
			path = arg
		}
	}
	return path, json_output, path != ""
}

// Returns an exit code: 0 on success, 1 for an I/O error, 2 for a usage error
// (unknown command or bad arguments). Diagnostics go to stderr; only real
// output is written to stdout (see GUIDE.md section 6.1).
validate_command :: proc(command: []string, allocator: mem.Allocator) -> int {
	if len(command) < 2 {
		usage(os.stdout)
		return 0
	}

	switch command[1] {
	case "help", "-h", "--help":
		usage(os.stdout)
		return 0
	case "symbols":
		return run_symbols(command, allocator)
	case "tokens":
		return run_tokens(command, allocator)
	case "serve":
		return run_serve(command, allocator)
	}

	log.errorf("unknown command: %s", command[1])
	usage(os.stderr)
	return 2
}
