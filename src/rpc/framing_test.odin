package rpc

import "core:io"
import "core:strings"
import "core:testing"

Chunk_Reader :: struct {
	data:  []byte,
	pos:   int,
	chunk: int,
}

chunk_reader_proc :: proc(
	stream_data: rawptr,
	mode: io.Stream_Mode,
	p: []byte,
	offset: i64,
	whence: io.Seek_From,
) -> (
	n: i64,
	err: io.Error,
) {
	reader := (^Chunk_Reader)(stream_data)
	#partial switch mode {
	case .Read:
		remaining := len(reader.data) - reader.pos
		if remaining <= 0 {
			return 0, .EOF
		}
		take := min(len(p), min(reader.chunk, remaining))
		copy(p[:take], reader.data[reader.pos:reader.pos + take])
		reader.pos += take
		return i64(take), nil
	case .Query:
		return io.query_utility({.Read, .Query})
	}
	return 0, .Unsupported
}

chunk_reader :: proc(state: ^Chunk_Reader, data: string, chunk: int) -> io.Reader {
	state.data = transmute([]byte)data
	state.pos = 0
	state.chunk = chunk
	return io.Reader{chunk_reader_proc, state}
}

@(test)
read_frame_crlf :: proc(t: ^testing.T) {
	state: strings.Reader
	reader := strings.to_reader(&state, "Content-Length: 2\r\n\r\n{}")
	body, ok, err := read_frame(reader, context.allocator)
	if !testing.expect(t, ok, "frame should be read") ||
	   !testing.expect(t, err == nil, "no error") {
		return
	}
	defer delete(body, context.allocator)
	testing.expect_value(t, string(body), "{}")
}

@(test)
read_frame_lf_and_headers :: proc(t: ^testing.T) {
	state: strings.Reader
	reader := strings.to_reader(&state, "X-Test: yes\ncontent-LENGTH:   5\n\nhello")
	body, ok, err := read_frame(reader, context.allocator)
	if !testing.expect(t, ok) || !testing.expect(t, err == nil) {
		return
	}
	defer delete(body, context.allocator)
	testing.expect_value(t, string(body), "hello")
}

@(test)
read_frame_chunked_reader :: proc(t: ^testing.T) {
	state: Chunk_Reader
	reader := chunk_reader(&state, "Content-Length: 5\r\n\r\nhello", 1)
	body, ok, err := read_frame(reader, context.allocator)
	if !testing.expect(t, ok) || !testing.expect(t, err == nil) {
		return
	}
	defer delete(body, context.allocator)
	testing.expect_value(t, string(body), "hello")
}

@(test)
read_frame_clean_eof :: proc(t: ^testing.T) {
	state: strings.Reader
	reader := strings.to_reader(&state, "")
	body, ok, err := read_frame(reader, context.allocator)
	testing.expect(t, !ok)
	testing.expect(t, err == nil)
	testing.expect(t, body == nil)
}

@(test)
read_frame_rejects_bad_headers :: proc(t: ^testing.T) {
	cases := []string {
		"\r\n", // missing length
		"Content-Length: nope\r\n\r\n",
		"Content-Length: -1\r\n\r\n",
		"Content-Length: 2\r\nContent-Length: 2\r\n\r\n{}",
		"Content-Length: 1048577\r\n\r\n",
		"Content-Length: 2\r\n\r\n{", // truncated
	}
	for source in cases {
		state: strings.Reader
		reader := strings.to_reader(&state, source)
		_, ok, err := read_frame(reader, context.allocator)
		testing.expectf(t, !ok && err != nil, "source %q should fail", source)
	}
}

@(test)
write_frame_output :: proc(t: ^testing.T) {
	builder, builder_err := strings.builder_make(context.allocator)
	if !testing.expect(t, builder_err == nil, "builder") {
		return
	}
	defer strings.builder_destroy(&builder)

	writer := strings.to_writer(&builder)
	err := write_frame(writer, []byte{'{', '}'})
	testing.expect(t, err == nil, "write_frame should succeed")
	testing.expect_value(t, strings.to_string(builder), "Content-Length: 2\r\n\r\n{}")
}
