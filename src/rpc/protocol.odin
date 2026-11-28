package rpc

import "core:encoding/json"
import "core:mem"
import "core:strings"

RPC_VERSION :: "2.0"
SERVER_VERSION :: "0.1.0"

PARSE_ERROR :: -32700
INVALID_REQUEST :: -32600
METHOD_NOT_FOUND :: -32601
INVALID_PARAMS :: -32602
INTERNAL_ERROR :: -32603

NOT_INITIALIZED :: -32000
NOT_INDEXED :: -32001
INDEX_FAILED :: -32002
BUSY :: -32003

// Request is a parsed JSON-RPC request. raw owns the parsed object; id and
// params are views into it and stay valid until destroy_request is called.
Request :: struct {
	raw:        json.Value,
	method:     string,
	id:         json.Value,
	params:     json.Value,
	has_id:     bool,
	has_params: bool,
}

Parse_Problem :: enum u8 {
	None,
	Malformed,
	Not_Object,
	Wrong_Version,
	Missing_Method,
	Invalid_Id,
	Invalid_Params,
}

parse_request :: proc(
	body: []byte,
	allocator: mem.Allocator,
) -> (
	request: Request,
	problem: Parse_Problem,
) {
	value, parse_err := json.parse(body, .JSON, true, allocator)
	if parse_err != .None {
		return {}, .Malformed
	}

	object, is_object := value.(json.Object)
	if !is_object {
		json.destroy_value(value, allocator)
		return {}, .Not_Object
	}

	jsonrpc_value, has_version := object["jsonrpc"]
	if !has_version {
		json.destroy_value(value, allocator)
		return {}, .Wrong_Version
	}
	version, version_ok := jsonrpc_value.(json.String)
	if !version_ok || string(version) != RPC_VERSION {
		json.destroy_value(value, allocator)
		return {}, .Wrong_Version
	}

	method_value, has_method := object["method"]
	if !has_method {
		json.destroy_value(value, allocator)
		return {}, .Missing_Method
	}
	method, method_ok := method_value.(json.String)
	if !method_ok || len(method) == 0 {
		json.destroy_value(value, allocator)
		return {}, .Missing_Method
	}

	id_value, has_id := object["id"]
	if has_id {
		switch v in id_value {
		case json.String, json.Integer, json.Float, json.Null:
			_ = v
		case json.Boolean, json.Array, json.Object:
			json.destroy_value(value, allocator)
			return {}, .Invalid_Id
		}
	}

	params_value, has_params := object["params"]
	if has_params {
		if _, is_params_object := params_value.(json.Object); !is_params_object {
			json.destroy_value(value, allocator)
			return {}, .Invalid_Params
		}
	}

	request = Request {
		raw        = value,
		method     = method,
		id         = id_value,
		params     = params_value,
		has_id     = has_id,
		has_params = has_params,
	}
	return request, .None
}

destroy_request :: proc(request: ^Request, allocator: mem.Allocator) {
	json.destroy_value(request.raw, allocator)
	request^ = {}
}

// params_string returns a string field from an object params value.
params_string :: proc(request: Request, key: string) -> (value: string, ok: bool) {
	if !request.has_params {
		return "", false
	}
	object, is_object := request.params.(json.Object)
	if !is_object {
		return "", false
	}
	field, has_field := object[key]
	if !has_field {
		return "", false
	}
	text, is_string := field.(json.String)
	if !is_string {
		return "", false
	}
	return string(text), true
}

// params_allows_empty reports whether params is absent or an object. Methods
// that take no parameters still accept `{}`.
params_allows_empty :: proc(request: Request) -> bool {
	if !request.has_params {
		return true
	}
	_, is_object := request.params.(json.Object)
	return is_object
}

marshal_id :: proc(
	id: json.Value,
	allocator: mem.Allocator,
) -> (
	data: []byte,
	err: json.Marshal_Error,
) {
	return json.marshal(id, json.Marshal_Options{}, allocator)
}

// build_result_body returns a builder whose contents are the complete response.
// The caller writes it and then calls strings.builder_destroy.
build_result_body :: proc(
	id_json: string,
	result: []byte,
	allocator: mem.Allocator,
) -> (
	builder: strings.Builder,
	err: mem.Allocator_Error,
) {
	builder, err = strings.builder_make(allocator)
	if err != nil {
		return {}, err
	}
	defer if err != nil {
		strings.builder_destroy(&builder)
	}
	strings.write_string(&builder, `{"jsonrpc":"2.0","id":`) or_return
	strings.write_string(&builder, id_json) or_return
	strings.write_string(&builder, `,"result":`) or_return
	strings.write_string(&builder, string(result)) or_return
	strings.write_byte(&builder, '}') or_return
	return builder, nil
}

build_error_body :: proc(
	id_json: string,
	code: int,
	message: string,
	allocator: mem.Allocator,
) -> (
	builder: strings.Builder,
	err: mem.Allocator_Error,
) {
	message_json, message_err := json.marshal(message, json.Marshal_Options{}, allocator)
	if message_err != nil {
		return {}, mem.Allocator_Error.Out_Of_Memory
	}
	defer delete(message_json, allocator)

	builder, err = strings.builder_make(allocator)
	if err != nil {
		return {}, err
	}
	defer if err != nil {
		strings.builder_destroy(&builder)
	}
	strings.write_string(&builder, `{"jsonrpc":"2.0","id":`) or_return
	strings.write_string(&builder, id_json) or_return
	strings.write_string(&builder, `,"error":{"code":`) or_return
	strings.write_int(&builder, code) or_return
	strings.write_string(&builder, `,"message":`) or_return
	strings.write_string(&builder, string(message_json)) or_return
	strings.write_string(&builder, `}}`) or_return
	return builder, nil
}
