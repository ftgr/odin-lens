package rpc

import "core:os"
import "core:strings"
import "core:testing"

@(test)
reindex_indexes_root :: proc(t: ^testing.T) {
	root, ok := make_fixture(t, "odin-lens-rpc-reindex")
	if !ok {
		return
	}
	defer os.remove_all(root)
	defer delete(root, context.allocator)

	server: Server
	server.allocator = context.allocator
	if init_err := server_init(&server); !testing.expect(t, init_err == nil, "server_init") {
		return
	}
	defer server_destroy(&server)

	owned_root, clone_err := strings.clone(root, server.allocator)
	if !testing.expect(t, clone_err == nil, "clone root") {
		return
	}
	server.root = owned_root

	stats, err := reindex(&server)
	if !testing.expect(t, err == nil, "reindex") {
		return
	}
	testing.expect_value(t, stats.files, 1)
	testing.expect_value(t, stats.symbols, 3)
	testing.expect_value(t, server.indexed, true)
	testing.expect_value(t, len(server.idx.symbols), 3)

	found := false
	for sym in server.idx.symbols {
		if sym.name == "Thing" && sym.kind == .Struct {
			found = true
		}
	}
	testing.expect(t, found, "Thing should be indexed")
}

@(test)
reindex_missing_root_fails :: proc(t: ^testing.T) {
	server: Server
	server.allocator = context.allocator
	if init_err := server_init(&server); !testing.expect(t, init_err == nil, "server_init") {
		return
	}
	defer server_destroy(&server)

	owned_root, clone_err := strings.clone(".odin-lens-rpc-missing-root", server.allocator)
	if !testing.expect(t, clone_err == nil, "clone root") {
		return
	}
	server.root = owned_root

	_, err := reindex(&server)
	testing.expect(t, err != nil, "missing root must fail")
	testing.expect_value(t, server.indexed, false)
}

make_fixture :: proc(t: ^testing.T, name: string) -> (root: string, ok: bool) {
	temp, temp_err := os.temp_directory(context.allocator)
	if !testing.expectf(t, temp_err == nil, "temp_directory: %v", temp_err) {
		return
	}
	defer delete(temp, context.allocator)

	joined, join_err := os.join_path({temp, name}, context.allocator)
	if !testing.expectf(t, join_err == nil, "join_path: %v", join_err) {
		return
	}
	_ = os.remove_all(joined)
	if make_err := os.make_directory_all(joined);
	   !testing.expectf(t, make_err == nil, "make_directory_all: %v", make_err) {
		delete(joined, context.allocator)
		return
	}

	path, file_err := os.join_path({joined, "a.odin"}, context.allocator)
	if !testing.expectf(t, file_err == nil, "join_path(file): %v", file_err) {
		os.remove_all(joined)
		delete(joined, context.allocator)
		return
	}
	defer delete(path, context.allocator)

	content := `package demo

Thing :: struct {}

add :: proc(a: int) -> int { return a }
`
	if write_err := os.write_entire_file_from_string(path, content); write_err != nil {
		testing.expectf(t, false, "write fixture: %v", write_err)
		os.remove_all(joined)
		delete(joined, context.allocator)
		return
	}
	return joined, true
}
