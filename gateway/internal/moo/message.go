package moo

import (
	"bytes"
	"errors"
	"fmt"
	"strconv"
	"strings"
)

// Verb represents the MOO/1 message verb.
type Verb string

const (
	VerbRequest  Verb = "REQUEST"
	VerbContinue Verb = "CONTINUE"
	VerbComplete Verb = "COMPLETE"
)

// Message represents a single MOO/1 request or response frame.
type Message struct {
	Verb    Verb
	Name    string
	Headers map[string]string
	Body    []byte
}

// ParseMessage decodes a full MOO/1 frame received from a WebSocket binary/text message.
func ParseMessage(raw []byte) (Message, error) {
	// Locate header/body separator supporting both \n\n and \r\n\r\n.
	sepIdx := bytes.Index(raw, []byte("\n\n"))
	sepLen := 2
	if sepIdx < 0 {
		sepIdx = bytes.Index(raw, []byte("\r\n\r\n"))
		sepLen = 4
	}
	if sepIdx < 0 {
		return Message{}, errors.New("MOO/1 missing header terminator")
	}

	headerBlock := string(raw[:sepIdx])
	body := raw[sepIdx+sepLen:]
	lines := strings.Split(strings.ReplaceAll(headerBlock, "\r\n", "\n"), "\n")
	if len(lines) == 0 {
		return Message{}, errors.New("MOO/1 empty header")
	}

	first := strings.SplitN(lines[0], " ", 3)
	if len(first) != 3 || first[0] != "MOO/1" {
		return Message{}, fmt.Errorf("invalid MOO/1 start line %q", lines[0])
	}
	verb := Verb(first[1])
	switch verb {
	case VerbRequest, VerbContinue, VerbComplete:
	default:
		return Message{}, fmt.Errorf("unsupported MOO/1 verb %q", verb)
	}

	headers := make(map[string]string, len(lines)-1)
	for _, line := range lines[1:] {
		if strings.TrimSpace(line) == "" {
			continue
		}
		colon := strings.IndexByte(line, ':')
		if colon <= 0 {
			return Message{}, fmt.Errorf("malformed MOO/1 header line %q", line)
		}
		k := strings.TrimSpace(line[:colon])
		v := strings.TrimSpace(line[colon+1:])
		headers[k] = v
	}

	if clStr, ok := headers["Content-Length"]; ok {
		cl, err := strconv.Atoi(clStr)
		if err != nil || cl < 0 {
			return Message{}, fmt.Errorf("invalid Content-Length %q", clStr)
		}
		if len(body) < cl {
			return Message{}, fmt.Errorf("truncated MOO/1 body: got %d want %d", len(body), cl)
		}
		body = body[:cl]
	}

	copiedBody := make([]byte, len(body))
	copy(copiedBody, body)

	return Message{
		Verb:    verb,
		Name:    first[2],
		Headers: headers,
		Body:    copiedBody,
	}, nil
}

// Marshal encodes a Message into MOO/1 wire bytes.
func (m Message) Marshal() ([]byte, error) {
	if m.Verb == "" || m.Name == "" {
		return nil, errors.New("MOO/1 verb and name are required")
	}
	var buf bytes.Buffer
	buf.WriteString("MOO/1 ")
	buf.WriteString(string(m.Verb))
	buf.WriteByte(' ')
	buf.WriteString(m.Name)
	buf.WriteByte('\n')

	hasContentLen := false
	hasContentType := false
	for k, v := range m.Headers {
		if strings.EqualFold(k, "Content-Length") {
			hasContentLen = true
		}
		if strings.EqualFold(k, "Content-Type") {
			hasContentType = true
		}
		buf.WriteString(k)
		buf.WriteString(": ")
		buf.WriteString(v)
		buf.WriteByte('\n')
	}
	if len(m.Body) > 0 {
		if !hasContentType {
			buf.WriteString("Content-Type: application/json\n")
		}
		if !hasContentLen {
			buf.WriteString("Content-Length: ")
			buf.WriteString(strconv.Itoa(len(m.Body)))
			buf.WriteByte('\n')
		}
	}
	buf.WriteByte('\n')
	if len(m.Body) > 0 {
		buf.Write(m.Body)
	}
	return buf.Bytes(), nil
}
