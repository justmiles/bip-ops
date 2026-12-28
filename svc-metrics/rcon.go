package main

import (
	"bytes"
	"encoding/binary"
	"fmt"
	"net"
	"regexp"
	"strconv"
	"strings"
	"time"
)

const (
	rconTypeAuth    = 3
	rconTypeCommand = 2
	rconTypeResp    = 0
	// rconTypeAuthResp is SERVERDATA_AUTH_RESPONSE; it shares its number with
	// SERVERDATA_EXECCOMMAND, which only clients send.
	rconTypeAuthResp = 2
)

type rconStrategy struct {
	port         int
	password     string
	command      string
	playersRegex *regexp.Regexp
	countRegex   *regexp.Regexp
	ready        *ReadyConfig
	serverReady  bool
	// login, when set, returns the password at each poll (password_file).
	login func() string
}

func newRCONStrategy(port int, password, command, playersRegex string, ready *ReadyConfig) Strategy {
	var re *regexp.Regexp
	if playersRegex != "" {
		re = regexp.MustCompile(playersRegex)
	}
	return &rconStrategy{
		port:         port,
		password:     password,
		command:      command,
		playersRegex: re,
		ready:        ready,
	}
}

func (s *rconStrategy) Name() string { return "rcon" }

func (s *rconStrategy) Collect() (Sample, error) {
	password := s.password
	if s.login != nil {
		password = s.login()
	}
	body, err := rconExec(s.port, password, s.command)
	if err != nil {
		return Sample{}, err
	}

	count, names := s.parseResponse(body)
	s.serverReady = true

	return Sample{
		ActivePlayerCount: count,
		PlayerNames:       names,
		ServerReady:       s.serverReady,
	}, nil
}

// rconExec logs in to the local RCON port and runs one command.
func rconExec(port int, password, command string) (string, error) {
	conn, err := net.DialTimeout("tcp", fmt.Sprintf("127.0.0.1:%d", port), 5*time.Second)
	if err != nil {
		return "", fmt.Errorf("rcon connect: %w", err)
	}
	defer conn.Close()
	_ = conn.SetDeadline(time.Now().Add(10 * time.Second))

	if err := rconSend(conn, 1, rconTypeAuth, password); err != nil {
		return "", fmt.Errorf("rcon auth send: %w", err)
	}
	id, _, err := rconRecv(conn)
	if err != nil {
		return "", fmt.Errorf("rcon auth recv: %w", err)
	}
	if int32(id) == -1 {
		return "", fmt.Errorf("rcon auth rejected")
	}

	if err := rconSend(conn, 2, rconTypeCommand, command); err != nil {
		return "", fmt.Errorf("rcon cmd send: %w", err)
	}
	// Servers that follow the Valve spec (Squad) answer the login with an empty
	// RESPONSE_VALUE and then the AUTH_RESPONSE, so the auth read above took the
	// first packet and the auth reply is still queued. HumanitZ does the same
	// with "None" as the body of both. Skip an AUTH_RESPONSE and an empty packet
	// that carry the auth id; an id of -1 there is a rejected login. Any other
	// packet is the reply (some servers do not echo the command id: HumanitZ
	// answers with id 0 or 1).
	for i := 0; i < 3; i++ {
		id, typ, body, err := rconRecvPacket(conn)
		if err != nil {
			return "", fmt.Errorf("rcon cmd recv: %w", err)
		}
		if int32(id) == -1 {
			return "", fmt.Errorf("rcon auth rejected")
		}
		if id == 1 && (body == "" || typ == rconTypeAuthResp) {
			continue
		}
		return body, nil
	}
	return "", fmt.Errorf("rcon cmd recv: no reply for the command")
}

func (s *rconStrategy) parseResponse(body string) (int, []string) {
	if s.countRegex != nil {
		m := s.countRegex.FindStringSubmatch(body)
		if len(m) < 2 {
			return 0, nil
		}
		n, err := strconv.Atoi(m[1])
		if err != nil {
			return 0, nil
		}
		return n, nil
	}
	if s.playersRegex == nil {
		lines := strings.Split(strings.TrimSpace(body), "\n")
		count := 0
		for _, l := range lines {
			if strings.TrimSpace(l) != "" {
				count++
			}
		}
		return count, nil
	}
	matches := s.playersRegex.FindAllString(body, -1)
	return len(matches), nil
}

func rconSend(conn net.Conn, id, typ int, body string) error {
	var buf bytes.Buffer
	payload := body + "\x00\x00"
	size := int32(4 + 4 + len(payload))
	if err := binary.Write(&buf, binary.LittleEndian, size); err != nil {
		return err
	}
	if err := binary.Write(&buf, binary.LittleEndian, int32(id)); err != nil {
		return err
	}
	if err := binary.Write(&buf, binary.LittleEndian, int32(typ)); err != nil {
		return err
	}
	buf.WriteString(payload)
	_, err := conn.Write(buf.Bytes())
	return err
}

func rconRecv(conn net.Conn) (id int, body string, err error) {
	id, _, body, err = rconRecvPacket(conn)
	return
}

// rconRecvPacket reads one packet and also returns its type.
func rconRecvPacket(conn net.Conn) (id, typ int, body string, err error) {
	var size int32
	if err = binary.Read(conn, binary.LittleEndian, &size); err != nil {
		return
	}
	if size < 10 || size > 4096 {
		err = fmt.Errorf("rcon response size %d out of range", size)
		return
	}
	data := make([]byte, size)
	if _, err = readFull(conn, data); err != nil {
		return
	}
	idRaw := binary.LittleEndian.Uint32(data[0:4])
	id = int(idRaw)
	typ = int(int32(binary.LittleEndian.Uint32(data[4:8])))
	body = string(bytes.TrimRight(data[8:], "\x00"))
	return
}

func readFull(conn net.Conn, buf []byte) (int, error) {
	total := 0
	for total < len(buf) {
		n, err := conn.Read(buf[total:])
		total += n
		if err != nil {
			return total, err
		}
	}
	return total, nil
}
