package rpc

import "core:io"
import "core:mem"
import "core:strconv"
import "core:strings"

MAX_HEADER_BYTES :: 8 * 1024
MAX_REQUEST_BYTES :: 1 * 1024 * 1024
MAX_RESPONSE_BYTES :: 64 * 1024 * 1024

// Frame_Error is a framing or allocation failure. A Frame_Error means the
// stream may be desynchronized; the server should stop rather than continue.
Frame_Error :: union #shared_nil {
	Frame_Problem,
	mem.Allocator_Error,
}

Frame_Problem :: enum u8 {
	Header_Too_Large,
	Invalid_Header,
	Missing_Content_Length,
	Invalid_Content_Length,
	Content_Length_Too_Large,
	Unexpected_EOF,
}

// read_frame reads one Content-Length framed message. ok=false with err=nil is
// a clean EOF before a new message. The caller owns body and frees it with
// delete(body, allocator).
read_frame :: proc(
	r: io.Reader,
	allocator: mem.Allocator,
) -> (
	body: []byte,
	ok: bool,
	err: Frame_Error,
) {
	header: [MAX_HEADER_BYTES]u8
	header_len := 0
	line_start := 0
	content_length := -1

	for {
		if header_len >= len(header) {
			return nil, false, Frame_Problem.Header_Too_Large
		}
		one: [1]u8
		n, read_err := io.read_full(r, one[:])
		if read_err != nil {
			if read_err == .EOF && header_len == 0 {
				return nil, false, nil
			}
			return nil, false, Frame_Problem.Unexpected_EOF
		}
		if n != 1 {
			return nil, false, Frame_Problem.Unexpected_EOF
		}

		header[header_len] = one[0]
		header_len += 1

		if one[0] != '\n' {
			continue
		}

		line := string(header[line_start:header_len])
		line = strings.trim_suffix(line, "\n")
		line = strings.trim_suffix(line, "\r")
		line_start = header_len

		if len(line) == 0 {
			if content_length < 0 {
				return nil, false, Frame_Problem.Missing_Content_Length
			}
			break
		}

		value, is_length, header_ok := parse_content_length(line)
		if !header_ok {
			return nil, false, Frame_Problem.Invalid_Header
		}
		if !is_length {
			continue // unknown headers are ignored
		}
		if content_length >= 0 {
			return nil, false, Frame_Problem.Invalid_Header
		}
		if value < 0 {
			return nil, false, Frame_Problem.Invalid_Content_Length
		}
		if value > MAX_REQUEST_BYTES {
			return nil, false, Frame_Problem.Content_Length_Too_Large
		}
		content_length = value
	}

	body = make([]byte, content_length, allocator) or_return
	read_len, read_err := io.read_full(r, body)
	if read_err != nil || read_len != content_length {
		delete(body, allocator)
		return nil, false, Frame_Problem.Unexpected_EOF
	}
	return body, true, nil
}

// parse_content_length returns (value, is_content_length, ok). ok=false means
// the header line is malformed; is_content_length distinguishes an ignored
// header from the one we need.
parse_content_length :: proc(line: string) -> (value: int, is_length: bool, ok: bool) {
	colon := strings.index_byte(line, ':')
	if colon < 0 {
		return 0, false, false
	}
	name := strings.trim_space(line[:colon])
	value_text := strings.trim_space(line[colon + 1:])
	if !strings.equal_fold(name, "content-length") {
		return 0, false, true
	}

	parsed: i64
	parse_ok: bool
	parsed, parse_ok = strconv.parse_i64(value_text, 10)
	if !parse_ok || parsed < 0 {
		return 0, true, false
	}
	if parsed > i64(max(int)) {
		return 0, true, false
	}
	return int(parsed), true, true
}

write_frame :: proc(w: io.Writer, body: []byte) -> io.Error {
	if len(body) > MAX_RESPONSE_BYTES {
		return .Short_Buffer
	}

	header: [64]u8
	prefix := "Content-Length: "
	pos := copy(header[:], prefix)
	pos = write_decimal(header[:], pos, len(body))
	header[pos] = '\r'; pos += 1
	header[pos] = '\n'; pos += 1
	header[pos] = '\r'; pos += 1
	header[pos] = '\n'; pos += 1

	if _, err := io.write_full(w, header[:pos]); err != nil {
		return err
	}
	_, err := io.write_full(w, body)
	return err
}

write_decimal :: proc(buf: []byte, start, value: int) -> int {
	if value == 0 {
		buf[start] = '0'
		return start + 1
	}
	digits: [20]u8
	n := 0
	v := value
	for v > 0 {
		digits[n] = u8('0' + v % 10)
		v /= 10
		n += 1
	}
	pos := start
	for i := n - 1; i >= 0; i -= 1 {
		buf[pos] = digits[i]
		pos += 1
	}
	return pos
}
