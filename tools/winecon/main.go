// winecon attaches to the console of a running Windows process under Wine.
// Windows servers that read commands with ReadConsoleInput (Return to Moria)
// cannot be fed from a pipe or a pty; this types into their console instead.
// Build: GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go build (the Dockerfile does).
// Run with the game's WINEPREFIX. <pid> is the Windows process id, or the
// image name of the process (e.g. MoriaServer-Win64-Shipping.exe).
//
//	winecon.exe send <pid> <text>   type <text> and Enter
//	winecon.exe dump <pid>          print the console screen buffer
//	winecon.exe tail <pid>          print new console lines until the console
//	                                goes away; lines that start with a UE log
//	                                timestamp "[YYYY.MM.DD-" are skipped (the
//	                                game log file already has them)
package main

import (
	"fmt"
	"os"
	"strconv"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

var (
	k32                         = syscall.NewLazyDLL("kernel32.dll")
	procFreeConsole             = k32.NewProc("FreeConsole")
	procAttachConsole           = k32.NewProc("AttachConsole")
	procSetConsoleCtrlHandler   = k32.NewProc("SetConsoleCtrlHandler")
	procWriteConsoleInputW      = k32.NewProc("WriteConsoleInputW")
	procGetConsoleScreenBufInfo = k32.NewProc("GetConsoleScreenBufferInfo")
	procReadConsoleOutputCharW  = k32.NewProc("ReadConsoleOutputCharacterW")
	procFillConsoleOutputCharW  = k32.NewProc("FillConsoleOutputCharacterW")
	procSetConsoleCursorPos     = k32.NewProc("SetConsoleCursorPosition")
	procWriteConsoleOutputCharW = k32.NewProc("WriteConsoleOutputCharacterW")
)

// findPid returns the id of the first process whose image name is name.
func findPid(name string) (int, bool) {
	snap, err := syscall.CreateToolhelp32Snapshot(syscall.TH32CS_SNAPPROCESS, 0)
	if err != nil {
		return 0, false
	}
	defer syscall.CloseHandle(snap)
	var e syscall.ProcessEntry32
	e.Size = uint32(unsafe.Sizeof(e))
	for err = syscall.Process32First(snap, &e); err == nil; err = syscall.Process32Next(snap, &e) {
		if strings.EqualFold(syscall.UTF16ToString(e.ExeFile[:]), name) {
			return int(e.ProcessID), true
		}
	}
	return 0, false
}

type keyEventRecord struct {
	EventType       uint16
	_               uint16
	KeyDown         int32
	RepeatCount     uint16
	VirtualKeyCode  uint16
	VirtualScanCode uint16
	UnicodeChar     uint16
	ControlKeyState uint32
}

type coord struct{ X, Y int16 }

type smallRect struct{ Left, Top, Right, Bottom int16 }

type screenBufferInfo struct {
	Size              coord
	CursorPosition    coord
	Attributes        uint16
	Window            smallRect
	MaximumWindowSize coord
}

func open(name string) syscall.Handle {
	p, _ := syscall.UTF16PtrFromString(name)
	h, err := syscall.CreateFile(p, syscall.GENERIC_READ|syscall.GENERIC_WRITE,
		syscall.FILE_SHARE_READ|syscall.FILE_SHARE_WRITE, nil, syscall.OPEN_EXISTING, 0, 0)
	if err != nil {
		fail("open %s: %v", name, err)
	}
	return h
}

func fail(format string, a ...any) {
	fmt.Fprintf(os.Stderr, "winecon: "+format+"\n", a...)
	os.Exit(1)
}

func main() {
	if len(os.Args) < 3 {
		fail("usage: winecon send <pid> <text> | dump <pid>")
	}
	pid, err := strconv.Atoi(os.Args[2])
	if err != nil {
		var ok bool
		if pid, ok = findPid(os.Args[2]); !ok {
			fail("no process named %q", os.Args[2])
		}
	}
	procFreeConsole.Call()
	if r, _, e := procAttachConsole.Call(uintptr(pid)); r == 0 {
		fail("AttachConsole(%d): %v", pid, e)
	}
	// A console Ctrl+C (the stop of a game like Desynced) goes to every
	// process attached to the console: ignore it, so that tail keeps copying
	// the game's shutdown lines and send/dump are not cut short.
	procSetConsoleCtrlHandler.Call(0, 1)
	switch os.Args[1] {
	case "send":
		send(strings.Join(os.Args[3:], " "))
	case "dump":
		dump()
	case "tail":
		tail()
	default:
		fail("unknown mode %q", os.Args[1])
	}
}

func send(text string) {
	in := open("CONIN$")
	var recs []keyEventRecord
	add := func(ch uint16, vk uint16) {
		for _, down := range []int32{1, 0} {
			recs = append(recs, keyEventRecord{EventType: 1, KeyDown: down, RepeatCount: 1, VirtualKeyCode: vk, UnicodeChar: ch})
		}
	}
	for _, ch := range syscall.StringToUTF16(text) {
		if ch != 0 {
			add(ch, 0)
		}
	}
	add('\r', 0x0D)
	var n uint32
	if r, _, e := procWriteConsoleInputW.Call(uintptr(in), uintptr(unsafe.Pointer(&recs[0])), uintptr(len(recs)), uintptr(unsafe.Pointer(&n))); r == 0 {
		fail("WriteConsoleInput: %v", e)
	}
}

func bufferInfo(out syscall.Handle) (screenBufferInfo, bool) {
	var info screenBufferInfo
	r, _, _ := procGetConsoleScreenBufInfo.Call(uintptr(out), uintptr(unsafe.Pointer(&info)))
	return info, r != 0
}

func packCoord(c coord) uintptr { return uintptr(*(*uint32)(unsafe.Pointer(&c))) }

// row returns screen buffer row y without trailing blanks.
func row(out syscall.Handle, y, width int) string {
	buf := make([]uint16, width)
	var n uint32
	procReadConsoleOutputCharW.Call(uintptr(out), uintptr(unsafe.Pointer(&buf[0])), uintptr(width),
		packCoord(coord{0, int16(y)}), uintptr(unsafe.Pointer(&n)))
	return strings.TrimRight(syscall.UTF16ToString(buf[:n]), " ")
}

func dump() {
	out := open("CONOUT$")
	info, ok := bufferInfo(out)
	if !ok {
		fail("GetConsoleScreenBufferInfo failed")
	}
	for y := 0; y <= int(info.CursorPosition.Y); y++ {
		fmt.Println(row(out, y, int(info.Size.X)))
	}
}

// tail prints the rows above the cursor as they are completed. A row filled
// to the full width continues on the next one (the console wraps long lines).
// When the cursor nears the bottom of the buffer, the read rows are cleared
// and the cursor moved back to the top, so the buffer never scrolls under us.
func tail() {
	out := open("CONOUT$")
	next := 0
	var pending strings.Builder
	for {
		info, ok := bufferInfo(out)
		if !ok {
			return // the console is gone: the game exited
		}
		w, cur := int(info.Size.X), int(info.CursorPosition.Y)
		if cur < next {
			next = 0 // someone cleared the screen
		}
		for ; next < cur; next++ {
			text := row(out, next, w)
			pending.WriteString(text)
			// A full row wraps on; so does one a single blank short of full
			// (the wrap fell on a space, which TrimRight removed).
			if len([]rune(text)) >= w-1 {
				continue
			}
			line := pending.String()
			pending.Reset()
			if !strings.HasPrefix(line, "[20") {
				fmt.Println(line)
			}
		}
		if h := int(info.Size.Y); cur > h*3/4 && pending.Len() == 0 {
			partial := row(out, cur, w)
			var n uint32
			procFillConsoleOutputCharW.Call(uintptr(out), ' ', uintptr(w*h), 0, uintptr(unsafe.Pointer(&n)))
			if partial != "" {
				p := syscall.StringToUTF16(partial)
				procWriteConsoleOutputCharW.Call(uintptr(out), uintptr(unsafe.Pointer(&p[0])), uintptr(len(p)-1), 0, uintptr(unsafe.Pointer(&n)))
			}
			procSetConsoleCursorPos.Call(uintptr(out), packCoord(coord{int16(len([]rune(partial))), 0}))
			next = 0
		}
		// Poll often: the game's last lines (Desynced's save line) come
		// right before its console goes away.
		time.Sleep(250 * time.Millisecond)
	}
}
