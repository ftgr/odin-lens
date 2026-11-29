package rpc

import "core:hash"
import "core:mem"
import "core:os"
import "core:strings"
import "core:time"

// file_tree_signature hashes .odin paths, sizes, and mtimes. It is commutative
// over directory order (xor plus sum of per-file hashes), so a walk in any order
// produces the same value. The signature is a fast no-op reindex check, not a
// content hash: a same-size/same-mtime edit is deliberately not detected.
file_tree_signature :: proc(
	root: string,
	allocator: mem.Allocator,
) -> (
	signature: u64,
	files: int,
	err: os.Error,
) {
	hasher: Tree_Hasher
	if os.is_dir(root) {
		return hash_directory(root, &hasher)
	}
	if os.is_file(root) {
		info, stat_err := os.stat(root, allocator)
		if stat_err != nil {
			return 0, 0, stat_err
		}
		defer os.file_info_delete(info, allocator)
		hasher.files += 1
		hash := hash_file(root, info.size, time.time_to_unix_nano(info.modification_time))
		hasher.xor ~= hash
		hasher.sum += hash
	}
	return finish_signature(hasher), hasher.files, nil
}

Tree_Hasher :: struct {
	xor:   u64,
	sum:   u64,
	files: int,
}

finish_signature :: proc(hasher: Tree_Hasher) -> u64 {
	return hasher.xor ~ (hasher.sum << 1) ~ u64(hasher.files)
}

hash_file :: proc(path: string, size: i64, mtime_ns: i64) -> u64 {
	crc := hash.crc32(transmute([]byte)path)
	size_bytes := transmute([8]u8)u64(size)
	crc = hash.crc32(size_bytes[:], crc)
	mtime_bytes := transmute([8]u8)u64(mtime_ns)
	crc = hash.crc32(mtime_bytes[:], crc)
	return u64(crc)
}

hash_directory :: proc(
	dir: string,
	hasher: ^Tree_Hasher,
) -> (
	signature: u64,
	files: int,
	err: os.Error,
) {
	f, open_err := os.open(dir, os.O_RDONLY)
	if open_err != nil {
		return 0, hasher.files, open_err
	}
	defer {
		if close_err := os.close(f); close_err != nil && err == nil {
			err = close_err
		}
	}

	it := os.read_directory_iterator_create(f)
	defer os.read_directory_iterator_destroy(&it)

	for info in os.read_directory_iterator(&it) {
		if _, iter_err := os.read_directory_iterator_error(&it); iter_err != nil {
			return 0, hasher.files, iter_err
		}
		if len(info.name) == 0 || info.name[0] == '.' || info.type == .Symlink {
			continue
		}

		child_buf: [4096]u8
		child, join_ok := join_tree_path(dir, info.name, child_buf[:])
		if !join_ok {
			return 0, hasher.files, os.General_Error.Invalid_Path
		}

		#partial switch info.type {
		case .Directory:
			_, _, sub_err := hash_directory(child, hasher)
			if sub_err != nil {
				return 0, hasher.files, sub_err
			}
		case .Regular:
			if !strings.has_suffix(info.name, ".odin") {
				continue
			}
			hasher.files += 1
			hash := hash_file(child, info.size, time.time_to_unix_nano(info.modification_time))
			hasher.xor ~= hash
			hasher.sum += hash
		}
	}
	return finish_signature(hasher^), hasher.files, nil
}

join_tree_path :: proc(parent, name: string, buf: []byte) -> (path: string, ok: bool) {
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
