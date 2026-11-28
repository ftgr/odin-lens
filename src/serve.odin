package main

import "core:fmt"
import "core:log"
import "core:mem"
import "core:os"
import "rpc"

// run_serve implements `serve`: JSON-RPC over stdin/stdout. stdout carries
// protocol bytes only; the logger in main and the server worker write to stderr.
run_serve :: proc(command: []string, allocator: mem.Allocator) -> int {
	prog := len(command) > 0 ? command[0] : "odin-source-indexer"
	if len(command) != 2 {
		fmt.eprintfln("usage: %s serve", prog)
		return 2
	}

	err := rpc.serve(os.to_reader(os.stdin), os.to_writer(os.stdout), allocator)
	if err != nil {
		log.errorf("serve: %v", err)
		return 1
	}
	return 0
}
