package rpc

import "../index"
import "core:encoding/json"
import "core:fmt"
import "core:io"
import "core:log"
import "core:mem"
import "core:os"
import "core:strings"
import "core:sync"
import "core:thread"

Serve_Error :: union #shared_nil {
	io.Error,
	Frame_Error,
	mem.Allocator_Error,
}

Initialize_Result :: struct {
	ok:      bool `json:"ok"`,
	version: string `json:"version"`,
}

Index_Result :: struct {
	file_count:   int `json:"file_count"`,
	symbol_count: int `json:"symbol_count"`,
}

Index_Job :: struct {
	server:        ^Server,
	id_json:       string,
	signature:     u64,
	has_signature: bool,
}

Server :: struct {
	writer:          io.Writer,
	write_lock:      sync.Mutex,
	state_lock:      sync.Mutex,
	allocator:       mem.Allocator,
	root:            string,
	idx:             index.Index,
	arenas:          index.Index_Arenas,
	stats:           index.Walk_Stats,
	initialized:     bool,
	indexed:         bool,
	indexing:        bool,
	stopping:        bool,
	signature:       u64,
	signature_valid: bool,
	worker:          ^thread.Thread,
	logger:          log.Logger,
	logger_owned:    bool,
}

serve :: proc(reader: io.Reader, writer: io.Writer, allocator: mem.Allocator) -> Serve_Error {
	server: Server
	server.writer = writer
	server.allocator = allocator
	server_init_err := server_init(&server)
	if server_init_err != nil {
		return server_init_err
	}
	server.logger = log.create_file_logger(os.stderr)
	server.logger_owned = true
	defer server_destroy(&server)

	old_logger := context.logger
	context.logger = server.logger
	defer context.logger = old_logger

	for {
		body, ok, frame_err := read_frame(reader, context.temp_allocator)
		if frame_err != nil {
			log.errorf("rpc: framing error: %v", frame_err)
			return frame_err
		}
		if !ok {
			break // clean EOF
		}

		request, problem := parse_request(body, context.temp_allocator)
		delete(body, context.temp_allocator)
		if problem != .None {
			id_json := "null"
			if send_err := send_error(
				&server,
				id_json,
				code_for_parse_problem(problem),
				problem_message(problem),
			); send_err != nil {
				free_all(context.temp_allocator)
				return send_err
			}
			free_all(context.temp_allocator)
			continue
		}

		if !request.has_id {
			destroy_request(&request, context.temp_allocator)
			free_all(context.temp_allocator)
			continue
		}

		id_data, id_err := marshal_id(request.id, context.temp_allocator)
		if id_err != nil {
			destroy_request(&request, context.temp_allocator)
			free_all(context.temp_allocator)
			return mem.Allocator_Error.Out_Of_Memory
		}
		id_json := string(id_data)

		stop := false
		send_err: Serve_Error
		switch request.method {
		case "initialize":
			send_err = handle_initialize(&server, request, id_json)
		case "index":
			handled, index_err := handle_index(&server, request, id_json)
			if index_err != nil {
				send_err = index_err
			} else if !handled {
				// Response arrives from the worker.
			}
		case "symbols":
			send_err = handle_symbols(&server, id_json)
		case "definition":
			send_err = handle_definition(&server, request, id_json)
		case "shutdown":
			state_lock(&server)
			server.stopping = true
			state_unlock(&server)
			send_err = send_result(&server, id_json, []byte{'{', '}'})
			stop = true
		case:
			send_err = send_error(&server, id_json, METHOD_NOT_FOUND, "method not found")
		}

		destroy_request(&request, context.temp_allocator)
		free_all(context.temp_allocator)
		if send_err != nil {
			return send_err
		}
		if stop {
			break
		}
	}

	return nil
}

server_init :: proc(server: ^Server) -> mem.Allocator_Error {
	index.index_arenas_init(&server.arenas, server.allocator)
	idx, err := index.index_init(index.index_arenas_index_allocator(&server.arenas))
	if err != nil {
		index.index_arenas_destroy(&server.arenas)
		return err
	}
	server.idx = idx
	return nil
}

server_destroy :: proc(server: ^Server) {
	if server.worker != nil {
		thread.join(server.worker)
		thread.destroy(server.worker)
		server.worker = nil
	}
	index_allocator := index.index_arenas_index_allocator(&server.arenas)
	index.index_destroy(&server.idx, index_allocator)
	index.index_arenas_destroy(&server.arenas)
	delete(server.root, server.allocator)
	if server.logger_owned {
		log.destroy_file_logger(server.logger)
	}
	server^ = {}
}

state_lock :: proc(server: ^Server) {
	sync.mutex_lock(&server.state_lock)
}

state_unlock :: proc(server: ^Server) {
	sync.mutex_unlock(&server.state_lock)
}

send_body :: proc(server: ^Server, body: string) -> Serve_Error {
	sync.mutex_lock(&server.write_lock)
	defer sync.mutex_unlock(&server.write_lock)
	return write_frame(server.writer, transmute([]byte)body)
}

send_result :: proc(server: ^Server, id_json: string, result: []byte) -> Serve_Error {
	builder, build_err := build_result_body(id_json, result, context.temp_allocator)
	if build_err != nil {
		return build_err
	}
	defer strings.builder_destroy(&builder)
	return send_body(server, strings.to_string(builder))
}

send_error :: proc(server: ^Server, id_json: string, code: int, message: string) -> Serve_Error {
	builder, build_err := build_error_body(id_json, code, message, context.temp_allocator)
	if build_err != nil {
		return build_err
	}
	defer strings.builder_destroy(&builder)
	return send_body(server, strings.to_string(builder))
}

code_for_parse_problem :: proc(problem: Parse_Problem) -> int {
	switch problem {
	case .Malformed:
		return PARSE_ERROR
	case .Not_Object, .Wrong_Version, .Missing_Method, .Invalid_Id:
		return INVALID_REQUEST
	case .Invalid_Params:
		return INVALID_PARAMS
	case .None:
		return INTERNAL_ERROR
	}
	return INTERNAL_ERROR
}

problem_message :: proc(problem: Parse_Problem) -> string {
	switch problem {
	case .Malformed:
		return "parse error"
	case .Not_Object:
		return "request must be an object"
	case .Wrong_Version:
		return "invalid JSON-RPC version"
	case .Missing_Method:
		return "missing method"
	case .Invalid_Id:
		return "invalid id"
	case .Invalid_Params:
		return "params must be an object"
	case .None:
		return "internal error"
	}
	return "internal error"
}

handle_initialize :: proc(server: ^Server, request: Request, id_json: string) -> Serve_Error {
	root, has_root := params_string(request, "root")
	if !has_root {
		return send_error(server, id_json, INVALID_PARAMS, "initialize requires a root string")
	}

	state_lock(server)
	if server.indexing {
		state_unlock(server)
		return send_error(server, id_json, BUSY, "indexing is in progress")
	}
	state_unlock(server)

	valid := os.is_dir(root) || os.is_file(root)
	if !valid {
		result, marshal_err := marshal_json(
			Initialize_Result{ok = false, version = SERVER_VERSION},
			context.temp_allocator,
		)
		if marshal_err != nil {
			return mem.Allocator_Error.Out_Of_Memory
		}
		defer delete(result, context.temp_allocator)
		return send_result(server, id_json, result)
	}

	owned_root, clone_err := strings.clone(root, server.allocator)
	if clone_err != nil {
		return clone_err
	}

	state_lock(server)
	old_idx := server.idx
	old_arenas := server.arenas
	old_root := server.root
	index.index_arenas_init(&server.arenas, server.allocator)
	idx, init_err := index.index_init(index.index_arenas_index_allocator(&server.arenas))
	if init_err != nil {
		server.arenas = old_arenas
		state_unlock(server)
		delete(owned_root, server.allocator)
		return init_err
	}
	server.idx = idx
	server.root = owned_root
	server.initialized = true
	server.indexed = false
	server.stats = {}
	server.signature = 0
	server.signature_valid = false
	state_unlock(server)

	index.index_destroy(&old_idx, index.index_arenas_index_allocator(&old_arenas))
	index.index_arenas_destroy(&old_arenas)
	delete(old_root, server.allocator)

	result, marshal_err := marshal_json(
		Initialize_Result{ok = true, version = SERVER_VERSION},
		context.temp_allocator,
	)
	if marshal_err != nil {
		return mem.Allocator_Error.Out_Of_Memory
	}
	defer delete(result, context.temp_allocator)
	return send_result(server, id_json, result)
}

handle_index :: proc(
	server: ^Server,
	request: Request,
	id_json: string,
) -> (
	handled: bool,
	err: Serve_Error,
) {
	if !params_allows_empty(request) {
		return true, send_error(server, id_json, INVALID_PARAMS, "index takes no parameters")
	}

	state_lock(server)
	if !server.initialized {
		state_unlock(server)
		return true, send_error(server, id_json, NOT_INITIALIZED, "initialize first")
	}
	if server.indexing {
		state_unlock(server)
		return true, send_error(server, id_json, BUSY, "indexing is in progress")
	}
	state_unlock(server)

	// Fast path: if no .odin path, size, or mtime changed, the old index is
	// still valid. This is the common editor case (index request with no edits).
	// The signature is also saved after the first successful index.
	signature: u64
	has_signature := false
	sig, _, sig_err := file_tree_signature(server.root, context.temp_allocator)
	if sig_err == nil {
		has_signature = true
		signature = sig
	} else {
		log.warnf("rpc: signature: %v", sig_err)
	}
	if has_signature && server.indexed && server.signature_valid && signature == server.signature {
		result, marshal_err := marshal_json(
			Index_Result{file_count = server.stats.files, symbol_count = server.stats.symbols},
			context.temp_allocator,
		)
		if marshal_err != nil {
			return true, mem.Allocator_Error.Out_Of_Memory
		}
		return true, send_result(server, id_json, result)
	}

	state_lock(server)
	if server.worker != nil {
		thread.join(server.worker)
		thread.destroy(server.worker)
		server.worker = nil
	}

	job, job_err := new(Index_Job, server.allocator)
	if job_err != nil {
		state_unlock(server)
		return true, job_err
	}
	job.server = server
	job.signature = signature
	job.has_signature = has_signature
	job.id_json, job_err = strings.clone(id_json, server.allocator)
	if job_err != nil {
		free(job, server.allocator)
		state_unlock(server)
		return true, job_err
	}

	worker := thread.create(index_worker)
	if worker == nil {
		delete(job.id_json, server.allocator)
		free(job, server.allocator)
		state_unlock(server)
		return true, send_error(server, id_json, INTERNAL_ERROR, "could not start index thread")
	}
	worker.data = job
	thread.start(worker)
	server.worker = worker
	server.indexing = true
	state_unlock(server)
	return false, nil
}

index_worker :: proc(thread_ptr: ^thread.Thread) {
	job := (^Index_Job)(thread_ptr.data)
	server := job.server

	// Worker threads start with their own context. Point it at the server's
	// stderr logger; the default logger can write info/debug to stdout and
	// corrupt the protocol. The logger is owned by the server and outlives this
	// thread, so it must not be destroyed here.
	context.logger = server.logger

	stats, reindex_err := reindex(server)
	should_send := true
	state_lock(server)
	should_send = !server.stopping
	server.indexing = false
	state_unlock(server)

	if should_send {
		if reindex_err != nil {
			send_error(
				server,
				job.id_json,
				INDEX_FAILED,
				fmt.tprintf("index failed: %v", reindex_err),
			)
		} else {
			if job.has_signature {
				state_lock(server)
				server.signature = job.signature
				server.signature_valid = true
				state_unlock(server)
			}
			result, marshal_err := marshal_json(
				Index_Result{file_count = stats.files, symbol_count = stats.symbols},
				context.temp_allocator,
			)
			if marshal_err != nil {
				send_error(server, job.id_json, INTERNAL_ERROR, "could not encode index result")
			} else {
				send_result(server, job.id_json, result)
			}
		}
	}

	delete(job.id_json, server.allocator)
	free(job, server.allocator)
	free_all(context.temp_allocator)
}

reindex :: proc(server: ^Server) -> (stats: index.Walk_Stats, err: index.Index_Error) {
	arenas: index.Index_Arenas
	index.index_arenas_init(&arenas, server.allocator)
	new_idx, new_err := new(index.Index, server.allocator)
	if new_err != nil {
		index.index_arenas_destroy(&arenas)
		return {}, new_err
	}
	initial_idx, init_err := index.index_init(index.index_arenas_index_allocator(&arenas))
	if init_err != nil {
		free(new_idx, server.allocator)
		index.index_arenas_destroy(&arenas)
		return {}, init_err
	}
	new_idx^ = initial_idx

	state_lock(server)
	root := server.root
	state_unlock(server)

	walk_stats, walk_err := index.index_path(
		root,
		new_idx,
		&arenas,
		index.Walk_Options{on_error = rpc_walk_error},
	)
	if walk_err != nil {
		index.index_destroy(new_idx, index.index_arenas_index_allocator(&arenas))
		free(new_idx, server.allocator)
		index.index_arenas_destroy(&arenas)
		return walk_stats, walk_err
	}
	index.sort_symbols(new_idx.symbols[:])

	state_lock(server)
	old_idx := server.idx
	old_arenas := server.arenas
	server.idx = new_idx^
	server.arenas = arenas
	server.stats = walk_stats
	server.indexed = true
	state_unlock(server)

	index.index_destroy(&old_idx, index.index_arenas_index_allocator(&old_arenas))
	index.index_arenas_destroy(&old_arenas)
	free(new_idx, server.allocator)
	return walk_stats, nil
}

rpc_walk_error :: proc(
	user_data: rawptr,
	path: string,
	line, column: int,
	err: index.Index_Error,
) {
	_ = user_data
	if line > 0 {
		log.warnf("rpc: %s:%d:%d: %v", path, line, column, err)
	} else {
		log.warnf("rpc: %s: %v", path, err)
	}
}

handle_symbols :: proc(server: ^Server, id_json: string) -> Serve_Error {
	state_lock(server)
	if !server.indexed {
		state_unlock(server)
		return send_error(server, id_json, NOT_INDEXED, "index first")
	}
	result, marshal_err := marshal_json(server.idx.symbols[:], context.temp_allocator)
	state_unlock(server)
	if marshal_err != nil {
		return mem.Allocator_Error.Out_Of_Memory
	}
	defer delete(result, context.temp_allocator)
	return send_result(server, id_json, result)
}

handle_definition :: proc(server: ^Server, request: Request, id_json: string) -> Serve_Error {
	name, has_name := params_string(request, "name")
	if !has_name {
		return send_error(server, id_json, INVALID_PARAMS, "definition requires a name string")
	}

	state_lock(server)
	if !server.indexed {
		state_unlock(server)
		return send_error(server, id_json, NOT_INDEXED, "index first")
	}
	found: ^index.Symbol
	for &symbol in server.idx.symbols {
		if symbol.name == name {
			found = &symbol
			break
		}
	}
	var_result: []byte
	var_err: json.Marshal_Error
	if found != nil {
		var_result, var_err = marshal_json(found^, context.temp_allocator)
	} else {
		var_result, var_err = marshal_json(json.Null(nil), context.temp_allocator)
	}
	state_unlock(server)
	if var_err != nil {
		return mem.Allocator_Error.Out_Of_Memory
	}
	defer delete(var_result, context.temp_allocator)
	return send_result(server, id_json, var_result)
}

marshal_json :: proc(
	value: any,
	allocator: mem.Allocator,
) -> (
	data: []byte,
	err: json.Marshal_Error,
) {
	return json.marshal(value, json.Marshal_Options{use_enum_names = true}, allocator)
}
