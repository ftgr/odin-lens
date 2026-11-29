package rpc

import "core:os"
import "core:testing"

@(test)
tree_signature_tracks_files :: proc(t: ^testing.T) {
	root, ok := make_fixture(t, "odin-lens-rpc-signature")
	if !ok {
		return
	}
	defer os.remove_all(root)
	defer delete(root, context.allocator)

	first, files, err := file_tree_signature(root, context.allocator)
	if !testing.expect(t, err == nil, "first signature") {
		return
	}
	testing.expect_value(t, files, 1)

	second, files2, err2 := file_tree_signature(root, context.allocator)
	testing.expect(t, err2 == nil, "second signature")
	testing.expect_value(t, second, first)
	testing.expect_value(t, files2, files)

	extra, join_err := os.join_path({root, "b.odin"}, context.allocator)
	if !testing.expect(t, join_err == nil, "join b.odin") {
		return
	}
	defer delete(extra, context.allocator)
	write_err := os.write_entire_file_from_string(extra, "package demo\n\nOther :: 1\n")
	if !testing.expect(t, write_err == nil, "write b.odin") {
		return
	}

	third, files3, err3 := file_tree_signature(root, context.allocator)
	testing.expect(t, err3 == nil, "third signature")
	testing.expect_value(t, files3, 2)
	testing.expect(t, third != first, "adding a file must change the signature")

	_ = os.remove(extra)
	fourth, files4, err4 := file_tree_signature(root, context.allocator)
	testing.expect(t, err4 == nil, "fourth signature")
	testing.expect_value(t, files4, 1)
	testing.expect(t, fourth != third, "removing a file must change the signature")
}
