package rpc

import "core:encoding/json"
import "core:strings"
import "core:testing"

bytes_of :: proc(text: string) -> []byte {
	return transmute([]byte)text
}

@(test)
parse_request_valid :: proc(t: ^testing.T) {
	request, problem := parse_request(
		bytes_of(`{"jsonrpc":"2.0","id":"abc","method":"definition","params":{"name":"Thing"}}`),
		context.allocator,
	)
	if !testing.expect_value(t, problem, Parse_Problem.None) {
		return
	}
	defer destroy_request(&request, context.allocator)

	testing.expect_value(t, request.method, "definition")
	testing.expect_value(t, request.has_id, true)
	name, ok := params_string(request, "name")
	testing.expect_value(t, ok, true)
	testing.expect_value(t, name, "Thing")
}

@(test)
parse_request_notification :: proc(t: ^testing.T) {
	request, problem := parse_request(
		bytes_of(`{"jsonrpc":"2.0","method":"initialize","params":{"root":"."}}`),
		context.allocator,
	)
	if !testing.expect_value(t, problem, Parse_Problem.None) {
		return
	}
	defer destroy_request(&request, context.allocator)
	testing.expect_value(t, request.has_id, false)
}

@(test)
parse_request_failures :: proc(t: ^testing.T) {
	cases := []struct {
		body:    string,
		problem: Parse_Problem,
	} {
		{`{`, .Malformed},
		{`[]`, .Not_Object},
		{`{"id":1,"method":"x"}`, .Wrong_Version},
		{`{"jsonrpc":"1.0","id":1,"method":"x"}`, .Wrong_Version},
		{`{"jsonrpc":"2.0","id":1}`, .Missing_Method},
		{`{"jsonrpc":"2.0","id":true,"method":"x"}`, .Invalid_Id},
		{`{"jsonrpc":"2.0","id":1,"method":"x","params":[]}`, .Invalid_Params},
	}
	for c in cases {
		request, problem := parse_request(bytes_of(c.body), context.allocator)
		testing.expectf(
			t,
			problem == c.problem,
			"body %q: got %v, want %v",
			c.body,
			problem,
			c.problem,
		)
		destroy_request(&request, context.allocator)
	}
}

@(test)
build_result_body_shape :: proc(t: ^testing.T) {
	builder, err := build_result_body(`"abc"`, bytes_of(`{"ok":true}`), context.allocator)
	if !testing.expect(t, err == nil, "build_result_body") {
		return
	}
	defer strings.builder_destroy(&builder)
	testing.expect_value(
		t,
		strings.to_string(builder),
		`{"jsonrpc":"2.0","id":"abc","result":{"ok":true}}`,
	)
}

@(test)
build_error_body_shape :: proc(t: ^testing.T) {
	builder, err := build_error_body(
		"null",
		METHOD_NOT_FOUND,
		`no "such" method`,
		context.allocator,
	)
	if !testing.expect(t, err == nil, "build_error_body") {
		return
	}
	defer strings.builder_destroy(&builder)

	value, parse_err := json.parse(
		bytes_of(strings.to_string(builder)),
		.JSON,
		true,
		context.allocator,
	)
	if !testing.expect_value(t, parse_err, json.Error.None) {
		return
	}
	defer json.destroy_value(value, context.allocator)

	object := value.(json.Object)
	error_object := object["error"].(json.Object)
	testing.expect_value(t, int(error_object["code"].(json.Integer)), METHOD_NOT_FOUND)
	testing.expect_value(t, string(error_object["message"].(json.String)), `no "such" method`)
}
